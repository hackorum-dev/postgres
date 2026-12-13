# Commands that look up a foreign server by name must lock it, so that a
# concurrent DROP SERVER gives a normal error and not an internal one.

setup
{
	CREATE FOREIGN DATA WRAPPER fdw_um;
	CREATE SERVER srv_um1 FOREIGN DATA WRAPPER fdw_um;
	CREATE SERVER srv_um2 FOREIGN DATA WRAPPER fdw_um;
	CREATE ROLE regress_um_r1;
	CREATE ROLE regress_um_old;
	CREATE SERVER srv_um3 FOREIGN DATA WRAPPER fdw_um;
	ALTER SERVER srv_um3 OWNER TO regress_um_old;
	CREATE USER MAPPING FOR regress_um_r1 SERVER srv_um1;
	CREATE USER MAPPING FOR regress_um_r1 SERVER srv_um2
		OPTIONS (user 'orig');
}

teardown
{
	DROP SERVER IF EXISTS srv_um1 CASCADE;
	DROP SERVER IF EXISTS srv_um1_ren CASCADE;
	DROP SERVER IF EXISTS srv_um2 CASCADE;
	DROP SERVER IF EXISTS srv_um3 CASCADE;
	DROP FOREIGN DATA WRAPPER IF EXISTS fdw_um CASCADE;
	DROP ROLE IF EXISTS regress_um_r1;
	DROP ROLE IF EXISTS regress_um_r2;
	DROP ROLE IF EXISTS regress_um_old;
}

session s1
step s1_begin	{ BEGIN; }
step s1_dropsrv	{ DROP SERVER srv_um1 CASCADE; }
step s1_dropum_ie_missing	{ DROP USER MAPPING IF EXISTS FOR PUBLIC SERVER srv_um1; }
step s1_dropum_ie_norole	{ DROP USER MAPPING IF EXISTS FOR regress_nonexistent SERVER srv_um1; }
step s1_dropsrv2	{ DROP SERVER srv_um2 CASCADE; }
step s1_rename_role	{ ALTER ROLE regress_um_r1 RENAME TO regress_um_r2; }
step s1_newrole	{ CREATE ROLE regress_um_r1; }
step s1_newsrv2	{ CREATE SERVER srv_um2 FOREIGN DATA WRAPPER fdw_um; }
step s1_newum1	{ CREATE USER MAPPING FOR regress_um_r1 SERVER srv_um2 OPTIONS (user 'new1'); }
step s1_newum2	{ CREATE USER MAPPING FOR regress_um_r2 SERVER srv_um2 OPTIONS (user 'new2'); }
step s1_alter_srv	{ ALTER SERVER srv_um1 VERSION '2.0'; }
step s1_owner	{ ALTER SERVER srv_um1 OWNER TO regress_um_r1; }
step s1_reassign	{ REASSIGN OWNED BY regress_um_old TO regress_um_r1; }
step s1_dropum_pub	{ DROP USER MAPPING IF EXISTS FOR PUBLIC SERVER srv_um1; }
step s1_dropum_pub3	{ DROP USER MAPPING IF EXISTS FOR PUBLIC SERVER srv_um3; }
step s1_dropum_r1	{ DROP USER MAPPING FOR regress_um_r1 SERVER srv_um1; }
step s1_alterum_r1	{ ALTER USER MAPPING FOR regress_um_r1 SERVER srv_um1 OPTIONS (ADD user 's1'); }
step s1_commit	{ COMMIT; }

session s2
step s2_dropsrv	{ DROP SERVER srv_um1 CASCADE; }
step s2_dropsrv3	{ DROP SERVER srv_um3; }
step s2_dropum	{ DROP USER MAPPING FOR regress_um_r1 SERVER srv_um1; }
step s2_dropum_ie	{ DROP USER MAPPING IF EXISTS FOR regress_um_r1 SERVER srv_um1; }
step s2_alterum	{ ALTER USER MAPPING FOR regress_um_r1 SERVER srv_um1 OPTIONS (ADD user 'x'); }
step s2_createft	{ CREATE FOREIGN TABLE ft_um (a int) SERVER srv_um1; }
step s2_rename	{ ALTER SERVER srv_um1 RENAME TO srv_um1_ren; }
step s2_alterum2	{ ALTER USER MAPPING FOR regress_um_r1 SERVER srv_um2 OPTIONS (SET user 'altered'); }
step s2_show	{ SELECT r.rolname, um.umoptions FROM pg_user_mapping um JOIN pg_roles r ON r.oid = um.umuser JOIN pg_foreign_server s ON s.oid = um.umserver WHERE s.srvname = 'srv_um2' ORDER BY 1; }

# The server is dropped while the command waits for it.
permutation s1_begin s1_dropsrv s2_dropum s1_commit
permutation s1_begin s1_dropsrv s2_dropum_ie s1_commit
permutation s1_begin s1_dropsrv s2_alterum s1_commit
permutation s1_begin s1_dropsrv s2_createft s1_commit

# DROP USER MAPPING IF EXISTS that does nothing should not keep the server
# locked.
permutation s1_begin s1_dropum_ie_missing s2_rename s1_commit
permutation s1_begin s1_dropum_ie_norole s2_rename s1_commit

# The role must be looked up after waiting for the server lock.
permutation s1_begin s1_dropsrv2 s1_rename_role s1_newrole s1_newsrv2 s1_newum1 s1_newum2 s2_alterum2 s1_commit s2_show

# ALTER SERVER, including OWNER TO and REASSIGN OWNED, must lock the server
# so that it does not deadlock with DROP SERVER and a later user mapping
# command in the same transaction.
permutation s1_begin s1_alter_srv s2_dropsrv s1_dropum_pub s1_commit
permutation s1_begin s1_owner s2_dropsrv s1_dropum_pub s1_commit
permutation s1_begin s1_reassign s2_dropsrv3 s1_dropum_pub3 s1_commit

# ALTER and DROP USER MAPPING must lock the mapping itself, so that they do not
# fail with an internal error when the same mapping is changed concurrently.
permutation s1_begin s1_dropum_r1 s2_dropum_ie s1_commit
permutation s1_begin s1_dropum_r1 s2_alterum s1_commit
permutation s1_begin s1_alterum_r1 s2_dropum s1_commit
