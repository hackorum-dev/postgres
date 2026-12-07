# Test COMMENT ON STATISTICS concurrent with a rebuild of the statistics object.

setup
{
	CREATE TABLE stx_comment_tbl (a int, b int);
	CREATE STATISTICS stx_comment ON a, b FROM stx_comment_tbl;
	COMMENT ON STATISTICS stx_comment IS 'old comment';
}

teardown
{
	DROP TABLE stx_comment_tbl;
}

session s1
setup { BEGIN; }
step set_comment { COMMENT ON STATISTICS stx_comment IS 'new comment'; }
step commit_comment { COMMIT; }

session s2
step rebuild { ALTER TABLE stx_comment_tbl ALTER COLUMN a TYPE bigint; }
step read_comment
{
	SELECT obj_description(oid, 'pg_statistic_ext') AS description
	FROM pg_statistic_ext WHERE stxrelid = 'stx_comment_tbl'::regclass;
}

# Both orders should preserve 'new comment'.  The waiting rebuild restores
# 'old comment' because it reads the comment before taking the object lock.
permutation set_comment commit_comment rebuild read_comment
permutation set_comment rebuild commit_comment read_comment
