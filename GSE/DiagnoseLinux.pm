package GSE::DiagnoseLinux;

# The Linux half of diagnose_home: collects plain facts for GSE::Diagnose. Read-only: it reads files and the text of
# `ss`, `lsattr`, `df`, `journalctl` (to look), never to change anything.
# The parsers take text, so tests/diagnose_test.pl runs them with captured output and no Linux host state.

use strict;
use warnings;
use Exporter 'import';

our @EXPORT_OK = qw(parse_ss port_rows parse_meminfo parse_df parse_oom_lines mount_options parse_lsattr_immutable permission_rows);

# Rows of `ss -lntup` for one port: a list of {proto, listening, owner_pid, owner_name}, one per protocol (tcp, udp).
# listening is 0 and owner_pid 0 when nothing holds the port.
# Example line: tcp LISTEN 0 4096 0.0.0.0:27015 0.0.0.0:* users:(("srcds_linux",pid=1234,fd=6))
sub parse_ss {
	my ($text, $port) = @_;
	my %row = map { $_ => { proto => $_, listening => 0, owner_pid => 0, owner_name => '' } } qw(tcp udp);
	return () unless defined $port && $port =~ /^\d+\z/;
	foreach my $line (split /\r?\n/, $text // '') {
		my @f = split ' ', $line;
		next unless @f >= 5 && $f[0] =~ /^(tcp|udp)\d*\z/i;
		next unless $f[4] =~ /:$port\z/;
		my $proto = lc substr($f[0], 0, 3);
		my ($name, $pid) = $line =~ /\(\("([^"]*)",pid=(\d+)/;
		%{ $row{$proto} } = (proto => $proto, listening => 1, owner_pid => defined $pid ? $pid + 0 : 0, owner_name => $name // '');
	}
	return ($row{tcp}, $row{udp});
}

# The port rows of the reply: {port, proto, listening, owner_pid, owner_name}.
sub port_rows {
	my ($port, $ss_text) = @_;
	return map { { port => $port + 0, %$_ } } parse_ss($ss_text, $port);
}

# {total_mb, free_mb} from /proc/meminfo text. Free is MemAvailable (what a new program can really get).
sub parse_meminfo {
	my ($text) = @_;
	my ($total) = ($text // '') =~ /^MemTotal:\s+(\d+)\s*kB/m;
	my ($free)  = ($text // '') =~ /^MemAvailable:\s+(\d+)\s*kB/m;
	return { total_mb => int(($total || 0) / 1024), free_mb => int(($free || 0) / 1024) };
}

# {total_mb, free_mb} from `df -Pk <path>` text.
sub parse_df {
	my ($text) = @_;
	my @lines = grep { /\S/ } split /\r?\n/, $text // '';
	return { total_mb => 0, free_mb => 0 } unless @lines >= 2;
	my @f = split ' ', $lines[-1];
	return { total_mb => 0, free_mb => 0 } unless @f >= 4 && $f[1] =~ /^\d+\z/ && $f[3] =~ /^\d+\z/;
	return { total_mb => int($f[1] / 1024), free_mb => int($f[3] / 1024) };
}

# The last $max lines of kernel log text that report an out-of-memory kill.
sub parse_oom_lines {
	my ($text, $max) = @_;
	my @lines = grep { /out of memory|oom-kill|oom_reaper|killed process/i } split /\r?\n/, $text // '';
	splice(@lines, 0, @lines - $max) if @lines > $max;
	return @lines;
}

# The mount options (a list) of the mount that holds $path, from /proc/mounts text. The longest mount point wins.
sub mount_options {
	my ($path, $mounts_text) = @_;
	my ($best_point, @best_options) = ('');
	foreach my $line (split /\n/, $mounts_text // '') {
		my (undef, $point, undef, $options) = split ' ', $line;
		next unless defined $options;
		$point =~ s/\\040/ /g;
		next unless $path eq $point || $point eq '/' || index($path, "$point/") == 0;
		next unless length $point >= length $best_point;
		($best_point, @best_options) = ($point, split /,/, $options);
	}
	return @best_options;
}

# The names with the immutable flag (i) from `lsattr <folder>` text (one line per file: flags, then the path).
sub parse_lsattr_immutable {
	my ($text) = @_;
	my @paths;
	foreach my $line (split /\r?\n/, $text // '') {
		push @paths, $2 if $line =~ /^([-a-zA-Z]{5,})\s+(.+)$/ && index($1, 'i') >= 0;
	}
	return @paths;
}

# Permission problems of one home. Arguments:
#   home_path, game_path, exec_file     absolute paths
#   home_user                           the Linux user that runs the game ('' when unknown)
#   lock_files                          absolute paths in the lock list
#   lsattr_text, mounts_text            command output
# Returns {path (relative to the home), problem, detail}. The exec file is write-protected by the agent itself on
# every start, so it is never reported as an unlisted immutable file.
sub permission_rows {
	my (%in) = @_;
	my @rows;
	my $add = sub { push @rows, { path => _relative_to($in{home_path}, $_[0]), problem => $_[1], detail => $_[2] } };

	my $uid = length($in{home_user} // '') ? (getpwnam($in{home_user}))[2] : undef;
	if (!defined $uid) {
		$add->($in{home_path}, 'missing_user', "Linux user '" . ($in{home_user} // '') . "' does not exist");
	}
	foreach my $path (grep { defined $_ && $_ ne '' && -e $_ } ($in{game_path}, $in{exec_file})) {
		my @stat = stat($path);
		next unless defined $uid && $stat[4] != $uid;
		my $owner = getpwuid($stat[4]) // $stat[4];
		$add->($path, 'wrong_owner', "owned by $owner, the game runs as $in{home_user}");
	}
	if (defined $in{exec_file} && -f $in{exec_file}) {
		my $mode = (stat($in{exec_file}))[2] & 07777;
		$add->($in{exec_file}, 'no_exec_bit', sprintf('mode %04o has no execute bit', $mode)) unless $mode & 0111;
	}
	my %listed = map { $_ => 1 } @{ $in{lock_files} || [] };
	foreach my $path (parse_lsattr_immutable($in{lsattr_text})) {
		next if $listed{$path} || (defined $in{exec_file} && $path eq $in{exec_file});
		$add->($path, 'immutable_unlisted', 'has the immutable flag (chattr +i) but is not in the lock list');
	}
	my @options = mount_options($in{game_path}, $in{mounts_text});
	$add->($in{game_path}, 'noexec_mount', 'mount options: ' . join(',', @options)) if grep { $_ eq 'noexec' } @options;
	return @rows;
}

sub _relative_to {
	my ($home, $path) = @_;
	(my $short = $path) =~ s{^\Q$home\E/*}{};
	return $short eq '' ? '.' : $short;
}

1;
