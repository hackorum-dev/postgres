# Copyright (c) 2026, PostgreSQL Global Development Group

# Test that a backend does not reuse a cached snapshot taken during recovery
# after SharedRecoveryState transitions to RECOVERY_STATE_DONE during promotion,
# before ShutdownRecoveryTransactionEnvironment() advances xactCompletionCount.
use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

plan skip_all => 'Injection points not supported by this build'
  unless $ENV{enable_injection_points} eq 'yes';

my $node_primary = PostgreSQL::Test::Cluster->new('primary');
$node_primary->init(allows_streaming => 1);
$node_primary->start;

if (!$node_primary->check_extension('injection_points'))
{
	plan skip_all => 'Extension injection_points not installed';
}

$node_primary->safe_psql(
	'postgres', q(
	CREATE EXTENSION injection_points;
	CREATE TABLE t1 (i int);
	CREATE TABLE t2 (i int);
	INSERT INTO t1 VALUES (1);
	INSERT INTO t2 VALUES (2);
));

$node_primary->backup('my_backup');

my $node_standby = PostgreSQL::Test::Cluster->new('standby');
$node_standby->init_from_backup($node_primary, 'my_backup',
	has_streaming => 1);
$node_standby->start;

# Hold an uncommitted transaction with an XID on the primary so that
# KnownAssignedXids on the standby contains an XID strictly older than
# latestCompletedXid + 1.
my $p_uncommitted = $node_primary->background_psql('postgres');
$p_uncommitted->query_safe('BEGIN; INSERT INTO t1 VALUES (100);');

# Commit a newer transaction so latestCompletedXid advances past the
# uncommitted XID, and wait for the standby to replay it.
$node_primary->safe_psql('postgres', 'INSERT INTO t1 VALUES (200);');
$node_primary->wait_for_replay_catchup($node_standby);

# Open a session on the standby.  First take CurrentSnapshotData inside a
# REPEATABLE READ transaction at xactCompletionCount = K - 1.
my $s1 = $node_standby->background_psql('postgres');
$s1->query_safe(
	'BEGIN ISOLATION LEVEL REPEATABLE READ; SELECT count(*) FROM t1;');

# Commit another transaction on the primary that also invalidates catalog
# snapshots (via DDL), advancing xactCompletionCount to K.
$node_primary->safe_psql('postgres', 'CREATE TABLE t3 (i int);');
$node_primary->wait_for_replay_catchup($node_standby);

# Still inside the REPEATABLE READ transaction on s1: query t3.  Because
# REPEATABLE READ keeps the existing transaction snapshot, CurrentSnapshotData
# stays at K - 1, while the DDL invalidation forces GetCatalogSnapshot() ->
# GetSnapshotData(&CatalogSnapshotData) to rebuild CatalogSnapshotData at K
# with takenDuringRecovery = true and xmin = <uncommitted XID>.
$s1->query_safe('SELECT count(*) FROM t3;');
$s1->query_safe('COMMIT;');

# Attach the injection point on the standby so promotion pauses after
# SharedRecoveryState = RECOVERY_STATE_DONE and before
# ShutdownRecoveryTransactionEnvironment().
$node_standby->safe_psql('postgres',
	"SELECT injection_points_attach('promotion-before-shutdown-recovery', 'wait');"
);

# Trigger promotion asynchronously (do not wait for completion) and wait
# until the startup process pauses at the injection point.
$node_standby->safe_psql('postgres', 'SELECT pg_promote(false);');
$node_standby->wait_for_event('startup',
	'promotion-before-shutdown-recovery');

# Now we are in the promotion window: RecoveryInProgress() is false, while
# xactCompletionCount is still K.  In s1:
# 1. BEGIN + SELECT count(*) FROM t1 builds CurrentSnapshotData fresh (since
#    its cached snapXactCompletionCount is K - 1 != K), setting TransactionXmin = xmax.
# 2. SELECT count(*) FROM t2 (uncached relation) calls GetCatalogSnapshot() ->
#    GetSnapshotData(&CatalogSnapshotData), which has snapXactCompletionCount == K
#    and takenDuringRecovery == true (xmin = <uncommitted XID> < TransactionXmin).
# Without the fix, GetSnapshotDataReuse() reuses CatalogSnapshotData and trips
# Assert(TransactionIdPrecedesOrEquals(TransactionXmin, RecentXmin)).
my $res = $s1->query_safe(
	q(
	BEGIN;
	SELECT count(*) FROM t1;
	SELECT count(*) FROM t2;
	COMMIT;
));
is($res, "2\n1",
	'queries during promotion window succeed without stale snapshot reuse');

# Release the startup process and wait for promotion (including
# ShutdownRecoveryTransactionEnvironment()) to complete.  Note that
# pg_is_in_recovery() already returns false at the injection point, so wait
# for the startup process itself to exit.
$node_standby->safe_psql('postgres',
	"SELECT injection_points_wakeup('promotion-before-shutdown-recovery');"
);
$node_standby->safe_psql('postgres',
	"SELECT injection_points_detach('promotion-before-shutdown-recovery');"
);
$node_standby->poll_query_until('postgres',
	"SELECT count(*) = 0 FROM pg_stat_activity WHERE backend_type = 'startup';"
) or die "standby did not finish promotion";

$s1->quit;
$p_uncommitted->query_safe('ROLLBACK;');
$p_uncommitted->quit;
$node_standby->stop;
$node_primary->stop;

done_testing();
