# Copyright (c) 2026, PostgreSQL Global Development Group

# REPACK (CONCURRENTLY) builds an initial snapshot from its decoding context.
# Aborted transactions between the snapshot's xmin and xmax must not count
# against the size limit of that snapshot, or a long-running transaction
# plus a burst of rollbacks makes REPACK fail with "initial slot snapshot too
# large".
use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $node = PostgreSQL::Test::Cluster->new('primary');
$node->init(allows_streaming => 1);
# Keep the snapshot's xid array small, so that a few hundred aborted
# transactions are enough to overflow it.
$node->append_conf('postgresql.conf', 'max_connections = 20');
$node->start;

$node->safe_psql(
	'postgres', q(
	CREATE TABLE rt (id int PRIMARY KEY, v int);
	INSERT INTO rt SELECT g, g FROM generate_series(1, 1000) g;));
my $relfilenode =
  $node->safe_psql('postgres', q(SELECT pg_relation_filenode('rt')));

# The snapshot builder first waits for the transactions running when it
# starts, then for those running when it reaches a full snapshot.  Arrange
# for a transaction to begin after that second step, so that it is the xmin
# of the snapshot that finally gets built, and abort many transactions
# after it, followed by one that commits.
my $q1 = $node->background_psql('postgres');
$q1->query_safe(q(BEGIN; SELECT pg_current_xact_id();));

my $log_offset = -s $node->logfile;
my $repack = $node->background_psql('postgres', on_error_stop => 0);
$repack->query_until(
	qr/start/, q(
\echo start
REPACK (CONCURRENTLY) rt;
\echo done
));
$node->wait_for_log(qr/logical decoding found initial starting point/,
	$log_offset);

my $q2 = $node->background_psql('postgres');
$q2->query_safe(q(BEGIN; SELECT pg_current_xact_id();));
$q1->query_safe(q(COMMIT;));
$node->wait_for_log(qr/logical decoding found initial consistent point/,
	$log_offset);

my $long = $node->background_psql('postgres');
$long->query_safe(q(BEGIN; SELECT pg_current_xact_id();));

$node->safe_psql(
	'postgres', q(
	DO $$
	BEGIN
		FOR i IN 1..500 LOOP
			PERFORM pg_current_xact_id();
			ROLLBACK;
		END LOOP;
	END $$;));

# The snapshot's xmax only advances when a transaction commits, so commit one
# that is newer than all the aborted ones.
$node->safe_psql('postgres', q(CREATE TABLE other (i int)));

$q2->query_safe(q(COMMIT;));

# Wait for REPACK to finish, successfully or not.
$repack->query_until(qr/done/, '');
$repack->quit;
unlike(
	$repack->{stderr},
	qr/initial slot snapshot too large/,
	'aborted transactions do not overflow the initial snapshot');

$long->query_safe(q(COMMIT;));
$long->quit;
$q2->quit;
$q1->quit;

isnt($node->safe_psql('postgres', q(SELECT pg_relation_filenode('rt'))),
	$relfilenode, 'table was rewritten');
is( $node->safe_psql('postgres', q(SELECT count(*), sum(v) FROM rt)),
	'1000|500500',
	'table contents are intact');

$node->stop;

done_testing();
