# Test ALTER STATISTICS SET STATISTICS concurrent with a rebuild.

setup
{
	CREATE TABLE stx_target_tbl (a int, b int, c int);
	CREATE STATISTICS stx_target ON a, c FROM stx_target_tbl;
	CREATE STATISTICS stx_blocker ON b, c FROM stx_target_tbl;
	ALTER STATISTICS stx_target SET STATISTICS 77;
}

teardown
{
	DROP TABLE stx_target_tbl;
}

session s1
setup { BEGIN; }
step set_target { ALTER STATISTICS stx_target SET STATISTICS 0; }
# A no-op owner change holds up deletion without itself locking stx_target.
step lock_blocker { ALTER STATISTICS stx_blocker OWNER TO CURRENT_USER; }
step commit_target { COMMIT; }

session s2
# Alter a first so that the rebuild processes stx_target before stx_blocker.
step rebuild
{
	ALTER TABLE stx_target_tbl
		ALTER COLUMN a TYPE bigint,
		ALTER COLUMN b TYPE bigint;
}
step read_target
{
	SELECT stxstattarget FROM pg_statistic_ext
	WHERE stxrelid = 'stx_target_tbl'::regclass AND stxname = 'stx_target';
}

# Both orders should preserve 0.  The waiting rebuild restores 77 instead.
permutation set_target lock_blocker commit_target rebuild read_target
permutation set_target lock_blocker rebuild commit_target read_target
