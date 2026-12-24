# Serializable transaction that is visible, but not yet marked as committed
#
# At commit, a transaction becomes visible to new snapshots before the
# predicate locking code marks it as committed.  The injection point holds
# s2 between these two steps, while s1 commits.  s1 read the row of table a
# before s2 updated it, so s1 must come before s2 in any serial order.  s3
# takes its snapshot while s2 is held.  It sees the change of s2 but not the
# one of s1, so it must not be allowed to read table b in that snapshot.

setup
{
	CREATE EXTENSION injection_points;
	CREATE TABLE a (val int);
	CREATE TABLE b (val int);
	INSERT INTO a VALUES (0);
	INSERT INTO b VALUES (0);
}

teardown
{
	DROP TABLE a, b;
	DROP EXTENSION injection_points;
}

session s1
setup		{ BEGIN ISOLATION LEVEL SERIALIZABLE; }
step r1a	{ SELECT val FROM a; }
step w1b	{ UPDATE b SET val = 1; }
step c1		{ COMMIT; }

session s2
setup		{ BEGIN ISOLATION LEVEL SERIALIZABLE; }
step w2a	{ UPDATE a SET val = 1; }
# This has to be done inside the transaction, or its own commit would wait
step attach2
{
	SELECT injection_points_set_local();
	SELECT injection_points_attach('commit-after-visible', 'wait');
}
step c2		{ COMMIT; }

session s3
step b3rw	{ BEGIN ISOLATION LEVEL SERIALIZABLE; }
step b3ro	{ BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY; }
step b3de	{ BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY DEFERRABLE; }
step r3a	{ SELECT val FROM a; }
step r3b	{ SELECT val FROM b; }
step c3		{ COMMIT; }

session s4
step wake4
{
	SELECT injection_points_detach('commit-after-visible');
	SELECT injection_points_wakeup('commit-after-visible');
}
# Wait for wake4 to be reported before going on
step noop4	{ }

# s3 reads b after s2 is marked as committed
permutation r1a w2a w1b attach2 c2 b3rw r3a c1 wake4(c2) noop4 r3b c3
permutation r1a w2a w1b attach2 c2 b3ro r3a c1 wake4(c2) noop4 r3b c3

# s3 reads b before that
permutation r1a w2a w1b attach2 c2 b3rw r3a c1 r3b wake4(c2) noop4 c3
permutation r1a w2a w1b attach2 c2 b3ro r3a c1 r3b wake4(c2) noop4 c3

# s3 must not use the snapshot that sees only s2, and waits for another one
permutation r1a w2a w1b attach2 c2 b3de r3a(c2) c1 wake4(c2,r3a) noop4 r3b c3
