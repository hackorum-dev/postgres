-- JIT inlining must preserve the identity of address-significant constants
-- used as ResourceOwner resource kinds.
CREATE SCHEMA jit_resource_owner;
SET search_path = jit_resource_owner, public;

CREATE TABLE p (id bigint, a text, b jsonb, c int) PARTITION BY RANGE (id);
CREATE TABLE p1 PARTITION OF p FOR VALUES FROM (MINVALUE) TO (MAXVALUE);

INSERT INTO p
SELECT g, 'row ' || g, jsonb_build_object('n', g), g % 7
FROM generate_series(1, 100000) g;

INSERT INTO p
SELECT 0, 'big',
       jsonb_build_object('blob',
                          (SELECT string_agg(md5(x::text), '')
                           FROM generate_series(1, 200) x)),
       0;

ANALYZE p;

SET max_parallel_workers_per_gather = 0;
SET jit = on;
SET jit_above_cost = 0;
SET jit_inline_above_cost = 0;
SET jit_optimize_above_cost = 0;

\pset format unaligned
SELECT sum(hashtextextended(ROW(p.id, p.a, p.b, p.c)::p::text, 0)) =
       sum(hashtextextended(p::text, 0)) AS hashes_match
FROM p;

RESET jit_optimize_above_cost;
RESET jit_inline_above_cost;
RESET jit_above_cost;
RESET jit;
RESET max_parallel_workers_per_gather;
RESET search_path;

DROP TABLE jit_resource_owner.p;
DROP SCHEMA jit_resource_owner;
