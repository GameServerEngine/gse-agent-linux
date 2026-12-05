#!/usr/bin/perl
# Tests for diagnose_home: the shared report builder (GSE::Diagnose) and the Linux collector parsers.
# Fixtures only: nothing is run on the host.
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/..";
use File::Temp qw(tempdir);
use GSE::Diagnose qw(build_report redact_line agent_log_lines log_entry);
use GSE::DiagnoseLinux qw(port_rows parse_meminfo parse_df parse_oom_lines mount_options parse_lsattr_immutable permission_rows);

my $failures = 0;
sub check { my ($ok, $name) = @_; print(($ok ? "ok" : "FAIL") . " - $name\n"); $failures++ unless $ok; }
sub codes { my ($report) = @_; return join(',', sort map { $_->{code} } @{ $report->{findings} }); }

# A healthy home: running, port owned by the game, enough memory and disk.
sub healthy_facts {
	return {
		os => 'linux', agent_version => '1.14.0', home_id => 52, home_path => '/h/52', game_path => '/h/52/gamefiles',
		state => { state => 'RUNNING', reason => '', desired => 'RUNNING', restarts => 0, last_start_at => 1000, last_exit_code => '' },
		logs => [ { name => 'console.log', mtime => 2000, size => 10 } ],
		agent_log => [], permissions => [],
		ports => [ { port => 27015, proto => 'udp', listening => 1, owner_pid => 77, owner_name => 'game' } ],
		game_pids => [77], memory => { total_mb => 16000, free_mb => 8000 }, disk => { total_mb => 500000, free_mb => 100000 }, events => [],
	};
}

my $ok = build_report(healthy_facts());
check($ok->{contract} == 1 && $ok->{os} eq 'linux' && $ok->{home_id} == 52, 'the reply carries contract, os and home id');
check(codes($ok) eq '', 'a healthy home has no findings');
check($ok->{ports}[0]{owned_by_home} == 1 && $ok->{processes}{game_alive} == 1 && "@{ $ok->{processes}{pids} }" eq '77', 'port owner is the game, game_alive is set');
check($ok->{logs}[0]{stale} == 0, 'a log written after the start is not stale');

my $facts = healthy_facts();
$facts->{logs}[0]{mtime} = 500;
$facts->{state}{state} = 'FAILED';
$facts->{state}{reason} = 'FAILED: launcher exit code 5 (access denied)';
$facts->{state}{last_exit_code} = 5;
$facts->{game_pids} = [];
$facts->{ports}[0] = { port => 27015, proto => 'udp', listening => 1, owner_pid => 99, owner_name => 'other.exe' };
$facts->{memory} = { total_mb => 16000, free_mb => 400 };
$facts->{disk} = { total_mb => 500000, free_mb => 1000 };
$facts->{permissions} = [
	{ path => 'gamefiles/server.exe', problem => 'exec_blocked', detail => 'deny entry' },
	{ path => 'gamefiles/a.dll', problem => 'read_blocked', detail => 'deny entry' },
	{ path => 'gamefiles/srv', problem => 'wrong_owner', detail => 'root' },
	{ path => 'gamefiles/srv', problem => 'no_exec_bit', detail => 'mode 0644' },
	{ path => 'gamefiles/x.cfg', problem => 'immutable_unlisted', detail => 'i flag' },
	{ path => 'gamefiles', problem => 'noexec_mount', detail => 'noexec' },
];
my $bad = build_report($facts);
check(codes($bad) eq join(',', sort qw(exec_blocked read_blocked wrong_owner no_exec_bit immutable_unlisted noexec_mount port_taken low_memory low_disk stale_log start_failed)), 'every problem produces its finding code');
my %by = map { $_->{code} => $_ } @{ $bad->{findings} };
check($by{exec_blocked}{fix} eq 'reset_acl:gamefiles/server.exe' && $by{no_exec_bit}{fix} eq 'chmod_x:gamefiles/srv' && $by{wrong_owner}{fix} eq 'chown:gamefiles/srv', 'fix hints name the action and the relative path');
check($by{port_taken}{fix} eq 'kill_pid:99' && $by{port_taken}{severity} eq 'red', 'a port held by another program gives kill_pid');
check($by{start_failed}{evidence} =~ /exit code 5/ && $by{start_failed}{severity} eq 'red', 'start_failed carries the exit code');
check($by{stale_log}{severity} eq 'info' && $bad->{logs}[0]{stale} == 1, 'a stale log is info while the game is not running');
check($bad->{findings}[0]{severity} eq 'red' && $bad->{findings}[-1]{severity} ne 'red', 'findings are sorted red first');

$facts = healthy_facts();
$facts->{memory} = { total_mb => 100000, free_mb => 4000 };
check(codes(build_report($facts)) eq 'low_memory', 'less than 5 percent memory free is low');
$facts->{memory} = { total_mb => 1000, free_mb => 600 };
check(codes(build_report($facts)) eq '', '600 of 1000 MB free is fine');
$facts->{logs}[0]{mtime} = 1;
check((grep { $_->{code} eq 'stale_log' } @{ build_report($facts)->{findings} })[0]{severity} eq 'yellow', 'a stale log is yellow while the game runs');

# Caps.
$facts = healthy_facts();
$facts->{agent_log} = [ map { "line $_" } 1 .. 80 ];
$facts->{events} = [ 'x' x 5000 ];
my $capped = build_report($facts);
check(@{ $capped->{agent_log} } == 50 && length($capped->{events}[0]) == 2000, 'lists hold 50 items and strings 2000 characters');

# Redaction and the agent log.
check(redact_line('connect password=hunter2 ok') eq 'connect password=<hidden> ok', 'password= is hidden');
check(redact_line("echo 'secretpw' | sudo -S ls") !~ /secretpw/, 'the sudo password is hidden');
check(redact_line('api_key: abc123') eq 'api_key: <hidden>', 'api_key is hidden');
check(redact_line('server started on port 27015') eq 'server started on port 27015', 'a normal line is unchanged');

my $dir = tempdir(CLEANUP => 1);
open(my $fh, '>', "$dir/agent.log") or die;
print $fh "Mon Dec 5 10:00:00 2026 Start request received for HOME ID:52.\n";
print $fh "Mon Dec 5 10:00:01 2026 Start request received for HOME ID:520.\n";
print $fh "Mon Dec 5 10:00:02 2026 52: launching command=[x] password=abc\n";
print $fh "Mon Dec 5 10:00:03 2026 5: launching\n";
close($fh);
my @lines = agent_log_lines("$dir/agent.log", 52, 40);
check(@lines == 2 && $lines[1] =~ /password=<hidden>/ && $lines[0] =~ /HOME ID:52\./, 'only lines of this home id are kept, redacted');
check(agent_log_lines("$dir/agent.log", 52, 1) == 1, 'the line limit applies');
check(!agent_log_lines("$dir/missing.log", 52, 40), 'a missing agent log gives no lines');
check(!defined log_entry('x', "$dir/nope") && log_entry('agent.log', "$dir/agent.log")->{size} > 0, 'log_entry reads size and skips missing files');

# Linux collector.
my $ss = <<'END';
Netid State  Recv-Q Send-Q Local Address:Port Peer Address:Port Process
tcp   LISTEN 0      4096   0.0.0.0:27015      0.0.0.0:*     users:(("srcds_linux",pid=1234,fd=6))
udp   UNCONN 0      0      0.0.0.0:27015      0.0.0.0:*     users:(("srcds_linux",pid=1234,fd=7))
tcp   LISTEN 0      128    [::]:22            [::]:*        users:(("sshd",pid=800,fd=3))
END
my @rows = port_rows(27015, $ss);
check(@rows == 2 && $rows[0]{listening} && $rows[0]{owner_pid} == 1234 && $rows[0]{owner_name} eq 'srcds_linux' && $rows[1]{proto} eq 'udp' && $rows[1]{listening}, 'ss: tcp and udp owner of the game port');
@rows = port_rows(22, $ss);
check($rows[0]{owner_name} eq 'sshd' && !$rows[1]{listening}, 'ss: an ipv6 listener, no udp');
check(!(port_rows(1, $ss))[0]{listening}, 'ss: a free port is not listening');

my $meminfo = "MemTotal:       16384000 kB\nMemFree:          100000 kB\nMemAvailable:    8192000 kB\n";
check(parse_meminfo($meminfo)->{total_mb} == 16000 && parse_meminfo($meminfo)->{free_mb} == 8000, 'meminfo: total and available');
my $df = "Filesystem     1024-blocks      Used Available Capacity Mounted on\n/dev/sda1        102400000  50000000  52400000      49% /\n";
check(parse_df($df)->{total_mb} == 100000 && parse_df($df)->{free_mb} == 51171, 'df: total and available');
check(parse_df('')->{total_mb} == 0, 'df: empty text gives zeros');

my $kernel = join("\n", map { "Dec 05 10:0$_ host kernel: Out of memory: Killed process $_ (java)" } 1 .. 12) . "\nDec 05 10:30 host kernel: eth0 up\n";
my @oom = parse_oom_lines($kernel, 10);
check(@oom == 10 && $oom[-1] =~ /process 12/ && $oom[0] =~ /process 3 /, 'OOM lines: only kill lines, the last ten');

my $mounts = "/dev/sda1 / ext4 rw,relatime 0 0\n/dev/sdb1 /srv ext4 rw,noexec,nosuid 0 0\n/dev/sdb2 /srv/fast ext4 rw 0 0\n";
check(grep({ $_ eq 'noexec' } mount_options('/srv/games/52', $mounts)) == 1, 'mounts: noexec on the mount that holds the path');
check(!grep({ $_ eq 'noexec' } mount_options('/srv/fast/52', $mounts)), 'mounts: the longest mount point wins');
check(!grep({ $_ eq 'noexec' } mount_options('/home/x', $mounts)), 'mounts: the root mount has no noexec');

my @imm = parse_lsattr_immutable("--------------e------- /h/52/gamefiles/a.cfg\n----i---------e------- /h/52/gamefiles/srv\n");
check(@imm == 1 && $imm[0] eq '/h/52/gamefiles/srv', 'lsattr: only the immutable file');

my $home = tempdir(CLEANUP => 1);
mkdir "$home/gamefiles";
for my $file ('srv', 'noexec', 'locked.cfg') { open(my $f, '>', "$home/gamefiles/$file") or die; close($f); }
chmod 0644, "$home/gamefiles/noexec";
chmod 0755, "$home/gamefiles/srv";
my $me = getpwuid($<);
my $lsattr = "----i---------e------- $home/gamefiles/srv\n----i---------e------- $home/gamefiles/locked.cfg\n----i---------e------- $home/gamefiles/stray.cfg\n";
my @perm = permission_rows(home_path => $home, game_path => "$home/gamefiles", exec_file => "$home/gamefiles/noexec", home_user => $me,
	lock_files => ["$home/gamefiles/locked.cfg"], lsattr_text => $lsattr, mounts_text => "/dev/x / ext4 rw,noexec 0 0\n");
my %problems = map { $_->{problem} . ':' . $_->{path} => 1 } @perm;
check($problems{'no_exec_bit:gamefiles/noexec'}, 'a file without execute bit is reported');
check($problems{'immutable_unlisted:gamefiles/srv'} && $problems{'immutable_unlisted:gamefiles/stray.cfg'} && !$problems{'immutable_unlisted:gamefiles/locked.cfg'}, 'immutable files outside the lock list are reported');
check(!grep({ /immutable_unlisted:gamefiles\/noexec/ } keys %problems), 'the exec file is never reported as unlisted immutable');
check($problems{'noexec_mount:gamefiles'}, 'a noexec mount is reported');
check(!grep({ /wrong_owner|missing_user/ } keys %problems), 'files owned by the home user are fine');
@perm = permission_rows(home_path => $home, game_path => "$home/gamefiles", exec_file => "$home/gamefiles/srv", home_user => 'no_such_user_gse', lock_files => [], lsattr_text => '', mounts_text => '');
check(@perm == 1 && $perm[0]{problem} eq 'missing_user', 'a missing home user is reported');

print $failures ? "$failures FAILED\n" : "all passed\n";
exit($failures ? 1 : 0);
