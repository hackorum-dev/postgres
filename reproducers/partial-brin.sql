-- Run with psql -X -f reproducers/partial-brin.sql on a pre-fix server.
-- On 3c777324f92 (8 kB pages): 1 after CREATE, 36 after VACUUM, 1024 after ANALYZE.
\set ON_ERROR_STOP on

-- A temporary table ensures a serial build and no automatic VACUUM or ANALYZE.
CREATE TEMP TABLE brin_repro (id integer);
INSERT INTO brin_repro SELECT i FROM generate_series(1, 65536) AS g(i) ORDER BY i;
-- Sample the entire table so sampling noise cannot explain the difference.
ALTER TABLE brin_repro ALTER COLUMN id SET STATISTICS 1000;

-- The matching rows are at the start of the heap. On an 8 kB build they
-- fit in one range. CREATE INDEX does not count the trailing empty summaries.
CREATE INDEX brin_repro_idx ON brin_repro USING brin (id)
  WITH (pages_per_range = 8) WHERE id <= 1024;
SELECT reltuples AS brin_after_create FROM pg_class
WHERE oid = 'pg_temp.brin_repro_idx'::regclass \gset

-- VACUUM counts complete heap ranges, even those with no qualifying rows.
VACUUM (INDEX_CLEANUP ON, DISABLE_PAGE_SKIPPING) brin_repro;
SELECT reltuples AS brin_after_vacuum FROM pg_class
WHERE oid = 'pg_temp.brin_repro_idx'::regclass \gset

-- ANALYZE counts qualifying heap rows. No data changed between measurements.
ANALYZE brin_repro;
SELECT :brin_after_create AS after_create, :brin_after_vacuum AS after_vacuum,
       reltuples AS after_analyze,
       (SELECT count(*) FROM brin_repro WHERE id <= 1024) AS actual_matching_rows
FROM pg_class WHERE oid = 'pg_temp.brin_repro_idx'::regclass;

DROP TABLE pg_temp.brin_repro;
