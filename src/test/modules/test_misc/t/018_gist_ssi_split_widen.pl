# Copyright (c) 2026, PostgreSQL Global Development Group

# Test that predicate locks on a GiST index stay in force when a page split
# widens a downlink while the parent changes under the split.
#
# With intarray's gist__int_ops, a half's key can cover values the whole
# page's key did not.  An internal key {a,b,c,d} means [a,b] and [c,d].  A
# scan for such a value locks only the parent, so the split must copy the
# parent's locks to that half.  These tests pause a split where its parent
# can change, and check that write skew is still caught.

use strict;
use warnings FATAL => 'all';

use PostgreSQL::Test::Cluster;
use PostgreSQL::Test::Utils;
use Test::More;

plan skip_all => 'Injection points not supported by this build'
  unless $ENV{enable_injection_points} eq 'yes';

my $node = PostgreSQL::Test::Cluster->new('node');
$node->init();
$node->start();

plan skip_all => 'Extension injection_points not installed'
  unless $node->check_extension('injection_points');

$node->safe_psql('postgres',
		'CREATE EXTENSION injection_points; CREATE EXTENSION intarray; '
	  . 'CREATE EXTENSION pageinspect;');

# The block number and key column a of each downlink on an index page, one
# per line.
sub downlinks
{
	my ($index, $blkno) = @_;
	return $node->safe_psql(
		'postgres', qq[
SELECT string_agg((ctid::text::point)[0] || ' '
                  || split_part(split_part(keys, '=("', 2), '}', 1) || '}',
                  E'\n' ORDER BY itemoffset)
FROM gist_page_items(get_raw_page('$index', $blkno), '$index');
]);
}

# These rows make the same tree as in
# contrib/intarray/specs/gist-split-widen.spec.  Inserting 5504 splits the
# first leaf, and the right half's downlink becomes {5420,10676,15741,16089},
# covering 6000 and 9000.
$node->safe_psql(
	'postgres', q[
CREATE TABLE gist_split_tbl (a int[]);
CREATE INDEX gist_split_idx ON gist_split_tbl
  USING gist (a gist__int_ops(numranges = 2));
INSERT INTO gist_split_tbl
SELECT array[v] FROM unnest(ARRAY[
  16036, 10663, 10617, 15766, 10641, 10633, 16047, 15725, 16095, 16041,
  5483, 15803, 15732, 5420, 5483, 15730, 15770, 5487, 10646, 15748, 5458,
  15755, 16094, 5455, 16040, 15785, 5459, 15746, 5425, 16089, 16091, 5485,
  10666, 10676, 16042, 10644, 5437, 5521, 15750, 5474, 16044, 16077,
  10624, 15747, 10620, 16029, 16013, 16038, 5493, 10643, 15746, 15761,
  10591, 15748, 15757, 10632, 5488, 15779, 16044, 5442, 15747, 16060,
  5424, 16077, 16047, 5474, 10645, 10628, 5418, 10586, 15763, 10641,
  15749, 16034, 10634, 15742, 16027, 5459, 10629, 15778, 5501, 16059,
  16015, 5489, 15724, 15742, 10632, 16058, 16029, 10628, 15744, 5449,
  5463, 10625, 5466, 15743, 16053, 15779, 15800, 16049, 16032, 10673,
  10630, 16060, 16038, 5499, 5426, 5461, 16078, 10619, 15740, 5473, 16096,
  10645, 10635, 10612, 15698, 5475, 16060, 15735, 10592, 16051, 10640,
  16047, 10607, 10661, 16072, 5474, 15754, 16030, 16034, 16038, 15750,
  5441, 16056, 5492, 10620, 5498, 15740, 10654, 16053, 16057, 16035, 5472,
  10663, 10614, 10662, 5471, 16060, 5426, 15728, 5461, 5513, 16056, 10676,
  10638, 10660, 16013, 10636, 15749, 5434, 10637, 16052, 10657, 16061,
  15748, 5489, 15699, 10625, 10645, 5436, 5451, 15767, 5436, 5429, 15753,
  15741, 15758, 5464, 5445, 15763, 15745, 10664, 16047, 16026, 15732,
  10590, 5517, 5508, 5518, 5519, 5504, 5502, 5519, 5514, 5516, 5512, 5512,
  5516, 5510, 5502, 5504, 5512, 5511, 5502, 5507, 5517, 5519, 5520, 5518,
  5508, 5520, 5510, 10586, 5519, 5502, 5513, 5505, 5508, 5514, 5509, 5502,
  5503, 5518, 5503, 10590, 5519, 5503, 5520, 5507, 5510, 5512, 5515, 5513,
  10586, 5512, 5502, 5503, 5519, 5512, 5512, 5502, 5514, 10589, 5503,
  10587, 5504, 5507, 5509, 5512, 10586, 5517, 5521, 5503, 5506, 5511,
  5516, 5512, 5512, 5513, 10587, 5517, 5505, 5518, 10586, 10589, 5512,
  10586, 5521, 10586, 10589, 5517, 5510, 10586, 5520, 5512, 5517, 5510,
  5521
]) WITH ORDINALITY AS u(v, o) ORDER BY o;
]);

# Two serializable sessions each read one of two values that no downlink to
# a leaf covers.
sub start_readers
{
	my ($table, @values) = @_;
	my @s;
	foreach my $v (@values)
	{
		my $s = $node->background_psql('postgres', on_error_stop => 0);
		$s->query_safe(
			qq[
BEGIN ISOLATION LEVEL SERIALIZABLE;
SET enable_seqscan = off;
SET enable_bitmapscan = off;
SELECT count(*) FROM $table WHERE a && ARRAY[$v];
]);
		push @s, $s;
	}
	return @s;
}

# Each reader inserts the other's value, into the bridged half.  No serial
# order allows both to commit.
sub check_write_skew
{
	my ($s1, $s2, $table, $v1, $v2, $name) = @_;

	$s1->query_safe("INSERT INTO $table (a) VALUES (ARRAY[$v2])");
	$s2->query_safe("INSERT INTO $table (a) VALUES (ARRAY[$v1])");
	$s1->query_safe('COMMIT');
	$s2->query('COMMIT');
	like(
		$s2->{stderr},
		qr/could not serialize access/,
		"$name: second commit fails");
	$s1->quit;
	$s2->quit;
}

############################################################################
note('Test: another backend widens the old downlink during the split');

# The split pauses before locking the parent.  A second insert widens the
# old downlink to {0,0,5420,16089}, covering the whole right half, copies the
# parent's locks to the left half only, and pauses.  (5510 makes the first
# downlink its only best choice.)  The split must still give the right half
# the locks.  The readers insert while the second insert is paused, since
# its retry might copy the locks to the right half itself.
{
	my ($s1, $s2) = start_readers('gist_split_tbl', 6000, 9000);

	my $split = $node->background_psql('postgres');
	$split->query_safe(
		q[
SELECT injection_points_set_local();
SELECT injection_points_attach('gist-finish-split-before-parent-lock', 'wait');
]);
	$split->query_until(
		qr/splitting/, q[
\echo splitting
INSERT INTO gist_split_tbl VALUES (ARRAY[5504]);
]);
	$node->wait_for_event('client backend',
		'gist-finish-split-before-parent-lock');

	my $widen = $node->background_psql('postgres');
	$widen->query_safe(
		q[
SELECT injection_points_set_local();
SELECT injection_points_attach('gist-insert-descend', 'wait');
]);
	$widen->query_until(
		qr/widening/, q[
\echo widening
INSERT INTO gist_split_tbl VALUES (ARRAY[0, 5510]);
]);
	$node->wait_for_event('client backend', 'gist-insert-descend');
	is( downlinks('gist_split_idx', 0),
		"1 {0,0,5420,16089}\n2 {5418,5501,10591,16096}",
		'root while both pause');

	$node->safe_psql('postgres',
		"SELECT injection_points_wakeup('gist-finish-split-before-parent-lock')"
	);
	$split->query_safe('SELECT 1');
	$split->quit;
	is( downlinks('gist_split_idx', 0),
		"2 {5418,5501,10591,16096}\n1 {5442,5519,10586,16061}\n"
		  . "3 {5420,10676,15741,16089}",
		'root after the split');

	check_write_skew($s1, $s2, 'gist_split_tbl', 6000, 9000,
		'widened during split');

	$node->safe_psql(
		'postgres', q[
SELECT injection_points_detach('gist-insert-descend');
SELECT injection_points_wakeup('gist-insert-descend');
]);
	$widen->query_safe('SELECT 1');
	$widen->quit;
}

############################################################################
note('Test: a three-way split moves the old downlink to a new parent');

# When a leaf splits three ways, the downlinks to its halves go into the
# parent one at a time.  If one of them splits the parent and the old
# downlink moves right, scans may lock the new parent before the split gets
# there.  The halves still to be linked must get those locks.
#
# The pad makes index tuples about 470 bytes, so an internal page holds 17
# downlinks.  Only leaf tuples carry b, so one row with a long b fills most
# of a leaf.  Row g holds f(g) and f(g + 1) with f increasing, so
# gistchoose() never breaks a tie at random.  f(g) is g up to 291, then
# rises in steps of 20 to 411 at g = 297, jumps to 511, rises in steps of 4
# to 539 at g = 305, and in steps of 1 after that.  No row holds 412 to 510.
#
# With 8kB pages, 310 rows make a root with three downlinks.  The last points
# to block 29, which is full.  Its last downlink, to leaf 36, is
# {13,291,539,545}, leaving 292..538 open.
$node->safe_psql(
	'postgres', q[
CREATE FUNCTION pad() RETURNS int[] IMMUTABLE
  RETURN (SELECT array_agg(2 * k) FROM generate_series(1, 100) k);
CREATE FUNCTION f(g int) RETURNS int IMMUTABLE
  RETURN CASE WHEN g <= 291 THEN g
              WHEN g <= 297 THEN 20 * g - 5529
              WHEN g <= 305 THEN 4 * g - 681
              ELSE g + 234 END;
CREATE TABLE gist_3way_tbl (a int[], pad int[], b text);
CREATE INDEX gist_3way_idx ON gist_3way_tbl
  USING gist (a gist__int_ops(numranges = 2),
              pad gist__int_ops(numranges = 100))
  INCLUDE (b);
INSERT INTO gist_3way_tbl
SELECT array[f(g), f(g + 1)], pad() FROM generate_series(1, 310) g ORDER BY g;
]);

# Inserting {289,542} with 5000 bytes of incompressible b splits leaf 36
# three ways.  The middle half, block 37, gets the key {13,15,289,542},
# covering 412..510.  Linking the last half splits block 29, and the old
# downlink to leaf 36 moves to the new block 39.  The root's downlink to 39,
# {13,291,411,545}, covers 412..510, but none of 39's own downlinks do.  The
# split pauses after releasing block 29 and before locking block 39.
# Readers that come now lock block 39, and the split must copy their locks
# to block 37 before linking it.
{
	my $split = $node->background_psql('postgres');
	$split->query_safe(
		q[
SELECT injection_points_set_local();
SELECT injection_points_attach('gist-find-parent-move-right', 'wait');
]);
	$split->query_until(
		qr/splitting/, q[
\echo splitting
INSERT INTO gist_3way_tbl VALUES (ARRAY[289, 542], pad(),
  (SELECT left(string_agg(md5(k::text), ''), 5000)
   FROM generate_series(1, 200) k));
]);
	$node->wait_for_event('client backend', 'gist-find-parent-move-right');

	# The downlinks to the halves of leaf 36, out of block 39's.
	my $halves = sub {
		join("\n", grep { /^3[678] / } split /\n/, shift);
	};

	is( downlinks('gist_3way_idx', 0),
		"19 {1,13,17,83}\n20 {59,149,231,241}\n"
		  . "29 {151,221,287,411}\n39 {13,291,411,545}",
		'root while the split pauses');
	is( $halves->(downlinks('gist_3way_idx', 39)),
		"38 {541,541,542,545}\n36 {13,291,539,545}",
		'new parent while the split pauses');

	my ($s1, $s2) = start_readers('gist_3way_tbl', 450, 480);

	$node->safe_psql('postgres',
		"SELECT injection_points_wakeup('gist-find-parent-move-right')");
	$split->query_safe('SELECT 1');
	$split->quit;
	is( $halves->(downlinks('gist_3way_idx', 39)),
		"38 {541,541,542,545}\n36 {15,291,539,541}\n37 {13,15,289,542}",
		'new parent after the split');

	check_write_skew($s1, $s2, 'gist_3way_tbl', 450, 480,
		'old downlink moved during three-way split');
}

############################################################################
note('Test: the old downlink moves before a five-way split links its middle');

# A split links its halves from right to left, the last two together.  If
# an earlier one splits the parent and the old downlink moves right, every
# half still to be linked must get the new parent's locks, not only the last
# two.
#
# This uses the same pad and b as the three-way test.  f(g) is g up to 126
# and then rises in steps of 80 from 246, so no row holds 127 to 245.
#
# With 8kB pages, 183 rows make a root with two downlinks.  The second points
# to block 20, which has room for one more downlink.  Its last downlink, to
# leaf 21, is {13,17,2166,4806}, leaving 18..2165 open.
$node->safe_psql(
	'postgres', q[
CREATE FUNCTION gist_keys(idx text, blk int) RETURNS text
  RETURN (SELECT string_agg(
            CASE WHEN o.flags @> '{leaf}' THEN ''
                 ELSE (i.ctid::text::point)[0] || ':' END ||
            substring(i.keys from '=\("?(\{[^}]*\})'), ' '
            ORDER BY i.itemoffset)
          FROM gist_page_opaque_info(get_raw_page(idx, blk)) o,
               gist_page_items(get_raw_page(idx, blk), idx::regclass) i);
CREATE FUNCTION f5(g int) RETURNS int IMMUTABLE
  RETURN CASE WHEN g <= 126 THEN g ELSE 80 * g - 9914 END;
CREATE TABLE gist_5way_tbl (a int[], pad int[], b text);
CREATE INDEX gist_5way_idx ON gist_5way_tbl
  USING gist (a gist__int_ops(numranges = 2),
              pad gist__int_ops(numranges = 100))
  INCLUDE (b);
INSERT INTO gist_5way_tbl
SELECT array[f5(g), f5(g + 1)], pad() FROM generate_series(1, 183) g ORDER BY g;
]);

# Show the keys on a page of gist_5way_idx, with the child block of each
# downlink, so that a different tree fails here instead of testing nothing.
sub gist_5way_keys
{
	my ($blk) = @_;
	return $node->safe_psql('postgres',
		"SELECT gist_keys('gist_5way_idx', $blk)");
}

is( gist_5way_keys(0),
	'19:{1,113,406,1206} 20:{3,406,1206,4806}',
	'five-way: root before the split');
is( $node->safe_psql(
		'postgres', q[
SELECT count(*), max(p.upper - p.lower),
       max(substring(gist_keys('gist_5way_idx', 20) from '[0-9:{,}]*$'))
FROM gist_page_items(get_raw_page('gist_5way_idx', 20), 'gist_5way_idx'),
     page_header(get_raw_page('gist_5way_idx', 20)) p]),
	'16|536|21:{13,17,2166,4806}',
	'five-way: block 20 has room for one downlink');
is( gist_5way_keys(21),
	'{4166,4246} {4086,4166} {2246,2326} {13,14} {2166,2246} {14,15} '
	  . '{15,16} {16,17} {4246,4326} {4326,4406} {4406,4486} {4486,4566} '
	  . '{4566,4646} {4646,4726} {4726,4806}',
	'five-way: leaf 21 before the split');

# Inserting {13,2166,4806} with 6900 bytes of b splits leaf 21 five ways,
# into blocks 21 to 25.  The middle one, block 23, gets the key
# {13,2166,4806,4806}, covering 127..245.  Linking block 25 fills block 20,
# and linking block 24 splits it.  The old downlink to leaf 21 moves to the
# new block 26, whose downlink in the root, {13,406,2006,4806}, covers
# 127..245.  The split pauses after releasing block 20 and before locking
# block 26.  Readers that come now lock block 26, and the split must copy
# their locks to block 23 before linking it.  (Blocks 21 and 22 go in last,
# and get checked again anyway.)
{
	my $split = $node->background_psql('postgres');
	$split->query_safe(
		q[
SELECT injection_points_set_local();
SELECT injection_points_attach('gist-find-parent-move-right', 'wait');
]);
	$split->query_until(
		qr/splitting/, q[
\echo splitting
INSERT INTO gist_5way_tbl VALUES (ARRAY[13, 2166, 4806], pad(),
  (SELECT left(string_agg(md5(k::text), ''), 6900)
   FROM generate_series(1, 250) k));
]);
	$node->wait_for_event('client backend', 'gist-find-parent-move-right');

	is( gist_5way_keys(0),
		'19:{1,113,406,1206} 20:{3,83,1206,2006} 26:{13,406,2006,4806}',
		'five-way: root while the split waits');
	is( gist_5way_keys(26),
		'12:{113,113,114,121} 9:{83,83,84,93} 10:{93,93,94,103} '
		  . '13:{59,126,246,406} 2:{17,17,18,27} 24:{4086,4246,4326,4326} '
		  . '16:{2006,2166,2326,2806} 17:{2806,3366,3446,3446} '
		  . '18:{105,107,3446,4086} 25:{2166,2326,4326,4806} '
		  . '21:{13,17,2166,4806}',
		'five-way: block 26 while the split waits');

	my ($s1, $s2) = start_readers('gist_5way_tbl', 150, 200);

	$node->safe_psql(
		'postgres', q[
SELECT injection_points_detach('gist-find-parent-move-right');
SELECT injection_points_wakeup('gist-find-parent-move-right');
]);
	$split->query_safe('SELECT 1');
	$split->quit;

	is( join(' | ', map { gist_5way_keys($_) } 21 .. 26),
		'{15,16} {16,17} | {14,15} | {13,14} {13,2166,4806} | '
		  . '{4166,4246} {4246,4326} {4086,4166} | '
		  . '{4486,4566} {4566,4646} {4646,4726} {4726,4806} {4326,4406} '
		  . '{4406,4486} {2166,2246} {2246,2326} | '
		  . '12:{113,113,114,121} 9:{83,83,84,93} 10:{93,93,94,103} '
		  . '13:{59,126,246,406} 2:{17,17,18,27} 24:{4086,4246,4326,4326} '
		  . '16:{2006,2166,2326,2806} 17:{2806,3366,3446,3446} '
		  . '18:{105,107,3446,4086} 25:{2166,2326,4326,4806} '
		  . '23:{13,2166,4806,4806} 21:{15,16,17} 22:{14,15}',
		'five-way: blocks 21 to 26 after the split');

	check_write_skew($s1, $s2, 'gist_5way_tbl', 150, 200,
		'old downlink moved during five-way split');
}

############################################################################
note('Test: another backend narrows the downlink the split followed');

# An insert saves each downlink it follows and checks a split's halves
# against it.  If another backend splits the page a saved downlink points to,
# that downlink is replaced by a narrower one, and scans since then have
# judged that one.  A half that only the saved downlink covers must still get
# the parent's locks.
#
# The pad makes internal tuples about 1830 bytes, so an internal page holds
# four downlinks, and 500 bytes of incompressible b make a leaf hold three
# rows.  Each row shares more values with one downlink on its path than any
# other, so gistchoose() never breaks a tie at random.
#
# With 8kB pages these rows make a root with two downlinks.  Block 6 holds
# the rows from 1000 to 4000.  The downlink to block 7, G, is
# {200,510,5000,5200}.  G is full, with downlinks to S (block 4: three rows
# from 300 and 460 to 510), a leaf holding {250,470,490}, P (block 2: three
# rows from 200 to 400), and F (block 3: the rows from 5000 to 5200).
$node->safe_psql(
	'postgres', q[
CREATE FUNCTION wide_pad() RETURNS int[] IMMUTABLE
  RETURN (SELECT array_agg(DISTINCT (k::bigint * 2654435761 % 2000000000)::int)
          FROM generate_series(1, 440) k);
CREATE FUNCTION wide_b() RETURNS text IMMUTABLE
  RETURN (SELECT left(string_agg(md5(k::text), ''), 500)
          FROM generate_series(1, 16) k);
CREATE TABLE gist_stale_tbl (a int[], pad int[], b text);
CREATE INDEX gist_stale_idx ON gist_stale_tbl
  USING gist (a gist__int_ops(numranges = 2),
              pad gist__int_ops(numranges = 250))
  INCLUDE (b);
INSERT INTO gist_stale_tbl
SELECT a::int[], wide_pad(), wide_b() FROM unnest(ARRAY[
  '{1000,2000}', '{2000,3000,4000}', '{240,280,320}', '{280,320,360}',
  '{320,5000,5100}', '{5000,5100,5200}', '{300,480,510}', '{300,460,480}',
  '{200,280,400}', '{250,470,490}', '{300,460,500}'
]) WITH ORDINALITY AS u(a, o) ORDER BY o;
]);

is( downlinks('gist_stale_idx', 0),
	"6 {1000,3000,4000,4000}\n7 {200,510,5000,5200}",
	'narrowed downlink: root before the splits');
is( downlinks('gist_stale_idx', 7),
	"4 {300,300,460,510}\n5 {250,470,490}\n2 {200,360,400,400}\n"
	  . "3 {320,320,5000,5200}",
	'narrowed downlink: G before the splits');

# Inserting {360,400,450} saves G's downlink, widens P's to
# {200,400,450,450}, and splits P.  One half gets the key {200,280,360,450},
# covering 401..449.  The split pauses before locking G.
#
# Inserting {470,510} then splits S and G.  G keeps the downlinks to P, S's
# halves and the small leaf, so the first insert finds P's downlink there
# without moving right, and keeps its saved copy.  F's downlink moves to
# block 10, and G's downlink in the root narrows to {200,400,450,510},
# leaving 401..449 open.
#
# Readers of 420 and 430 now lock only the root.  When the first insert
# resumes, linking P's halves splits G again, and block 11 gets P's halves
# under the key {200,320,360,450}.  The saved downlink covers block 11, but
# the root's doesn't, so the split must promote the root's locks.  The
# readers' inserts never write the root.
{
	my $split = $node->background_psql('postgres');
	$split->query_safe(
		q[
SELECT injection_points_set_local();
SELECT injection_points_attach('gist-finish-split-before-parent-lock', 'wait');
]);
	$split->query_until(
		qr/splitting/, q[
\echo splitting
INSERT INTO gist_stale_tbl VALUES (ARRAY[360, 400, 450], wide_pad(), wide_b());
]);
	$node->wait_for_event('client backend',
		'gist-finish-split-before-parent-lock');

	$node->safe_psql('postgres',
		'INSERT INTO gist_stale_tbl VALUES (ARRAY[470, 510], wide_pad(), wide_b())'
	);
	is( downlinks('gist_stale_idx', 0),
		"6 {1000,3000,4000,4000}\n7 {200,400,450,510}\n"
		  . "10 {320,320,5000,5200}",
		'narrowed downlink: root after the concurrent split of G');

	my ($s1, $s2) = start_readers('gist_stale_tbl', 420, 430);
	is( $node->safe_psql(
			'postgres', q[
SELECT array_agg(page ORDER BY page) FROM pg_locks
WHERE mode = 'SIReadLock' AND relation = 'gist_stale_idx'::regclass]),
		'{0,0}',
		'narrowed downlink: readers lock only the root');

	# The split of G passes the injection point again.
	$node->safe_psql(
		'postgres', q[
SELECT injection_points_detach('gist-finish-split-before-parent-lock');
SELECT injection_points_wakeup('gist-finish-split-before-parent-lock');
]);
	$split->query_safe('SELECT 1');
	$split->quit;
	is( downlinks('gist_stale_idx', 0),
		"6 {1000,3000,4000,4000}\n10 {320,320,5000,5200}\n"
		  . "7 {250,300,460,510}\n11 {200,320,360,450}",
		'narrowed downlink: root after the delayed split of G');

	check_write_skew($s1, $s2, 'gist_stale_tbl', 420, 430,
		'narrowed downlink');
}

done_testing();
