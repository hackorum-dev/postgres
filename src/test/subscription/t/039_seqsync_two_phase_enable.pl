# Copyright (c) 2026, PostgreSQL Global Development Group

# Test that the sequencesync worker survives the apply worker enabling
# two_phase while it runs.
#
# The sequencesync worker loads the subscription row at startup, when
# subtwophasestate is still PENDING.  When all tables are synchronized, the
# apply worker restarts and sets the state to ENABLED.  The sequencesync
# worker calls maybe_reread_subscription() before each batch of sequences, and
# that function asserts that the two_phase state did not change:
#
#   Assert(newsub->twophasestate == MySubscription->twophasestate)
#
# To hit this deterministically:
#  - 101 sequences are published, so that the worker needs two batches (a
#    batch has at most 100 sequences);
#  - a subscriber session holds ShareRowExclusiveLock on all of them, which
#    parks the worker on its first sequence, after it has already checked the
#    subscription for the first batch;
#  - while it is parked the table is synchronized and two_phase becomes
#    ENABLED;
#  - the lock is released, the worker finishes the first batch and re-reads the
#    subscription for the second one.
#
# Expected: all 102 relations reach state 'r' and no server process crashes.
# Without the fix, an assert-enabled subscriber crash-restarts; the sequences
# may still end up synchronized afterwards, so the test also checks the log.
use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $nseq = 101;

my $publisher = PostgreSQL::Test::Cluster->new('publisher');
$publisher->init(allows_streaming => 'logical');
$publisher->start;

my $subscriber = PostgreSQL::Test::Cluster->new('subscriber');
$subscriber->init;
$subscriber->start;

# Publisher: a table, $nseq sequences with distinct values, and a publication
# for each kind (a publication cannot mix tables and ALL SEQUENCES).
$publisher->safe_psql(
	'postgres',
	join('',
		"CREATE TABLE t1 (a int PRIMARY KEY);",
		"INSERT INTO t1 VALUES (1);",
		(map { "CREATE SEQUENCE s$_;" } 1 .. $nseq),
		(map { "SELECT setval('s$_', $_);" } 1 .. $nseq),
		"CREATE PUBLICATION pub FOR TABLE t1;",
		"CREATE PUBLICATION pubs FOR ALL SEQUENCES;"));

# Subscriber: the same objects.
$subscriber->safe_psql(
	'postgres',
	join('',
		"CREATE TABLE t1 (a int PRIMARY KEY);",
		(map { "CREATE SEQUENCE s$_;" } 1 .. $nseq)));

# Session 1: hold a lock on every sequence.  ALTER SEQUENCE takes
# ShareRowExclusiveLock, which blocks the sequencesync worker's RowExclusiveLock
# but not the AccessShareLock that CREATE SUBSCRIPTION takes.  MINVALUE 1 is
# the default, so nothing changes.
my $holder = $subscriber->background_psql('postgres');
$holder->query_safe(
	join('', "BEGIN;", (map { "ALTER SEQUENCE s$_ MINVALUE 1;" } 1 .. $nseq)));

# Session 2: create the subscription with two_phase.
my $log_offset = -s $subscriber->logfile;
my $connstr = $publisher->connstr . ' dbname=postgres';
$subscriber->safe_psql('postgres',
	"CREATE SUBSCRIPTION sub CONNECTION '$connstr' PUBLICATION pub, pubs WITH (two_phase = true)"
);

# The table is synchronized, the apply worker restarts, and two_phase becomes
# enabled, while the sequencesync worker waits for the lock.
$subscriber->poll_query_until('postgres',
	"SELECT subtwophasestate = 'e' FROM pg_subscription WHERE subname = 'sub'")
  or die "timed out waiting for two_phase to be enabled";

# Premise 1: the sequencesync worker is waiting for a lock.
$subscriber->poll_query_until('postgres',
	"SELECT count(*) = 1 FROM pg_stat_activity
	 WHERE backend_type = 'logical replication sequencesync worker'
	   AND wait_event_type = 'Lock'")
  or die "timed out waiting for the sequencesync worker to wait for a lock";

# Premise 2: the worker started before two_phase was enabled, i.e. it holds
# a subscription row that says PENDING.  Without this, the test proves nothing.
my $log = slurp_file($subscriber->logfile, $log_offset);
like(
	$log,
	qr/sequence synchronization worker for subscription "sub" has started.*apply worker for subscription "sub" will restart so that two_phase can be enabled/s,
	'sequencesync worker started before two_phase was enabled');

# Release the sequences.  The worker finishes the first batch of 100 and
# re-reads the subscription before the second batch.
$holder->query_safe("ROLLBACK");
$holder->quit;

# Everything is synchronized: the table and all sequences.
$subscriber->poll_query_until('postgres',
	"SELECT count(*) = 0 FROM pg_subscription_rel WHERE srsubstate <> 'r'")
  or die "timed out waiting for all relations to be synchronized";
is( $subscriber->safe_psql(
		'postgres', "SELECT count(*) FROM pg_subscription_rel"),
	$nseq + 1,
	'table and all sequences are in the subscription and ready');

# The sequence of the second batch is synchronized too.
is( $subscriber->safe_psql(
		'postgres', "SELECT last_value, is_called FROM s$nseq"),
	"$nseq|t",
	'last sequence of the second batch has the publisher value');
is( $subscriber->safe_psql('postgres',
		"SELECT last_value, is_called FROM s1"),
	"1|t",
	'first sequence has the publisher value');

# No server process crashed.  Without the fix, the sequencesync worker fails
# the assertion and the postmaster restarts all server processes, after which
# the synchronization finishes, so the state above alone does not show it.
$log = slurp_file($subscriber->logfile, $log_offset);
unlike($log, qr/TRAP: failed Assert|terminated by signal|all server processes terminated/,
	'no worker crashed while two_phase was enabled during sequence sync');

$subscriber->stop;
$publisher->stop;
done_testing();
