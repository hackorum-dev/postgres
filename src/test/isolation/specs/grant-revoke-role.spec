# Test role membership changes racing with loss of the grantor's ADMIN OPTION.

setup
{
	CREATE ROLE regress_grant_role;
	CREATE ROLE regress_grant_admin;
	CREATE ROLE regress_grant_member;
	GRANT regress_grant_role TO regress_grant_admin WITH ADMIN OPTION;
}

teardown
{
	DROP ROLE regress_grant_role, regress_grant_admin, regress_grant_member;
}

session s1
setup		{ BEGIN; }
step s1r	{ REVOKE ADMIN OPTION FOR regress_grant_role FROM regress_grant_admin; }
step s1c	{ COMMIT; }

session s2
setup		{ SET ROLE regress_grant_admin; }
step s2a	{ ALTER GROUP regress_grant_role ADD USER regress_grant_member; }
teardown	{ RESET ROLE; }

# s3 is a superuser, so only the grantor's ADMIN OPTION matters
session s3
step s3g	{ GRANT regress_grant_role TO regress_grant_member GRANTED BY regress_grant_admin; }

permutation s1r s2a s1c
permutation s1r s3g s1c
