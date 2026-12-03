package GSE::InstallationAdapter;

# The LINUX half of the native installation code. GSE::Installation (the core) is the same file in both agents and
# calls only the functions below. The Windows agent has its own GSE/InstallationAdapter.pm with the same function
# names. Everything that depends on the operating system lives here: paths, ownership, permissions, file locks,
# process-tree termination.
#
# agent_core.pl calls configure() once at start-up and hands over the pieces that live in agent_core.pl
# (run directory, file-lock and ownership code). Tests hand over their own.

use strict;
use warnings;
use Cwd ();
use File::Path qw(make_path);
use POSIX ();

my %config;

# Keys: run_dir, rsync_binary, and the hooks prepare_destination, apply_permissions, lock_files, unlock_files.
sub configure
{
	my (%settings) = @_;
	%config = (%config, %settings);
}

sub os_name { return 'linux'; }

sub run_dir
{
	die "GSE::InstallationAdapter::configure was not called with run_dir\n" unless(defined $config{run_dir});
	return $config{run_dir};
}

# rsync always runs as the agent's own account. It is never started through sudo.
sub rsync_binary { return defined $config{rsync_binary} ? $config{rsync_binary} : '/usr/bin/rsync'; }

sub to_posix_path { my ($path) = @_; return $path; }

sub real_path { my ($path) = @_; return Cwd::abs_path($path); }

sub is_link { my ($path) = @_; return -l $path ? 1 : 0; }

sub same_path { my ($first, $second) = @_; return $first eq $second ? 1 : 0; }

# Creates gamefiles when it is missing and makes it writable for the agent and usable by the game's account.
sub prepare_destination
{
	my ($gamefiles) = @_;
	return $config{prepare_destination}->($gamefiles) if($config{prepare_destination});
	make_path($gamefiles) unless(-d $gamefiles);
	return -d $gamefiles ? 1 : 0;
}

# Ownership and mode of the installed files, and the executable bit of the game executable ('' = none).
sub apply_permissions
{
	my ($management_home, $gamefiles, $exec_path) = @_;
	return $config{apply_permissions}->($management_home, $gamefiles, $exec_path) if($config{apply_permissions});
	chmod(0755, $exec_path) if($exec_path ne '' && -f $exec_path);
	return 1;
}

# Only the files the XML lists (lock_files). Never every executable.
sub unlock_files
{
	my ($gamefiles, $text) = @_;
	return $config{unlock_files}->($gamefiles, $text) if($config{unlock_files});
	return 1;
}

sub lock_files
{
	my ($gamefiles, $text) = @_;
	return $config{lock_files}->($gamefiles, $text) if($config{lock_files});
	return 1;
}

# True when $pid is still the process we started: its command line holds $marker.
sub child_matches
{
	my ($pid, $marker) = @_;
	return 0 unless($pid && $pid > 1 && defined $marker && $marker ne '');
	open(my $fh, '<', "/proc/$pid/cmdline") or return 0;
	local $/;
	my $command = <$fh>;
	close($fh);
	return (defined $command && index($command, $marker) >= 0) ? 1 : 0;
}

# The child runs in its own process group (see run_command in the core), so the group holds rsync and any
# script children. A game server is never in this group.
sub terminate_tree
{
	my ($pid) = @_;
	return unless($pid && $pid > 1);
	kill('TERM', -$pid);
	kill('TERM', $pid);
	for(1 .. 50)
	{
		waitpid($pid, POSIX::WNOHANG());
		return unless(kill(0, -$pid) || kill(0, $pid));
		select(undef, undef, undef, 0.1);
	}
	kill('KILL', -$pid);
	kill('KILL', $pid);
	waitpid($pid, 0);
}

1;
