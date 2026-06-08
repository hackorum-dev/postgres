-- Reproducer for commit "Free mergejoin clause and pathkey lists of rejected paths"
--
-- The commit frees the clause and pathkey lists of a MergePath only when
-- add_path() or add_partial_path() rejects a new path of the rel it is
-- adding to: not when it displaces an old path from the pathlist, and not
-- for paths of other rels.  This shows why.
--
-- postgres_fdw gets the local join path for EPQ rechecks of a pushed-down
-- join from GetExistingLocalJoinPath(), which returns a shallow copy of a
-- path in the joinrel's pathlist, sharing those lists.  If add_path() freed
-- them when it discards the original path, the copy would be left pointing
-- to freed memory, and building the EPQ plan from it would fail.  Part 1
-- is a path displaced from the joinrel's pathlist.  Part 2 is a path
-- borrowed from another rel: create_ordered_paths() passes an already
-- sorted path of the joinrel to add_path() for the ordered rel, which
-- rejects it.
--
-- Run it on a build of this commit:
--
--   psql -X -f reproducers/05-epq-join-path-lists.sql
--
-- It requires a superuser and the postgres_fdw extension.  It creates a
-- postgres_fdw server repro_05_epq_loopback, connecting back to the current
-- database through the first unix_socket_directories entry, and its
-- tables in schema repro_05_epq.  Both are dropped and recreated on each run.
--
-- Results:
--
--   build                              part 1      part 2
--   parent commit                      plan        plan
--   freeing the lists of all           ERROR (1)   server crash (SIGSEGV)
--     discarded paths
--     - with assertions                TRAP (2)    TRAP (2), if run on its own
--   this commit without the            plan        server crash; TRAP (2)
--     parent_rel check                             with assertions
--   this commit, with and              plan        plan
--     without assertions
--
--   (1) ERROR:  outer pathkeys do not match mergeclauses
--   (2) TRAP: failed Assert("ptr == NULL || nodeTag(ptr) == type"),
--       File: "nodes.h", Line: 175
--
-- Keeping the lists of displaced paths costs a little memory.  Planning
-- memory in kB with the queries of reproducers 04 and 05, when the lists of
-- all discarded paths are freed and with this commit, measured on builds
-- without assertions (meson buildtype=debugoptimized); the plans are the
-- same on both builds:
--
--                                    used                    allocated
--                             all paths  this commit     all paths  this commit
--   04, correlated semijoin      158435  159302 (+0.5%)     164129  164129
--   05, star join                 50897   52625 (+3.4%)      57985   57985

\set ON_ERROR_STOP on
SET client_min_messages = warning;
DROP SERVER IF EXISTS repro_05_epq_loopback CASCADE;
DROP SCHEMA IF EXISTS repro_05_epq CASCADE;
CREATE SCHEMA repro_05_epq;
SET search_path = repro_05_epq;

CREATE EXTENSION IF NOT EXISTS postgres_fdw;

DO $$
BEGIN
    EXECUTE format('CREATE SERVER repro_05_epq_loopback FOREIGN DATA WRAPPER postgres_fdw
                    OPTIONS (dbname %L, host %L, port %L)',
                   current_database(),
                   trim(split_part(current_setting('unix_socket_directories'), ',', 1)),
                   current_setting('port'));
END
$$;
CREATE USER MAPPING FOR CURRENT_USER SERVER repro_05_epq_loopback;

-- Part 1: displaced path.  FOR UPDATE makes postgres_fdw build an EPQ path
-- for the foreign join ft1 FULL JOIN ft2, a copy of the Merge Full Join
-- path.  That path is then displaced from the joinrel's pathlist, so its
-- lists must not be freed.
CREATE TABLE t1 (a int, b int);
CREATE TABLE t2 (a int, b int);
CREATE TABLE loc (a int);
INSERT INTO t1 SELECT i, i FROM generate_series(1, 1000) i;
INSERT INTO t2 SELECT i, i FROM generate_series(1, 1000) i;
INSERT INTO loc VALUES (50);
ANALYZE t1, t2, loc;

CREATE FOREIGN TABLE ft1 (a int, b int) SERVER repro_05_epq_loopback
    OPTIONS (schema_name 'repro_05_epq', table_name 't1',
             use_remote_estimate 'true');
CREATE FOREIGN TABLE ft2 (a int, b int) SERVER repro_05_epq_loopback
    OPTIONS (schema_name 'repro_05_epq', table_name 't2',
             use_remote_estimate 'true');

-- Part 2: borrowed path.  ORDER BY uses a btree opfamily that postgres_fdw
-- does not ship, so there is no sorted foreign join path, and the Merge
-- Join path, which is sorted by "<<<", stays in the joinrel's pathlist.
-- It is also the source of the EPQ path's copy.  create_ordered_paths()
-- passes it to add_path() for the ordered rel, where a Sort on top of the
-- cheaper Foreign Scan beats it, so add_path() rejects it.  It is not a
-- path of the ordered rel, so its lists must not be freed either.
CREATE OPERATOR <<< (LEFTARG = int4, RIGHTARG = int4, FUNCTION = int4lt);
CREATE OPERATOR FAMILY my_int4_ops USING btree;
CREATE OPERATOR CLASS my_int4_ops FOR TYPE int4 USING btree FAMILY my_int4_ops AS
    OPERATOR 1 <<<, OPERATOR 2 <=, OPERATOR 3 =, OPERATOR 4 >=, OPERATOR 5 >,
    FUNCTION 1 btint4cmp(int4, int4);

CREATE TABLE t3 (a int, b int);
CREATE TABLE t4 (a int, b int);
INSERT INTO t3 SELECT i, i FROM generate_series(1, 100) i;
INSERT INTO t4 SELECT i, i FROM generate_series(1, 100) i;
ANALYZE t3, t4;

CREATE FOREIGN TABLE ft3 (a int, b int) SERVER repro_05_epq_loopback
    OPTIONS (schema_name 'repro_05_epq', table_name 't3');
CREATE FOREIGN TABLE ft4 (a int, b int) SERVER repro_05_epq_loopback
    OPTIONS (schema_name 'repro_05_epq', table_name 't4');
ANALYZE ft3, ft4;

-- keep going if the first query fails
\set ON_ERROR_STOP off

-- Part 1.  This commit:
--
--   LockRows
--     ->  Nested Loop
--           ->  Seq Scan on loc
--                 Filter: (a = 50)
--           ->  Foreign Scan
--                 Relations: (ft1) FULL JOIN (ft2)
--                 ->  Merge Full Join
--                       Merge Cond: (ft1.a = ft2.a)
--                       ->  Foreign Scan on ft1
--                       ->  Materialize
--                             ->  Foreign Scan on ft2
EXPLAIN (COSTS OFF)
SELECT * FROM loc, (ft1 FULL JOIN ft2 ON ft1.a = ft2.a)
 WHERE loc.a = 50 FOR UPDATE OF loc;

-- Part 2.  This commit:
--
--   LockRows
--     ->  Sort
--           Sort Key: ft3.a USING <<<
--           ->  Foreign Scan
--                 Relations: (ft3) INNER JOIN (ft4)
--                 ->  Merge Join
--                       Merge Cond: (ft3.a = ft4.a)
--                       ->  Sort
--                             Sort Key: ft3.a USING <<<
--                             ->  Foreign Scan on ft3
--                       ->  Sort
--                             Sort Key: ft4.a USING <<<
--                             ->  Foreign Scan on ft4
SET enable_hashjoin = off;
SET enable_nestloop = off;

EXPLAIN (COSTS OFF)
SELECT ft3.a FROM ft3 JOIN ft4 ON ft3.a = ft4.a
 ORDER BY ft3.a USING <<< FOR UPDATE;
