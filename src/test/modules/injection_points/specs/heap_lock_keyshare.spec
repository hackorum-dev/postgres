# Test that FOR KEY SHARE rechecks the tuple after following its update chain
#
# heap_lock_tuple() releases the buffer lock while it follows the update
# chain of a tuple whose key is unchanged.  If the updater aborts in that
# window, another transaction can lock or update the tuple, and the locker
# has to start over: to wait if the new lock conflicts with FOR KEY SHARE,
# or to lock the new version if the key is unchanged.

setup
{
	CREATE EXTENSION injection_points;
	CREATE TABLE t (id int PRIMARY KEY, val text);
	ALTER TABLE t ALTER val SET STORAGE EXTERNAL;
	INSERT INTO t VALUES (1, 'initial');
}
teardown
{
	DROP TABLE t;
	DROP EXTENSION injection_points;
}

session s1
step s1begin	{ BEGIN; }
step s1update	{ UPDATE t SET val = 'aborted' WHERE id = 1; }
step s1abort	{ ABORT; }
step wake	{
	SELECT FROM injection_points_detach('heap_lock_updated_tuple');
	SELECT FROM injection_points_wakeup('heap_lock_updated_tuple');
}
# Wait until session 2 has its lock or waits for another transaction, so that
# the steps after it don't let session 3 go on before session 2 has rechecked
# the tuple.
step settle	{
	DO $$
	BEGIN
		LOOP
			PERFORM pg_stat_clear_snapshot();
			EXIT WHEN EXISTS (
				SELECT FROM pg_stat_activity
				WHERE application_name = 'isolation/heap_lock_keyshare/s2' AND
					(state = 'idle' OR wait_event_type = 'Lock'));
			PERFORM pg_sleep(0.01);
		END LOOP;
	END;
	$$;
}

session s2
setup	{
	SELECT FROM injection_points_set_local();
	SELECT FROM injection_points_attach('heap_lock_updated_tuple', 'wait');
}
step s2begin	{ BEGIN; }
step s2lock	{ SELECT * FROM t WHERE id = 1 FOR KEY SHARE; }
# Does nothing, but the tester first waits until s2lock is done.
step s2wait	{ SELECT; }
step s2commit	{ COMMIT; }

session s3
step s3begin	{ BEGIN; }
step s3lock	{ SELECT * FROM t WHERE id = 1 FOR UPDATE; }
step s3update	{ UPDATE t SET val = 'updated' WHERE id = 1; }
# The new value goes to the TOAST table.
step s3key	{ UPDATE t SET id = 2, val = repeat('x', 10000) WHERE id = 1; }
step s3delete	{ DELETE FROM t WHERE id = 1; }
step s3commit	{ COMMIT; }

# REINDEX locks the TOAST table against writes, so that s3key stops while the
# old tuple only has the temporary lock that heap_update() puts on it.
session s4
step s4begin	{ BEGIN; }
step s4reindex	{
	DO $$
	BEGIN
		EXECUTE 'REINDEX TABLE ' ||
			(SELECT reltoastrelid::regclass FROM pg_class WHERE oid = 't'::regclass);
	END;
	$$;
}
step s4commit	{ COMMIT; }

permutation
	# Update the row without changing its key, and keep the transaction open.
	s1begin
	s1update

	# FOR KEY SHARE doesn't conflict with that update, so this follows the
	# update chain, and stops at the injection point without a buffer lock.
	s2lock

	# Abort the update, and lock the row FOR UPDATE.
	s1abort
	s3begin
	s3lock

	# Let session 2 continue.  It has to wait for session 3, and then finds
	# the row deleted.
	wake
	settle
	s3delete
	s3commit

# The same, but session 3 changes the key instead.  Its UPDATE waits for
# session 4 with the row temporarily locked FOR UPDATE, and session 2 has to
# wait for session 3.
permutation
	s1begin
	s1update
	s2lock
	s1abort
	s4begin
	s4reindex
	s3begin
	s3key
	wake
	settle
	s4commit
	s3commit

# Session 3 makes another update that doesn't change the key.  Session 2 gets
# its lock without waiting, on the new version too, so a DELETE of that version
# has to wait for session 2.
permutation
	s1begin
	s1update
	s2begin
	s2lock
	s1abort
	s3begin
	s3update
	wake
	s2wait
	s3commit
	s3delete
	s2commit
