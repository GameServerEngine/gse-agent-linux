#!/usr/bin/perl
# Integration check for launch profiles: runs the agent's own universal_start_without_decrypt,
# gm_write_prestart and GameManagerLinux::write_server_script against a real game folder, then
# starts the written serverStart.sh. Helpers that need a running agent are stubbed.
# Usage: launch_profile_start_integration.pl <server folder> <exe> <command> <launch> <locked> [pre_start] [env]
#   The server folder holds gamefiles/. Prints the start result, gse_prestart.sh and the game's PID.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/..";
use Fcntl qw(O_WRONLY O_CREAT O_EXCL O_NOFOLLOW);
use Path::Class;
use GameManagerLinux;
use LaunchProfile;

my ($home, $exe, $command, $launch, $locked, $pre, $env) = @ARGV;
die "usage\n" unless defined $locked;

open my $fh, '<', "$FindBin::Bin/../agent_core.pl" or die $!;
local $/; my $src = <$fh>; close $fh;
my $code = '';
foreach my $sub (qw(universal_start_without_decrypt gm_write_prestart gm_steamclient_lines))
{
	my ($body) = $src =~ /^(sub $sub\n\{.*?^\})/ms or die "sub $sub not found\n";
	$code .= "$body\n";
}

use constant GAME_STARTUP_DIR => '/tmp';
use constant AGENT_RUN_DIR => '/tmp';
use constant SCREEN_TYPE_HOME => 'HOME';
use constant SCREEN_LOGS_DIR => '/tmp';
our %GM_WINDOW;
sub logger { print "LOG: $_[0]\n"; }
sub resolve_game_root_without_decrypt { return (1, "$_[0]/gamefiles", ''); }
sub resolve_game_payload_path_without_decrypt { my ($h, $k, $r) = @_; return (1, "$h/gamefiles" . (defined $r && $r ne '' ? "/$r" : ''), ''); }
sub gm_home_owner { return ((getpwuid($<))[0], (getgrgid($())[0]); }
sub create_screen_id { return "SCREEN_$_[0]_$_[1]"; }
sub secure_path_without_decrypt { return 1; }
sub set_path_ownership { return 1; }
sub replace_Env_Vars { return $_[3]; }
sub prepare_server_content_runtime_without_decrypt { return 1; }
sub backup_home_log { return 1; }
sub gm_remember_home { return 1; }
package FakeGM;
sub new { return bless {}, shift; }
sub start
{
	my ($self, $id, %opt) = @_;
	my $h = { id => $id, workdir => $opt{workdir}, command => $opt{command} };
	GameManagerLinux::write_server_script(undef, $h, $main::HOME) or return { ok => 0, reason => 'script' };
	my $pid = fork();
	if ($pid == 0) { setpgrp(0, 0); exec('bash', "$main::HOME/serverStart.sh") or exit 1; }
	print "GAME LAUNCHER PID: $pid\n";
	return { ok => 1 };
}
package main;
our $HOME = $home;
sub gm { return FakeGM->new(); }
eval "$code; 1" or die $@;

my $result = universal_start_without_decrypt(990, $home, $exe, '', $command, 27500, '127.0.0.1', 'NA', 0,
	defined $pre ? $pre : '', defined $env ? $env : '', 'lab', 'output.txt', '', $launch, $locked);
print "START RESULT: $result\n";
if (-e "$home/gse_prestart.sh") { open my $p, '<', "$home/gse_prestart.sh"; local $/; print "--- gse_prestart.sh\n" . <$p>; }
exit($result == 1 ? 0 : 1);
