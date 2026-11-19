# Tests for locking conflicts with VACUUM and ANALYZE commands.

setup
{
	CREATE ROLE regress_vacuum_conflict;
	CREATE TABLE vacuum_tab (a int);
	CREATE TABLE vacuum_parent (a int) PARTITION BY LIST (a);
	CREATE TABLE vacuum_part PARTITION OF vacuum_parent FOR VALUES IN (1);
	CREATE TABLE vacuum_inh_parent (a int);
	CREATE TABLE vacuum_inh_child () INHERITS (vacuum_inh_parent);
}

teardown
{
	DROP TABLE vacuum_tab;
	DROP TABLE vacuum_parent;
	DROP TABLE vacuum_inh_parent CASCADE;
	DROP ROLE regress_vacuum_conflict;
}

session s1
step s1_begin          { BEGIN; }
step s1_lock           { LOCK vacuum_tab IN SHARE UPDATE EXCLUSIVE MODE; }
step s1_lock_part      { LOCK vacuum_part IN SHARE UPDATE EXCLUSIVE MODE; }
step s1_lock_inh       { LOCK vacuum_inh_child IN SHARE UPDATE EXCLUSIVE MODE; }
step s1_commit         { COMMIT; }

session s2
step s2_grant          { ALTER TABLE vacuum_tab OWNER TO regress_vacuum_conflict; }
step s2_auth           { SET ROLE regress_vacuum_conflict; }
step s2_vacuum         { VACUUM vacuum_tab; }
step s2_analyze        { ANALYZE vacuum_tab; }
step s2_vacuum_parent  { VACUUM vacuum_parent; }
step s2_vacfull_parent { VACUUM (FULL) vacuum_parent; }
step s2_analyze_parent { ANALYZE vacuum_parent; }
step s2_vacuum_inh     { VACUUM vacuum_inh_parent; }
step s2_vacfull_inh    { VACUUM (FULL) vacuum_inh_parent; }
step s2_analyze_inh    { ANALYZE vacuum_inh_parent; }
step s2_reset          { RESET ROLE; }

# The role doesn't have privileges to vacuum the table, so VACUUM should
# immediately skip the table without waiting for a lock.
permutation s1_begin s1_lock s2_auth s2_vacuum s1_commit s2_reset
permutation s1_begin s2_auth s2_vacuum s1_lock s1_commit s2_reset
permutation s1_begin s2_auth s1_lock s2_vacuum s1_commit s2_reset
permutation s2_auth s2_vacuum s1_begin s1_lock s1_commit s2_reset

# Same as previously for ANALYZE
permutation s1_begin s1_lock s2_auth s2_analyze s1_commit s2_reset
permutation s1_begin s2_auth s2_analyze s1_lock s1_commit s2_reset
permutation s1_begin s2_auth s1_lock s2_analyze s1_commit s2_reset
permutation s2_auth s2_analyze s1_begin s1_lock s1_commit s2_reset

# The role has privileges to vacuum the table, VACUUM will block if
# another session holds a lock on the table and succeed in all cases.
permutation s1_begin s2_grant s1_lock s2_auth s2_vacuum s1_commit s2_reset
permutation s1_begin s2_grant s2_auth s2_vacuum s1_lock s1_commit s2_reset
permutation s1_begin s2_grant s2_auth s1_lock s2_vacuum s1_commit s2_reset
permutation s2_grant s2_auth s2_vacuum s1_begin s1_lock s1_commit s2_reset

# Same as previously for ANALYZE
permutation s1_begin s2_grant s1_lock s2_auth s2_analyze s1_commit s2_reset
permutation s1_begin s2_grant s2_auth s2_analyze s1_lock s1_commit s2_reset
permutation s1_begin s2_grant s2_auth s1_lock s2_analyze s1_commit s2_reset
permutation s2_grant s2_auth s2_analyze s1_begin s1_lock s1_commit s2_reset

# The role doesn't have privileges to vacuum the partition, so VACUUM and
# ANALYZE on its parent should skip it without waiting for a lock.
permutation s1_begin s1_lock_part s2_auth s2_vacuum_parent s1_commit s2_reset
permutation s1_begin s1_lock_part s2_auth s2_vacfull_parent s1_commit s2_reset
permutation s1_begin s1_lock_part s2_auth s2_analyze_parent s1_commit s2_reset

# Same as previously for an inheritance child
permutation s1_begin s1_lock_inh s2_auth s2_vacuum_inh s1_commit s2_reset
permutation s1_begin s1_lock_inh s2_auth s2_vacfull_inh s1_commit s2_reset
permutation s1_begin s1_lock_inh s2_auth s2_analyze_inh s1_commit s2_reset
