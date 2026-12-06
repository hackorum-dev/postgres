
# Copyright (c) 2026, PostgreSQL Global Development Group

# Test that a snapshot on a standby gets correct results through a BRIN index
# when a page range is summarized again on the primary.
#
# Summarizing a page range leaves out the row versions that are dead on the
# primary.  With hot_standby_feedback off, the primary does not know about
# the snapshots on a standby, and one of them might still see such a row
# version.  The summarization does not remove the row version from the table,
# so it logs a snapshot conflict horizon of its own, and the standby must not
# replay the new summary while such a snapshot exists.
use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use Test::More;

my $primary = PostgreSQL::Test::Cluster->new('primary');
$primary->init(allows_streaming => 1);
$primary->append_conf('postgresql.conf', 'autovacuum = off');
$primary->start;

# The table has a single page, so the index has a single page range.  The
# page has a lot of free space, so nothing prunes it.
$primary->safe_psql(
	'postgres', q{
	CREATE TABLE tab (k int);
	INSERT INTO tab VALUES (1), (5);
	CREATE INDEX tab_idx ON tab USING brin (k);
});

# Avoid unrelated recovery conflicts from pruning system catalogs.
$primary->safe_psql('postgres', 'VACUUM FREEZE');

$primary->backup('backup');
my $standby = PostgreSQL::Test::Cluster->new('standby');
$standby->init_from_backup($primary, 'backup', has_streaming => 1);
$standby->append_conf('postgresql.conf', 'hot_standby_feedback = off');

# Make the replay wait for a conflicting snapshot, instead of cancelling its
# query after a while.
$standby->append_conf('postgresql.conf', 'max_standby_streaming_delay = -1');
$standby->start;

# Take a snapshot on the standby.  This session has no choice but the index,
# and the summary of the page range covers the key it looks for.
my $reader = $standby->background_psql('postgres');
$reader->query_safe('SET enable_seqscan = off');
$reader->query_safe('BEGIN ISOLATION LEVEL REPEATABLE READ');
like(
	$reader->query_safe(q{EXPLAIN (COSTS OFF) SELECT k FROM tab WHERE k = 1}),
	qr/tab_idx/, 'standby snapshot uses the index');
is($reader->query_safe(q{SELECT k FROM tab WHERE k = 1}),
	'1', 'standby snapshot finds the row before the changes on the primary');

# Delete the row with the lowest key.  No snapshot on the primary can see it
# after that.
$primary->safe_psql('postgres', q{DELETE FROM tab WHERE k = 1});

# Summarize the page range again.  The new summary is built from the rows
# that are not dead on the primary, so it does not cover the deleted key.
$primary->safe_psql('postgres',
	q{SELECT brin_desummarize_range('tab_idx', 0)});
is( $primary->safe_psql(
		'postgres', q{SELECT brin_summarize_range('tab_idx', 0)}),
	'1',
	'the page range is summarized again');

# The standby must not replay the new summary while the snapshot exists, so
# the replay has to wait.  The snapshot still sees the deleted row.
$standby->wait_for_event('startup', 'RecoveryConflictSnapshot');
is($reader->query_safe(q{SELECT k FROM tab WHERE k = 1}), '1',
	'standby snapshot finds a row deleted before the range was summarized again'
);

# The replay continues once the snapshot is gone.  The summarization does
# not commit a transaction that has an XID, so its WAL records are not
# flushed right away; wait for all the WAL inserted so far, not just for
# what was written out.
$reader->query_safe('COMMIT');
$primary->wait_for_catchup($standby, 'replay', $primary->lsn('insert'));

# A snapshot taken now does not see the deleted row, and it gets correct
# results with the new summary.
is($reader->query_safe(q{SELECT k FROM tab WHERE k = 1}),
	'', 'new standby snapshot does not find the deleted row');
is($reader->query_safe(q{SELECT k FROM tab WHERE k = 5}),
	'5', 'new standby snapshot finds the other row through the index');
$reader->quit;

done_testing();
