#!/usr/bin/perl
# perl tests/status_game_process_test.pl - finding the real game process and the game key (status_sample).
# Loads the subs from agent_core.pl without starting the agent.
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);

my $src = do { local $/; open(my $fh, '<', "$FindBin::Bin/../agent_core.pl") or die $!; <$fh> };
foreach my $name (qw(status_pids_under_dir status_game_key status_pid_tree))
{
	$src =~ /^(sub $name\s*\n\{.*?^\})/ms or die "sub $name not found";
	eval $1; die $@ if $@;
}

my $fail = 0;
sub check { my ($ok, $name) = @_; print(($ok ? "ok" : "FAIL"), " - $name\n"); $fail++ unless $ok; }

# The game is found by its program folder. Folder 7 must not match folder 70.
my %paths = (10 => '/home/gs/7/arma2oaserver', 11 => '/home/gs/70/other', 12 => '/usr/bin/bash');
my @in = status_pids_under_dir('/home/gs/7', \%paths, 0);
check("@in" eq '10', 'only the process inside folder 7 is found');
my @none = status_pids_under_dir('/home/gs/7', {}, 0);
check(!@none, 'no processes gives nothing');
my @case = status_pids_under_dir('/HOME/gs/7', \%paths, 0);
check(!@case, 'Linux paths are case sensitive');

# A game outside the launcher's tree adds its own children.
my %parent = (10 => 1, 20 => 10, 30 => 1);
my @tree = status_pid_tree(10, \%parent);
check("@tree" eq '10 20', 'process tree of the game includes its child');

# Game key from a startup file.
my $dir = tempdir(CLEANUP => 1);
open(my $sf, '>', "$dir/1.2.3.4-2302") or die;
print $sf "7,/h/7,arma2oaserver,.,,2302,1.2.3.4,0,0,,,arma2oa_linux,log";
close($sf);
check(status_game_key($dir, 7) eq 'arma2oa_linux', 'game key read from the startup file');
check(status_game_key($dir, 8) eq '', 'unknown home has no game key');

print $fail ? "$fail failed\n" : "all game process tests passed\n";
exit($fail ? 1 : 0);
