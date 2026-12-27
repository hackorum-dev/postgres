# Predicate locks in gist when an internal page splits wider
#
# With gist__int_ops(numranges = 2), when an internal page splits, one
# half's key can cover values the old downlink did not, and a child below it
# may cover them already.  Then an insert of such a value writes neither the
# root nor the half, and a scan for it locked only the root.
#
# The pad and the rows work as in gist-deep-below.spec.  With 8kB pages, 313
# rows make a root whose downlinks, to blocks 19, 20 and 29, all leave
# 298..487 open.  Inserting 504 widens nothing, but splits leaf 36 and then
# block 29.  The new block 38 gets the downlink {13,17,105,504}, and its
# child 37 covers 289..504.  Then an insert of 400 or 450 writes only block
# 37.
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
  FROM generate_series(1, 313) g ORDER BY g;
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
step r1	{ SELECT count(*) FROM gist_deep_tbl WHERE a && ARRAY[400]; }
step w1	{ INSERT INTO gist_deep_tbl VALUES (ARRAY[450], pad()); }
step c1	{ COMMIT; }

session s2
setup
{
  BEGIN ISOLATION LEVEL SERIALIZABLE;
  SET enable_seqscan = off;
  SET enable_bitmapscan = off;
}
step r2	{ SELECT count(*) FROM gist_deep_tbl WHERE a && ARRAY[450]; }
step w2	{ INSERT INTO gist_deep_tbl VALUES (ARRAY[400], pad()); }
step c2	{ COMMIT; }

# Not serializable.  shape shows the root's downlinks, so a different tree
# fails the test instead of passing without testing anything.
session s3
step split	{ INSERT INTO gist_deep_tbl VALUES (ARRAY[504], pad()); }
step shape	{ SELECT ctid, split_part(split_part(keys, '=("', 2), chr(125), 1) || chr(125) AS a
		  FROM gist_page_items(get_raw_page('gist_deep_idx', 0), 'gist_deep_idx'); }

permutation r1 r2 split shape w1 w2 c1 c2
