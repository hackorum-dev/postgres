# Tests for REASSIGN OWNED while an object owned by the role is concurrently
# dropped or given to another owner.

setup
{
	CREATE ROLE regress_reassign_old;
	CREATE ROLE regress_reassign_new;
	CREATE ROLE regress_reassign_other;
	CREATE TABLE reassign_keep (a int);
	CREATE TABLE reassign_target (a int);
	CREATE TYPE reassign_ctype AS (a int);
	CREATE FUNCTION reassign_func() RETURNS int LANGUAGE sql AS 'SELECT 1';
	ALTER TABLE reassign_keep OWNER TO regress_reassign_old;
	ALTER TABLE reassign_target OWNER TO regress_reassign_old;
	ALTER TYPE reassign_ctype OWNER TO regress_reassign_old;
	ALTER FUNCTION reassign_func() OWNER TO regress_reassign_old;
	SELECT lo_create(424242);
	ALTER LARGE OBJECT 424242 OWNER TO regress_reassign_old;
	CREATE SCHEMA reassign_schema AUTHORIZATION regress_reassign_old;
}
setup { CREATE DATABASE regress_reassign_db OWNER regress_reassign_old; }
setup
{
	CREATE SUBSCRIPTION regress_reassign_sub CONNECTION 'dbname=regress_doesnotexist'
		PUBLICATION regress_reassign_pub
		WITH (connect = false, slot_name = NONE);
}
setup { ALTER SUBSCRIPTION regress_reassign_sub OWNER TO regress_reassign_old; }

teardown
{
	DROP SUBSCRIPTION IF EXISTS regress_reassign_sub;
	DROP TABLE IF EXISTS reassign_keep, reassign_target;
	DROP SCHEMA IF EXISTS reassign_schema;
	DROP TYPE IF EXISTS reassign_ctype;
	DROP FUNCTION IF EXISTS reassign_func();
	SELECT lo_unlink(oid) FROM pg_largeobject_metadata WHERE oid = 424242;
	DROP ROLE regress_reassign_old;
	DROP ROLE regress_reassign_new;
	DROP ROLE regress_reassign_other;
}

session s1
step s1_begin	{ BEGIN; }
step s1_drop	{ DROP TABLE reassign_target; }
step s1_alter	{ ALTER TABLE reassign_target OWNER TO regress_reassign_other; }
step s1_alter_type	{ ALTER TYPE reassign_ctype OWNER TO regress_reassign_other; }
step s1_lock	{ LOCK TABLE reassign_keep; }
step s1_commit	{ COMMIT; }

session s2
step s2_reassign	{ REASSIGN OWNED BY regress_reassign_old TO regress_reassign_new; }
step s2_schema_owner
{
	SELECT nspname, pg_get_userbyid(nspowner) AS owner
	FROM pg_namespace WHERE nspname = 'reassign_schema';
}
step s2_owners
{
	SELECT relname, pg_get_userbyid(relowner) AS owner
	FROM pg_class WHERE relname LIKE 'reassign_%' ORDER BY relname;
}
step s2_other_owners
{
	SELECT 'type' AS kind, typname AS name, pg_get_userbyid(typowner) AS owner
	FROM pg_type WHERE typname = 'reassign_ctype'
	UNION ALL
	SELECT 'function', proname, pg_get_userbyid(proowner)
	FROM pg_proc WHERE proname = 'reassign_func'
	ORDER BY 1;
}
step s2_shared_owners
{
	SELECT 'database' AS kind, pg_get_userbyid(datdba) AS owner
	FROM pg_database WHERE datname = 'regress_reassign_db'
	UNION ALL
	SELECT 'large object', pg_get_userbyid(lomowner)
	FROM pg_largeobject_metadata WHERE oid = 424242
	UNION ALL
	SELECT 'subscription', pg_get_userbyid(subowner)
	FROM pg_subscription WHERE subname = 'regress_reassign_sub'
	ORDER BY 1;
}

# Functions, large objects and databases are not locked by REASSIGN OWNED,
# and ALTER ... OWNER TO on a database or a subscription takes no lock, so
# these changes cannot make it wait.  Block it on another object instead, and
# change these while it waits.  This relies on REASSIGN OWNED visiting
# reassign_keep first: it processes the role's pg_shdepend entries in physical
# order, and reassign_keep is the first object setup gives to the role.
session s3
step s3_alter_func	{ ALTER FUNCTION reassign_func() OWNER TO regress_reassign_other; }
step s3_begin	{ BEGIN; }
step s3_commit	{ COMMIT; }
step s3_alter_sub	{ ALTER SUBSCRIPTION regress_reassign_sub OWNER TO regress_reassign_other; }
step s3_drop_sub	{ DROP SUBSCRIPTION regress_reassign_sub; }
step s3_alter_schema	{ ALTER SCHEMA reassign_schema OWNER TO regress_reassign_other; }
step s3_alter_lo	{ ALTER LARGE OBJECT 424242 OWNER TO regress_reassign_other; }
step s3_unlink_lo	{ SELECT lo_unlink(424242); }
step s3_alter_db	{ ALTER DATABASE regress_reassign_db OWNER TO regress_reassign_other; }
teardown	{ DROP DATABASE IF EXISTS regress_reassign_db; }

# REASSIGN OWNED blocks on the table that is being dropped, and must skip it
# once the drop has committed.
permutation s1_begin s1_drop s2_reassign s1_commit s2_owners

# REASSIGN OWNED blocks on the table whose owner is being changed, and must
# leave it alone once the table no longer belongs to the old role.
permutation s1_begin s1_alter s2_reassign s1_commit s2_owners

# Likewise for a standalone composite type, whose ALTER TYPE ... OWNER TO
# locks only the type's relation.
permutation s1_begin s1_alter_type s2_reassign s1_commit s2_other_owners

# A function given to another owner while REASSIGN OWNED waits must keep that
# owner.
permutation s1_begin s1_lock s2_reassign s3_alter_func s1_commit s2_other_owners

# A large object and a database given to another owner while REASSIGN OWNED
# waits must keep that owner.
permutation s1_begin s1_lock s2_reassign s3_alter_lo s3_alter_db s1_commit s2_shared_owners

# A large object dropped while REASSIGN OWNED waits must be skipped.
permutation s1_begin s1_lock s2_reassign s3_unlink_lo s1_commit s2_shared_owners

# A subscription given to another owner while REASSIGN OWNED waits must keep
# that owner.
permutation s1_begin s1_lock s2_reassign s3_alter_sub s1_commit s2_shared_owners

# REASSIGN OWNED blocks on a subscription that is being dropped, and must skip
# it once the drop has committed.
permutation s1_begin s1_lock s2_reassign s3_begin s3_drop_sub s1_commit s3_commit s2_shared_owners

# ALTER SCHEMA ... OWNER TO takes no lock, so REASSIGN OWNED does not wait for
# it.  A change committed while REASSIGN OWNED waits is caught by the recheck
# and kept.
permutation s1_begin s1_lock s2_reassign s3_alter_schema s1_commit s2_schema_owner
