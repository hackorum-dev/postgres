# Copyright (c) 2026, PostgreSQL Global Development Group

# Test that a replicated TRUNCATE of a partitioned table does not crash the
# subscriber when one of its partitions there is a foreign table whose
# foreign data wrapper has no TRUNCATE support.
use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;
use Time::HiRes qw(usleep);

my $node_publisher = PostgreSQL::Test::Cluster->new('publisher');
$node_publisher->init(allows_streaming => 'logical');
$node_publisher->start;

my $node_subscriber = PostgreSQL::Test::Cluster->new('subscriber');
$node_subscriber->init;
$node_subscriber->start;

$node_publisher->safe_psql(
	'postgres', qq(
	CREATE TABLE tab (a text, b int) PARTITION BY LIST (a);
	CREATE TABLE tab_live PARTITION OF tab FOR VALUES IN ('live');
	CREATE TABLE tab_old PARTITION OF tab FOR VALUES IN ('old');
	CREATE PUBLICATION pub FOR TABLE tab
	  WITH (publish_via_partition_root = true);
));

# On the subscriber the partition for old rows is a file_fdw foreign table.
# file_fdw does not implement ExecForeignTruncate.
my $datafile = $node_subscriber->data_dir . '/tab_old.csv';
append_to_file($datafile, '');

my $publisher_connstr = $node_publisher->connstr . ' dbname=postgres';
$node_subscriber->safe_psql(
	'postgres', qq(
	CREATE EXTENSION file_fdw;
	CREATE SERVER file_server FOREIGN DATA WRAPPER file_fdw;
	CREATE TABLE tab (a text, b int) PARTITION BY LIST (a);
	CREATE TABLE tab_live PARTITION OF tab FOR VALUES IN ('live');
	CREATE FOREIGN TABLE tab_old PARTITION OF tab FOR VALUES IN ('old')
	  SERVER file_server OPTIONS (filename '$datafile', format 'csv');
	CREATE SUBSCRIPTION sub CONNECTION '$publisher_connstr' PUBLICATION pub
	  WITH (copy_data = false);
));
$node_subscriber->wait_for_subscription_sync($node_publisher, 'sub');

$node_publisher->safe_psql('postgres', "INSERT INTO tab VALUES ('live', 1)");
$node_publisher->wait_for_catchup('sub');
is( $node_subscriber->safe_psql('postgres', "SELECT count(*) FROM tab_live"),
	'1',
	'row replicated into the regular partition');

# The replicated TRUNCATE must fail cleanly in the apply worker, as the same
# command does when run on the subscriber directly.
my $log_offset = -s $node_subscriber->logfile;
$node_publisher->safe_psql('postgres', "TRUNCATE tab");

my ($crashed, $rejected) = (0, 0);
foreach my $i (1 .. 10 * $PostgreSQL::Test::Utils::timeout_default)
{
	my $log = slurp_file($node_subscriber->logfile, $log_offset);
	$crashed = 1 if $log =~ /was terminated by signal/;
	$rejected = 1 if $log =~ /cannot truncate foreign table "tab_old"/;
	last if $crashed || $rejected;
	usleep(100_000);
}
ok(!$crashed, 'apply worker did not crash on replicated TRUNCATE');
ok($rejected, 'replicated TRUNCATE rejected for the foreign partition');

if ($crashed)
{
	# The worker would crash again on every restart; give up here.
	$node_subscriber->stop('immediate', fail_ok => 1);
	$node_publisher->stop('fast');
	done_testing();
	exit;
}

# Once the foreign partition is out of the way, the TRUNCATE is applied.
$node_subscriber->safe_psql('postgres',
	"ALTER TABLE tab DETACH PARTITION tab_old");
$node_publisher->wait_for_catchup('sub');
is( $node_subscriber->safe_psql('postgres', "SELECT count(*) FROM tab_live"),
	'0',
	'TRUNCATE applied after detaching the foreign partition');

$node_subscriber->stop('fast');
$node_publisher->stop('fast');

done_testing();
