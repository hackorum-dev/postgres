# Copyright (c) 2026, PostgreSQL Global Development Group

# Tests for the numa_nodes parameter: the default applies no policy, a value
# naming a node that cannot exist is refused at startup, and on a machine that
# has NUMA a valid node set is applied and reported.
#
# Only the third part needs NUMA hardware, and it is skipped when the server was
# not built with libnuma or when the machine reports no NUMA support, so the test
# is meaningful everywhere without requiring a particular topology.

use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $node = PostgreSQL::Test::Cluster->new('numa_nodes');
$node->init;
$node->start;

# The default must be empty, and must therefore apply no policy at all.
is($node->safe_psql('postgres', 'SHOW numa_nodes'),
	'', 'numa_nodes is empty by default');
is( $node->safe_psql(
		'postgres',
		"SELECT context FROM pg_settings WHERE name = 'numa_nodes'"),
	'postmaster',
	'numa_nodes can only be set at server start');

$node->stop;

# A node number that cannot exist must be refused before the server starts.
# This holds whether or not libnuma was compiled in; only the reason differs,
# so check that the right explanation is given in each case.
$node->append_conf('postgresql.conf', "numa_nodes = '999999'");
ok(!$node->start(fail_ok => 1),
	'server refuses to start with a NUMA node that cannot exist');

my $log = slurp_file($node->logfile);
like(
	$log,
	qr/invalid value for parameter "numa_nodes"/,
	'the refusal names the parameter');

if (check_pg_config('#define USE_LIBNUMA 1'))
{
	like(
		$log,
		qr/must be a list of NUMA nodes/,
		'a libnuma build explains the expected syntax');
}
else
{
	like(
		$log,
		qr/requires a server built with --with-libnuma/,
		'a build without libnuma explains the missing build option');
}

# With libnuma, and on a machine that actually reports NUMA support, a valid
# node set must be accepted, applied and visible.
SKIP:
{
	skip 'not built with libnuma', 2
	  unless check_pg_config('#define USE_LIBNUMA 1');

	$node->adjust_conf('postgresql.conf', 'numa_nodes', "'0'");

	skip 'machine reports no NUMA support', 2
	  unless $node->start(fail_ok => 1);

	is($node->safe_psql('postgres', 'SHOW numa_nodes'),
		'0', 'numa_nodes is applied and reported');
	like(
		slurp_file($node->logfile),
		qr/server restricted to \d+ CPUs of NUMA nodes "0"/,
		'the server logs the restriction it applied');

	$node->stop;
}

done_testing();
