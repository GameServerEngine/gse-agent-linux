#!/usr/bin/perl
# The root helper refuses every argument outside its fixed jobs (run as an ordinary user: no
# job is carried out, only the checks before it are tested).
#   perl tests/gse_root_test.pl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);

my $helper = "$FindBin::Bin/../root-helper/gse-root";
my $root = tempdir(CLEANUP => 1);
my $user = getpwuid($<);
mkdir "$root/homes"; mkdir "$root/homes/951"; mkdir "$root/homes/951/gamefiles"; mkdir "$root/homes/GSP";
open(my $f, '>', "$root/homes/951/gamefiles/server.exe"); close $f;
symlink('/etc/passwd', "$root/homes/951/gamefiles/link");
open(my $c, '>', "$root/conf"); print $c "agent_user=$user\nhome_root=$root/homes\nagent_service=agent_core\n"; close $c;
$ENV{GSE_ROOT_TEST_CONF} = "$root/conf";

my ($n, $bad) = (0, 0);
sub run_helper {
	my $pid = open(my $fh, '-|') // die "fork: $!";
	if (!$pid) { open(STDERR, '>&', \*STDOUT); open(STDIN, '<', '/dev/null'); exec('perl', '-T', $helper, @_) or exit 99; }
	local $/; my $out = <$fh> // ''; close $fh;
	return ($? >> 8, $out);
}
sub refused {
	my ($why, @args) = @_;
	my ($rc, $out) = run_helper(@args);
	$n++;
	if ($rc == 2) { print "ok $n - refused: $why\n"; } else { $bad++; print "not ok $n - refused: $why (exit $rc: $out)\n"; }
}
sub passes_checks {
	my ($why, @args) = @_;
	my ($rc, $out) = run_helper(@args);
	$n++;
	if ($rc != 2) { print "ok $n - accepted: $why\n"; } else { $bad++; print "not ok $n - accepted: $why ($out)\n"; }
}

refused('no job');
refused('unknown job', 'bash');
refused('lock outside the game folders', 'lock', '/etc/passwd');
refused('lock the agent folder', 'lock', "$root/homes/GSP");
refused('lock the folder that holds the servers', 'lock', "$root/homes");
refused('lock through a link', 'lock', "$root/homes/951/gamefiles/link");
refused('lock with ..', 'lock', "$root/homes/951/../GSP");
refused('relative path', 'lock', 'homes/951');
refused('two paths', 'lock', "$root/homes/951", "$root/homes/951/gamefiles");
refused('nice too high', 'renice', '-30', $$);
refused('process of another account', 'renice', '0', '1');
refused('reboot with arguments', 'reboot', 'now');
refused('FTP login with a quote', 'ftp', 'userdel', "a'b");
refused('FTP home outside the game folders', 'ftp', 'usermod', 'u951', '/etc');
refused('FTP job not on the list', 'ftp', 'mkdb');
passes_checks('lock a game file', 'lock', "$root/homes/951/gamefiles/server.exe");
passes_checks('unlock a server folder', 'unlock', "$root/homes/951");
passes_checks('renice own process', 'renice', '5', $$);

print "1..$n\n";
print $bad ? "$bad FAILED\n" : "all passed\n";
exit($bad ? 1 : 0);
