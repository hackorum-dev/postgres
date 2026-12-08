# Copyright (c) 2026, PostgreSQL Global Development Group

# Test commits with a replication origin but no origin timestamp. They get
# the local commit time, keep it across crash recovery, and don't get a
# timestamp left over from an earlier transaction.
use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $node = PostgreSQL::Test::Cluster->new('primary');
$node->init;
$node->append_conf(
	'postgresql.conf', qq[
track_commit_timestamp = on
max_prepared_transactions = 2
checkpoint_timeout = 1h
]);
$node->start;

$node->safe_psql(
	'postgres', qq[
	CREATE TABLE committs_origin(x integer);
	SELECT pg_replication_origin_create('test_origin');
]);

# Each test transaction inserts its own value, so the xmin of that row is the
# transaction to check.

# Commit with an origin set up but no origin timestamp.
$node->safe_psql(
	'postgres', qq[
	SELECT pg_replication_origin_session_setup('test_origin');
	BEGIN;
	INSERT INTO committs_origin VALUES (1);
	COMMIT;
]);

# Same for COMMIT PREPARED.
$node->safe_psql(
	'postgres', qq[
	BEGIN;
	INSERT INTO committs_origin VALUES (2);
	PREPARE TRANSACTION 'test_2pc';
]);
$node->safe_psql(
	'postgres', qq[
	SELECT pg_replication_origin_session_setup('test_origin');
	COMMIT PREPARED 'test_2pc';
]);

# A commit without an origin, then one with an origin in the same session.
# The second one must not get the first one's commit time.
$node->safe_psql(
	'postgres', qq[
	INSERT INTO committs_origin VALUES (3);
	SELECT pg_replication_origin_session_setup('test_origin');
	INSERT INTO committs_origin VALUES (4);
]);

is( $node->safe_psql(
		'postgres', qq[
	SELECT a.ts < b.ts FROM
	  (SELECT pg_xact_commit_timestamp(xmin) AS ts
	   FROM committs_origin WHERE x = 3) a,
	  (SELECT pg_xact_commit_timestamp(xmin) AS ts
	   FROM committs_origin WHERE x = 4) b]),
	't',
	'commit with origin does not get the timestamp of an earlier commit');

my $query = qq[
	SELECT c.timestamp IS NOT NULL, c.timestamp, c.roident
	FROM committs_origin, pg_xact_commit_timestamp_origin(xmin) c
	WHERE x = %d];

my $before = $node->safe_psql('postgres', sprintf($query, 1));
my $before_2pc = $node->safe_psql('postgres', sprintf($query, 2));
my $before_4 = $node->safe_psql('postgres', sprintf($query, 4));

# Crash, so that recovery replays the commit records.
$node->stop('immediate');
$node->start;

is($node->safe_psql('postgres', sprintf($query, 1)),
	$before, 'commit timestamp and origin unchanged after crash recovery');
is( $node->safe_psql('postgres', sprintf($query, 2)),
	$before_2pc,
	'commit timestamp and origin unchanged after crash recovery for COMMIT PREPARED'
);
is( $node->safe_psql('postgres', sprintf($query, 4)),
	$before_4,
	'commit timestamp and origin unchanged after crash recovery after a commit without origin'
);

$node->stop;

done_testing();
