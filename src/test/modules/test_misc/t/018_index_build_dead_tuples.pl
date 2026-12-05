
# Copyright (c) 2026, PostgreSQL Global Development Group

# Test when CREATE INDEX marks an index as unsafe for old snapshots
# (pg_index.indcheckxmin) because it left dead tuples out of it, and which
# transactions can use such an index.
#
# The dead tuples could still be visible to a snapshot on a standby, see
# src/backend/access/heap/README.HOT.  This test only looks at the effects
# on the server that builds the index.
use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use Test::More;

my $node = PostgreSQL::Test::Cluster->new('main');
$node->init;

# Autovacuum could remove the dead tuples, or hold back the xmin horizon so
# that the index build has to keep them.
$node->append_conf('postgresql.conf', 'autovacuum = off');
$node->start;

$node->safe_psql(
	'postgres', q{
	CREATE TABLE tab_clean (k int);
	INSERT INTO tab_clean SELECT generate_series(1, 100);

	CREATE TABLE tab_deleted (k int);
	INSERT INTO tab_deleted SELECT generate_series(1, 100);
	DELETE FROM tab_deleted WHERE k = 100;

	CREATE TABLE tab_aborted (k int);
	INSERT INTO tab_aborted SELECT generate_series(1, 100);
	BEGIN;
	INSERT INTO tab_aborted VALUES (0);
	ROLLBACK;
});

# Is the index of this table marked as unsafe for old snapshots?
sub indcheckxmin
{
	my ($table) = @_;

	return $node->safe_psql('postgres',
		"SELECT indcheckxmin FROM pg_index WHERE indrelid = '$table'::regclass"
	);
}

# The plan a new transaction gets when it has no choice but the index.
sub current_plan
{
	my ($table) = @_;

	return $node->safe_psql(
		'postgres', qq{
		SET enable_seqscan = off;
		EXPLAIN (COSTS OFF) SELECT * FROM $table WHERE k = 5;
	});
}

# This transaction has an XID that is older than the index builds below.
my $older = $node->background_psql('postgres');
$older->query_safe('BEGIN');
$older->query_safe('SELECT pg_current_xact_id()');

# Build an index on each table, and look at the plan in the same transaction.
my %own_plan;
foreach my $table (qw(tab_clean tab_deleted tab_aborted))
{
	$own_plan{$table} = $node->safe_psql(
		'postgres', qq{
		BEGIN;
		CREATE INDEX ${table}_idx ON $table (k);
		SET LOCAL enable_seqscan = off;
		EXPLAIN (COSTS OFF) SELECT * FROM $table WHERE k = 5;
		COMMIT;
	});
}

# Without dead tuples, the index is usable right away.
is(indcheckxmin('tab_clean'),
	'f', 'index build without dead tuples does not set indcheckxmin');
like($own_plan{tab_clean}, qr/tab_clean_idx/,
	'transaction that built the index without dead tuples can use it');
like(current_plan('tab_clean'), qr/tab_clean_idx/,
	'index built without dead tuples is usable while an older transaction runs'
);

# A deleted row makes the index unusable for transactions that could be
# older than the index build.
is(indcheckxmin('tab_deleted'),
	't', 'index build that left out a deleted row sets indcheckxmin');
unlike($own_plan{tab_deleted}, qr/tab_deleted_idx/,
	'transaction that built the index over a deleted row cannot use it');
unlike(current_plan('tab_deleted'), qr/tab_deleted_idx/,
	'index built over a deleted row is unusable while an older transaction runs'
);

# A row left behind by an aborted insert does not have that effect, because
# no snapshot could ever see it.
is(indcheckxmin('tab_aborted'),
	'f',
	'index build that left out an aborted insert does not set indcheckxmin');
like($own_plan{tab_aborted}, qr/tab_aborted_idx/,
	'transaction that built the index over an aborted insert can use it');
like(current_plan('tab_aborted'), qr/tab_aborted_idx/,
	'index built over an aborted insert is usable while an older transaction runs'
);

# Once the older transaction is gone, new transactions can use the index.
$older->query_safe('COMMIT');
$older->quit;
like(current_plan('tab_deleted'), qr/tab_deleted_idx/,
	'index built over a deleted row is usable after the older transaction ended'
);

done_testing();
