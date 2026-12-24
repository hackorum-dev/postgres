# While resolving an operator using an implicit cast from int4 to int8,
# process an invalidation for a new, exact match.  The first query can
# still use the old operator, but the next one must find the new one.
#
# Use separate readers so that the cast lookup has to open pg_cast in
# each permutation, even though isolationtester reuses the sessions.

setup
{
	CREATE OPERATOR public.## (LEFTARG = bigint, RIGHTARG = bigint,
							   FUNCTION = pg_catalog.int8pl);
	CREATE OPERATOR public.## (RIGHTARG = bigint, FUNCTION = pg_catalog.int8um);
}

teardown
{
	DROP OPERATOR public.## (integer, integer);
	DROP OPERATOR public.## (bigint, bigint);
	DROP OPERATOR public.## (NONE, integer);
	DROP OPERATOR public.## (NONE, bigint);
}

session writer
step add_ops
{
	BEGIN;
	CREATE OPERATOR public.## (LEFTARG = integer, RIGHTARG = integer,
							   FUNCTION = pg_catalog.int4mul);
	CREATE OPERATOR public.## (RIGHTARG = integer, FUNCTION = pg_catalog.int4up);
	LOCK TABLE pg_catalog.pg_cast IN ACCESS EXCLUSIVE MODE;
}
step commit { COMMIT; }

session binary_reader
step binary_op { SELECT 2 OPERATOR(public.##) 3 AS result; }

session prefix_reader
step prefix_op { SELECT OPERATOR(public.##) 3 AS result; }

permutation add_ops binary_op commit binary_op
permutation add_ops prefix_op commit prefix_op
