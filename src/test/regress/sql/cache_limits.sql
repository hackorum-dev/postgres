--
-- Tests for the backend-local cache limits (catalog_cache_max_size,
-- relation_cache_max_size).
--

SELECT catcache_bytes >= 0 AS ok_cbytes,
       relcache_bytes >= 0 AS ok_rbytes
FROM pg_cache_stats();

CREATE ROLE regress_cachelim_nonsuper;

-- Only superusers may configure L1 eviction limits (PGC_SUSET)
SET SESSION AUTHORIZATION regress_cachelim_nonsuper;
SET catalog_cache_max_size = '64kB';
SET relation_cache_max_size = '64kB';
RESET SESSION AUTHORIZATION;

-- Pass-by-reference keys of negative CatCTup entries must be counted toward
-- catalog_cache_max_size so oversized negative lookups trigger eviction.
SET catalog_cache_max_size = '64kB';
SELECT count(has_parameter_privilege('regress_cachelim_nonsuper',
                                     'cachelim_neg_' || g || repeat('x', 8192),
                                     'SET'))
FROM generate_series(1, 200) g;
SELECT catcache_bytes <= 262144 AS bounded_neg_bytes,
       catcache_evictions > 0 AS evicted_neg_keys
FROM pg_cache_stats();
RESET catalog_cache_max_size;

DROP ROLE regress_cachelim_nonsuper;

-- Tight limits, so that the entries below are evicted and rebuilt
SET catalog_cache_max_size = '128kB';
SET relation_cache_max_size = '128kB';

-- Create a partitioned table with constraints, defaults, and secondary indexes
CREATE TABLE cachelim_part (
    id int PRIMARY KEY,
    grp text NOT NULL DEFAULT 'g0' CHECK (length(grp) > 0),
    payload text DEFAULT 'hello'
) PARTITION BY RANGE (id);

DO $$
BEGIN
    FOR i IN 0..19 LOOP
        EXECUTE format(
            'CREATE TABLE cachelim_part_%s PARTITION OF cachelim_part FOR VALUES FROM (%s) TO (%s)',
            i, i * 10, (i + 1) * 10);
        EXECUTE format(
            'CREATE INDEX cachelim_part_%s_grp_idx ON cachelim_part_%s (grp)',
            i, i);
    END LOOP;
END $$;

INSERT INTO cachelim_part (id, grp)
SELECT g, 'g' || (g % 5) FROM generate_series(0, 199, 5) g;
ANALYZE cachelim_part;

SELECT count(*) FROM cachelim_part;
SELECT count(*), min(grp), max(payload) FROM cachelim_part WHERE id = 75;

CREATE TEMP TABLE cachelim_temp (x int PRIMARY KEY, y text DEFAULT 'tmp');
INSERT INTO cachelim_temp VALUES (1, 'local');
SELECT count(*) FROM cachelim_temp;

-- Rolled-back DDL is not visible after evicted entries are rebuilt
BEGIN;
ALTER TABLE cachelim_part ADD COLUMN aborted_col int DEFAULT 99;
SELECT count(aborted_col) FROM cachelim_part WHERE id = 15;
ROLLBACK;

SELECT * FROM cachelim_part WHERE id = 15;

-- Committed DDL is visible
ALTER TABLE cachelim_part ADD COLUMN added_col int DEFAULT 7;
ALTER TABLE cachelim_part DETACH PARTITION cachelim_part_19;
SELECT count(*), min(added_col), max(added_col) FROM cachelim_part;

ALTER TABLE cachelim_part ATTACH PARTITION cachelim_part_19 FOR VALUES FROM (190) TO (200);
SELECT count(*) FROM cachelim_part;

-- Confirm both L1 limits actually evicted entries during the workload
SELECT catcache_evictions > 0 AS ok_cevict,
       relcache_evictions > 0 AS ok_revict
FROM pg_cache_stats();

DROP TABLE cachelim_part;
DROP TABLE cachelim_temp;
RESET catalog_cache_max_size;
RESET relation_cache_max_size;
