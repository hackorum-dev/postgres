# A function is replaced while a prepared statement that uses it is being
# analyzed.  Functions aren't locked, so only the invalidation tells us.

setup
{
  CREATE TABLE pc_tab AS SELECT 1 AS id;
  CREATE FUNCTION pc_func(int) RETURNS TABLE (says text)
    LANGUAGE sql STABLE AS $$ SELECT 'old' $$;
  CREATE FUNCTION pc_num(int) RETURNS int LANGUAGE sql AS 'SELECT 1';
  CREATE FUNCTION pc_expr() RETURNS int LANGUAGE plpgsql AS
    $$ BEGIN RETURN pc_num(1) | 8; END $$;
}

teardown
{
  DROP TABLE pc_tab;
  DROP FUNCTION pc_func(int);
  DROP FUNCTION pc_expr();
  DROP FUNCTION pc_num(int);
}

session s1
step s1_prepare	{ PREPARE q AS SELECT says FROM pc_func(1), pc_tab; }
step s1_exec	{ EXECUTE q; }
step s1_expr	{ SELECT pc_expr(); }
teardown	{ DEALLOCATE ALL; }

session s2
step s2_alter	{ ALTER FUNCTION pc_func(int) STABLE; }
step s2_lock	{ BEGIN; LOCK TABLE pc_tab; }
step s2_replace
{
  DROP FUNCTION pc_func(int);
  CREATE FUNCTION pc_func(int) RETURNS TABLE (says text)
    LANGUAGE sql STABLE AS $$ SELECT 'new' $$;
}
step s2_lock_oper	{ BEGIN; LOCK TABLE pg_operator; }
step s2_make_srf
{
  DROP FUNCTION pc_num(int);
  CREATE FUNCTION pc_num(int) RETURNS SETOF int LANGUAGE sql AS 'SELECT 2';
}
step s2_commit	{ COMMIT; }

# during re-analysis of a saved statement
permutation s1_prepare s1_exec s2_alter s2_lock s1_exec s2_replace s2_commit s1_exec
# during the first analysis
permutation s2_lock s1_prepare s2_replace s2_commit s1_exec
# likewise, and a PL/pgSQL expression stops being a simple one
permutation s2_lock_oper s1_expr s2_make_srf s2_commit s1_expr
