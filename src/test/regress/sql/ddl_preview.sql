-- Run separately: the assignment cast and event trigger are global objects.
CREATE TABLE ddl_preview_tab (a integer CHECK (a IS NOT NULL), b integer NOT NULL);
INSERT INTO ddl_preview_tab VALUES (1, 2);
CREATE INDEX ddl_preview_idx ON ddl_preview_tab (a);
CREATE SEQUENCE ddl_preview_calls;
CREATE TABLE ddl_preview_identity (a integer GENERATED ALWAYS AS IDENTITY);
CREATE DOMAIN ddl_preview_domain AS bigint DEFAULT nextval('ddl_preview_calls');

CREATE FUNCTION ddl_preview_json(command text) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE result jsonb;
BEGIN
  EXECUTE 'EXPLAIN (FORMAT JSON) ' || command INTO result;
  RETURN result;
END
$$;
CREATE FUNCTION ddl_preview_cast(integer) RETURNS jsonb
LANGUAGE plpgsql VOLATILE AS $$
BEGIN
  PERFORM nextval('ddl_preview_calls');
  RETURN to_jsonb($1);
END
$$;
CREATE CAST (integer AS jsonb) WITH FUNCTION ddl_preview_cast(integer) AS ASSIGNMENT;
CREATE FUNCTION ddl_preview_event() RETURNS event_trigger
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM nextval('ddl_preview_calls');
  RAISE EXCEPTION 'DDL executed during preview';
END
$$;
CREATE EVENT TRIGGER ddl_preview_guard ON ddl_command_start
  WHEN TAG IN ('ALTER TABLE', 'ALTER SEQUENCE') EXECUTE FUNCTION ddl_preview_event();

EXPLAIN ALTER TABLE ddl_preview_tab ADD COLUMN c integer;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ADD COLUMN c integer DEFAULT 42')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ADD COLUMN c timestamptz DEFAULT current_timestamp')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ADD COLUMN c bigint DEFAULT nextval(''ddl_preview_calls'')')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
-- Assignment coercions and type defaults must be included in the decision.
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ADD COLUMN c jsonb DEFAULT 42')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ADD COLUMN c ddl_preview_domain')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ADD COLUMN c integer GENERATED ALWAYS AS (a + 1) VIRTUAL')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ADD COLUMN c integer GENERATED ALWAYS AS (a + 1) STORED')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ALTER COLUMN a TYPE bigint')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ALTER COLUMN a TYPE integer')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ALTER COLUMN b SET NOT NULL')
  #>> '{0,Relations,0,Validation Scan}' AS validation;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ALTER COLUMN a SET NOT NULL')
  #>> '{0,Relations,0,Validation Scan}' AS validation;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ADD CHECK (a > 0) NOT VALID')
  #>> '{0,Relations,0,Validation Scan}' AS validation;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab SET (fillfactor = 75)')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;

-- Multiple rewrite reasons must survive conversion to JSON.
SELECT jsonb_array_length(ddl_preview_json('ALTER TABLE ddl_preview_tab ADD UNIQUE (a)')
  #> '{0,Relations,0,Index Builds}') AS index_builds;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab SET UNLOGGED, ALTER COLUMN a TYPE bigint')
  #> '{0,Relations,0,Rewrite Reasons}' AS reasons;

-- Before-statements are described, not executed, including those scheduled
-- by the modern ALTER COLUMN TYPE preparation path.
SELECT jsonb_array_length(ddl_preview_json('ALTER TABLE ddl_preview_tab ADD COLUMN c bigint GENERATED ALWAYS AS IDENTITY')
  #> '{0,Before Statements}') AS before_statements;
EXPLAIN ALTER TABLE ddl_preview_identity ALTER COLUMN a TYPE bigint;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_identity ALTER COLUMN a TYPE bigint')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT seqtypid::regtype FROM pg_sequence
  WHERE seqrelid = pg_get_serial_sequence('ddl_preview_identity', 'a')::regclass;
SELECT is_called FROM ddl_preview_calls;
SELECT * FROM ddl_preview_tab;

EXPLAIN (FORMAT YAML) ALTER TABLE ddl_preview_tab SET UNLOGGED;
EXPLAIN (FORMAT XML) ALTER TABLE ddl_preview_tab SET LOGGED;
EXPLAIN ALTER TABLE IF EXISTS ddl_preview_absent ADD COLUMN c integer;
EXPLAIN ANALYZE ALTER TABLE ddl_preview_tab ADD COLUMN c integer;
DROP EVENT TRIGGER ddl_preview_guard;

-- Changing varchar to text needs no heap rewrite, but rechecking the
-- constraint must fail on the existing row once the column type changes.
CREATE TABLE ddl_preview_widen (a varchar(10) CHECK (pg_typeof(a) = 'varchar'::regtype));
INSERT INTO ddl_preview_widen VALUES ('a');
SELECT r->>'Heap Rewrite' AS rewrite, r->>'Validation Scan' AS validation,
       r->>'Analysis' AS analysis
  FROM (SELECT ddl_preview_json('ALTER TABLE ddl_preview_widen ALTER COLUMN a TYPE text')
          #> '{0,Relations,0}' AS r) s;
ALTER TABLE ddl_preview_widen ALTER COLUMN a TYPE text;  -- fails
DELETE FROM ddl_preview_widen;
ALTER TABLE ddl_preview_widen ALTER COLUMN a TYPE text;  -- succeeds

-- attnotnull is also set by NOT VALID constraints.  SET NOT NULL must
-- validate such a constraint, even though new NULLs are already forbidden.
CREATE TABLE ddl_preview_notnull (a integer);
INSERT INTO ddl_preview_notnull VALUES (NULL);
ALTER TABLE ddl_preview_notnull ADD CONSTRAINT ddl_preview_nn NOT NULL a NOT VALID;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_notnull ALTER COLUMN a SET NOT NULL')
  #>> '{0,Relations,0,Validation Scan}' AS validation;
ALTER TABLE ddl_preview_notnull ALTER COLUMN a SET NOT NULL;
SELECT convalidated FROM pg_constraint WHERE conname = 'ddl_preview_nn';
UPDATE ddl_preview_notnull SET a = 1;
ALTER TABLE ddl_preview_notnull ALTER COLUMN a SET NOT NULL;
SELECT convalidated FROM pg_constraint WHERE conname = 'ddl_preview_nn';

-- Known effects must not hide an incomplete analysis of other effects.
SELECT r->>'Heap Rewrite' AS rewrite, r->>'Validation Scan' AS validation,
       r->>'Analysis' AS analysis, r->>'Subcommand Analysis' AS subcommands
  FROM (SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab SET UNLOGGED, ADD CHECK (a > 0), SET (fillfactor = 75)')
          #> '{0,Relations,0}' AS r) s;

-- Recursion for these commands also happens during execution.  The
-- parent's CHECK does not prove that the child needs no validation.
CREATE TABLE ddl_preview_parent (a integer CHECK (a IS NOT NULL) NO INHERIT);
CREATE TABLE ddl_preview_child () INHERITS (ddl_preview_parent);
INSERT INTO ddl_preview_parent VALUES (1);
INSERT INTO ddl_preview_child VALUES (NULL);
SELECT r->>'Validation Scan' AS validation, r->>'Descendant Analysis' AS descendants,
       r->>'Analysis' AS analysis
  FROM (SELECT ddl_preview_json('ALTER TABLE ddl_preview_parent ALTER COLUMN a SET NOT NULL')
          #> '{0,Relations,0}' AS r) s;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_parent ADD CHECK (a > 0)')
  #>> '{0,Relations,0,Descendant Analysis}' AS descendants;
ALTER TABLE ddl_preview_parent ALTER COLUMN a SET NOT NULL;

-- A later subcommand may need a column that only exists after execution
-- of an earlier one.  Do not parse it against the original catalog.
CREATE TABLE ddl_preview_steps (f1 integer);
SELECT r->>'Heap Rewrite' AS rewrite, r->>'Validation Scan' AS validation,
       r->>'Analysis' AS analysis, r->>'Subcommand Analysis' AS subcommands
  FROM (SELECT ddl_preview_json('ALTER TABLE ddl_preview_steps ADD COLUMN f2 int NOT NULL, ALTER COLUMN f2 ADD GENERATED ALWAYS AS IDENTITY')
          #> '{0,Relations,0}' AS r) s;
SELECT count(*) FROM pg_attribute WHERE attrelid = 'ddl_preview_steps'::regclass
  AND attname = 'f2';
ALTER TABLE ddl_preview_steps ADD COLUMN f2 int NOT NULL,
  ALTER COLUMN f2 ADD GENERATED ALWAYS AS IDENTITY;
INSERT INTO ddl_preview_steps (f1) VALUES (10);
SELECT * FROM ddl_preview_steps;

-- The reported execution lock must not be acquired merely to preview.
BEGIN READ ONLY;
EXPLAIN ALTER TABLE ddl_preview_tab DROP COLUMN b;
SELECT mode FROM pg_locks WHERE relation = 'ddl_preview_tab'::regclass
  AND pid = pg_backend_pid() ORDER BY mode;
COMMIT;

-- The added preview preparation must not break ordinary execution.
ALTER TABLE ddl_preview_tab ADD COLUMN c serial;
SELECT c FROM ddl_preview_tab;
ALTER TABLE ddl_preview_tab DROP COLUMN c;

-- Check predictions against actual execution, using the physical file as
-- an independent oracle.  Preview must not evaluate the volatile cast.
CREATE TEMP TABLE ddl_preview_before AS SELECT pg_relation_filenode('ddl_preview_tab') AS filenode;
ALTER TABLE ddl_preview_tab ADD COLUMN d integer DEFAULT 42;
SELECT pg_relation_filenode('ddl_preview_tab') = filenode AS same_file
  FROM ddl_preview_before;
ALTER TABLE ddl_preview_tab DROP COLUMN d;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_tab ADD COLUMN c jsonb DEFAULT 42')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT is_called FROM ddl_preview_calls;
ALTER TABLE ddl_preview_tab ADD COLUMN c jsonb DEFAULT 42;
SELECT pg_relation_filenode('ddl_preview_tab') <> filenode AS rewritten
  FROM ddl_preview_before;
SELECT is_called FROM ddl_preview_calls;
SELECT c FROM ddl_preview_tab;

CREATE TABLE ddl_preview_part (a integer, b integer) PARTITION BY RANGE (a);
CREATE TABLE ddl_preview_part1 PARTITION OF ddl_preview_part FOR VALUES FROM (0) TO (10);
SELECT ddl_preview_json('ALTER TABLE ddl_preview_part ADD COLUMN c integer DEFAULT 42')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_part ADD COLUMN c integer DEFAULT 42')
  #>> '{0,Relations,0,Descendant Analysis}' AS descendants;
-- Transforming ADD CONSTRAINT into an index build must not lose the
-- indication that work on partitions has not been analyzed.
SELECT r->>'Analysis' AS analysis, r->>'Descendant Analysis' AS descendants
  FROM (SELECT ddl_preview_json('ALTER TABLE ddl_preview_part ADD UNIQUE (a)')
          #> '{0,Relations,0}' AS r) s;
SELECT r->>'Analysis' AS analysis, r->>'Descendant Analysis' AS descendants,
       r->>'Validation Scan' AS validation
  FROM (SELECT ddl_preview_json('ALTER TABLE ddl_preview_part ADD PRIMARY KEY (a)')
          #> '{0,Relations,0}' AS r) s;
-- Rewrite flags on a partitioned parent are not physical heap rewrites.
SELECT r->>'Relation Name' AS relation, r->>'Heap Rewrite' AS rewrite
  FROM jsonb_array_elements(ddl_preview_json('ALTER TABLE ddl_preview_part ALTER COLUMN b TYPE bigint')
         #> '{0,Relations}') AS r;
SELECT ddl_preview_json('ALTER TABLE ddl_preview_part SET ACCESS METHOD heap')
  #>> '{0,Relations,0,Heap Rewrite}' AS rewrite;
DROP TABLE ddl_preview_part;

DROP CAST (integer AS jsonb);
DROP TABLE ddl_preview_tab, ddl_preview_identity, ddl_preview_before;
DROP TABLE ddl_preview_widen, ddl_preview_notnull, ddl_preview_steps;
DROP TABLE ddl_preview_parent, ddl_preview_child;
DROP DOMAIN ddl_preview_domain;
DROP SEQUENCE ddl_preview_calls;
DROP FUNCTION ddl_preview_json(text), ddl_preview_cast(integer), ddl_preview_event();
