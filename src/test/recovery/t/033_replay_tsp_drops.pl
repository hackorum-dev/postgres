
# Copyright (c) 2021-2026, PostgreSQL Global Development Group

# Test replay of tablespace/database creation/drop

use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;
use Time::HiRes qw(usleep);

sub test_tablespace
{
	my ($strategy) = @_;

	my $node_primary = PostgreSQL::Test::Cluster->new("primary1_$strategy");
	$node_primary->init(allows_streaming => 1);
	$node_primary->start;
	$node_primary->psql(
		'postgres',
		qq[
			SET allow_in_place_tablespaces=on;
			CREATE TABLESPACE dropme_ts1 LOCATION '';
			CREATE TABLESPACE dropme_ts2 LOCATION '';
			CREATE TABLESPACE source_ts  LOCATION '';
			CREATE TABLESPACE target_ts  LOCATION '';
			CREATE TABLESPACE dropme_ts3 LOCATION '';
			CREATE DATABASE template_db IS_TEMPLATE = true;
			SELECT pg_create_physical_replication_slot('slot', true);
			SELECT pg_create_physical_replication_slot('backup_slot', true);
		]);
	my $backup_name = 'my_backup';
	$node_primary->backup($backup_name);

	my $node_standby = PostgreSQL::Test::Cluster->new("standby2_$strategy");
	$node_standby->init_from_backup($node_primary, $backup_name,
		has_streaming => 1);
	$node_standby->append_conf(
		'postgresql.conf', q[
allow_in_place_tablespaces = on
primary_slot_name = slot
checkpoint_timeout = 1h
]);
	$node_standby->start;

	# Make sure the connection is made
	$node_primary->wait_for_catchup($node_standby, 'write');

	# Do immediate shutdown just after a sequence of CREATE DATABASE / DROP
	# DATABASE / DROP TABLESPACE. This causes CREATE DATABASE WAL records
	# to be applied to already-removed directories.  The standby makes a
	# restartpoint after replaying a database file copy, which includes
	# the moves of a database.  So only the WAL_LOG record of dropme_db3,
	# which comes after the last file copy, is replayed again after the
	# crash.
	my $query = q[
		CREATE DATABASE dropme_db1 WITH TABLESPACE dropme_ts1 STRATEGY=<STRATEGY>;
		CREATE TABLE t (a int) TABLESPACE dropme_ts2;
		CREATE DATABASE dropme_db2 WITH TABLESPACE dropme_ts2 STRATEGY=<STRATEGY>;
		CREATE DATABASE moveme_db TABLESPACE source_ts STRATEGY=<STRATEGY>;
		ALTER DATABASE moveme_db SET TABLESPACE target_ts;
		CREATE DATABASE newdb TEMPLATE template_db STRATEGY=<STRATEGY>;
		ALTER DATABASE template_db IS_TEMPLATE = false;
		DROP DATABASE dropme_db1;
		DROP TABLE t;
		DROP DATABASE dropme_db2; DROP TABLESPACE dropme_ts2;
		DROP TABLESPACE source_ts;
		DROP DATABASE template_db;
		CREATE DATABASE dropme_db3 WITH TABLESPACE dropme_ts3 STRATEGY=<STRATEGY>;
		DROP DATABASE dropme_db3;
		DROP TABLESPACE dropme_ts3;
	];
	$query =~ s/<STRATEGY>/$strategy/g;

	# Also take a backup while the query runs.  A standby created from it
	# replays all the CREATE DATABASE records to removed directories.
	my $psql = $node_primary->background_psql('postgres');
	$psql->query_safe("SELECT pg_backup_start('during_drops')");
	$node_primary->safe_psql('postgres', $query);
	PostgreSQL::Test::RecursiveCopy::copypath(
		$node_primary->data_dir,
		$node_primary->backup_dir . '/during_drops',
		filterfn => sub { return $_[0] ne 'postmaster.pid'; });
	my $backup_label =
	  $psql->query_safe("SELECT labelfile FROM pg_backup_stop(false)");
	$psql->quit;
	append_to_file($node_primary->backup_dir . '/during_drops/backup_label',
		$backup_label);
	$node_primary->wait_for_replay_catchup($node_standby);

	# show "create missing directory" log message
	$node_standby->safe_psql('postgres',
		"ALTER SYSTEM SET log_min_messages TO debug1;");
	$node_standby->stop('immediate');
	# Should restart ignoring directory creation error.
	my $logstart = -s $node_standby->logfile;
	is($node_standby->start(fail_ok => 1),
		1, "standby node started for $strategy");
	ok( $node_standby->log_contains(
			qr/creating missing directory: pg_tblspc/, $logstart),
		"missing tablespace directory created for $strategy")
	  if $strategy eq 'WAL_LOG';
	$node_standby->stop('immediate');

	my $node_backup = PostgreSQL::Test::Cluster->new("backup_$strategy");
	$node_backup->init_from_backup($node_primary, 'during_drops',
		has_streaming => 1);
	$node_backup->append_conf(
		'postgresql.conf', q[
allow_in_place_tablespaces = on
primary_slot_name = backup_slot
log_min_messages = debug1
]);
	$node_backup->start;
	$node_primary->wait_for_replay_catchup($node_backup);
	ok( $node_backup->log_contains(qr/creating missing directory: pg_tblspc/),
		"missing tablespace directory created from backup for $strategy");
	$node_backup->stop('immediate');
}

test_tablespace("FILE_COPY");
test_tablespace("WAL_LOG");

# Ensure that a missing tablespace directory during create database
# replay immediately causes panic if the standby has already reached
# consistent state (archive recovery is in progress).  This is
# effective only for CREATE DATABASE WITH STRATEGY=FILE_COPY.

my $node_primary = PostgreSQL::Test::Cluster->new('primary2');
$node_primary->init(allows_streaming => 1);
$node_primary->start;

# Create tablespace
$node_primary->safe_psql(
	'postgres', q[
		SET allow_in_place_tablespaces=on;
		CREATE TABLESPACE ts1 LOCATION ''
			]);
$node_primary->safe_psql('postgres',
	"CREATE DATABASE db1 WITH TABLESPACE ts1 STRATEGY=FILE_COPY");

# Take backup
my $backup_name = 'my_backup';
$node_primary->backup($backup_name);
my $node_standby = PostgreSQL::Test::Cluster->new('standby3');
$node_standby->init_from_backup($node_primary, $backup_name,
	has_streaming => 1);
$node_standby->append_conf('postgresql.conf',
	"allow_in_place_tablespaces = on");
$node_standby->start;

# Make sure standby reached consistency and starts accepting connections
$node_standby->poll_query_until('postgres', 'SELECT 1', '1');

# Remove standby tablespace directory so it will be missing when
# replay resumes.
my $tspoid = $node_standby->safe_psql('postgres',
	"SELECT oid FROM pg_tablespace WHERE spcname = 'ts1';");
my $tspdir = $node_standby->data_dir . "/pg_tblspc/$tspoid";
File::Path::rmtree($tspdir);

my $logstart = -s $node_standby->logfile;

# Create a database in the tablespace and a table in default tablespace
$node_primary->safe_psql(
	'postgres',
	q[
		CREATE TABLE should_not_replay_insertion(a int);
		CREATE DATABASE db2 WITH TABLESPACE ts1 STRATEGY=FILE_COPY;
		INSERT INTO should_not_replay_insertion VALUES (1);
	]);

# Standby should fail and should not silently skip replaying the wal
# In this test, PANIC turns into WARNING by allow_in_place_tablespaces.
# Check the log messages instead of confirming standby failure.
my $max_attempts = $PostgreSQL::Test::Utils::timeout_default * 10;
while ($max_attempts-- >= 0)
{
	last
	  if (
		$node_standby->log_contains(
			qr!WARNING: ( [A-Z0-9]+:)? creating missing directory: pg_tblspc/!,
			$logstart));
	usleep(100_000);
}
ok($max_attempts > 0, "invalid directory creation is detected");

# Move a database to another tablespace and back, with a restartpoint on
# the standby inside the first move.  movedb() writes a checkpoint between
# its copy record and its drop record, so after a standby crash, recovery
# replays the drop record of the first move.  The directory it names holds
# the database again by then, and must survive replay.
$node_primary = PostgreSQL::Test::Cluster->new('primary_move_back');
$node_primary->init(allows_streaming => 1);
$node_primary->append_conf('postgresql.conf',
	"allow_in_place_tablespaces = on");
$node_primary->start;
$node_primary->safe_psql(
	'postgres', q[
		CREATE TABLESPACE move_ts LOCATION '';
		CREATE DATABASE move_db;
	]);
$node_primary->safe_psql('move_db',
	'CREATE TABLE t AS SELECT generate_series(1, 10) AS a');
$node_primary->backup($backup_name);

$node_standby = PostgreSQL::Test::Cluster->new('standby_move_back');
$node_standby->init_from_backup($node_primary, $backup_name,
	has_streaming => 1);
$node_standby->append_conf(
	'postgresql.conf', q[
allow_in_place_tablespaces = on
checkpoint_timeout = 1h
]);
$node_standby->start;

# The last checkpoint record replayed by the standby is the one between the
# copy and the drop of this move.  Use it for a restartpoint.
$node_primary->safe_psql('postgres',
	'ALTER DATABASE move_db SET TABLESPACE move_ts');
$node_primary->wait_for_replay_catchup($node_standby);
$node_standby->safe_psql('postgres', 'CHECKPOINT');

$node_primary->safe_psql('postgres',
	'ALTER DATABASE move_db SET TABLESPACE pg_default');
# The drop record of the move is not flushed by itself.
$node_primary->safe_psql('postgres', 'CREATE TABLE flush_wal ()');
$node_primary->wait_for_replay_catchup($node_standby);
is($node_standby->safe_psql('move_db', 'SELECT count(*) FROM t'),
	'10', 'moved database readable on standby before crash');

$node_standby->stop('immediate');
$node_standby->start;
my ($ret, $stdout, $stderr) =
  $node_standby->psql('move_db', 'SELECT count(*) FROM t');
is($stdout, '10', 'moved database readable on standby after crash');
note "psql error: $stderr" if $ret != 0;

done_testing();
