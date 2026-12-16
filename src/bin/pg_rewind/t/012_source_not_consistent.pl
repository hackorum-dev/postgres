# Copyright (c) 2026, PostgreSQL Global Development Group

# Check that pg_rewind refuses a source data directory that was shut down
# in recovery before it reached a consistent state.

use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::RecursiveCopy;
use PostgreSQL::Test::Utils;
use File::Copy qw(copy);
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

# Start a standby without waiting, since it never accepts connections, and
# stop it once its log matches the given pattern.
sub start_and_stop
{
	my ($node, $pattern) = @_;

	$node->set_standby_mode;
	system_or_bail(
		'pg_ctl',
		'--pgdata' => $node->data_dir,
		'--log' => $node->logfile,
		'--no-wait', 'start');
	$node->wait_for_log($pattern);
	system_or_bail(
		'pg_ctl',
		'--pgdata' => $node->data_dir,
		'--mode' => 'fast', 'stop');
}

sub check_refused
{
	my ($source, $name) = @_;

	command_fails_like(
		[
			'pg_rewind',
			'--source-pgdata' => $source->data_dir,
			'--target-pgdata' => $target->data_dir,
			'--no-sync',
		],
		qr/source data directory was shut down before reaching a consistent state/,
		$name);
}

# A standby restored from a backup without WAL, and with no WAL source,
# never reads its starting checkpoint, so its minRecoveryPoint stays unset.
my $nowal = PostgreSQL::Test::Cluster->new('nowal');
$nowal->init_from_backup($primary, 'nowal');
start_and_stop($nowal, qr/starting backup recovery/);
check_refused($nowal, 'source stopped before reading its checkpoint');

# A standby restored from a low-level backup that gets only the first WAL
# segment of the backup.  It reads its starting checkpoint, so its
# minRecoveryPoint is set, but it never reaches the end of the backup.
my $psql = $primary->background_psql('postgres');
$psql->query_safe('SET client_min_messages TO WARNING');
my $start_seg = $psql->query_safe(
	"SELECT pg_walfile_name(pg_backup_start('partial', true))");
my $backup_dir = $primary->backup_dir . '/partial';
PostgreSQL::Test::RecursiveCopy::copypath(
	$primary->data_dir,
	$backup_dir,
	filterfn => sub {
		my $path = shift;
		return $path !~ m{^pg_wal/.}
		  && $path ne 'postmaster.pid'
		  && $path ne 'postmaster.opts';
	});
$primary->safe_psql('postgres',
	'CREATE TABLE t AS SELECT 1 AS a; SELECT pg_switch_wal()');
my $label = $psql->query_safe('SELECT labelfile FROM pg_backup_stop()');
$psql->quit;
append_to_file("$backup_dir/backup_label", $label);
copy($primary->data_dir . "/pg_wal/$start_seg", "$backup_dir/pg_wal/")
  or BAIL_OUT("could not copy $start_seg");

my $partial = PostgreSQL::Test::Cluster->new('partial');
$partial->init_from_backup($primary, 'partial');
start_and_stop($partial, qr/redo starts at/);
check_refused($partial, 'source stopped before the end of the backup');

# A server stopped during crash recovery must not look like a cleanly
# stopped standby.  Generate enough WAL after a checkpoint that crash
# recovery replays no checkpoint record and is still running when it is
# stopped.
$primary->append_conf('postgresql.conf',
	"max_wal_size = 1GB\ncheckpoint_timeout = 1h\n");
$primary->restart;
$primary->safe_psql('postgres',
	'CHECKPOINT; CREATE TABLE big AS SELECT generate_series(1, 1000000) AS a'
);
$primary->stop('immediate');
my $log_offset = -s $primary->logfile;
system_or_bail(
	'pg_ctl',
	'--pgdata' => $primary->data_dir,
	'--log' => $primary->logfile,
	'--options' => '--port=' . $primary->port,
	'--no-wait', 'start');
$primary->wait_for_log(qr/redo starts at/, $log_offset);
system_or_bail(
	'pg_ctl',
	'--pgdata' => $primary->data_dir,
	'--mode' => 'fast', 'stop');

SKIP:
{
	skip 'crash recovery completed before the shutdown request', 2
	  if slurp_file($primary->logfile, $log_offset) =~ /redo done at/;

	my ($controldata) =
	  run_command([ 'pg_controldata', $primary->data_dir ]);
	like(
		$controldata,
		qr/^Database cluster state:\s+in crash recovery$/m,
		'server stopped during crash recovery keeps its state');
	command_fails_like(
		[
			'pg_rewind',
			'--source-pgdata' => $primary->data_dir,
			'--target-pgdata' => $target->data_dir,
			'--no-sync',
		],
		qr/source data directory must be shut down cleanly/,
		'source stopped during crash recovery');
}

# The same applies to the target.  A former primary stopped during crash
# recovery must not be taken as cleanly shut down, or pg_rewind sees no WAL
# after the last checkpoint and misses the changes made after the fork.
# Keep the WAL that pg_rewind reads after the target's crash recovery.
$primary->append_conf('postgresql.conf', "wal_keep_size = 1GB\n");
$primary->start;
$primary->safe_psql('postgres', 'CREATE TABLE forked (a int)');
$primary->backup('promoted');
my $promoted = PostgreSQL::Test::Cluster->new('promoted');
$promoted->init_from_backup($primary, 'promoted', has_streaming => 1);
$promoted->start;
$primary->safe_psql('postgres', 'CHECKPOINT');
$primary->wait_for_catchup($promoted);
$promoted->promote;

# Changes that only the old primary has, with no checkpoint after the fork.
$primary->safe_psql('postgres',
	'INSERT INTO forked SELECT generate_series(1, 1000000)');
$primary->stop('immediate');
$log_offset = -s $primary->logfile;
system_or_bail(
	'pg_ctl',
	'--pgdata' => $primary->data_dir,
	'--log' => $primary->logfile,
	'--options' => '--port=' . $primary->port,
	'--no-wait', 'start');
$primary->wait_for_log(qr/redo starts at/, $log_offset);
system_or_bail(
	'pg_ctl',
	'--pgdata' => $primary->data_dir,
	'--mode' => 'fast', 'stop');

SKIP:
{
	skip 'crash recovery completed before the shutdown request', 2
	  if slurp_file($primary->logfile, $log_offset) =~ /redo done at/;

	$promoted->stop;

	# pg_rewind overwrites the target's configuration with the source's.
	my $conf = $primary->data_dir . '/postgresql.conf';
	my $saved = $primary->backup_dir . '/postgresql.conf.target';
	copy($conf, $saved) or BAIL_OUT("could not save $conf");
	command_ok(
		[
			'pg_rewind',
			'--source-pgdata' => $promoted->data_dir,
			'--target-pgdata' => $primary->data_dir,
			'--no-sync',
		],
		'rewind a target stopped during crash recovery');
	copy($saved, $conf) or BAIL_OUT("could not restore $conf");

	$promoted->start;
	$primary->enable_streaming($promoted);
	$primary->set_standby_mode;
	$primary->start;
	$promoted->wait_for_catchup($primary);
	is($primary->safe_psql('postgres', 'SELECT count(*) FROM forked'),
		'0', 'changes made after the fork are gone');
}

done_testing();
