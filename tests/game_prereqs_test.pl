#!/usr/bin/perl
# Checks game-prereqs.json (the master list of what a game host needs) and the rules check_game_prereqs.pl installs by.
# Runs offline: nothing is downloaded or installed.
use strict;
use warnings;
use JSON::PP;
use Digest::SHA;
use Test::More;
use File::Basename qw(dirname);
use Cwd qw(abs_path);

my $dir = dirname(abs_path($0)) . '/..';
open(my $fh, '<', "$dir/game-prereqs.json") or BAIL_OUT("cannot read game-prereqs.json: $!");
my $data = decode_json(do { local $/; <$fh> });
close $fh;

my %methods = %{ $data->{install_methods} || {} };
my %checks  = %{ $data->{check_types} || {} };
my %seen;
my @linux = grep { ($_->{os} || '') eq 'linux' } @{ $data->{prereqs} };
ok(scalar(@linux) > 10, 'the manifest lists Linux prerequisites');

for my $p (@{ $data->{prereqs} }) {
	my $id = $p->{id} // '(no id)';
	ok(!$seen{$id}++, "$id: id is unique");
	ok(length($p->{evidence} || ''), "$id: says how it was proven");
	ok(exists $checks{ $p->{check}{type} || '' }, "$id: check type is documented");
	my $m = $p->{install}{method} || '';
	ok(exists $methods{$m}, "$id: install method '$m' is documented");
	next unless ($p->{os} || '') eq 'linux';
	if ($m eq 'apt') {
		ok(ref $p->{install}{packages} eq 'ARRAY' && @{ $p->{install}{packages} } || ($p->{check}{type} eq 'foreign_arch'), "$id: apt entry names its packages");
	}
	if ($m eq 'deb') {
		my @debs = @{ $p->{install}{debs} || [] };
		ok(scalar(@debs) > 0, "$id: deb entry lists files");
		for my $d (@debs) {
			like($d->{file} // '', qr/^[A-Za-z0-9._+~-]+\.deb$/, "$id: $d->{file} is a plain file name");
			like($d->{url} // '', qr{^https?://[A-Za-z0-9._~:/%+-]+$}, "$id: $d->{file} has a safe url");
			like($d->{sha256} // '', qr/^[0-9a-f]{64}$/, "$id: $d->{file} has a pinned sha256");
			my $shipped = "$dir/prereq/linux/$d->{file}";
			ok(-s $shipped, "$id: $d->{file} is shipped in prereq/linux");
			if (-s $shipped) { open(my $sh, '<:raw', $shipped); is(Digest::SHA->new(256)->addfile($sh)->hexdigest, $d->{sha256}, "$id: the shipped $d->{file} matches its pinned sha256"); close $sh }
		}
		ok($p->{check}{type} eq 'dpkg' && length $p->{check}{package}, "$id: deb entry can be checked with dpkg");
	}
}

# The two legacy libraries Ubuntu 24.04 does not package, which Battlefield 1942 and Call of Duty need.
my %by_id = map { $_->{id} => $_ } @linux;
is($by_id{'linux-libncurses5-i386'}{install}{method}, 'deb', 'libncurses5 comes from pinned downloads');
is($by_id{'linux-libstdcxx5-i386'}{install}{packages}[0], 'libstdc++5:i386', 'libstdc++5 comes from apt');

# The checker runs and reports JSON (exit 0 = all present, 2 = something missing).
my $out = `perl "$dir/check_game_prereqs.pl" --json 2>/dev/null`;
my $rc = $? >> 8;
ok($rc == 0 || $rc == 2, "check_game_prereqs.pl --json exits 0 or 2 (got $rc)");
my $j = eval { decode_json($out) };
ok($j && ref $j->{results} eq 'ARRAY' && @{ $j->{results} } >= @linux - 1, 'the JSON result covers the Linux prerequisites');

done_testing();
