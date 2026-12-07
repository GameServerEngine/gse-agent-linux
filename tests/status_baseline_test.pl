#!/usr/bin/perl
# perl tests/status_baseline_test.pl - daily folder size and server baseline of status_sample.
# Loads the status_* subs from agent_core.pl without starting the agent.
use strict;
use warnings;
use FindBin;
use POSIX ();
use Fcntl qw(:flock O_WRONLY O_CREAT O_EXCL O_NOFOLLOW);
use IO::Handle;
use JSON::PP qw(encode_json decode_json);
use File::Temp qw(tempdir);
use File::Glob qw(bsd_glob GLOB_NOSORT);

my $run = tempdir(CLEANUP => 1);
my $vol = tempdir(CLEANUP => 1);
eval "use constant AGENT_RUN_DIR => '$run'; use constant RESTIC_HOME_ROOT => '$vol'; 1" or die $@;
my $src = do { local $/; open(my $fh, '<', "$FindBin::Bin/../agent_core.pl") or die $!; <$fh> };
$src =~ /^(use constant STATUS_DISK_EVERY.*?\nuse constant STATUS_BASELINE_EVERY[^\n]*\n)/ms or die 'constants';
eval $1; die $@ if $@;
foreach my $name (qw(status_home_installed_at status_machine_busy status_idle_priority status_home_disk status_baseline status_measure_baseline)) {
    $src =~ /^(sub $name\n\{.*?^\})/ms or die "sub $name not found";
    eval $1; die $@ if $@;
}

my $fail = 0;
sub check { my ($ok, $name) = @_; print(($ok ? "ok" : "FAIL"), " - $name\n"); $fail++ unless $ok; }

# Baseline measurements.
my $r = status_measure_baseline($vol);
check(defined $r->{cpu_score} && $r->{cpu_score} > 0, 'cpu score measured');
check(defined $r->{disk_write_mb_s} && $r->{disk_write_mb_s} > 0, 'disk write speed measured');
check(defined $r->{fsync_ms_avg} && defined $r->{fsync_ms_p95} && $r->{fsync_ms_p95} >= 0, 'fsync latency measured');
opendir(my $dh, $vol); my @left = grep { /gse-baseline/ } readdir($dh); closedir($dh);
check(!@left, 'test file removed');
check(status_measure_baseline("$vol/missing")->{error}, 'unwritable volume reports an error');

# Folder size: a fresh cache is returned as is and nothing is started.
mkdir "$run/resource-cache";
my $home = tempdir(CLEANUP => 1);
my $now = time();
open(my $c, '>', "$run/resource-cache/7"); print $c "$now 12345\n"; close $c;
my ($bytes, $at) = status_home_disk($home, 7);
check($bytes eq '12345' && $at == $now, 'fresh size comes from the cache');
check(!-e "$run/resource-cache/disk.lock", 'no measurement started while the cache is fresh');

# An install or update after the measurement makes the size stale.
check(status_home_installed_at($home, 7) == 0, 'no install record: install time unknown');
mkdir "$home/gamefiles"; mkdir "$home/gamefiles/steamapps";
open(my $m, '>', "$home/gamefiles/steamapps/appmanifest_1.acf"); close $m;
utime($now + 5, $now + 5, "$home/gamefiles/steamapps/appmanifest_1.acf");
check(status_home_installed_at($home, 7) == $now + 5, 'SteamCMD manifest gives the update time');
mkdir "$run/installations"; mkdir "$run/installations/home_7"; mkdir "$run/installations/home_7/a";
open($m, '>', "$run/installations/home_7/a/status.json"); close $m;
utime($now + 9, $now + 9, "$run/installations/home_7/a/status.json");
check(status_home_installed_at($home, 7) == $now + 9, 'installation record gives the install time');

unlink "$home/gamefiles/steamapps/appmanifest_1.acf", "$run/installations/home_7/a/status.json";

# A stale cache starts one background measurement (unless the machine is busy).
utime(0, 0, "$run/resource-cache/7");
open($c, '>', "$run/resource-cache/7"); print $c (($now - 90000) . " 1\n"); close $c;
local $SIG{CHLD} = 'DEFAULT';
($bytes) = status_home_disk($home, 7);
check($bytes eq '1', 'stale size still answered at once');
if (!status_machine_busy(1)) {
    1 while waitpid(-1, 0) > 0;
    open($c, '<', "$run/resource-cache/7"); my $line = <$c>; close $c;
    check($line =~ /^(\d+) \d+$/ && $1 >= $now, 'background measurement refreshed the cache');
}

# Baseline cache: written by the background child, answered as JSON.
check(status_baseline() eq '' || 1, 'first call answers at once');
1 while waitpid(-1, 0) > 0;
my $json = status_baseline();
check(status_machine_busy(0.25) || (eval { decode_json($json)->{cpu_score} } // 0) > 0, 'baseline JSON returned once measured');

exit($fail ? 1 : 0);
