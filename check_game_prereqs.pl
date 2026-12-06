#!/usr/bin/perl
# Checks (and with --install, installs) the game prerequisites listed in game-prereqs.json on this Linux host.
#   check_game_prereqs.pl                 every Linux prerequisite
#   check_game_prereqs.pl --game csgo     only what that game needs
#   check_game_prereqs.pl --json          machine-readable result (for the panel)
#   sudo check_game_prereqs.pl --install  install what is missing (apt; adds i386 first when needed)
# Install methods: apt (packages), deb (pinned downloads for packages the OS release dropped). Exit code: 0 all required present, 2 something required is missing, 1 usage or manifest error.
use strict;
use warnings;
use JSON::PP;
use Getopt::Long;
use File::Basename qw(dirname);
use Cwd qw(abs_path);

my ($manifest, $game, $as_json, $install) = ('', '', 0, 0);
GetOptions('manifest=s' => \$manifest, 'game=s' => \$game, 'json' => \$as_json, 'install' => \$install) or exit 1;
$manifest ||= dirname(abs_path($0)) . '/game-prereqs.json';
open(my $fh, '<', $manifest) or do { print STDERR "Cannot read $manifest: $!\n"; exit 1 };
my $data = eval { decode_json(do { local $/; <$fh> }) };
if (!$data) { print STDERR "Bad manifest $manifest: $@\n"; exit 1 }
close $fh;

my %os = (id => 'unknown', version => 'unknown', name => 'unknown');
if (open(my $o, '<', '/etc/os-release')) {
	while (my $l = <$o>) {
		chomp $l;
		my ($k, $v) = split /=/, $l, 2;
		next unless defined $v;
		$v =~ s/^"//; $v =~ s/"$//;
		$os{id} = $v if $k eq 'ID';
		$os{version} = $v if $k eq 'VERSION_ID';
		$os{name} = $v if $k eq 'PRETTY_NAME';
	}
	close $o;
}
my $tested = grep { $_->{id} eq $os{id} && $_->{version} eq $os{version} } @{ $data->{tested_on}{linux} || [] };

sub run_out { my $c = shift; my $r = `$c 2>/dev/null`; return defined $r ? $r : '' }
sub installed_pkg { my $p = shift; return run_out("dpkg-query -W -f='\${Status}' " . quotemeta($p)) =~ /install ok installed/ ? 1 : 0 }
sub has_arch { my $a = shift; return scalar grep { $_ eq $a } split /\s+/, run_out('dpkg --print-foreign-architectures') }
sub in_repo { my $p = shift; my $x = run_out('apt-cache policy ' . quotemeta($p)); return $x =~ /Candidate:\s*(?!\(none\))\S+/ ? 1 : 0 }

sub applies {
	my $p = shift;
	return 0 if ($p->{os} || '') ne 'linux';
	return 1 unless length $game;
	my $a = $p->{applies_to} || {};
	return 1 if $a->{all};
	return scalar grep { $_ eq $game } @{ $a->{games} || [] };
}

sub check_one {
	my $p = shift;
	my $c = $p->{check} || {};
	my $t = $c->{type} || '';
	return ('manual', $c->{note} || '') if $t eq 'manual';
	if ($t eq 'dpkg') {
		return ('ok', '') if installed_pkg($c->{package});
		return ('missing', 'enable the i386 architecture first, then it can be installed') if $c->{package} =~ /:i386$/ && !has_arch('i386');
		return ('missing', in_repo($c->{package}) ? 'installable from this OS repository' : 'NOT available in this OS repository (package name may differ on this version)');
	}
	if ($t eq 'foreign_arch') { return has_arch($c->{arch}) ? ('ok', '') : ('missing', "dpkg architecture $c->{arch} not enabled") }
	return ('unknown', "unsupported check type '$t'");
}

sub evaluate {
	my @rows;
	for my $p (@{ $data->{prereqs} }) {
		next unless applies($p);
		my ($st, $detail) = check_one($p);
		push @rows, { id => $p->{id}, description => $p->{description}, required => $p->{required} ? JSON::PP::true : JSON::PP::false,
			status => $st, detail => $detail, method => ($p->{install} || {})->{method} || '' };
	}
	return @rows;
}

# Installs the files of one 'deb' prerequisite: every file is fetched (files server prereq folder, then the public url), checked against its pinned sha256, and only then
# handed to apt-get (which pulls in dependencies). Nothing is installed when any file fails its check.
sub install_debs {
	my $p = shift;
	my $i = $p->{install} || {};
	my @debs = @{ $i->{debs} || [] };
	if (!@debs) { print STDERR "$p->{id}: no 'debs' listed.\n"; return 0 }
	require Digest::SHA;
	require File::Temp;
	my $dir = File::Temp::tempdir('gse-prereq-XXXXXX', DIR => '/tmp', CLEANUP => 1);
	chmod 0755, $dir;
	my @files;
	for my $d (@debs) {
		my ($name, $url, $sha) = map { defined $_ ? $_ : '' } @{$d}{qw(file url sha256)};
		$sha = lc $sha;
		if ($name !~ /^[A-Za-z0-9._+~-]+\.deb$/ || $url !~ m{^https?://[A-Za-z0-9._~:/%+-]+$} || $sha !~ /^[0-9a-f]{64}$/) {
			print STDERR "$p->{id}: invalid deb entry '$name' (needs a plain file name, an http(s) url and a 64-digit sha256).\n";
			return 0;
		}
		my $path = "$dir/$name";
		# The files server's prereq folder first; the public archive only when it cannot supply the file.
		my $mirror = defined $d->{mirror} ? $d->{mirror} : '';
		if (length $mirror && $mirror !~ m{^rsync://files\.vpn\.isaserver\.net/repository/prereq/[A-Za-z0-9._+~/-]+$}) { print STDERR "$p->{id}: invalid mirror '$mirror'.\n"; return 0 }
		my $have = length $mirror && system('rsync', '-q', '--no-motd', '--timeout=60', $mirror, $path) == 0 && -s $path;
		if (!$have) {
			print STDERR "$p->{id}: $name is not on the files server, downloading it from $url.\n" if length $mirror;
			if (system('curl', '-fsSL', '--retry', '3', '--connect-timeout', '20', '-o', $path, $url) != 0) { print STDERR "$p->{id}: could not download $url.\n"; return 0 }
		}
		open(my $fh, '<:raw', $path) or do { print STDERR "$p->{id}: cannot read $path: $!\n"; return 0 };
		my $got = Digest::SHA->new(256)->addfile($fh)->hexdigest;
		close $fh;
		if ($got ne $sha) { print STDERR "$p->{id}: $name does not match its pinned sha256 (got $got). Nothing was installed.\n"; return 0 }
		chmod 0644, $path;
		push @files, $path;
	}
	local $ENV{DEBIAN_FRONTEND} = 'noninteractive';
	if (system('apt-get', 'install', '-y', @files) != 0) { print STDERR "$p->{id}: apt-get could not install @files.\n"; return 0 }
	return 1;
}

my @rows = evaluate();
if ($install) {
	if ($> != 0) { print STDERR "--install needs root (run with sudo).\n"; exit 1 }
	my (%pkgs, @debs, $need_arch);
	for my $p (@{ $data->{prereqs} }) {
		next unless applies($p);
		my ($st) = check_one($p);
		next if $st ne 'missing';
		my $i = $p->{install} || {};
		my $m = $i->{method} || '';
		if ($m eq 'apt') {
			$need_arch = 1 if $i->{needs_arch} || ($p->{check}{type} || '') eq 'foreign_arch';
			$pkgs{$_} = 1 for @{ $i->{packages} || [] };
		} elsif ($m eq 'deb') {
			$need_arch = 1 if $i->{needs_arch};
			push @debs, $p;
		}
	}
	if ($need_arch && !has_arch('i386')) { system('dpkg --add-architecture i386') == 0 or print STDERR "Could not add i386.\n"; system('apt-get update') }
	if (%pkgs) { for my $pkg (sort keys %pkgs) { system('apt-get', 'install', '-y', $pkg) == 0 or print STDERR "Could not install $pkg.\n" } }
	install_debs($_) for @debs;
	@rows = evaluate();
}

my $missing = grep { $_->{required} && $_->{status} eq 'missing' } @rows;
if ($as_json) {
	print JSON::PP->new->canonical->pretty->encode({ os => { %os, tested => $tested ? JSON::PP::true : JSON::PP::false }, game => $game, missing_required => $missing, results => \@rows });
} else {
	print "Host: $os{name}" . ($tested ? " (an OS version these prerequisites were tested on)\n" : " -- NOT a tested OS version: verify the games below really start\n");
	printf "%-9s %-26s %s\n", uc($_->{status}), $_->{id}, ($_->{detail} ? "$_->{description} -- $_->{detail}" : $_->{description}) for @rows;
	print $missing ? "\n$missing required prerequisite(s) missing.\n" : "\nAll required prerequisites present.\n";
}
exit($missing ? 2 : 0);
