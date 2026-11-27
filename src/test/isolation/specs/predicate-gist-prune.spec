# Predicate locking in a multi-level gist index, when a scan prunes a subtree
#
# A serializable scan that prunes a subtree locks only the internal page where
# it stopped.  Inserts into the subtree must still conflict with it, including
# those that find the downlink already widened.
#
# A buffering build with a low fillfactor gives a three-level index, so the
# locks have to pass down through two levels.

setup
{
  create table gist_prune_tbl (id int, span int4range);
  insert into gist_prune_tbl
    select g, int4range(g * 10, g * 10 + 5) from generate_series(1, 2000) g;
  create index gist_prune_idx on gist_prune_tbl using gist (span)
    with (fillfactor = 10, buffering = on);
}

teardown
{
  drop table gist_prune_tbl;
}

session s1
setup
{
  begin isolation level serializable;
  set enable_seqscan = off;
  set enable_bitmapscan = off;
}
step r1_hi	{ select count(*) from gist_prune_tbl
			  where span && '[50000, 50005)'::int4range; }
step w1_hi	{ insert into gist_prune_tbl values (5001, '[50000, 50005)'); }
step c1		{ commit; }

session s2
setup
{
  begin isolation level serializable;
  set enable_seqscan = off;
  set enable_bitmapscan = off;
}
step r2_hi	{ select count(*) from gist_prune_tbl
			  where span && '[50000, 50005)'::int4range; }
step w2_hi	{ insert into gist_prune_tbl values (5002, '[50000, 50005)'); }
step c2		{ commit; }

# Both scans prune the same subtree, then both insert into it.
permutation r1_hi r2_hi w1_hi w2_hi c1 c2
