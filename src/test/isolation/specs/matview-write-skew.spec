# Test write skew with a materialized view.
#
# Most permutations use two serializable transactions: one that refreshes a
# materialized view containing a summary of some order information, and
# one that looks at the materialized view while doing writes on its
# parent relation.  Any overlap between these transactions should cause a
# serialization failure.
#
# The last permutations test instead that a refresh in READ COMMITTED mode
# sees the changes committed while it was waiting for a lock, and that one
# in REPEATABLE READ mode does not.

setup
{
  CREATE TABLE orders (date date, item text, num int);
  INSERT INTO orders VALUES ('2022-04-01', 'apple', 10), ('2022-04-01', 'banana', 20);

  CREATE MATERIALIZED VIEW order_summary AS
    SELECT date, item, sum(num) FROM orders GROUP BY date, item;
  CREATE UNIQUE INDEX ON order_summary(date, item);
  -- Create a diff between the summary table and the parent orders.
  INSERT INTO orders VALUES ('2022-04-02', 'apple', 20);

  CREATE TABLE parted (a int) PARTITION BY LIST (a);
  CREATE TABLE parted1 PARTITION OF parted FOR VALUES IN (1);
  CREATE TABLE parted2 PARTITION OF parted FOR VALUES IN (2);
  INSERT INTO parted VALUES (1), (2);
  CREATE MATERIALIZED VIEW parted_mv AS SELECT * FROM parted;
}

teardown
{
  DROP MATERIALIZED VIEW order_summary;
  DROP TABLE orders;
  DROP MATERIALIZED VIEW parted_mv;
  DROP TABLE parted;
  DROP TABLE IF EXISTS parted1;
}

session s1
step s1_begin  { BEGIN ISOLATION LEVEL SERIALIZABLE; }
step s1_begin_rc { BEGIN ISOLATION LEVEL READ COMMITTED; }
step s1_begin_rr { BEGIN ISOLATION LEVEL REPEATABLE READ; }
step s1_refresh { REFRESH MATERIALIZED VIEW CONCURRENTLY order_summary; }
step s1_read    { SELECT * FROM order_summary; }
step s1_commit  { COMMIT; }
step s1_refresh_parted { REFRESH MATERIALIZED VIEW parted_mv; }
step s1_read_parted { SELECT * FROM parted_mv; }

session s2
step s2_begin  { BEGIN ISOLATION LEVEL SERIALIZABLE; }
step s2_read   { SELECT max(date) FROM order_summary; }
step s2_insert { INSERT INTO orders VALUES ('2022-04-02', 'orange', 15); }
step s2_truncate { TRUNCATE orders; }
step s2_update { UPDATE orders SET num = num + 1; }
step s2_commit { COMMIT; }
step s2_read_parted { SELECT * FROM parted_mv; }
step s2_insert_parted1 { INSERT INTO parted1 VALUES (1); }
step s2_rewrite_parted1 { TRUNCATE parted1; INSERT INTO parted1 VALUES (1); }

session s3
step s3_begin  { BEGIN; }
step s3_read   { SELECT * FROM parted; }
step s3_commit { COMMIT; }

session s4
step s4_detach { ALTER TABLE parted DETACH PARTITION parted1 CONCURRENTLY; }

# refresh -> read -> write
permutation "s1_begin" "s2_begin" "s1_refresh" "s2_read" "s2_insert" "s1_commit" "s2_commit"
permutation "s1_begin" "s2_begin" "s1_refresh" "s2_read" "s2_update" "s1_commit" "s2_commit"
# read -> refresh -> write
permutation "s1_begin" "s2_begin" "s2_read" "s1_refresh" "s2_insert" "s1_commit" "s2_commit"
permutation "s1_begin" "s2_begin" "s2_read" "s1_refresh" "s2_update" "s1_commit" "s2_commit"
# read -> write -> refresh
permutation "s1_begin" "s2_begin" "s2_read" "s2_insert" "s1_refresh" "s1_commit" "s2_commit"
permutation "s1_begin" "s2_begin" "s2_read" "s2_update" "s1_refresh" "s1_commit" "s2_commit"
# refresh -> write -> read
permutation "s1_begin" "s2_begin" "s1_refresh" "s2_insert" "s2_read" "s1_commit" "s2_commit"
permutation "s1_begin" "s2_begin" "s1_refresh" "s2_update" "s2_read" "s1_commit" "s2_commit"

# In READ COMMITTED mode, a refresh that waits for a lock must see the changes
# committed during the wait.
permutation "s1_begin_rc" "s2_begin" "s2_truncate" "s2_insert" "s1_refresh" "s2_commit" "s1_read" "s1_commit"

# Likewise, it must not scan a partition detached during the wait.
permutation "s2_begin" "s2_read_parted" "s3_begin" "s3_read" "s1_refresh_parted" "s4_detach" "s2_insert_parted1" "s2_commit" "s1_read_parted" "s3_commit"

# Partitions are locked only during planning.  A refresh that waits there must
# also see the changes committed during the wait.
permutation "s2_begin" "s2_rewrite_parted1" "s1_refresh_parted" "s2_commit" "s1_read_parted"

# In REPEATABLE READ mode, the refresh keeps using the transaction snapshot.
permutation "s1_begin_rr" "s1_read_parted" "s2_begin" "s2_read_parted" "s2_insert_parted1" "s1_refresh_parted" "s2_commit" "s1_read_parted" "s1_commit"
