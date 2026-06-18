-- Reproducer for commit "Free unused Material and Memoize paths in match_unsorted_outer"
--
-- match_unsorted_outer() creates a MemoizePath for each combination of outer
-- path and parameterized inner path, and a MaterialPath for the cheapest
-- inner path, but most of the nestloop paths using them are rejected by
-- add_path().  The commit makes add_path() and try_nestloop_path() report
-- whether the path was accepted, and frees the Memoize/Material paths that
-- did not end up in any accepted path.  The correlated semijoin produces
-- many parameterized paths, and thus many Memoize paths.
--
-- Query: semijoin of a table against a 13-way join (14 relations),
-- correlated with the outer query.
--
-- Run it on a build of the parent commit and of this commit, and compare
-- the reported planning memory:
--
--   psql -X -f reproducers/08-nestloop-material-memoize-paths.sql
--
-- The tables are created in schema repro_08, which is dropped and
-- recreated on each run.  plan_md5 is a hash of the plan, to show the
-- plan is the same on both builds.
--
-- Planning memory in kB, measured on builds without assertions
-- (meson buildtype=debugoptimized):
--
--                    used  allocated
--   parent commit  154309     155937
--   this commit     87547      90401   (-43.3% used)

\set ON_ERROR_STOP on
SET client_min_messages = warning;
DROP SCHEMA IF EXISTS repro_08 CASCADE;
CREATE SCHEMA repro_08;
SET search_path = repro_08;

-- Outer table a, and a semijoin against b joined to 12 dimension tables,
-- correlated with the outer query on b.x = a.x.  All tables have 1000 rows
-- and an index on every column, so the semijoin's inner side gets
-- parameterized join paths (parameterized by a) for every subset of
-- relations containing b.
CREATE TABLE a (x int, y int);
INSERT INTO a SELECT g, g FROM generate_series(1, 1000) g;
CREATE INDEX ON a (x);
CREATE INDEX ON a (y);

DO $$
BEGIN
    EXECUTE 'CREATE TABLE b (x int, ' ||
        (SELECT string_agg(format('c%s int', i), ', ')
           FROM generate_series(1, 12) i) || ')';
    EXECUTE 'INSERT INTO b SELECT g, ' ||
        (SELECT string_agg('g', ', ') FROM generate_series(1, 12) i) ||
        ' FROM generate_series(1, 1000) g';
    EXECUTE 'CREATE INDEX ON b (x)';

    FOR i IN 1..12 LOOP
        EXECUTE format('CREATE INDEX ON b (c%s)', i);
        EXECUTE format('CREATE TABLE d%s (k int, v int)', i);
        EXECUTE format('INSERT INTO d%s SELECT g, g FROM generate_series(1, 1000) g', i);
        EXECUTE format('CREATE INDEX ON d%s (k)', i);
        EXECUTE format('CREATE INDEX ON d%s (v)', i);
    END LOOP;
END
$$;
ANALYZE a, b, d1, d2, d3, d4, d5, d6, d7, d8, d9, d10, d11, d12;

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
  FROM a
 WHERE EXISTS (SELECT 1
                 FROM b
                 JOIN d1 ON b.c1 = d1.k
                 JOIN d2 ON b.c2 = d2.k
                 JOIN d3 ON b.c3 = d3.k
                 JOIN d4 ON b.c4 = d4.k
                 JOIN d5 ON b.c5 = d5.k
                 JOIN d6 ON b.c6 = d6.k
                 JOIN d7 ON b.c7 = d7.k
                 JOIN d8 ON b.c8 = d8.k
                 JOIN d9 ON b.c9 = d9.k
                 JOIN d10 ON b.c10 = d10.k
                 JOIN d11 ON b.c11 = d11.k
                 JOIN d12 ON b.c12 = d12.k
                WHERE b.x = a.x)
$q$);
