-- varbit check

CREATE TABLE varbittmp (a varbit);

\copy varbittmp from 'data/varbit.data'

SET enable_seqscan=on;

SELECT count(*) FROM varbittmp WHERE a <   '1110100111010';

SELECT count(*) FROM varbittmp WHERE a <=  '1110100111010';

SELECT count(*) FROM varbittmp WHERE a  =  '1110100111010';

SELECT count(*) FROM varbittmp WHERE a >=  '1110100111010';

SELECT count(*) FROM varbittmp WHERE a >   '1110100111010';

CREATE INDEX varbitidx ON varbittmp USING GIST ( a );

SET enable_seqscan=off;

SELECT count(*) FROM varbittmp WHERE a <   '1110100111010'::varbit;

SELECT count(*) FROM varbittmp WHERE a <=  '1110100111010'::varbit;

SELECT count(*) FROM varbittmp WHERE a  =  '1110100111010'::varbit;

SELECT count(*) FROM varbittmp WHERE a >=  '1110100111010'::varbit;

SELECT count(*) FROM varbittmp WHERE a >   '1110100111010'::varbit;

-- Test index-only scans
SET enable_bitmapscan=off;
EXPLAIN (COSTS OFF)
SELECT a FROM bittmp WHERE a BETWEEN '1000000' and '1000001';

-- Page splits of a multicolumn index union leaf keys; afterwards an index
-- probe on each row's own value must find that row exactly once
CREATE TABLE varbitmulti (a varbit, b int);
CREATE INDEX varbitmultiidx ON varbitmulti USING gist (a, b);
INSERT INTO varbitmulti
  SELECT i::bit(16)::varbit || repeat('1', i % 7)::varbit, i
  FROM generate_series(1, 300) i;
EXPLAIN (COSTS OFF)
SELECT t.a FROM varbitmulti t,
  LATERAL (SELECT count(*) AS n FROM varbitmulti u WHERE u.a = t.a) p
WHERE p.n <> 1;
SELECT t.a FROM varbitmulti t,
  LATERAL (SELECT count(*) AS n FROM varbitmulti u WHERE u.a = t.a) p
WHERE p.n <> 1;
