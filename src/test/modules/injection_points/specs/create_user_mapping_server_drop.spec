# A concurrent DROP SERVER between name-to-OID lookup and fetching the server
# by OID must not turn CREATE USER MAPPING into an internal cache lookup error.

setup
{
	CREATE EXTENSION injection_points;
	CREATE ROLE mapping_owner;
	CREATE FOREIGN DATA WRAPPER mapping_fdw;
	GRANT USAGE ON FOREIGN DATA WRAPPER mapping_fdw TO mapping_owner;
	SET ROLE mapping_owner;
	CREATE SERVER mapping_server FOREIGN DATA WRAPPER mapping_fdw;
	RESET ROLE;
	CREATE FUNCTION mapping_race_sqlstate() RETURNS text
	LANGUAGE plpgsql AS $$
	BEGIN
		EXECUTE 'CREATE USER MAPPING FOR PUBLIC SERVER mapping_server';
		RETURN 'success';
	EXCEPTION WHEN OTHERS THEN
		RETURN SQLSTATE;
	END;
	$$;
}

teardown
{
	DROP SERVER IF EXISTS mapping_server CASCADE;
	DROP FUNCTION mapping_race_sqlstate();
	DROP FOREIGN DATA WRAPPER mapping_fdw;
	DROP ROLE mapping_owner;
	DROP EXTENSION injection_points;
}

session s1
setup
{
	SELECT injection_points_set_local();
	SELECT injection_points_attach('foreign-server-before-server-fetch', 'wait');
	SET ROLE mapping_owner;
}
step create_mapping { SELECT mapping_race_sqlstate(); }
step s1_noop { }

session s2
setup { SET ROLE mapping_owner; }
step drop_server { DROP SERVER mapping_server CASCADE; }
step wakeup
{
	RESET ROLE;
	SELECT injection_points_detach('foreign-server-before-server-fetch');
	SELECT injection_points_wakeup('foreign-server-before-server-fetch');
}

permutation create_mapping drop_server wakeup s1_noop
