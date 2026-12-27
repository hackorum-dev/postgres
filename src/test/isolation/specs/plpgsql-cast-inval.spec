# Test that a PL/pgSQL type conversion does not stay stale when a domain
# changes while the conversion's expression is being planned.
#
# While planning the conversion to d_arr, s1 first finds that d_elem has no
# constraints, so it leaves out the check for that.  Then it looks up the
# constraints of d_arr, and there it waits for s2.  Meanwhile, s2 adds a
# constraint to d_elem.

setup
{
  CREATE DOMAIN d_elem AS int;
  CREATE DOMAIN d_arr AS d_elem[];
  CREATE FUNCTION to_d_arr(p int[]) RETURNS d_arr LANGUAGE plpgsql AS
    $$ BEGIN RETURN p; END $$;
}

teardown
{
  DROP FUNCTION to_d_arr(int[]);
  DROP DOMAIN d_arr;
  DROP DOMAIN d_elem;
}

session s1
# Load the constraints of d_elem beforehand
step s1_elem	{ SELECT 1::d_elem; }
# May use the old or the new state, so don't show the result
step s1_first
{
  DO $$ BEGIN
    PERFORM to_d_arr(ARRAY[-1]);
  EXCEPTION WHEN check_violation THEN NULL;
  END $$;
}
step s1_arr		{ SELECT to_d_arr(ARRAY[-1]); }

session s2
step s2_lock	{ BEGIN; LOCK TABLE pg_constraint; }
step s2_alter	{ ALTER DOMAIN d_elem ADD CONSTRAINT positive CHECK (VALUE > 0); }
step s2_commit	{ COMMIT; }

permutation s1_elem s2_lock s1_first s2_alter s2_commit s1_arr
