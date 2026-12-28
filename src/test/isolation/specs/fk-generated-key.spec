# Test the tuple lock taken by an UPDATE of a table whose referenced key is a
# stored generated column, when the table also has a BEFORE UPDATE row trigger.
# An UPDATE that names no column the key depends on must not block foreign key
# checks.

setup
{
  CREATE TABLE pk (
    a int,
    note text,
    k int GENERATED ALWAYS AS (a * 10) STORED UNIQUE
  );
  INSERT INTO pk (a) VALUES (1);
  CREATE TABLE fk (k int REFERENCES pk (k));
  CREATE FUNCTION pk_before_upd() RETURNS trigger LANGUAGE plpgsql AS
    $$ BEGIN RETURN NEW; END $$;
  CREATE TRIGGER pk_before_upd BEFORE UPDATE ON pk
    FOR EACH ROW EXECUTE FUNCTION pk_before_upd();
}

teardown
{
  DROP TABLE fk, pk;
  DROP FUNCTION pk_before_upd();
}

session s1
setup		{ BEGIN; }
step updnote	{ UPDATE pk SET note = 'x'; }
step upda	{ UPDATE pk SET a = a; }
step com	{ COMMIT; }

session s2
step ins	{ INSERT INTO fk VALUES (10); }

# doesn't wait
permutation updnote ins com
# waits, since the key depends on "a"
permutation upda ins com
