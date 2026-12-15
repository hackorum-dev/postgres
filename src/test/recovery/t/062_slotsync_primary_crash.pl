# Copyright (c) 2026, PostgreSQL Global Development Group

# A crash of the primary can move a logical failover slot's confirmed_flush
# back to the value last written to disk.  The standby may already have
# synchronized the newer in-memory value, after which slot synchronization
# reports "cannot synchronize local slot" and stops syncing every failover
# slot after that one until the subscriber confirms again.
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

# As in 040_standby_failover_slots_sync.pl: create the failover slots before
# the standby starts, without an initial table copy, so the standby can sync
# them at once.
my $subscriber1 = PostgreSQL::Test::Cluster->new('subscriber1');
$subscriber1->init;
$subscriber1->start;
$subscriber1->safe_psql('postgres', "CREATE TABLE tab_int (a int PRIMARY KEY);");
my $publisher_connstr = $primary->connstr . ' dbname=postgres';
$subscriber1->safe_psql('postgres',
	"CREATE SUBSCRIPTION regress_mysub1 CONNECTION '$publisher_connstr' PUBLICATION regress_mypub WITH (slot_name = lsub1_slot, copy_data = false, failover = true);"
);
$subscriber1->wait_for_subscription_sync;

# A second failover slot, after lsub1_slot in the primary's slot array.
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

# Sync both slots.  A sync that has to wait for the primary is bounded and
# retried after moving both slots on.
my $ready = 'f';
for my $i (1 .. 20)
{
	$standby1->psql('postgres',
		"SET statement_timeout = '5s'; SELECT pg_sync_replication_slots();");
	$ready = $standby1->safe_psql('postgres',
		"SELECT count(*) = 2 FROM pg_replication_slots WHERE slot_name IN ('lsub1_slot', 'lsub2_slot') AND synced AND NOT temporary;"
	);
	last if $ready eq 't';
	$primary->safe_psql('postgres', "INSERT INTO tab_int VALUES ($i);");
	$primary->safe_psql('postgres', "SELECT pg_log_standby_snapshot();");
	$primary->wait_for_catchup('regress_mysub1');
	$primary->safe_psql('postgres',
		"SELECT pg_replication_slot_advance('lsub2_slot', pg_current_wal_lsn());"
	);
	$primary->wait_for_replay_catchup($standby1);
}
is($ready, 't', 'both failover slots are synced to the standby');

# Advance lsub1_slot through subscriber confirmations only, and let the
# standby synchronize that position.
$primary->safe_psql('postgres',
	"INSERT INTO tab_int SELECT generate_series(100, 300);");
$primary->wait_for_catchup('regress_mysub1');
$primary->wait_for_replay_catchup($standby1);
$standby1->safe_psql('postgres',
	"SET statement_timeout = '30s'; SELECT pg_sync_replication_slots();");
my $standby_lsn = $standby1->safe_psql('postgres',
	"SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = 'lsub1_slot';"
);

# Crash the primary while the subscriber is down.
$subscriber1->stop;
$primary->stop('immediate');
$primary->start;
my $primary_lsn = $primary->safe_psql('postgres',
	"SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = 'lsub1_slot';"
);
note "lsub1_slot confirmed_flush: standby $standby_lsn, primary after crash $primary_lsn";

# Move lsub2_slot so the standby has something to synchronize.
$primary->safe_psql('postgres', "INSERT INTO tab_int VALUES (1000);");
$primary->wait_for_replay_catchup($standby1);
$primary->safe_psql('postgres',
	"SELECT pg_replication_slot_advance('lsub2_slot', pg_current_wal_lsn());");
$primary->wait_for_replay_catchup($standby1);

my ($ret, $stdout, $stderr) =
  $standby1->psql('postgres',
	"SET statement_timeout = '30s'; SELECT pg_sync_replication_slots();");
is($ret, 0, 'slot synchronization succeeds after a primary crash')
  or diag($stderr);
is( $standby1->safe_psql(
		'postgres',
		"SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = 'lsub2_slot';"
	),
	$primary->safe_psql(
		'postgres',
		"SELECT confirmed_flush_lsn FROM pg_replication_slots WHERE slot_name = 'lsub2_slot';"
	),
	'other failover slots are still synchronized');

done_testing();
