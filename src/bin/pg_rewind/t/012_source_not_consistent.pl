# Copyright (c) 2026, PostgreSQL Global Development Group

# Check that pg_rewind refuses a source data directory that was shut down
# in recovery before it reached a consistent state.

use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $primary = PostgreSQL::Test::Cluster->new('primary');
$primary->init(allows_streaming => 1);
$primary->start;
$primary->backup('full');
$primary->backup('nowal', backup_options => [ '--wal-method' => 'none' ]);

# The target is any cleanly stopped cluster of the same system.
my $target = PostgreSQL::Test::Cluster->new('target');
$target->init_from_backup($primary, 'full');
$target->start;
$target->stop;

# The source is restored from a backup without WAL and has no WAL source,
# so it never gets past the start of the backup.  Start it without waiting,
# since it never accepts connections, and stop it while it waits for WAL.
my $source = PostgreSQL::Test::Cluster->new('source');
$source->init_from_backup($primary, 'nowal');
$source->set_standby_mode;
system_or_bail(
	'pg_ctl',
	'--pgdata' => $source->data_dir,
	'--log' => $source->logfile,
	'--no-wait', 'start');
$source->wait_for_log(qr/starting backup recovery/);
system_or_bail(
	'pg_ctl',
	'--pgdata' => $source->data_dir,
	'--mode' => 'fast', 'stop');

command_fails_like(
	[
		'pg_rewind',
		'--source-pgdata' => $source->data_dir,
		'--target-pgdata' => $target->data_dir,
		'--no-sync',
	],
	qr/source data directory was shut down before reaching a consistent state/,
	'pg_rewind refuses a source that was not consistent');

done_testing();
