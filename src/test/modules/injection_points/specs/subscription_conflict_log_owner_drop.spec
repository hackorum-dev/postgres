# Exercise the conflict-log table and pg_subscription lock order with the two
# DDL commands from the reported deadlock.  A third session wakes DROP after
# ALTER has attempted the catalog update.

setup
{
	CREATE EXTENSION injection_points;
	CREATE ROLE regress_clt_drop_new_owner;
	DO $$
	BEGIN
		EXECUTE format('GRANT CREATE ON DATABASE %I TO regress_clt_drop_new_owner', current_database());
	END;
	$$;

	CREATE SUBSCRIPTION regress_clt_drop_sub
		CONNECTION 'dbname=unused'
		PUBLICATION unused
		WITH (connect = false, slot_name = NONE, enabled = false,
			  conflict_log_destination = 'table');

	SELECT injection_points_attach('subscription-conflict-log-drop-before-table-lock', 'wait');
}

teardown
{
	SELECT injection_points_detach('subscription-conflict-log-drop-before-table-lock');
	DROP SUBSCRIPTION IF EXISTS regress_clt_drop_sub;
	DO $$
	BEGIN
		EXECUTE format('REVOKE CREATE ON DATABASE %I FROM regress_clt_drop_new_owner', current_database());
	END;
	$$;
	DROP ROLE regress_clt_drop_new_owner;
	DROP EXTENSION injection_points;
}

session "s1"
step "s1_deadlock_timeout" { SET deadlock_timeout = '100ms'; }
step "s1_quiet_notices" { SET client_min_messages = warning; }
step "s1_drop_subscription" { DROP SUBSCRIPTION regress_clt_drop_sub; }

session "s2"
step "s2_deadlock_timeout" { SET deadlock_timeout = '100ms'; }
step "s2_alter_owner" { ALTER SUBSCRIPTION regress_clt_drop_sub OWNER TO regress_clt_drop_new_owner; }

session "s3"
step "s3_wakeup" { SELECT injection_points_wakeup('subscription-conflict-log-drop-before-table-lock'); }

# DROP reaches the injection point first.  With the original tuple-delete
# order it has already deleted the catalog row; ALTER then locks the table and
# waits for that row.  Waking DROP makes it wait for ALTER's table lock and
# exposes the deadlock.  With the fix, ALTER updates the row and completes
# before DROP resumes.  DROP then fails because its original tuple was updated.
permutation "s1_deadlock_timeout" "s1_quiet_notices" "s1_drop_subscription" "s2_deadlock_timeout" "s2_alter_owner" "s3_wakeup"
