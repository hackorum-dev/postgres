# Cancel during the non-transactional truncate of an ON COMMIT DELETE ROWS
# temporary table.
#
# heap_truncate() truncates the heap first, then each index, and then
# rebuilds the indexes.  A cancel processed between those steps used to
# leave the index pointing to heap blocks that no longer exist (or with no
# metapage at all), making the table unusable for the rest of the session.
# The truncate now holds off interrupts, so the cancel is only processed
# once the relation is consistent again.
#
# The table has no TOAST table, so each injection point is reached only
# once per truncate.

setup
{
	CREATE EXTENSION injection_points;
}
teardown
{
	DROP EXTENSION injection_points;
}

session s1
setup
{
	SELECT injection_points_set_local();
	CREATE TEMP TABLE t (a int PRIMARY KEY, b int) ON COMMIT DELETE ROWS;
	SET enable_seqscan = off;
	SET enable_bitmapscan = off;
}
step s1_attach_heap
{
	SELECT injection_points_attach('heap-truncate-after-heap', 'wait');
}
step s1_attach_heap_error
{
	SELECT injection_points_attach('heap-truncate-after-heap', 'error');
}
step s1_attach_index
{
	SELECT injection_points_attach('heap-truncate-after-index-truncate', 'wait');
}
step s1_begin	{ BEGIN; }
step s1_insert
{
	INSERT INTO t SELECT g, g FROM generate_series(1, 1000) g;
}
step s1_commit	{ COMMIT; }
step s1_check
{
	SELECT count(*) FROM t WHERE a = 500;
	INSERT INTO t VALUES (500, -1);
	SELECT a, b FROM t WHERE a = 500;
}
step s1_detach_heap
{
	SELECT injection_points_detach('heap-truncate-after-heap');
}
step s1_detach_index
{
	SELECT injection_points_detach('heap-truncate-after-index-truncate');
}
teardown
{
	DROP TABLE t;
}

session s2
step s2_cancel_heap
{
	SELECT pg_cancel_backend(pid) FROM pg_stat_activity
	  WHERE wait_event = 'heap-truncate-after-heap';
}
step s2_wakeup_heap
{
	SELECT injection_points_wakeup('heap-truncate-after-heap');
}
step s2_detach_heap
{
	SELECT injection_points_detach('heap-truncate-after-heap');
}
step s2_cancel_index
{
	SELECT pg_cancel_backend(pid) FROM pg_stat_activity
	  WHERE wait_event = 'heap-truncate-after-index-truncate';
}
step s2_wakeup_index
{
	SELECT injection_points_wakeup('heap-truncate-after-index-truncate');
}

# Cancel after the heap was truncated, before the indexes were.
permutation s1_attach_heap s1_begin s1_insert s1_commit s2_cancel_heap
	s2_wakeup_heap s1_detach_heap s1_check

# Cancel after an index was truncated, before it was rebuilt.
permutation s1_attach_index s1_begin s1_insert s1_commit s2_cancel_index
	s2_wakeup_index s1_detach_index s1_check

# An error after the heap was truncated, before the indexes were.  Holding
# off interrupts does not help here; instead, the aborted transaction leaves
# the table to be truncated again before the next command.
permutation s1_attach_heap_error s1_begin s1_insert s1_commit s2_detach_heap
	s1_check
