-- Reproducer for commit "Free outerkeys and merge_pathkeys in sort_inner_and_outer"
--
-- sort_inner_and_outer() freed the outer sort keys only when the list was
-- not also used as the join's output pathkeys, and never freed the output
-- pathkeys.  But create_mergejoin_path() copies all the lists it gets, so
-- neither list is referenced by the path.  build_join_pathkeys() returns
-- the outer sort keys unchanged when they are all useful for the join rel,
-- which is the case whenever the merge key is shared with relations
-- outside the join, e.g. when many tables are joined on the same column.
--
-- Query: 10 tables joined on the same column, so all the join clauses
-- belong to a single equivalence class.
--
-- Run it on a build of the parent commit and of this commit, and compare
-- the reported planning memory:
--
--   psql -X -f reproducers/27-free-sort-inner-outer-keys.sql
--
-- The tables are created in schema repro_27, which is dropped and
-- recreated on each run.  plan_md5 is a hash of the plan, to show the
-- plan is the same on both builds.
--
-- Planning memory in kB, measured on builds without assertions
-- (meson buildtype=debugoptimized):
--
--                    used  allocated
--   parent commit    8558      16448
--   this commit      4621       8256   (-46.0% used)

\set ON_ERROR_STOP on
SET client_min_messages = warning;
DROP SCHEMA IF EXISTS repro_27 CASCADE;
CREATE SCHEMA repro_27;
SET search_path = repro_27;

-- Ten tables t1 .. t10 (1000 rows each), with an index on column a.
DO $$
BEGIN
    FOR i IN 1..10 LOOP
        EXECUTE format('CREATE TABLE t%s (a int, b int)', i);
        EXECUTE format('INSERT INTO t%s SELECT g, g FROM generate_series(1, 1000) g', i);
        EXECUTE format('CREATE INDEX ON t%s (a)', i);
    END LOOP;
END
$$;
ANALYZE t1, t2, t3, t4, t5, t6, t7, t8, t9, t10;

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
  FROM t1
  JOIN t2 ON t1.a = t2.a
  JOIN t3 ON t2.a = t3.a
  JOIN t4 ON t3.a = t4.a
  JOIN t5 ON t4.a = t5.a
  JOIN t6 ON t5.a = t6.a
  JOIN t7 ON t6.a = t7.a
  JOIN t8 ON t7.a = t8.a
  JOIN t9 ON t8.a = t9.a
  JOIN t10 ON t9.a = t10.a
$q$);
