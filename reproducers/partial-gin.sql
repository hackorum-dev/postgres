-- Run with psql -X -f reproducers/partial-gin.sql on a pre-fix server.
-- On 3c777324f92: 4096 after CREATE, 65536 after VACUUM, 256 after ANALYZE.
\set ON_ERROR_STOP on

-- A temporary table ensures a serial build and no automatic VACUUM or ANALYZE.
CREATE TEMP TABLE gin_repro (id integer, keys integer[]);
INSERT INTO gin_repro
SELECT i, ARRAY[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]
FROM generate_series(1, 65536) AS g(i);
-- Sample the entire table so sampling noise cannot explain the difference.
ALTER TABLE gin_repro ALTER COLUMN id SET STATISTICS 1000;

-- CREATE INDEX counts extracted keys: 256 qualifying rows times 16 keys.
CREATE INDEX gin_repro_idx ON gin_repro USING gin (keys) WHERE id <= 256;
SELECT reltuples AS gin_after_create FROM pg_class
WHERE oid = 'pg_temp.gin_repro_idx'::regclass \gset

-- VACUUM substitutes the whole heap's row count, ignoring the predicate.
VACUUM (INDEX_CLEANUP ON, DISABLE_PAGE_SKIPPING) gin_repro;
SELECT reltuples AS gin_after_vacuum FROM pg_class
WHERE oid = 'pg_temp.gin_repro_idx'::regclass \gset

-- ANALYZE counts qualifying heap rows. No data changed between measurements.
ANALYZE gin_repro;
SELECT :gin_after_create AS after_create, :gin_after_vacuum AS after_vacuum,
       reltuples AS after_analyze,
       (SELECT count(*) FROM gin_repro WHERE id <= 256) AS actual_matching_rows
FROM pg_class WHERE oid = 'pg_temp.gin_repro_idx'::regclass;

DROP TABLE pg_temp.gin_repro;
