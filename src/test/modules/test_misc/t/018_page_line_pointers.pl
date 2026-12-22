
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
# Heap pages corrupted on the primary, one tuple each.
my @heap_cases = qw(ok sel vac idx pinned end);
$primary->safe_psql('postgres',
	"CREATE TABLE t_$_ (a int); INSERT INTO t_$_ VALUES (1)")
  for @heap_cases;
$primary->safe_psql('postgres',
	'INSERT INTO t_end VALUES (2); DELETE FROM t_end WHERE a = 2');
# Heap pages corrupted on a standby, where scans do not prune first.
# t_bitmap is large enough, with a low fillfactor, for its bitmap to go lossy
# under the smallest work_mem.
$primary->safe_psql(
	'postgres', q{
CREATE TABLE t_scan (a int); INSERT INTO t_scan VALUES (1);
CREATE TABLE t_bitmap (a int) WITH (fillfactor = 10);
INSERT INTO t_bitmap SELECT g FROM generate_series(1, 200000) g;
CREATE INDEX ON t_bitmap (a);
VACUUM t_bitmap;
});
# Index pages corrupted on the primary: for each access method, one index
# that is scanned and one that is vacuumed.  GIN keeps the scanned index's
# entry in its pending list, and the vacuumed one's in its entry tree.
my %index_cases = (
	btree => [ 'a', 'a = 1', 1 ],
	hash => [ 'a', 'a = 1', 1 ],
	gist => [ 'p', "p <@ box '((0,0),(2,2))'", 0 ],
	spgist => [ 'p', "p <@ box '((0,0),(2,2))'", 1 ],
	gin => [ 'r', "r @> '{1}'", 1 ]);
for my $am (sort keys %index_cases)
{
	my $col = $index_cases{$am}[0];
	for my $t ("ix_$am", "ix_${am}_vac")
	{
		my $with = $t eq 'ix_gin_vac' ? 'WITH (fastupdate = off)' : '';
		$primary->safe_psql(
			'postgres', qq{
CREATE TABLE $t (a int, p point, r int[]);
CREATE INDEX ${t}_i ON $t USING $am ($col) $with;
INSERT INTO $t VALUES (1, point(1, 1), '{1}');
});
	}
}
# An SP-GiST index large enough for its root to be an inner page.  VACUUM
# cleans up placeholders on inner pages too.
$primary->safe_psql(
	'postgres', q{
CREATE TABLE ix_spgist_inner (p point);
CREATE INDEX ix_spgist_inner_i ON ix_spgist_inner USING spgist (p);
INSERT INTO ix_spgist_inner
  SELECT point(g % 100, g / 100) FROM generate_series(1, 5000) g;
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
$relpath{$_} = relpath($primary, $_)
  for ((map { "t_$_" } @heap_cases), qw(t_scan t_bitmap));
$relpath{$_} = relpath($primary, $_)
  for ((map { ("ix_${_}_i", "ix_${_}_vac_i") } keys %index_cases),
	'ix_spgist_inner_i');

$primary->stop;
set_line_pointers($primary, $relpath{t_ok}, 0, $heap_max, 'copy');
set_line_pointers($primary, $relpath{"t_$_"}, 0, $heap_max + 1, 'copy')
  for qw(sel vac idx);
set_line_pointers($primary, $relpath{t_pinned}, 0, $heap_max + 1, 'dead');
set_first_item_length($primary, $relpath{t_end}, 4000);
for my $am (keys %index_cases)
{
	for my $t ("ix_${am}_i", "ix_${am}_vac_i")
	{
		my $blkno =
		  first_used_block($primary, $relpath{$t}, $index_cases{$am}[2]);
		set_line_pointers($primary, $relpath{$t}, $blkno, undef, 'copy');
	}
}
set_first_tuple_placeholder($primary, $relpath{ix_spgist_inner_i}, 1);
set_line_pointers($primary, $relpath{ix_spgist_inner_i}, 1, undef, 'copy');
$primary->start;

$_->stop for values %standby;
# One line pointer more than elsewhere, so that the items left after replay
# frees the deleted tuple's still overflow PageRepairFragmentation's array.
set_line_pointers($standby{a}, $relpath{t_redo_count}, 0, $heap_max + 2,
	'copy');
set_first_item_length($standby{b}, $relpath{t_redo_end}, 4000);
set_line_pointers($standby{c}, $relpath{t_redo_index_i}, 1, undef, 'copy');
set_line_pointers($standby{a}, $relpath{$_}, 0, $heap_max + 1, 'copy')
  for qw(t_scan t_bitmap);
$_->start for values %standby;

my ($ret, $stdout, $stderr);

# Heap pages on the primary.
my $heap_detail =
  qr/The page has @{[$heap_max + 1]} line pointers, more than the maximum of $heap_max/;
is($primary->safe_psql('postgres', 'SELECT count(*) FROM t_ok'),
	$heap_max, 'MaxHeapTuplesPerPage line pointers are accepted');
($ret, $stdout, $stderr) =
  $primary->psql('postgres', 'SELECT count(*) FROM t_sel');
like(
	$stderr,
	qr/relation "t_sel" contains corrupted page at block 0.*\n.*$heap_detail/,
	'sequential scan reports the heap page');
($ret, $stdout, $stderr) = $primary->psql('postgres', 'VACUUM t_vac');
like($stderr, $heap_detail, 'VACUUM reports the heap page');
($ret, $stdout, $stderr) =
  $primary->psql('postgres', 'CREATE INDEX ON t_idx (a)');
like($stderr, $heap_detail, 'CREATE INDEX reports the heap page');
# With the page pinned by another session, VACUUM cannot get a cleanup lock
# and takes the path that does not prune.  A TID scan pins the page without
# walking its line pointers.
my $pin = $primary->background_psql('postgres');
$pin->query_safe(
	q{BEGIN;
DECLARE c CURSOR FOR SELECT * FROM t_pinned WHERE ctid = '(0,1)';
FETCH 1 FROM c});
($ret, $stdout, $stderr) = $primary->psql('postgres', 'VACUUM t_pinned');
like($stderr, $heap_detail,
	'VACUUM without a cleanup lock reports the heap page');
$pin->query_safe('COMMIT');
$pin->quit;
# Pruning reports an item running past the end of the page before its
# critical section, so this is an ERROR, not a PANIC.
($ret, $stdout, $stderr) = $primary->psql('postgres', 'VACUUM t_end');
like(
	$stderr,
	qr/Line pointer 1 has offset \d+ and length 4000, which do not fit in the page/,
	'pruning reports an item past the end of the page');

# Heap pages on a standby.
($ret, $stdout, $stderr) =
  $standby{a}->psql('postgres', 'SELECT count(*) FROM t_scan');
like($stderr, $heap_detail,
	'sequential scan on a standby reports the heap page');
($ret, $stdout, $stderr) = $standby{a}->psql(
	'postgres', q{
SET enable_seqscan = off; SET enable_indexscan = off;
SET enable_indexonlyscan = off; SET work_mem = '64kB';
SELECT count(*) FROM t_bitmap WHERE a > 0});
like($stderr, $heap_detail,
	'lossy bitmap heap scan on a standby reports the heap page');

# Index pages on the primary.
my $index_detail =
  qr/The page has \d+ line pointers, more than the maximum of $index_max/;
for my $am (sort keys %index_cases)
{
	my ($col, $qual) = @{ $index_cases{$am} }[ 0, 1 ];
	my $bitmap = $am eq 'gin' ? 'on' : 'off';
	($ret, $stdout, $stderr) = $primary->psql(
		'postgres', qq{
SET enable_seqscan = off; SET enable_bitmapscan = $bitmap;
SELECT count(*) FROM ix_$am WHERE $qual});
	like(
		$stderr,
		qr/index "ix_${am}_i" contains corrupted page at block \d+.*\n.*$index_detail/,
		"$am index scan reports the index page");
	($ret, $stdout, $stderr) = $primary->psql('postgres',
		"DELETE FROM ix_${am}_vac; VACUUM ix_${am}_vac");
	like(
		$stderr,
		qr/index "ix_${am}_vac_i" contains corrupted page at block \d+/,
		"VACUUM reports the $am index page");
}
($ret, $stdout, $stderr) =
  $primary->psql('postgres', 'VACUUM ix_spgist_inner');
like(
	$stderr,
	qr/index "ix_spgist_inner_i" contains corrupted page at block 1/,
	'VACUUM reports the inner spgist index page');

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
