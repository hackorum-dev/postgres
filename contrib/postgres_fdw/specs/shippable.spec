# ALTER SERVER invalidates the shippability cache while the planner is
# looking up the extension owning ship_abs().  The next plan must use
# the new extensions list.  Keep that list nonempty, since an empty
# list would bypass the cache altogether.

setup
{
    CREATE FUNCTION public.ship_abs(int) RETURNS int
        AS 'int4abs' LANGUAGE internal IMMUTABLE STRICT;
    ALTER EXTENSION postgres_fdw ADD FUNCTION public.ship_abs(int);
    CREATE SERVER ship_server FOREIGN DATA WRAPPER postgres_fdw
        OPTIONS (extensions 'postgres_fdw');
    CREATE FOREIGN TABLE public.ship_ft (i int) SERVER ship_server;
}

teardown
{
    DROP FOREIGN TABLE public.ship_ft;
    DROP SERVER ship_server;
    ALTER EXTENSION postgres_fdw DROP FUNCTION public.ship_abs(int);
    DROP FUNCTION public.ship_abs(int);
}

session writer
step change
{
    BEGIN;
    ALTER SERVER ship_server OPTIONS (SET extensions 'plpgsql');
    LOCK TABLE pg_catalog.pg_depend IN ACCESS EXCLUSIVE MODE;
}
step commit { COMMIT; }

session reader
step plan
{
    EXPLAIN (VERBOSE, COSTS OFF)
        SELECT i FROM public.ship_ft WHERE public.ship_abs(i) > 0;
}

permutation change plan commit plan
