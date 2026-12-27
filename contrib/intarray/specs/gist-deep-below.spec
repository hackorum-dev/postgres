# Predicate locks in gist below a widened downlink
#
# With gist__int_ops(numranges = 2), a downlink can leave a gap that a key
# below it covers.  An insert into the gap widens the downlink but nothing
# below it, so the parent's locks must be copied all the way down.
#
# The pad makes index tuples about 470 bytes, so a few hundred rows give a
# three-level tree.  Row g holds f(g) and f(g + 1), where f(g) = g, plus 190
# from g = 298 on.  f(g) is the largest value so far, so only the downlinks
# to the previous row cover it, and gistchoose() never breaks a tie at
# random.
#
# With 8kB pages, the root's downlink to block 29, {13,297,488,489}, leaves
# 298..487 open, but block 29's downlink to leaf 35, {13,17,243,489}, covers
# them.  Inserting {14,310} widens the root's downlink but not block 29's.
# Then an insert of 298 or 299 writes only leaf 35.
setup
{
  CREATE EXTENSION intarray;
  CREATE EXTENSION pageinspect;
  CREATE TABLE gist_deep_tbl (a int[], pad int[]);
  CREATE INDEX gist_deep_idx ON gist_deep_tbl
    USING gist (a gist__int_ops(numranges = 2), pad gist__int_ops(numranges = 100));
  CREATE FUNCTION pad() RETURNS int[] IMMUTABLE
    RETURN (SELECT array_agg(2 * k) FROM generate_series(1, 100) k);
  INSERT INTO gist_deep_tbl
  SELECT array[g + 190 * (g > 297)::int, g + 1 + 190 * (g + 1 > 297)::int], pad()
  FROM generate_series(1, 298) g ORDER BY g;
}

teardown
{
  DROP TABLE gist_deep_tbl;
  DROP FUNCTION pad();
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
step r1	{ SELECT count(*) FROM gist_deep_tbl WHERE a && ARRAY[298]; }
step w1	{ INSERT INTO gist_deep_tbl VALUES (ARRAY[299], pad()); }
step c1	{ COMMIT; }

session s2
setup
{
  BEGIN ISOLATION LEVEL SERIALIZABLE;
  SET enable_seqscan = off;
  SET enable_bitmapscan = off;
}
step r2	{ SELECT count(*) FROM gist_deep_tbl WHERE a && ARRAY[299]; }
step w2	{ INSERT INTO gist_deep_tbl VALUES (ARRAY[298], pad()); }
step c2	{ COMMIT; }

# Not serializable.  shape shows the root's downlinks, so a different tree
# fails the test instead of passing without testing anything.
session s3
step widen	{ INSERT INTO gist_deep_tbl VALUES (ARRAY[14, 310], pad()); }
step shape	{ SELECT ctid, split_part(split_part(keys, '=("', 2), chr(125), 1) || chr(125) AS a
		  FROM gist_page_items(get_raw_page('gist_deep_idx', 0), 'gist_deep_idx'); }

permutation r1 r2 widen shape w1 w2 c1 c2
