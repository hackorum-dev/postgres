-- Reproducer for commit "Reuse RestrictInfos translated for partitionwise child joins"
--
-- try_partitionwise_join() translates the restrictlist of each pair of parent
-- relations into a restrictlist for each pair of child relations, and
-- build_child_join_rel() translates the joininfo list of the parent join
-- relation.  A parent RestrictInfo is shared by all the joins using it, so
-- the same clause was translated over and over for the same child relations,
-- each time producing an identical copy (with its own cached selectivity and
-- cost estimates, computed again).
--
-- Remember the translated RestrictInfos in a hash table, keyed by the parent
-- RestrictInfo and the child relids of the AppendRelInfos the translation
-- uses, and reuse them for all child joins needing the same translation.
--
-- Query: 6 hash-partitioned tables (1000 partitions each) joined on the
-- partition key, with enable_partitionwise_join = on.
--
-- This is a larger variant of 36-reuse-child-restrictinfos.sql, which uses 8
-- partitions per table, to show how the savings scale with the number of
-- partitions.
--
-- Run it on a build of the parent commit and of this commit, and compare the
-- reported planning memory:
--
--   psql -X -f reproducers/36-reuse-child-restrictinfos-1000.sql
--
-- The tables are created in schema repro_36_1000, which is dropped and
-- recreated on each run.  plan_md5 is a hash of the plan, to show the plan is
-- the same on both builds.
--
-- Creating the tables locks about 18000 objects (partitions, indexes and row
-- types) in a single transaction, and dropping them about 24000.  The lock
-- table is too small for that with the default settings ("out of shared
-- memory"), so set max_locks_per_transaction = 256 and restart the server
-- before running this.  Planning takes about 8 seconds (4 seconds with this
-- commit), and as much memory as reported below.
--
-- Planning memory in kB, measured on builds without assertions
-- (meson buildtype=debugoptimized):
--
--                    used  allocated
--   parent commit 1350676    1359667
--   this commit    633144     639795   (-53.1% used)

\set ON_ERROR_STOP on
SET client_min_messages = warning;
DROP SCHEMA IF EXISTS repro_36_1000 CASCADE;
CREATE SCHEMA repro_36_1000;
SET search_path = repro_36_1000;

-- Six tables p1 .. p6 (10000 rows each), hash-partitioned on column k into
-- 1000 partitions, with an index on k.
DO $$
BEGIN
    FOR i IN 1..6 LOOP
        EXECUTE format('CREATE TABLE p%s (k int, v int) PARTITION BY HASH (k)', i);
        FOR j IN 0..999 LOOP
            EXECUTE format('CREATE TABLE p%s_%s PARTITION OF p%s '
                           'FOR VALUES WITH (MODULUS 1000, REMAINDER %s)', i, j, i, j);
        END LOOP;
        EXECUTE format('INSERT INTO p%s SELECT g, g FROM generate_series(1, 10000) g', i);
        EXECUTE format('CREATE INDEX ON p%s (k)', i);
        EXECUTE format('ANALYZE p%s', i);
    END LOOP;
END
$$;

SET enable_partitionwise_join = on;

SET join_collapse_limit = 16;
SET from_collapse_limit = 16;
SET geqo = off;

-- Plan the query and return the planning memory reported by EXPLAIN (MEMORY),
-- along with a hash of the plan (to check the plan did not change).
CREATE FUNCTION pg_temp.planning_memory(query text,
                                        OUT memory_used_kb bigint,
                                        OUT memory_allocated_kb bigint,
                                        OUT plan_md5 text)
LANGUAGE plpgsql AS $fn$
DECLARE
    plan json;
BEGIN
    EXECUTE 'EXPLAIN (MEMORY, COSTS OFF, FORMAT JSON) ' || query INTO plan;
    memory_used_kb := (plan->0->'Planning'->>'Memory Used')::bigint;
    memory_allocated_kb := (plan->0->'Planning'->>'Memory Allocated')::bigint;
    plan_md5 := md5((plan->0->'Plan')::text);
END
$fn$;

SELECT * FROM pg_temp.planning_memory($q$
SELECT *
  FROM p1
  JOIN p2 ON p1.k = p2.k
  JOIN p3 ON p2.k = p3.k
  JOIN p4 ON p3.k = p4.k
  JOIN p5 ON p4.k = p5.k
  JOIN p6 ON p5.k = p6.k
$q$);
