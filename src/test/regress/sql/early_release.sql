--
-- Nodes that run only once release their working memory as soon as they
-- have returned their last tuple; nodes that may be rescanned keep it.
-- Each query reads pg_backend_memory_contexts in a later UNION ALL branch,
-- after the node in the first branch has finished.
--
SET max_parallel_workers_per_gather = 0;
CREATE TEMP TABLE er_t AS
  SELECT g AS a, md5(g::text) AS pad FROM generate_series(1, 20000) g;
ANALYZE er_t;

-- Sort: freed after its last tuple
EXPLAIN (COSTS OFF)
SELECT count(*) FROM (SELECT a FROM er_t ORDER BY pad OFFSET 0) s
UNION ALL
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'TupleSort main';
SELECT count(*) FROM (SELECT a FROM er_t ORDER BY pad OFFSET 0) s
UNION ALL
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'TupleSort main';

-- Hash join: hash table freed after the last joined row
SET enable_mergejoin = off;
SET enable_nestloop = off;
EXPLAIN (COSTS OFF)
SELECT count(*) FROM er_t x JOIN er_t y USING (a)
UNION ALL
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'HashTableContext';
SELECT count(*) FROM er_t x JOIN er_t y USING (a)
UNION ALL
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'HashTableContext';

-- ... but not inside a correlated subplan, which is rescanned for each row
EXPLAIN (COSTS OFF)
SELECT (SELECT count(*) FROM er_t x JOIN er_t y USING (a) WHERE x.a > o.n)
  FROM generate_series(15000, 15001) o(n)
UNION ALL
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'HashTableContext';
SELECT (SELECT count(*) FROM er_t x JOIN er_t y USING (a) WHERE x.a > o.n)
  FROM generate_series(15000, 15001) o(n)
UNION ALL
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'HashTableContext';
-- ... nor on the inner side of a nested loop (here a parameterized LATERAL)
RESET enable_nestloop;
EXPLAIN (COSTS OFF)
SELECT count(*) FROM generate_series(1, 2) v(i),
  LATERAL (SELECT count(*) FROM er_t x JOIN er_t y USING (a) WHERE x.a > v.i * 10000) l
UNION ALL
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'HashTableContext';
SELECT count(*) FROM generate_series(1, 2) v(i),
  LATERAL (SELECT count(*) FROM er_t x JOIN er_t y USING (a) WHERE x.a > v.i * 10000) l
UNION ALL
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'HashTableContext';
-- A node that may be rescanned keeps its hash table, so the input of the
-- table runs only once; had it been released, a rescan would run it again.
CREATE FUNCTION er_input_loops(query text) RETURNS SETOF text
LANGUAGE plpgsql AS
$$
DECLARE
  ln text;
BEGIN
  FOR ln IN EXECUTE 'EXPLAIN (ANALYZE, COSTS OFF, SUMMARY OFF, TIMING OFF, BUFFERS OFF) ' || query
  LOOP
    IF ln ~ 'Seq Scan on er_t y' THEN
      RETURN NEXT substring(ln FROM 'loops=\d+');
    END IF;
  END LOOP;
END;
$$;
SET enable_nestloop = off;
-- ... so its input runs once: a correlated subplan whose hash join does not
-- depend on the parameter
EXPLAIN (COSTS OFF)
SELECT (SELECT count(*) FROM er_t x JOIN er_t y USING (a) WHERE o.n > 0)
  FROM generate_series(1, 2) o(n);
SELECT er_input_loops($q$
SELECT (SELECT count(*) FROM er_t x JOIN er_t y USING (a) WHERE o.n > 0)
  FROM generate_series(1, 2) o(n)
$q$);
RESET enable_nestloop;
-- ... the inner side of a nested loop, the parameter only above the hash join
EXPLAIN (COSTS OFF)
SELECT count(*) FROM generate_series(1, 2) v(i),
  LATERAL (SELECT count(*) FROM er_t x JOIN er_t y USING (a) WHERE v.i > 0) l;
SELECT er_input_loops($q$
SELECT count(*) FROM generate_series(1, 2) v(i),
  LATERAL (SELECT count(*) FROM er_t x JOIN er_t y USING (a) WHERE v.i > 0) l
$q$);
-- ... and a hashed aggregate in a correlated subplan
SET enable_sort = off;
EXPLAIN (COSTS OFF)
SELECT (SELECT count(*) FROM (SELECT y.a FROM er_t y GROUP BY y.a) g WHERE o.n > 0)
  FROM generate_series(1, 2) o(n);
SELECT er_input_loops($q$
SELECT (SELECT count(*) FROM (SELECT y.a FROM er_t y GROUP BY y.a) g WHERE o.n > 0)
  FROM generate_series(1, 2) o(n)
$q$);
RESET enable_sort;
RESET enable_mergejoin;

-- Hashed aggregate: hash tables emptied after the last group
SET enable_sort = off;
EXPLAIN (COSTS OFF)
SELECT count(*) FROM (SELECT pad, count(*) FROM er_t GROUP BY pad) s
UNION ALL
SELECT (sum(total_bytes) < 65536)::int FROM pg_backend_memory_contexts
  WHERE name IN ('HashAgg meta context', 'HashAgg hashed tuples');
SELECT count(*) FROM (SELECT pad, count(*) FROM er_t GROUP BY pad) s
UNION ALL
SELECT (sum(total_bytes) < 65536)::int FROM pg_backend_memory_contexts
  WHERE name IN ('HashAgg meta context', 'HashAgg hashed tuples');
RESET enable_sort;

-- Cursors: a NO SCROLL cursor's sort is freed once fully read; a SCROLL
-- cursor's sort is kept, since it can be read again backwards
BEGIN;
DECLARE c NO SCROLL CURSOR FOR SELECT a FROM er_t ORDER BY pad;
MOVE ALL IN c;
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'TupleSort main';
DECLARE s SCROLL CURSOR FOR SELECT a FROM er_t ORDER BY pad;
MOVE ALL IN s;
SELECT count(*) FROM pg_backend_memory_contexts WHERE name = 'TupleSort main';
FETCH BACKWARD 1 FROM s;
COMMIT;

DROP FUNCTION er_input_loops(text);
DROP TABLE er_t;
RESET max_parallel_workers_per_gather;
