# Copyright (c) 2026, PostgreSQL Global Development Group

# Test that free space map pages which only exist on a standby get data
# checksums when data checksums are enabled online on the primary.  Replay
# creates the free space map once a heap page is 80% full, the primary does
# not for a single page filled by one INSERT.
use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

use FindBin;
use lib $FindBin::RealBin;

use DataChecksums::Utils;

# With wal_log_hints replay does not write out its free space map changes.
my $node_primary = PostgreSQL::Test::Cluster->new('primary');
$node_primary->init(allows_streaming => 1, no_data_checksums => 1);
$node_primary->append_conf(
	'postgresql.conf', qq[
autovacuum = off
wal_keep_size = '1GB'
wal_log_hints = off
]);
$node_primary->start;

my $backup_name = 'my_backup';
$node_primary->backup($backup_name);

my $node_standby = PostgreSQL::Test::Cluster->new('standby');
$node_standby->init_from_backup($node_primary, $backup_name,
	has_streaming => 1);
$node_standby->start;

# Fill a single heap page to more than 80% without running out of space.
# Each row takes 140 bytes.
$node_primary->safe_psql(
	'postgres', q[
CREATE TABLE t (a int, b text);
INSERT INTO t SELECT g, repeat('x', 100)
  FROM generate_series(1, current_setting('block_size')::int / 150) g;
]);
$node_primary->wait_for_replay_catchup($node_standby);

my $fsm_size = "SELECT pg_relation_size('t', 'fsm')";
is($node_primary->safe_psql('postgres', $fsm_size),
	'0', 'no free space map on the primary');
isnt($node_standby->safe_psql('postgres', $fsm_size),
	'0', 'free space map exists on the standby');

# Have the standby write out its free space map without checksums.
$node_primary->safe_psql('postgres', 'CHECKPOINT');
$node_primary->wait_for_replay_catchup($node_standby);
$node_standby->safe_psql('postgres', 'CHECKPOINT');

enable_data_checksums($node_primary, wait => 'on');
$node_primary->safe_psql('postgres', 'CHECKPOINT');
$node_primary->wait_for_replay_catchup($node_standby);
wait_for_checksum_state($node_standby, 'on');

# All pages on the standby must pass verification.
$node_standby->safe_psql('postgres', 'CHECKPOINT');
$node_standby->stop;
command_ok(
	[ 'pg_checksums', '--check', '-D', $node_standby->data_dir ],
	'data checksums verify on the standby');

$node_primary->stop;

done_testing();
