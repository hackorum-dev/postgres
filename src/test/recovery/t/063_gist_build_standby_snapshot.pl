
# Copyright (c) 2026, PostgreSQL Global Development Group

# Test that a snapshot on a standby gets correct results through a GiST
# index that was built or rebuilt on the primary.
#
# A non-concurrent index build leaves out the row versions that are dead on
# the primary.  With hot_standby_feedback off, the primary does not know about
# the snapshots on a standby, and one of them might still see such a row
# version.  The build does not remove the row version from the table, so
# replaying it does not conflict with that snapshot.
use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use Test::More;

my $primary = PostgreSQL::Test::Cluster->new('primary');
$primary->init(allows_streaming => 'logical');
$primary->append_conf('postgresql.conf', 'autovacuum = off');
$primary->start;

# One table for each case.  Each has a single page with a lot of free space,
# so the update below is a HOT update and nothing prunes the page.
$primary->safe_psql(
	'postgres', q{
	CREATE TABLE tab_delete (k int4range);
	INSERT INTO tab_delete VALUES ('[1,2)'), ('[5,6)');
	CREATE TABLE tab_update (k int4range);
	INSERT INTO tab_update VALUES ('[1,2)');
	CREATE TABLE tab_reindex (k int4range);
	INSERT INTO tab_reindex VALUES ('[1,2)'), ('[5,6)');
	CREATE INDEX tab_reindex_idx ON tab_reindex USING gist (k);
});

# Avoid unrelated recovery conflicts from pruning system catalogs.  The
# commands below replace catalog rows, for instance REINDEX may update the
# pg_index row of the index, and pruning the old version of such a row would
# conflict with the snapshot on the standby.  A logical replication slot
# holds back the xmin horizon of the catalogs only, so those versions stay.
$primary->safe_psql('postgres', 'VACUUM FREEZE');
$primary->safe_psql('postgres',
	q{SELECT pg_create_logical_replication_slot('catalog_rows', 'pgoutput')});

$primary->backup('backup');
my $standby = PostgreSQL::Test::Cluster->new('standby');
$standby->init_from_backup($primary, 'backup', has_streaming => 1);
$standby->append_conf('postgresql.conf', 'hot_standby_feedback = off');
$standby->start;

# Take a snapshot on the standby, without touching the index that will be
# rebuilt: replaying REINDEX needs an exclusive lock on it.  From here on,
# this session uses an index whenever the planner lets it.
my $reader = $standby->background_psql('postgres');
$reader->query_safe('SET enable_seqscan = off');
$reader->query_safe('BEGIN ISOLATION LEVEL REPEATABLE READ');
is($reader->query_safe('SELECT k FROM tab_update'),
	'[1,2)', 'standby snapshot is taken before the changes on the primary');

# Delete a row, or change its key, in each table.  No snapshot on the primary
# can see the old row versions after that.
$primary->safe_psql('postgres', q{DELETE FROM tab_delete WHERE k = '[1,2)'});
is( $primary->safe_psql(
		'postgres', q{
	BEGIN;
	UPDATE tab_update SET k = '[2,3)';
	SELECT pg_stat_get_xact_tuples_hot_updated('tab_update'::regclass);
	COMMIT;
}),
	'1',
	'the key is changed by a HOT update');
$primary->safe_psql('postgres', q{DELETE FROM tab_reindex WHERE k = '[1,2)'});

# Build the indexes.
$primary->safe_psql(
	'postgres', q{
	CREATE INDEX tab_delete_idx ON tab_delete USING gist (k);
	CREATE INDEX tab_update_idx ON tab_update USING gist (k);
	REINDEX INDEX tab_reindex_idx;
});
$primary->wait_for_replay_catchup($standby);

# The standby snapshot still sees the deleted rows and the old key, and it
# does not see the new key.
is($reader->query_safe(q{SELECT k FROM tab_delete WHERE k = '[1,2)'}),
	'[1,2)', 'standby snapshot finds a row deleted before CREATE INDEX');
is($reader->query_safe(q{SELECT k FROM tab_update WHERE k = '[1,2)'}),
	'[1,2)', 'standby snapshot finds the old key after CREATE INDEX');
is($reader->query_safe(q{SELECT k FROM tab_update WHERE k = '[2,3)'}),
	'', 'standby snapshot finds no row with the new key after CREATE INDEX');
is($reader->query_safe(q{SELECT k FROM tab_reindex WHERE k = '[1,2)'}),
	'[1,2)', 'standby snapshot finds a row deleted before REINDEX');
$reader->query_safe('COMMIT');

# A snapshot taken now can use the indexes.
foreach my $table (qw(tab_delete tab_update tab_reindex))
{
	like(
		$reader->query_safe(
			qq{EXPLAIN (COSTS OFF) SELECT k FROM $table WHERE k = '[5,6)'}),
		qr/${table}_idx/,
		"new standby snapshot uses the index on $table");
}
$reader->quit;

done_testing();
