# Test amcheck after recovery stops between a multi-level btree deletion's
# MARK_PAGE_HALFDEAD record and its first UNLINK_PAGE record.

use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $origin = PostgreSQL::Test::Cluster->new('origin');
$origin->init(has_archiving => 1, allows_streaming => 1);
$origin->append_conf('postgresql.conf', 'autovacuum = off');
$origin->start;
$origin->backup('my_backup');
$origin->safe_psql('postgres', <<EOSQL);
CREATE EXTENSION amcheck;
CREATE EXTENSION pg_walinspect;
CREATE TABLE no_index_cleanup (i INT, t TEXT);
CREATE INDEX no_index_cleanup_idx ON no_index_cleanup(t);
ALTER TABLE no_index_cleanup ALTER COLUMN t SET STORAGE EXTERNAL;
INSERT INTO no_index_cleanup
  SELECT row_id,
         repeat('1234567890', (database_block_size / 3 - 40) / 10)
  FROM generate_series(1,30) AS row_id, pg_control_init();
VACUUM (FULL TRUE) no_index_cleanup;
SELECT pg_create_physical_replication_slot('for_walinspect', true, false);
EOSQL
my $before = $origin->safe_psql('postgres', 'SELECT pg_current_wal_lsn()');
$origin->safe_psql('postgres', <<EOSQL);
SET synchronous_commit = off;
DELETE FROM no_index_cleanup WHERE i < 15;
VACUUM no_index_cleanup;
CREATE TABLE XLogFlush ();
DROP TABLE XLogFlush;
EOSQL

# Find an UNLINK_PAGE following MARK_PAGE_HALFDEAD with a valid top parent
# (InvalidBlockNumber is 4294967295).
my $records = $origin->safe_psql(
	'postgres', "
	SELECT start_lsn::text || '|' || record_type || '|' ||
	       coalesce(description, '')
	FROM pg_get_wal_records_info('$before', 'FFFFFFFF/FFFFFFFF')
	WHERE resource_manager = 'Btree'
	  AND record_type IN ('MARK_PAGE_HALFDEAD', 'UNLINK_PAGE')
	ORDER BY start_lsn");
my ($unlink_lsn, $prev_type, $prev_desc);
for my $line (split /\n/, $records)
{
	my ($lsn, $type, $desc) = split /\|/, $line, 3;
	$unlink_lsn = $lsn
	  if $type eq 'UNLINK_PAGE'
	  and $prev_type eq 'MARK_PAGE_HALFDEAD'
	  and $prev_desc =~ /topparent: (\d+)/
	  and $1 != 4294967295;
	last if $unlink_lsn;
	($prev_type, $prev_desc) = ($type, $desc // '');
}
$origin->stop;
die "did not find a multi-level MARK_PAGE_HALFDEAD -> UNLINK_PAGE pair"
  unless $unlink_lsn;

# Replay MARK_PAGE_HALFDEAD, stopping before the first UNLINK_PAGE so the
# subtree is still linked but has no parent downlink.
my $replica = PostgreSQL::Test::Cluster->new('replica');
$replica->init_from_backup($origin, 'my_backup', has_restoring => 1);
$replica->append_conf('postgresql.conf',
	"recovery_target_lsn = '$unlink_lsn'");
$replica->append_conf('postgresql.conf', 'recovery_target_inclusive = off');
$replica->append_conf('postgresql.conf', 'recovery_target_action = promote');
$replica->start;
$replica->poll_query_until('postgres', "SELECT pg_is_in_recovery() = 'f';")
  or die "Timed out while waiting for PITR promotion";

# amcheck must accept the interrupted deletion before VACUUM finishes it.
is( $replica->safe_psql('postgres', 'SELECT count(*) FROM no_index_cleanup'),
	'16',
	"rows intact at the interrupted deletion");
my ($rc, $stderr);
$rc = $replica->psql(
	'postgres',
	"SELECT bt_index_parent_check('no_index_cleanup_idx', true)",
	stderr => \$stderr);
print STDERR $stderr, "\n" if $rc != 0;
is($rc, 0, "bt_index_parent_check passes at the interrupted deletion");
$replica->safe_psql('postgres', 'VACUUM no_index_cleanup');
$rc = $replica->psql(
	'postgres',
	"SELECT bt_index_parent_check('no_index_cleanup_idx', true)",
	stderr => \$stderr);
is($rc, 0, "bt_index_parent_check passes after the healing VACUUM");

done_testing();
