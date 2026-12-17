# Write skew across commands that rewrite a table under their own XID
#
# t1 and t2 each read the table the other one inserts into, so at most one of
# them may commit.  t1 can only notice that t2 inserted into "a" from the xmin
# of t2's row, which REPACK (CONCURRENTLY) and the rewriting forms of ALTER
# TABLE replace with their own XID.

setup
{
  CREATE TABLE a (id int PRIMARY KEY);
  CREATE TABLE b (id int PRIMARY KEY);
  CREATE TABLE c (id int PRIMARY KEY);
}

teardown
{
  DROP TABLE a, b, c;
}

session t1
step t1_begin	{ BEGIN ISOLATION LEVEL SERIALIZABLE; SELECT count(*) AS b FROM b; }
step t1_ro	{ BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY; SELECT count(*) AS b FROM b; }
step t1_rr	{ BEGIN ISOLATION LEVEL REPEATABLE READ; SELECT count(*) AS b FROM b; }
step t1_reada	{ SELECT count(*) AS a FROM a; }
step t1_readc	{ SELECT count(*) AS c FROM c; }
step t1_insb	{ INSERT INTO b VALUES (1); }
step t1_commit	{ COMMIT; }

session t2
step t2_begin	{ BEGIN ISOLATION LEVEL SERIALIZABLE; SELECT count(*) AS b FROM b; }
step t2_insa	{ INSERT INTO a VALUES (1); }
step t2_commit	{ COMMIT; }

session s3
step repack_conc	{ REPACK (CONCURRENTLY) a; }
step repack	{ REPACK a; }
step alter	{ ALTER TABLE a ALTER COLUMN id TYPE bigint; }
step rc_begin	{ BEGIN; INSERT INTO c VALUES (1); }
step ser_begin	{ BEGIN ISOLATION LEVEL SERIALIZABLE; }
step s3_insb	{ INSERT INTO b VALUES (2); }
step s3_commit	{ COMMIT; }
step s3_abort	{ ROLLBACK; }
step check	{ SELECT (SELECT count(*) FROM a) AS a, (SELECT count(*) FROM b) AS b; }

# No rewrite, and one that preserves xmin.
permutation t1_begin t2_begin t2_insa t2_commit t1_reada t1_insb t1_commit check
permutation t1_begin t2_begin t2_insa t2_commit repack t1_reada t1_insb t1_commit check

# Rewrites that don't.
permutation t1_begin t2_begin t2_insa t2_commit repack_conc t1_reada t1_insb t1_commit check
permutation t1_begin t2_begin t2_insa t2_commit alter t1_reada t1_insb t1_commit check

# The rewriting transaction is itself serializable.
permutation t1_begin t2_begin t2_insa t2_commit ser_begin alter s3_commit t1_reada t1_insb t1_commit check

# t1's conflict in comes before its conflict out.
permutation t1_begin t2_begin t2_insa t2_commit repack_conc t1_insb t1_reada t1_commit check

# A rewrite that was rolled back leaves the original xmins in place.
permutation t1_begin t2_begin t2_insa t2_commit rc_begin alter s3_abort t1_reada t1_insb t1_commit check

# Transactions that start after the rewrite, or that don't read the table, are
# not affected, nor is REPEATABLE READ.
permutation t2_begin t2_insa t2_commit repack_conc t1_begin t1_reada t1_insb t1_commit check
permutation t1_begin t2_begin t2_insa t2_commit repack_conc t1_readc t1_commit check
permutation t1_rr t2_begin t2_insa t2_commit repack_conc t1_reada t1_insb t1_commit check

# Read-only anomaly: t1 sees the insert into "b" by s3, which t2 did not see,
# but not t2's insert into "a".  With and without a rewrite.
permutation t2_begin ser_begin s3_insb s3_commit t1_ro t2_insa t2_commit t1_reada t1_commit check
permutation t2_begin ser_begin s3_insb s3_commit t1_ro t2_insa t2_commit repack_conc t1_reada t1_commit check

# A read-only transaction without such a conflict is not affected.
permutation t2_begin t1_ro t2_insa t2_commit repack_conc t1_reada t1_commit check

# While the rewriting transaction is in progress, its XID in another table
# does no harm.
permutation t2_begin t2_insa t2_commit rc_begin alter t1_begin t1_readc t1_insb t1_commit s3_commit check
