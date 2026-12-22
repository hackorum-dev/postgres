
# Copyright (c) 2026, PostgreSQL Global Development Group
#
# Pages whose line pointer array is longer than the per-page work arrays that
# code sizes by MaxHeapTuplesPerPage or MaxIndexTuplesPerPage, or whose items
# run past the end of the page, must be reported as corrupted.  The page
# header checks accept both, and such pages used to make that code write past
# its arrays, or copy memory from beyond the page into it.
use strict;
use warnings FATAL => 'all';
use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

my $primary = PostgreSQL::Test::Cluster->new('primary');
# The pages are rewritten behind the server's back.
$primary->init(allows_streaming => 1, extra => ['--no-data-checksums']);
# No full-page images: one replayed over a corrupted page would undo the
# corruption before the record under test is replayed.
$primary->append_conf(
	'postgresql.conf', q{
autovacuum = off
full_page_writes = off
});
$primary->start;

my $blcksz = $primary->safe_psql('postgres', 'SHOW block_size');
# MaxHeapTuplesPerPage and MaxIndexTuplesPerPage: a 24-byte page header, and
# per item a line pointer of 4 bytes plus a maxaligned tuple header of 24
# bytes on heap pages, or at least 16 bytes on index pages.
my $heap_max = int(($blcksz - 24) / (24 + 4));
my $index_max = int(($blcksz - 24) / (16 + 4));
# Line pointers and the SP-GiST tuple state are bitfields, laid out from the
# low bits on little-endian machines and from the high bits on big-endian ones.
my $big_endian = pack('L', 1) eq pack('N', 1);

# Pad the line pointer array of a block to $nlp entries, or to as many as fit
# if $nlp is undefined, keeping the existing ones.  The new ones copy the first
# line pointer, or are LP_DEAD.  pd_lower, pd_upper and pd_special stay
# valid, so the page passes the page header checks.
sub set_line_pointers
{
	my ($node, $relpath, $blkno, $nlp, $kind) = @_;
	my $file = $node->data_dir . '/' . $relpath;
	open my $fh, '+<:raw', $file or die "could not open $file: $!";
	sysseek($fh, $blkno * $blcksz, 0) or die "seek failed";
	sysread($fh, my $page, $blcksz) == $blcksz or die "short read";
	my ($lower, $upper) = unpack('x12 S S', $page);
	my $have = ($lower - 24) / 4;
	$nlp //= int(($upper - 24) / 4);
	die "page too full" unless 24 + 4 * $nlp <= $upper;
	my $first = substr($page, 24, 4);
	my $dead = pack('L', 3 << 15);    # lp_flags = LP_DEAD, no storage

	for my $i ($have .. $nlp - 1)
	{
		substr($page, 24 + 4 * $i, 4) = $kind eq 'dead' ? $dead : $first;
	}
	substr($page, 12, 2) = pack('S', 24 + 4 * $nlp);
	sysseek($fh, $blkno * $blcksz, 0) or die "seek failed";
	syswrite($fh, $page) == $blcksz or die "short write";
	close $fh;
}

# Make the first line pointer of block 0 claim $len bytes, so that the item
# runs past the end of the page.
sub set_first_item_length
{
	my ($node, $relpath, $len) = @_;
	my $file = $node->data_dir . '/' . $relpath;
	open my $fh, '+<:raw', $file or die "could not open $file: $!";
	sysread($fh, my $page, $blcksz) == $blcksz or die "short read";
	my $lp = unpack('L', substr($page, 24, 4));
	$lp =
	  $big_endian ? ($lp & ~0x7fff) | $len : ($lp & 0x1ffff) | ($len << 17);
	substr($page, 24, 4) = pack('L', $lp);
	sysseek($fh, 0, 0) or die "seek failed";
	syswrite($fh, $page) == $blcksz or die "short write";
	close $fh;
}

# Turn the first tuple of an SP-GiST page into a placeholder.
sub set_first_tuple_placeholder
{
	my ($node, $relpath, $blkno) = @_;
	my $file = $node->data_dir . '/' . $relpath;
	open my $fh, '+<:raw', $file or die "could not open $file: $!";
	sysseek($fh, $blkno * $blcksz, 0) or die "seek failed";
	sysread($fh, my $page, $blcksz) == $blcksz or die "short read";
	my $lp = unpack('L', substr($page, 24, 4));
	my $off = $big_endian ? $lp >> 17 : $lp & 0x7fff;
	my $state = unpack('L', substr($page, $off, 4));
	# tupstate = SPGIST_PLACEHOLDER
	$state = $big_endian ? $state | (3 << 30) : $state | 3;
	substr($page, $off, 4) = pack('L', $state);
	sysseek($fh, $blkno * $blcksz, 0) or die "seek failed";
	syswrite($fh, $page) == $blcksz or die "short write";
	close $fh;
}

# The first block at or after $from that holds line pointers.
sub first_used_block
{
	my ($node, $relpath, $from) = @_;
	my $file = $node->data_dir . '/' . $relpath;
	open my $fh, '<:raw', $file or die "could not open $file: $!";
	for (my $blkno = $from;; $blkno++)
	{
		sysseek($fh, $blkno * $blcksz, 0) or die "seek failed";
		sysread($fh, my $page, $blcksz) == $blcksz
		  or die "no used block in $file";
		return $blkno if unpack('x12 S', $page) > 24;
	}
}

sub relpath
{
	my ($node, $rel) = @_;
	return $node->safe_psql('postgres',
		"SELECT pg_relation_filepath('$rel')");
}

# Tables whose pages are corrupted on standbys only, where replaying the
# pruning of t_redo_count or t_redo_end, or the deletion of index entries
# from t_redo_index_i, must stop recovery with an error.
$primary->safe_psql(
	'postgres', q{
CREATE TABLE t_redo_count (a int); INSERT INTO t_redo_count VALUES (1), (2);
CREATE TABLE t_redo_end (a int); INSERT INTO t_redo_end VALUES (1), (2);
CREATE TABLE t_redo_index (a int);
INSERT INTO t_redo_index SELECT generate_series(1, 10);
CREATE INDEX t_redo_index_i ON t_redo_index (a);
});

$primary->backup('backup');
my %standby;
for my $name (qw(a b c))
{
	$standby{$name} = PostgreSQL::Test::Cluster->new("standby_$name");
	$standby{$name}->init_from_backup($primary, 'backup', has_streaming => 1);
	$standby{$name}->start;
}
$primary->safe_psql(
	'postgres', q{
DELETE FROM t_redo_count WHERE a = 2;
DELETE FROM t_redo_end WHERE a = 2;
DELETE FROM t_redo_index WHERE a <= 3;
});
$primary->wait_for_catchup($standby{$_}) for keys %standby;

my %relpath = map { $_ => relpath($primary, $_) } qw(t_redo_count t_redo_end
  t_redo_index_i);

$primary->stop;
$primary->start;

$_->stop for values %standby;
# One line pointer more than elsewhere, so that the items left after replay
# frees the deleted tuple's still overflow PageRepairFragmentation's array.
set_line_pointers($standby{a}, $relpath{t_redo_count}, 0, $heap_max + 2,
	'copy');
set_first_item_length($standby{b}, $relpath{t_redo_end}, 4000);
set_line_pointers($standby{c}, $relpath{t_redo_index_i}, 1, undef, 'copy');
$_->start for values %standby;

my ($ret, $stdout, $stderr);

# WAL replay on the standbys, which stops recovery: the primary's pages are
# intact, so it writes the records that the standbys replay on theirs.
my %offset = map { $_ => -s $standby{$_}->logfile } keys %standby;
$primary->safe_psql('postgres', 'VACUUM t_redo_count');
$standby{a}->wait_for_log(
	qr/corrupted page pointers: lower = @{[24 + 4 * ($heap_max + 2)]}/,
	$offset{a});
pass('replaying pruning reports too many heap line pointers');
$primary->safe_psql('postgres', 'VACUUM t_redo_end');
$standby{b}
  ->wait_for_log(qr/corrupted line pointer: offset = \d+, size = 4000/,
	$offset{b});
pass('replaying pruning reports an item past the end of the page');
$primary->safe_psql('postgres', 'VACUUM t_redo_index');
$standby{c}
  ->wait_for_log(qr/corrupted page pointers: lower = \d+/, $offset{c});
pass('replaying index tuple deletion reports too many line pointers');

ok(!$primary->log_contains('was terminated by signal|PANIC'),
	'no backend crashed on the primary');
for my $name (sort keys %standby)
{
	ok( !$standby{$name}
		  ->log_contains('terminated by signal|stack-buffer-overflow'),
		"no process crashed on standby $name");
	# Recovery stopped at the corrupted page, so the standby is down.
	$standby{$name}->stop('immediate', fail_ok => 1);
}
$primary->stop;
done_testing();
