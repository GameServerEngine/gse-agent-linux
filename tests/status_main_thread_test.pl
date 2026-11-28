#!/usr/bin/perl
# perl tests/status_main_thread_test.pl - the busiest-thread figure of status_sample.
# Loads status_read_thread_ticks and status_main_thread_cores from agent_core.pl without starting the agent.
use strict;
use warnings;
use FindBin;
use Time::HiRes qw(usleep);

my $src = do { local $/; open(my $fh, '<', "$FindBin::Bin/../agent_core.pl") or die $!; <$fh> };
foreach my $name (qw(status_read_thread_ticks status_main_thread_cores))
{
	$src =~ /^(sub $name\n\{.*?^\})/ms or die "sub $name not found";
	eval $1; die $@ if $@;
}

foreach my $name (qw(pid_union process_window)) {
    $src =~ /^(sub $name \{.*?^\})/ms or die $name;
    eval $1; die $@ if $@;
}

my $fail = 0;
sub check { my ($ok, $name) = @_; print(($ok ? "ok" : "FAIL"), " - $name\n"); $fail++ unless $ok; }

# Fixed numbers: 2 cores, window 200 ticks, so one core gives 100 ticks.
my $t1 = { 10 => { 10 => 1000, 11 => 500 }, 20 => { 20 => 0 } };
my $t2 = { 10 => { 10 => 1060, 11 => 520 }, 20 => { 20 => 30 } };
check(abs(status_main_thread_cores([10, 20], $t1, $t2, 100) - 0.60) < 1e-9, 'busiest thread 60 of 100 ticks = 0.60 cores');
check(status_main_thread_cores([20], $t1, $t2, 100) == 0.30, 'only the server\'s own processes count');
check(!defined status_main_thread_cores([10], $t1, $t2, 0), 'no window is unknown');
check(status_main_thread_cores([10], { 10 => { 10 => 0 } }, { 10 => { 10 => 150 } }, 100) == 1, 'capped at one core');
check(status_main_thread_cores([], $t1, $t2, 100) == 0, 'stopped server gives 0');

# A real busy process: one thread spinning for the whole window is close to one core.
my $pid = fork();
die "fork failed" unless defined $pid;
if ($pid == 0) { my $end = time() + 3; 1 while time() < $end; exit 0; }
usleep(200000);
my $hz = 100;
my $a = status_read_thread_ticks($pid);
usleep(1000000);
my $b = status_read_thread_ticks($pid);
waitpid($pid, 0);
my $main = status_main_thread_cores([$pid], $a, $b, $hz);
check(scalar(keys %{ $a->{$pid} || {} }) >= 1, 'reads the threads of a live process');
check($main > 0.8 && $main <= 1, "busy loop measured as one core (got $main)");

check(!defined status_main_thread_cores([10], $t1, {10=>{10=>1020}}, 100), 'thread churn is unknown');
check(!defined status_main_thread_cores([10], {10=>{10=>2}}, {10=>{10=>1}}, 100), 'reset is unknown');
my $a0 = {4=>{born=>101,cpu_seconds=>2,read_bytes=>100},5=>{born=>102,cpu_seconds=>1,read_bytes=>25}};
my $b0 = {4=>{born=>101,cpu_seconds=>3,read_bytes=>180},5=>{born=>102,cpu_seconds=>1,read_bytes=>45}};
my $raw = process_window([4,5,4], [4,5], $a0,$b0,2);
check($raw->{cpu_seconds} == 1 && $raw->{read_bytes} == 100 && !defined $raw->{write_bytes}, 'union counts game, bot and overlapping container PID once; unavailable IO is unknown');
check(!keys %{process_window([4,5],[4],$a0,$b0,2)}, 'changed process tree is unknown');
$b0->{4}{cpu_seconds} = 0;
check(!defined process_window([4],[4],$a0,$b0,2)->{cpu_seconds}, 'counter reset is unknown');
$b0->{4}{born} = 777;
check(!keys %{process_window([4],[4],$a0,$b0,2)}, 'reused PID is unknown even with positive counters');
print $fail ? "$fail failed\n" : "all main thread tests passed\n";
exit($fail ? 1 : 0);
