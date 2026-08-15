
# Copyright (c) 2021-2026, PostgreSQL Global Development Group

# Minimal test testing synchronous replication sync_state transition
use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Time::HiRes qw(usleep time);
use Test::More;

# Query checking sync_priority and sync_state of each standby
my $check_sql =
  "SELECT application_name, sync_priority, sync_state FROM pg_stat_replication ORDER BY application_name;";

# Check that sync_state of each standby is expected (waiting till it is).
# If $setting is given, synchronous_standby_names is set to it and
# the configuration file is reloaded before the test.
sub test_sync_state
{
	local $Test::Builder::Level = $Test::Builder::Level + 1;

	my ($self, $expected, $msg, $setting) = @_;

	if (defined($setting))
	{
		$self->safe_psql('postgres',
			"ALTER SYSTEM SET synchronous_standby_names = '$setting';");
		$self->reload;
	}

	ok($self->poll_query_until('postgres', $check_sql, $expected), $msg);
	return;
}

# Start a standby and check that it is registered within the WAL sender
# array of the given primary.  This polls the primary's pg_stat_replication
# until the standby is confirmed as registered.
sub start_standby_and_wait
{
	my ($primary, $standby) = @_;
	my $primary_name = $primary->name;
	my $standby_name = $standby->name;
	my $query =
	  "SELECT count(1) = 1 FROM pg_stat_replication WHERE application_name = '$standby_name'";

	$standby->start;

	print("### Waiting for standby \"$standby_name\" on \"$primary_name\"\n");
	$primary->poll_query_until('postgres', $query);
	return;
}

# Initialize primary node
my $node_primary = PostgreSQL::Test::Cluster->new('primary');
$node_primary->init(allows_streaming => 1);
$node_primary->start;
my $backup_name = 'primary_backup';

# Take backup
$node_primary->backup($backup_name);

# Create all the standbys.  Their status on the primary is checked to ensure
# the ordering of each one of them in the WAL sender array of the primary.

# Create standby1 linking to primary
my $node_standby_1 = PostgreSQL::Test::Cluster->new('standby1');
$node_standby_1->init_from_backup($node_primary, $backup_name,
	has_streaming => 1);
start_standby_and_wait($node_primary, $node_standby_1);

# Create standby2 linking to primary
my $node_standby_2 = PostgreSQL::Test::Cluster->new('standby2');
$node_standby_2->init_from_backup($node_primary, $backup_name,
	has_streaming => 1);
start_standby_and_wait($node_primary, $node_standby_2);

# Create standby3 linking to primary
my $node_standby_3 = PostgreSQL::Test::Cluster->new('standby3');
$node_standby_3->init_from_backup($node_primary, $backup_name,
	has_streaming => 1);
start_standby_and_wait($node_primary, $node_standby_3);

# Check that sync_state is determined correctly when
# synchronous_standby_names is specified in old syntax.
test_sync_state(
	$node_primary, qq(standby1|1|sync
standby2|2|potential
standby3|0|async),
	'old syntax of synchronous_standby_names',
	'standby1,standby2');

# Check that all the standbys are considered as either sync or
# potential when * is specified in synchronous_standby_names.
# Note that standby1 is chosen as sync standby because
# it's stored in the head of WalSnd array which manages
# all the standbys though they have the same priority.
test_sync_state(
	$node_primary, qq(standby1|1|sync
standby2|1|potential
standby3|1|potential),
	'asterisk in synchronous_standby_names',
	'*');

# Stop and start standbys to rearrange the order of standbys
# in WalSnd array. Now, if standbys have the same priority,
# standby2 is selected preferentially and standby3 is next.
$node_standby_1->stop;
$node_standby_2->stop;
$node_standby_3->stop;

# Make sure that each standby reports back to the primary in the wanted
# order.
start_standby_and_wait($node_primary, $node_standby_2);
start_standby_and_wait($node_primary, $node_standby_3);

# Specify 2 as the number of sync standbys.
# Check that two standbys are in 'sync' state.
test_sync_state(
	$node_primary, qq(standby2|2|sync
standby3|3|sync),
	'2 synchronous standbys',
	'2(standby1,standby2,standby3)');

# Start standby1
start_standby_and_wait($node_primary, $node_standby_1);

# Create standby4 linking to primary
my $node_standby_4 = PostgreSQL::Test::Cluster->new('standby4');
$node_standby_4->init_from_backup($node_primary, $backup_name,
	has_streaming => 1);
$node_standby_4->start;

# Check that standby1 and standby2 whose names appear earlier in
# synchronous_standby_names are considered as sync. Also check that
# standby3 appearing later represents potential, and standby4 is
# in 'async' state because it's not in the list.
test_sync_state(
	$node_primary, qq(standby1|1|sync
standby2|2|sync
standby3|3|potential
standby4|0|async),
	'2 sync, 1 potential, and 1 async');

# Check that sync_state of each standby is determined correctly
# when num_sync exceeds the number of names of potential sync standbys
# specified in synchronous_standby_names.
test_sync_state(
	$node_primary, qq(standby1|0|async
standby2|4|sync
standby3|3|sync
standby4|1|sync),
	'num_sync exceeds the num of potential sync standbys',
	'6(standby4,standby0,standby3,standby2)');

# The setting that * comes before another standby name is acceptable
# but does not make sense in most cases. Check that sync_state is
# chosen properly even in case of that setting. standby1 is selected
# as synchronous as it has the highest priority, and is followed by a
# second standby listed first in the WAL sender array, which is
# standby2 in this case.
test_sync_state(
	$node_primary, qq(standby1|1|sync
standby2|2|sync
standby3|2|potential
standby4|2|potential),
	'asterisk before another standby name',
	'2(standby1,*,standby2)');

# Check that the setting of '2(*)' chooses standby2 and standby3 that are stored
# earlier in WalSnd array as sync standbys.
test_sync_state(
	$node_primary, qq(standby1|1|potential
standby2|1|sync
standby3|1|sync
standby4|1|potential),
	'multiple standbys having the same priority are chosen as sync',
	'2(*)');

# Stop Standby3 which is considered in 'sync' state.
$node_standby_3->stop;

# Check that the state of standby1 stored earlier in WalSnd array than
# standby4 is transited from potential to sync.
test_sync_state(
	$node_primary, qq(standby1|1|sync
standby2|1|sync
standby4|1|potential),
	'potential standby found earlier in array is promoted to sync');

# Check that standby1 and standby2 are chosen as sync standbys
# based on their priorities.
test_sync_state(
	$node_primary, qq(standby1|1|sync
standby2|2|sync
standby4|0|async),
	'priority-based sync replication specified by FIRST keyword',
	'FIRST 2(standby1, standby2)');

# Check that all the listed standbys are considered as candidates
# for sync standbys in a quorum-based sync replication.
test_sync_state(
	$node_primary, qq(standby1|1|quorum
standby2|1|quorum
standby4|0|async),
	'2 quorum and 1 async',
	'ANY 2(standby1, standby2)');

# Start Standby3 which will be considered in 'quorum' state.
$node_standby_3->start;

# Check that the setting of 'ANY 2(*)' chooses all standbys as
# candidates for quorum sync standbys.
test_sync_state(
	$node_primary, qq(standby1|1|quorum
standby2|1|quorum
standby3|1|quorum
standby4|1|quorum),
	'all standbys are considered as candidates for quorum sync standbys',
	'ANY 2(*)');

# A walsender coalesces the releases a drained batch of standby replies
# asks for into one pass, and also runs that pass in error recovery and at
# its own exit.  A release owed by a reply it already processed must
# survive those exits: the positions are in shared memory already, and the
# committers that reply acknowledged may get no other wakeup.  The tests
# below make each exit happen right after such a reply.
#
# The next tests depend on Perl's `kill`, which apparently is not portable
# to Windows.
if ($PostgreSQL::Test::Utils::windows_os)
{
	done_testing();
	exit;
}

my $primary = PostgreSQL::Test::Cluster->new('rel_primary');
$primary->init(allows_streaming => 1);
$primary->append_conf(
	'postgresql.conf', q(
autovacuum = off
checkpoint_timeout = 1h
));
$primary->start;
$primary->safe_psql('postgres', 'CREATE TABLE t (id int)');
$primary->backup('bkp');

# A node streaming from a backup reports its own name as its
# application_name, which is what the synchronous set goes by.
my $standby = PostgreSQL::Test::Cluster->new('rel_standby');
$standby->init_from_backup($primary, 'bkp', has_streaming => 1);
# Frequent status replies, so that one arrives while replay is paused.
$standby->append_conf('postgresql.conf', 'wal_receiver_status_interval = 1');
$standby->start;
$primary->wait_for_catchup($standby, 'replay');

$primary->safe_psql('postgres',
	"ALTER SYSTEM SET synchronous_standby_names = 'rel_standby'");
$primary->reload;
$primary->poll_query_until('postgres',
	"SELECT sync_state = 'sync' FROM pg_stat_replication WHERE application_name = 'rel_standby'"
) or die "standby never became synchronous";

# Start a remote_apply commit while the standby holds replay, so that the
# commit queues and stays queued.  Returns the committer's session, its
# pid, and the commit's position.
sub start_queued_commit
{
	my ($value) = @_;

	$standby->safe_psql('postgres', 'SELECT pg_wal_replay_pause()');

	my $committer = $primary->background_psql('postgres');
	my $pid = $committer->query_safe('SELECT pg_backend_pid()');
	$committer->query_until(
		qr/inserting/, qq(
\\echo inserting
SET synchronous_commit = remote_apply;
INSERT INTO t VALUES ($value);
\\echo inserted
));

	$primary->poll_query_until('postgres',
		"SELECT wait_event = 'SyncRep' FROM pg_stat_activity WHERE pid = $pid"
	) or die "committer never reached the sync-rep queue";
	my $lsn = $primary->safe_psql('postgres', 'SELECT pg_current_wal_lsn()');

	return ($committer, $pid, $lsn);
}

# Wait up to ten seconds for the committer to leave the queue, and check
# that its own session saw the INSERT succeed.  On failure, cancel the
# wait so that the session can be closed.
sub check_released
{
	my ($committer, $pid, $name) = @_;

	my $deadline = time() + 10;
	my $released = 0;
	while (time() < $deadline)
	{
		my $waiting = $primary->safe_psql('postgres',
			"SELECT count(*) FROM pg_stat_activity WHERE pid = $pid AND wait_event = 'SyncRep'"
		);
		if ($waiting eq '0')
		{
			$released = 1;
			last;
		}
		usleep(200_000);
	}
	ok($released, $name);

	if ($released)
	{
		$committer->query_until(qr/inserted/, '');
	}
	else
	{
		$primary->safe_psql('postgres', "SELECT pg_cancel_backend($pid)");
	}
	$committer->quit;
}

# The standby's goodbye.  The walsender is held with SIGSTOP while the
# standby applies past the commit and shuts down; released, it drains
# whatever the standby said last, the goodbye included, and the committer
# must come back.
{
	my ($committer, $pid, $lsn) = start_queued_commit(1);

	# The commit's WAL must reach the standby before the walsender that
	# sends it is held.
	$standby->poll_query_until('postgres',
		"SELECT pg_last_wal_receive_lsn() >= '$lsn'::pg_lsn")
	  or die "standby never received the commit";

	my $walsender = $primary->safe_psql('postgres',
		"SELECT pid FROM pg_stat_replication WHERE application_name = 'rel_standby'"
	);
	die "no walsender pid" unless $walsender =~ /^\d+$/;
	kill 'STOP', $walsender or die "SIGSTOP walsender: $!";

	my $ok = eval {
		$standby->safe_psql('postgres', 'SELECT pg_wal_replay_resume()');
		$standby->poll_query_until('postgres',
			"SELECT pg_last_wal_replay_lsn() >= '$lsn'::pg_lsn")
		  or die "standby never replayed the commit";
		$standby->stop('fast');
		1;
	};
	my $err = $@;
	kill 'CONT', $walsender or die "SIGCONT walsender: $!";
	die $err unless $ok;

	check_released($committer, $pid,
		'a commit acknowledged in the drain the standby left in is released');
}

# Error recovery and process exit.  An injection point right after a
# drained reply holds the walsender there, and the walsender is canceled,
# which raises an error, or terminated, which raises a FATAL error that
# goes straight to process exit.  The injection point fires on every
# drained message, so the walsender is let go past each reply until it
# holds the one that acknowledges the commit.  The standby is stopped
# before the walsender is canceled or terminated, so no new walsender can
# release the committer instead.
if (($ENV{enable_injection_points} // 'no') eq 'yes')
{
	foreach my $case (
		[
			'pg_cancel_backend', 2,
			'a commit acknowledged right before an error is released'
		],
		[
			'pg_terminate_backend',
			3,
			'a commit acknowledged before the walsender is terminated is released'
		])
	{
		my ($stop_func, $value, $name) = @$case;

		$standby->start;
		$primary->wait_for_catchup($standby, 'replay');
		$primary->safe_psql('postgres',
			'CREATE EXTENSION IF NOT EXISTS injection_points');

		my ($committer, $pid, $lsn) = start_queued_commit($value);

		# The first reply held is a status reply sent while replay is
		# paused, so the walsender is let go past at least one reply.  Each
		# reply after that is held in turn; a held walsender has already
		# stored the reply's positions.
		$primary->safe_psql('postgres',
			"SELECT injection_points_attach('walsender-reply-drained', 'wait')"
		);
		$primary->wait_for_event('walsender', 'walsender-reply-drained');
		$standby->safe_psql('postgres', 'SELECT pg_wal_replay_resume()');

		my $walsender;
		my $skipped = 0;
		my $deadline = time() + $PostgreSQL::Test::Utils::timeout_default;
		while (1)
		{
			die "the walsender never held the acknowledging reply"
			  if time() > $deadline;
			$primary->wait_for_event('walsender', 'walsender-reply-drained');
			my ($ws, $acked, $reply_time) = split /\|/, $primary->safe_psql(
				'postgres', qq(
SELECT r.pid, r.replay_lsn >= '$lsn'::pg_lsn, r.reply_time
FROM pg_stat_replication r JOIN pg_stat_activity a USING (pid)
WHERE a.wait_event = 'walsender-reply-drained'));
			if ($acked eq 't')
			{
				$walsender = $ws;
				last;
			}
			$primary->safe_psql('postgres',
				"SELECT injection_points_wakeup('walsender-reply-drained')");
			$skipped++;
			$primary->poll_query_until(
				'postgres', qq(
SELECT NOT EXISTS (
  SELECT 1 FROM pg_stat_replication r JOIN pg_stat_activity a USING (pid)
  WHERE r.pid = $ws AND a.wait_event = 'walsender-reply-drained'
    AND r.reply_time = '$reply_time' AND r.replay_lsn < '$lsn'::pg_lsn))
			) or die "the walsender never moved past a held reply";
		}

		note "let the walsender go past $skipped replies";

		$standby->stop('fast');
		is( $primary->safe_psql(
				'postgres',
				"SELECT wait_event FROM pg_stat_activity WHERE pid = $pid"),
			'SyncRep',
			"the commit still waits before $stop_func");
		is( $primary->safe_psql('postgres', "SELECT $stop_func($walsender)"),
			't',
			"$stop_func signals the walsender");

		check_released($committer, $pid, $name);

		$primary->safe_psql('postgres',
			"SELECT injection_points_detach('walsender-reply-drained')");
	}
}

done_testing();
