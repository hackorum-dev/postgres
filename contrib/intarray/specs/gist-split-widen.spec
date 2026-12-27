# Predicate locks in gist when a page split widens a downlink
#
# With gist__int_ops(numranges = 2), when a leaf splits, one half's key can
# cover values the whole page's key did not.  A scan for such a value locked
# only the parent, and a later insert of it goes below the new downlink
# without touching the parent.
#
# With 8kB pages these rows make a root with two downlinks,
# {5420,5521,10586,16089} and {5418,5501,10591,16096}, where {a,b,c,d} means
# [a,b] and [c,d].  Inserting 5504 splits the first leaf, and one half gets
# the downlink {5420,10676,15741,16089}.  No downlink covered 6000 or 9000
# before; now that one does.  Each row goes into the only leaf whose downlink
# covers it, so gistchoose() never breaks a tie at random.

setup
{
  CREATE EXTENSION intarray;
  CREATE EXTENSION pageinspect;
  CREATE TABLE gist_split_tbl (a int[]);
  CREATE INDEX gist_split_idx ON gist_split_tbl
    USING gist (a gist__int_ops(numranges = 2));
  INSERT INTO gist_split_tbl
  SELECT array[v] FROM unnest(ARRAY[
    16036, 10663, 10617, 15766, 10641, 10633, 16047, 15725, 16095,
    16041, 5483, 15803, 15732, 5420, 5483, 15730, 15770, 5487, 10646,
    15748, 5458, 15755, 16094, 5455, 16040, 15785, 5459, 15746, 5425,
    16089, 16091, 5485, 10666, 10676, 16042, 10644, 5437, 5521, 15750,
    5474, 16044, 16077, 10624, 15747, 10620, 16029, 16013, 16038, 5493,
    10643, 15746, 15761, 10591, 15748, 15757, 10632, 5488, 15779, 16044,
    5442, 15747, 16060, 5424, 16077, 16047, 5474, 10645, 10628, 5418,
    10586, 15763, 10641, 15749, 16034, 10634, 15742, 16027, 5459, 10629,
    15778, 5501, 16059, 16015, 5489, 15724, 15742, 10632, 16058, 16029,
    10628, 15744, 5449, 5463, 10625, 5466, 15743, 16053, 15779, 15800,
    16049, 16032, 10673, 10630, 16060, 16038, 5499, 5426, 5461, 16078,
    10619, 15740, 5473, 16096, 10645, 10635, 10612, 15698, 5475, 16060,
    15735, 10592, 16051, 10640, 16047, 10607, 10661, 16072, 5474, 15754,
    16030, 16034, 16038, 15750, 5441, 16056, 5492, 10620, 5498, 15740,
    10654, 16053, 16057, 16035, 5472, 10663, 10614, 10662, 5471, 16060,
    5426, 15728, 5461, 5513, 16056, 10676, 10638, 10660, 16013, 10636,
    15749, 5434, 10637, 16052, 10657, 16061, 15748, 5489, 15699, 10625,
    10645, 5436, 5451, 15767, 5436, 5429, 15753, 15741, 15758, 5464,
    5445, 15763, 15745, 10664, 16047, 16026, 15732, 10590, 5517, 5508,
    5518, 5519, 5504, 5502, 5519, 5514, 5516, 5512, 5512, 5516, 5510,
    5502, 5504, 5512, 5511, 5502, 5507, 5517, 5519, 5520, 5518, 5508,
    5520, 5510, 10586, 5519, 5502, 5513, 5505, 5508, 5514, 5509, 5502,
    5503, 5518, 5503, 10590, 5519, 5503, 5520, 5507, 5510, 5512, 5515,
    5513, 10586, 5512, 5502, 5503, 5519, 5512, 5512, 5502, 5514, 10589,
    5503, 10587, 5504, 5507, 5509, 5512, 10586, 5517, 5521, 5503, 5506,
    5511, 5516, 5512, 5512, 5513, 10587, 5517, 5505, 5518, 10586, 10589,
    5512, 10586, 5521, 10586, 10589, 5517, 5510, 10586, 5520, 5512,
    5517, 5510, 5521
  ]) WITH ORDINALITY AS u(v, o) ORDER BY o;
}

teardown
{
  DROP TABLE gist_split_tbl;
  DROP EXTENSION pageinspect;
  DROP EXTENSION intarray;
}

session s1
setup
{
  BEGIN ISOLATION LEVEL SERIALIZABLE;
  SET enable_seqscan = off;
  SET enable_bitmapscan = off;
}
step r1	{ SELECT count(*) FROM gist_split_tbl WHERE a && ARRAY[6000]; }
step w1	{ INSERT INTO gist_split_tbl VALUES (ARRAY[9000]); }
step c1	{ COMMIT; }

session s2
setup
{
  BEGIN ISOLATION LEVEL SERIALIZABLE;
  SET enable_seqscan = off;
  SET enable_bitmapscan = off;
}
step r2	{ SELECT count(*) FROM gist_split_tbl WHERE a && ARRAY[9000]; }
step w2	{ INSERT INTO gist_split_tbl VALUES (ARRAY[6000]); }
step c2	{ COMMIT; }

# Not serializable.  shape shows the root's downlinks, so a different tree
# fails the test instead of passing without a split.
session s3
step split	{ INSERT INTO gist_split_tbl VALUES (ARRAY[5504]); }
step shape	{ SELECT ctid, split_part(split_part(keys, '=("', 2), chr(125), 1) || chr(125) AS a
		  FROM gist_page_items(get_raw_page('gist_split_idx', 0), 'gist_split_idx'); }

# Each session reads a value no downlink covers and inserts the other's, so
# one of them must fail.  The split happens between the reads and the inserts.
permutation r1 r2 split shape w1 w2 c1 c2
