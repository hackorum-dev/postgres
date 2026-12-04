# Test concurrent subscription DDL, covering conflict log table lock ordering
# and post-lock tuple re-fetching across DROP SUBSCRIPTION, ALTER SUBSCRIPTION,
# ALTER SUBSCRIPTION ... OWNER TO, and REASSIGN OWNED BY.

setup
{
	SET client_min_messages = 'error';
	CREATE ROLE regress_sub_ddl_user1;
	CREATE ROLE regress_sub_ddl_user2;
	CREATE SUBSCRIPTION regress_sub_ddl
		CONNECTION 'dbname=regress_doesnotexist'
		PUBLICATION regress_pub
		WITH (connect = false, slot_name = NONE, enabled = false,
			  conflict_log_destination = 'table');
	ALTER SUBSCRIPTION regress_sub_ddl OWNER TO regress_sub_ddl_user1;
	CREATE FUNCTION regress_lock_clt() RETURNS void LANGUAGE plpgsql AS $$
	DECLARE
		clt regclass;
	BEGIN
		SELECT subconflictlogrelid INTO clt
		FROM pg_subscription
		WHERE subname = 'regress_sub_ddl';
		EXECUTE format('SELECT count(*) FROM %s', clt);
	END;
	$$;
}

teardown
{
	SET client_min_messages = 'error';
	DROP FUNCTION regress_lock_clt();
	DROP SUBSCRIPTION IF EXISTS regress_sub_ddl;
	DROP ROLE regress_sub_ddl_user1;
	DROP ROLE regress_sub_ddl_user2;
}

session s1
setup { SET client_min_messages = 'warning'; SET deadlock_timeout = '100ms'; }
step s1_begin { BEGIN; }
step s1_alter_disable { ALTER SUBSCRIPTION regress_sub_ddl DISABLE; }
step s1_alter_log { ALTER SUBSCRIPTION regress_sub_ddl SET (conflict_log_destination = 'log'); }
step s1_alter_table { ALTER SUBSCRIPTION regress_sub_ddl SET (conflict_log_destination = 'table'); }
step s1_drop_sub { DROP SUBSCRIPTION regress_sub_ddl; }
step s1_commit { COMMIT; }
step s1_check_state
{
	SELECT s.subname, s.subowner::regrole, s.subconflictlogdest,
		   c.relowner::regrole AS clt_owner
	FROM pg_subscription s
	LEFT JOIN pg_class c ON c.oid = s.subconflictlogrelid
	WHERE s.subname = 'regress_sub_ddl';
}
step s1_check_orphan_clt
{
	SELECT count(*) AS orphan_clts
	FROM pg_class c
	WHERE c.relnamespace = 'pg_conflict'::regnamespace
	  AND NOT EXISTS (SELECT 1 FROM pg_subscription s
					  WHERE s.subconflictlogrelid = c.oid);
}

session s2
setup { SET client_min_messages = 'warning'; SET deadlock_timeout = '100ms'; }
step s2_drop_sub { DROP SUBSCRIPTION regress_sub_ddl; }
step s2_alter_owner { ALTER SUBSCRIPTION regress_sub_ddl OWNER TO regress_sub_ddl_user2; }
step s2_reassign_owner { REASSIGN OWNED BY regress_sub_ddl_user1 TO regress_sub_ddl_user2; }
step s2_alter_log { ALTER SUBSCRIPTION regress_sub_ddl SET (conflict_log_destination = 'log'); }

session s3
step s3_lock_clt { BEGIN; SELECT regress_lock_clt(); }
step s3_commit { COMMIT; }

# Verify that concurrent ALTER SUBSCRIPTION ... OWNER TO and DROP SUBSCRIPTION
# serialize on the subscription lock without deadlocking when waiting on the
# conflict log table lock.
permutation s3_lock_clt s2_alter_owner s1_drop_sub s3_commit

# Verify that a transaction running ALTER SUBSCRIPTION before dropping the
# conflict log table does not deadlock with a concurrent ownership change or
# REASSIGN OWNED BY.
permutation s1_begin s1_alter_disable s2_alter_owner s1_drop_sub s1_commit
permutation s1_begin s1_alter_disable s2_reassign_owner s1_alter_log s1_commit s1_check_state

# Verify that DROP SUBSCRIPTION, ALTER SUBSCRIPTION ... OWNER TO, and ALTER
# SUBSCRIPTION re-fetch pg_subscription after acquiring the subscription lock
# and observe conflict log table changes made while waiting.
permutation s1_alter_log s1_begin s1_alter_table s2_drop_sub s1_commit s1_check_orphan_clt
permutation s1_alter_log s1_begin s1_alter_table s2_alter_owner s1_commit s1_check_state
permutation s1_begin s1_alter_log s2_alter_log s1_commit s1_check_state
