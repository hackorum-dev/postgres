# Copyright (c) 2026, PostgreSQL Global Development Group

# Test slot synchronization when the confirmed_flush of a logical failover
# slot goes back on the primary after a crash.
#
# The walsender advances a logical slot's confirmed_flush in memory without
# saving the slot, so a crash of the primary can return it to the value last
# written to disk, while the standby has already synchronized the newer value.
# Slot synchronization must then skip that slot, keeping the newer position,
# and still synchronize the other failover slots.
use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $primary = PostgreSQL::Test::Cluster->new('primary');
$primary->init(allows_streaming => 'logical');
$primary->append_conf(
	'postgresql.conf', qq(
autovacuum = off
checkpoint_timeout = 1h
));
$primary->start;
$primary->safe_psql('postgres',
	"SELECT pg_create_physical_replication_slot('sb1_slot');");
$primary->safe_psql('postgres',
	"CREATE TABLE tab_int (a int PRIMARY KEY); CREATE PUBLICATION regress_mypub FOR TABLE tab_int;"
);

$primary->backup('backup');

# Create the failover slots before the standby starts, so that the standby
# can synchronize them at once.  lsub1_slot is advanced by a subscriber and
# lsub2_slot only by pg_replication_slot_advance().
my $subscriber1 = PostgreSQL::Test::Cluster->new('subscriber1');
$subscriber1->init;
$subscriber1->start;
$subscriber1->safe_psql('postgres',
	"CREATE TABLE tab_int (a int PRIMARY KEY);");
my $publisher_connstr = $primary->connstr . ' dbname=postgres';
$subscriber1->safe_psql('postgres',
	"CREATE SUBSCRIPTION regress_mysub1 CONNECTION '$publisher_connstr' PUBLICATION regress_mypub WITH (slot_name = lsub1_slot, copy_data = false, failover = true);"
);
$subscriber1->wait_for_subscription_sync;

$primary->safe_psql('postgres',
	"SELECT pg_create_logical_replication_slot('lsub2_slot', 'pgoutput', false, false, true);"
);

my $standby1 = PostgreSQL::Test::Cluster->new('standby1');
$standby1->init_from_backup($primary, 'backup', has_streaming => 1);
my $connstr_1 = $primary->connstr;
$standby1->append_conf(
	'postgresql.conf', qq(
hot_standby_feedback = on
primary_slot_name = 'sb1_slot'
primary_conninfo = '$connstr_1 dbname=postgres'
));
$standby1->start;
$primary->append_conf('postgresql.conf',
	"synchronized_standby_slots = 'sb1_slot'");
$primary->reload;
$primary->wait_for_replay_catchup($standby1);

$standby1->safe_psql('postgres', "SELECT pg_sync_replication_slots();");
is( $standby1->safe_psql(
		'postgres',
		"SELECT count(*) FROM pg_replication_slots WHERE slot_name IN ('lsub1_slot', 'lsub2_slot') AND synced AND NOT temporary;"
	),
	'2',
	'both failover slots are synced to the standby');

# Advance lsub1_slot through subscriber confirmations, synchronize it to the
# standby and crash the primary.  The subscriber is stopped before the
# standby synchronizes, so the standby gets the last position it confirmed.
#
# The primary saves the slot, with the confirmed_flush of that time, when a
# confirmation also lets it advance restart_lsn or catalog_xmin.  If that
# happens for the last confirmation, the crash doesn't move confirmed_flush
# back, so try again.
my ($standby_lsn, $primary_lsn);
my $went_back = 0;
for my $attempt (1 .. 5)
{
	$subscriber1->start if $attempt > 1;
	$primary->safe_psql('postgres',
		"INSERT INTO tab_int SELECT generate_series(1, 100) + $attempt * 1000;"
	);
	$primary->wait_for_catchup('regress_mysub1');
	$subscriber1->stop;

	$primary->wait_for_replay_catchup($standby1);
	$standby1->safe_psql('postgres', "SELECT pg_sync_replication_slots();");
	$standby_lsn = $standby1->safe_psql('postgres',
		"SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = 'lsub1_slot';"
	);

	$primary->stop('immediate');
	$primary->start;
	$primary_lsn = $primary->safe_psql('postgres',
		"SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = 'lsub1_slot';"
	);

	$went_back = $primary->safe_psql('postgres',
		"SELECT '$primary_lsn'::pg_lsn < '$standby_lsn'::pg_lsn;") eq 't';
	last if $went_back;
}
ok($went_back,
	"lsub1_slot's confirmed_flush went back on the primary in the crash")
  or diag("standby $standby_lsn, primary after crash $primary_lsn");

# Advance lsub2_slot, so that the standby has to synchronize it.
$primary->safe_psql('postgres', "INSERT INTO tab_int VALUES (1);");
$primary->safe_psql('postgres',
	"SELECT pg_replication_slot_advance('lsub2_slot', pg_current_wal_lsn());"
);
$primary->wait_for_replay_catchup($standby1);

my $log_offset = -s $standby1->logfile;
my ($ret, $stdout, $stderr) =
  $standby1->psql('postgres', "SELECT pg_sync_replication_slots();");
is($ret, 0, 'slot synchronization succeeds after a primary crash')
  or diag($stderr);
ok( $standby1->log_contains(
		qr/skipping slot synchronization for replication slot "lsub1_slot"/,
		$log_offset),
	'synchronization of lsub1_slot is skipped');
is( $standby1->safe_psql(
		'postgres',
		"SELECT confirmed_flush_lsn, slotsync_skip_reason FROM pg_replication_slots WHERE slot_name = 'lsub1_slot';"
	),
	"$standby_lsn|confirmed_flush_behind",
	'lsub1_slot keeps its position on the standby');
is( $standby1->safe_psql(
		'postgres',
		"SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = 'lsub2_slot';"
	),
	$primary->safe_psql(
		'postgres',
		"SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = 'lsub2_slot';"
	),
	'lsub2_slot is synchronized');

# Once the subscriber confirms past the standby's position, lsub1_slot is
# synchronized again.
$subscriber1->start;
$primary->safe_psql('postgres', "INSERT INTO tab_int VALUES (2);");
$primary->wait_for_catchup('regress_mysub1');
$primary->wait_for_replay_catchup($standby1);
$standby1->safe_psql('postgres', "SELECT pg_sync_replication_slots();");
is( $standby1->safe_psql(
		'postgres',
		"SELECT confirmed_flush_lsn, slotsync_skip_reason IS NULL FROM pg_replication_slots WHERE slot_name = 'lsub1_slot';"
	),
	$primary->safe_psql(
		'postgres',
		"SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = 'lsub1_slot';"
	  )
	  . '|t',
	'lsub1_slot is synchronized again after the subscriber confirms');

done_testing();
