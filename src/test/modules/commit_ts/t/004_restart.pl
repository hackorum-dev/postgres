
# Copyright (c) 2021-2026, PostgreSQL Global Development Group

# Testing of commit timestamps preservation across restarts
use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $node_primary = PostgreSQL::Test::Cluster->new('primary');
$node_primary->init(allows_streaming => 1);
$node_primary->append_conf(
	'postgresql.conf', qq[
track_commit_timestamp = on
max_prepared_transactions = 2
]);
$node_primary->start;

my ($ret, $stdout, $stderr);

($ret, $stdout, $stderr) =
  $node_primary->psql('postgres', qq[SELECT pg_xact_commit_timestamp('0');]);
is($ret, 3, 'getting ts of InvalidTransactionId reports error');
like(
	$stderr,
	qr/cannot retrieve commit timestamp for transaction/,
	'expected error from InvalidTransactionId');

($ret, $stdout, $stderr) =
  $node_primary->psql('postgres', qq[SELECT pg_xact_commit_timestamp('1');]);
is($ret, 0, 'getting ts of BootstrapTransactionId succeeds');
is($stdout, '', 'timestamp of BootstrapTransactionId is null');

($ret, $stdout, $stderr) =
  $node_primary->psql('postgres', qq[SELECT pg_xact_commit_timestamp('2');]);
is($ret, 0, 'getting ts of FrozenTransactionId succeeds');
is($stdout, '', 'timestamp of FrozenTransactionId is null');

# Since FirstNormalTransactionId will've occurred during initdb, long before we
# enabled commit timestamps, it'll be null since we have no cts data for it but
# cts are enabled.
is( $node_primary->safe_psql(
		'postgres', qq[SELECT pg_xact_commit_timestamp('3');]),
	'',
	'committs for FirstNormalTransactionId is null');

$node_primary->safe_psql('postgres',
	qq[CREATE TABLE committs_test(x integer, y timestamp with time zone);]);

my $xid = $node_primary->safe_psql(
	'postgres', qq[
	BEGIN;
	INSERT INTO committs_test(x, y) VALUES (1, current_timestamp);
	SELECT pg_current_xact_id()::xid;
	COMMIT;
]);

my $before_restart_ts = $node_primary->safe_psql('postgres',
	qq[SELECT pg_xact_commit_timestamp('$xid');]);
ok($before_restart_ts ne '' && $before_restart_ts ne 'null',
	'commit timestamp recorded');

# Commits with a replication origin but no origin timestamp. Each one inserts
# its own value, so the xmin of that row is the transaction to check.
$node_primary->safe_psql(
	'postgres', qq[
	CREATE TABLE committs_origin(x integer);
	SELECT pg_replication_origin_create('test_origin');
]);

# Plain commit.
$node_primary->safe_psql(
	'postgres', qq[
	SELECT pg_replication_origin_session_setup('test_origin');
	BEGIN;
	INSERT INTO committs_origin VALUES (1);
	COMMIT;
]);

# COMMIT PREPARED.
$node_primary->safe_psql(
	'postgres', qq[
	BEGIN;
	INSERT INTO committs_origin VALUES (2);
	PREPARE TRANSACTION 'test_2pc';
]);
$node_primary->safe_psql(
	'postgres', qq[
	SELECT pg_replication_origin_session_setup('test_origin');
	COMMIT PREPARED 'test_2pc';
]);

# A commit without an origin, then one with an origin in the same session.
# The second one must not get the first one's commit time.
$node_primary->safe_psql(
	'postgres', qq[
	INSERT INTO committs_origin VALUES (3);
	SELECT pg_replication_origin_session_setup('test_origin');
	INSERT INTO committs_origin VALUES (4);
]);

is( $node_primary->safe_psql(
		'postgres', qq[
	SELECT a.ts < b.ts FROM
	  (SELECT pg_xact_commit_timestamp(xmin) AS ts
	   FROM committs_origin WHERE x = 3) a,
	  (SELECT pg_xact_commit_timestamp(xmin) AS ts
	   FROM committs_origin WHERE x = 4) b]),
	't',
	'commit with origin does not get the timestamp of an earlier commit');

# Values set by pg_replication_origin_xact_setup() are for one transaction
# only. The next commit must get its own local commit time.
$node_primary->safe_psql(
	'postgres', qq[
	SELECT pg_replication_origin_session_setup('test_origin');
	BEGIN;
	SELECT pg_replication_origin_xact_setup('0/1000', '2020-01-01 00:00:00+00');
	INSERT INTO committs_origin VALUES (5);
	COMMIT;
	INSERT INTO committs_origin VALUES (6);
]);

is( $node_primary->safe_psql(
		'postgres', qq[
	SELECT pg_xact_commit_timestamp(xmin) = '2020-01-01 00:00:00+00'
	FROM committs_origin WHERE x IN (5, 6) ORDER BY x]),
	"t\nf",
	'origin timestamp from xact_setup is not used by the next transaction');

# COMMIT PREPARED can't run in a transaction block, so xact_setup is called
# in its own transaction. That one writes no commit record, so the values
# must survive until COMMIT PREPARED, and not go beyond it.
$node_primary->safe_psql(
	'postgres', qq[
	BEGIN;
	INSERT INTO committs_origin VALUES (7);
	PREPARE TRANSACTION 'test_2pc_setup';
]);
$node_primary->safe_psql(
	'postgres', qq[
	SELECT pg_replication_origin_session_setup('test_origin');
	SELECT pg_replication_origin_xact_setup('0/2000', '2021-01-01 00:00:00+00');
	COMMIT PREPARED 'test_2pc_setup';
	INSERT INTO committs_origin VALUES (8);
]);

is( $node_primary->safe_psql(
		'postgres', qq[
	SELECT pg_xact_commit_timestamp(xmin) = '2021-01-01 00:00:00+00'
	FROM committs_origin WHERE x IN (7, 8) ORDER BY x]),
	"t\nf",
	'COMMIT PREPARED uses the values from xact_setup, the next transaction does not');

my $origin_query = qq[
	SELECT c.timestamp IS NOT NULL, c.timestamp, c.roident
	FROM committs_origin, pg_xact_commit_timestamp_origin(xmin) c
	WHERE x = %d];
my %before_origin;
$before_origin{$_} =
  $node_primary->safe_psql('postgres', sprintf($origin_query, $_))
  for (1, 2, 4);

$node_primary->stop('immediate');
$node_primary->start;

my $after_crash_ts = $node_primary->safe_psql('postgres',
	qq[SELECT pg_xact_commit_timestamp('$xid');]);
is($after_crash_ts, $before_restart_ts,
	'timestamps before and after crash are equal');

is($node_primary->safe_psql('postgres', sprintf($origin_query, 1)),
	$before_origin{1},
	'commit with origin keeps its timestamp and origin after crash');
is( $node_primary->safe_psql('postgres', sprintf($origin_query, 2)),
	$before_origin{2},
	'COMMIT PREPARED with origin keeps its timestamp and origin after crash');
is( $node_primary->safe_psql('postgres', sprintf($origin_query, 4)),
	$before_origin{4},
	'commit with origin after a commit without origin keeps its timestamp after crash'
);

$node_primary->stop('fast');
$node_primary->start;

my $after_restart_ts = $node_primary->safe_psql('postgres',
	qq[SELECT pg_xact_commit_timestamp('$xid');]);
is($after_restart_ts, $before_restart_ts,
	'timestamps before and after restart are equal');

# Now disable commit timestamps
$node_primary->append_conf('postgresql.conf', 'track_commit_timestamp = off');
$node_primary->stop('fast');

# Start the server, which generates a XLOG_PARAMETER_CHANGE record where
# the parameter change is registered.
$node_primary->start;

# Now restart again the server so as no XLOG_PARAMETER_CHANGE record are
# replayed with the follow-up immediate shutdown.
$node_primary->restart;

# Move commit timestamps across page boundaries.  Things should still
# be able to work across restarts with those transactions committed while
# track_commit_timestamp is disabled.
$node_primary->safe_psql(
	'postgres',
	qq(CREATE PROCEDURE consume_xid(cnt int)
AS \$\$
DECLARE
    i int;
    BEGIN
        FOR i in 1..cnt LOOP
            EXECUTE 'SELECT pg_current_xact_id()';
            COMMIT;
        END LOOP;
    END;
\$\$
LANGUAGE plpgsql;
));
$node_primary->safe_psql('postgres', 'CALL consume_xid(2000)');

($ret, $stdout, $stderr) = $node_primary->psql('postgres',
	qq[SELECT pg_xact_commit_timestamp('$xid');]);
is($ret, 3, 'no commit timestamp from enable tx when cts disabled');
like(
	$stderr,
	qr/could not get commit timestamp data/,
	'expected error from enabled tx when committs disabled');

# Do a tx while cts disabled
my $xid_disabled = $node_primary->safe_psql(
	'postgres', qq[
	BEGIN;
	INSERT INTO committs_test(x, y) VALUES (2, current_timestamp);
	SELECT pg_current_xact_id();
	COMMIT;
]);

# Should be inaccessible
($ret, $stdout, $stderr) = $node_primary->psql('postgres',
	qq[SELECT pg_xact_commit_timestamp('$xid_disabled');]);
is($ret, 3, 'no commit timestamp when disabled');
like(
	$stderr,
	qr/could not get commit timestamp data/,
	'expected error from disabled tx when committs disabled');

# Re-enable, restart and ensure we can still get the old timestamps
$node_primary->append_conf('postgresql.conf', 'track_commit_timestamp = on');

# An immediate shutdown is used here.  At next startup recovery will
# replay transactions which committed when track_commit_timestamp was
# disabled, and the facility should be able to work properly.
$node_primary->stop('immediate');
$node_primary->start;

my $after_enable_ts = $node_primary->safe_psql('postgres',
	qq[SELECT pg_xact_commit_timestamp('$xid');]);
is($after_enable_ts, '', 'timestamp of enabled tx null after re-enable');

my $after_enable_disabled_ts = $node_primary->safe_psql('postgres',
	qq[SELECT pg_xact_commit_timestamp('$xid_disabled');]);
is($after_enable_disabled_ts, '',
	'timestamp of disabled tx null after re-enable');

$node_primary->stop;

done_testing();
