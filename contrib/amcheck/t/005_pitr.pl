# Copyright (c) 2021-2026, PostgreSQL Global Development Group

# Test that amcheck accepts the intermediate states of btree page deletion.
#
# Each case does some page deletions on the origin, finds an interesting point
# in the middle of a deletion in the WAL with pg_walinspect, recovers a replica
# to just before that point, and runs amcheck on the replica.
use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

# origin node: generate WAL records of interest.  Make a replication slot just
# so pg_walinspect will always have access to later WAL.
my $origin = PostgreSQL::Test::Cluster->new('origin');
$origin->init(has_archiving => 1, allows_streaming => 1);
$origin->append_conf('postgresql.conf', 'autovacuum = off');
$origin->start;
$origin->backup('my_backup');
$origin->safe_psql(
	'postgres', q{
CREATE EXTENSION amcheck;
CREATE EXTENSION pg_walinspect;
SELECT pg_create_physical_replication_slot('for_walinspect', true, false);
});

# Run the given SQL on the origin, and return the btree page deletion records
# it generated, as a list of [lsn, record type, description].  Force an
# XLogFlush() by dropping a permanent table, so that the XLogReader
# infrastructure can always see the records, even under
# synchronous_commit=off.
sub deletion_records
{
	my ($sql) = @_;

	my $start = $origin->safe_psql('postgres', 'SELECT pg_current_wal_lsn()');
	$origin->safe_psql(
		'postgres', qq{
SET synchronous_commit = off;
$sql;
CREATE TABLE XLogFlush ();
DROP TABLE XLogFlush;
});
	my $records = $origin->safe_psql(
		'postgres', qq{
SELECT start_lsn || '|' || record_type || '|' || coalesce(description, '')
  FROM pg_get_wal_records_info('$start', 'FFFFFFFF/FFFFFFFF')
 WHERE resource_manager = 'Btree'
   AND record_type IN ('MARK_PAGE_HALFDEAD', 'UNLINK_PAGE')
 ORDER BY start_lsn});
	return map { [ split /\|/, $_, 3 ] } split /\n/, $records;
}

# Return the LSN of the first UNLINK_PAGE record that directly follows a
# MARK_PAGE_HALFDEAD record of a multi-level deletion, that is, one with a
# valid top parent (InvalidBlockNumber is 4294967295), and for which $accept
# returns true given the UNLINK_PAGE record's description.
sub first_multilevel_unlink
{
	my ($accept, @records) = @_;

	for my $i (1 .. $#records)
	{
		my ($lsn, $type, $desc) = @{ $records[$i] };
		my (undef, $prev_type, $prev_desc) = @{ $records[ $i - 1 ] };

		return $lsn
		  if $type eq 'UNLINK_PAGE'
		  and $prev_type eq 'MARK_PAGE_HALFDEAD'
		  and $prev_desc =~ /topparent: (\d+)/
		  and $1 != 4294967295
		  and $accept->($desc);
	}
	return undef;
}

# Restore a replica from the origin's base backup, stopping recovery just
# before the record at $lsn.
sub pitr_replica
{
	my ($name, $lsn) = @_;

	my $replica = PostgreSQL::Test::Cluster->new($name);
	$replica->init_from_backup($origin, 'my_backup', has_restoring => 1);

	# Don't archive into the origin's archive, or the new timeline of one
	# replica would be followed by the next one.
	$replica->append_conf('postgresql.conf', 'archive_mode = off');
	$replica->append_conf('postgresql.conf', "recovery_target_lsn = '$lsn'");
	$replica->append_conf('postgresql.conf',
		'recovery_target_inclusive = off');
	$replica->append_conf('postgresql.conf',
		'recovery_target_action = promote');
	$replica->start;
	$replica->poll_query_until('postgres',
		"SELECT pg_is_in_recovery() = 'f';")
	  or die "Timed out while waiting for PITR promotion";
	return $replica;
}

# Run an amcheck function on the given node, and return its exit code and
# stderr.
sub run_amcheck
{
	my ($node, $call) = @_;
	my $stderr;

	my $rc = $node->psql(
		'postgres',
		"SET client_min_messages = 'debug1'; SELECT $call",
		stderr => \$stderr);
	print STDERR $stderr, "\n";
	return ($rc, $stderr);
}

# Case 1: a leaf page that is not the leftmost.  Create a table with each of 6
# PK values spanning 1/4 of a block, and delete the first four, so one index
# leaf is eligible for deletion.  Stop before VACUUM's last UNLINK_PAGE.
$origin->safe_psql(
	'postgres', q{
CREATE TABLE not_leftmost (c text STORAGE PLAIN);
INSERT INTO not_leftmost
  SELECT repeat(n::text, database_block_size / 4)
  FROM generate_series(1,6) t(n), pg_control_init();
ALTER TABLE not_leftmost ADD CONSTRAINT not_leftmost_pk PRIMARY KEY (c);
DELETE FROM not_leftmost WHERE c ~ '^[1-4]';
});
my @records =
  deletion_records('VACUUM (VERBOSE, INDEX_CLEANUP ON) not_leftmost');
my ($last_unlink) = map { $_->[0] }
  grep { $_->[1] eq 'UNLINK_PAGE' } reverse @records;
die "did not find UNLINK_PAGE record" unless $last_unlink;

# Cases 2 and 3: multi-level deletions.  Each index tuple takes about a third
# of a page, so the index is several levels deep even with few rows, and
# deleting the first half of them produces deletion chains of several heights.
$origin->safe_psql(
	'postgres', q{
CREATE TABLE multilevel (i int, t text);
CREATE INDEX multilevel_idx ON multilevel (t);
ALTER TABLE multilevel ALTER COLUMN t SET STORAGE EXTERNAL;
INSERT INTO multilevel
  SELECT i, repeat('1234567890', (database_block_size / 3 - 40) / 10)
  FROM generate_series(1,30) t(i), pg_control_init();
});
$origin->safe_psql('postgres', 'VACUUM (FULL TRUE) multilevel');
$origin->safe_psql('postgres', 'DELETE FROM multilevel WHERE i < 15');
@records = deletion_records('VACUUM multilevel');

# Case 2: stop after MARK_PAGE_HALFDEAD of a multi-level deletion, before its
# first UNLINK_PAGE.  The subtree is still linked to its siblings, but has no
# downlink in its parent.
my $multilevel_unlink = first_multilevel_unlink(sub { 1 }, @records);
die "did not find a multi-level MARK_PAGE_HALFDEAD -> UNLINK_PAGE pair"
  unless $multilevel_unlink;

# Case 3: like case 2, but in a deletion chain of at least three levels, so
# that the first UNLINK_PAGE removes a page at level 2 or above.  The left
# sibling link of the page to the right of the chain's level 1 page then
# points to the middle of the chain, rather than to its top parent.
my $midchain_unlink =
  first_multilevel_unlink(sub { $_[0] =~ /level: (\d+)/ && $1 >= 2 },
	@records);
die "did not find a deletion chain of three levels or more"
  unless $midchain_unlink;

$origin->stop;

# replica nodes: amcheck at the notable points in the WAL stream
my $replica = pitr_replica('not_leftmost', $last_unlink);
my ($rc, $stderr) =
  run_amcheck($replica, "bt_index_parent_check('not_leftmost_pk', true)");
is($rc, 0, "not_leftmost: bt_index_parent_check passes");
like(
	$stderr,
	qr/interrupted page deletion detected/,
	"not_leftmost: bt_index_parent_check detects the interrupted deletion");
($rc) = run_amcheck($replica, "bt_index_check('not_leftmost_pk', true)");
is($rc, 0, "not_leftmost: bt_index_check passes");
$replica->stop;

foreach my $case ([ 'multilevel', $multilevel_unlink ],
	[ 'midchain', $midchain_unlink ])
{
	my ($name, $lsn) = @$case;

	$replica = pitr_replica($name, $lsn);
	is($replica->safe_psql('postgres', 'SELECT count(*) FROM multilevel'),
		'16', "$name: rows intact at the interrupted deletion");
	($rc) = run_amcheck($replica,
		"bt_index_parent_check('multilevel_idx', true)");
	is($rc, 0,
		"$name: bt_index_parent_check passes at the interrupted deletion");
	$replica->safe_psql('postgres', 'VACUUM multilevel');
	($rc) = run_amcheck($replica,
		"bt_index_parent_check('multilevel_idx', true)");
	is($rc, 0, "$name: bt_index_parent_check passes after the healing VACUUM");
	$replica->stop;
}

done_testing();
