setup
{
	CREATE EXTENSION injection_points;
	CREATE TABLE ssi_commit_overlap_20000 (k int PRIMARY KEY, v int NOT NULL);
	INSERT INTO ssi_commit_overlap_20000
	SELECT g, 0 FROM generate_series(1, 20000) g;
}

teardown
{
	DROP TABLE ssi_commit_overlap_20000;
	DROP EXTENSION injection_points;
}

session s1
setup { SELECT injection_points_set_local(); }
step s1_begin { BEGIN ISOLATION LEVEL SERIALIZABLE; }
step s1_update { UPDATE ssi_commit_overlap_20000 SET v = 2 WHERE k = 1; }
step s1_attach { SELECT injection_points_attach('xact-commit-after-procarray-end', 'wait'); }
step s1_commit { COMMIT; }

session s2
setup { SET enable_seqscan = off; }
step s2_begin { BEGIN ISOLATION LEVEL SERIALIZABLE; }
step s2_read_a { SELECT v FROM ssi_commit_overlap_20000 WHERE k = 1; }
step s2_update_b { UPDATE ssi_commit_overlap_20000 SET v = 3 WHERE k = 15000; }
step s2_commit { COMMIT; }

session s3
setup { SET enable_seqscan = off; }
step s3_begin { BEGIN ISOLATION LEVEL SERIALIZABLE READ ONLY; }
step s3_read_a { SELECT v FROM ssi_commit_overlap_20000 WHERE k = 1; }
step s3_read_b { SELECT v FROM ssi_commit_overlap_20000 WHERE k = 15000; }
step s3_commit { COMMIT; }

session control
step wake_s1
{
	SELECT injection_points_detach('xact-commit-after-procarray-end');
	SELECT injection_points_wakeup('xact-commit-after-procarray-end');
}
step wake_barrier { SELECT 1; }

session verify
step verify_rows { SELECT k, v FROM ssi_commit_overlap_20000 WHERE k IN (1, 15000) ORDER BY k; }

permutation
	s1_begin
	s1_update
	s2_begin
	s2_read_a
	s2_update_b
	s1_attach
	s1_commit
	s3_begin
	s3_read_a
	s2_commit
	wake_s1(s1_commit)
	wake_barrier
	s3_read_b
	s3_commit
	verify_rows
