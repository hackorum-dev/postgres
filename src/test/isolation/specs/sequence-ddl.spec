# Test sequence usage and concurrent sequence DDL

setup
{
    CREATE SEQUENCE seq1 CACHE 10;
}

teardown
{
    DROP SEQUENCE seq1;
}

session s1
setup           { BEGIN; }
step s1alter    { ALTER SEQUENCE seq1 MAXVALUE 10; }
step s1alter2   { ALTER SEQUENCE seq1 MAXVALUE 20; }
step s1restart  { ALTER SEQUENCE seq1 RESTART WITH 5; }
step s1setval   { SELECT setval('seq1', 100); }
step s1commit   { COMMIT; }

session s2
step s2begin    { BEGIN; }
step s2save     { SAVEPOINT seq_save; }
step s2rollback { ROLLBACK TO seq_save; }
step s2nv       { SELECT nextval('seq1') FROM generate_series(1, 15); }
step s2cached   { SELECT nextval('seq1'); }
step s2commit   { COMMIT; }

permutation s1alter s1commit s2nv

# Prior to PG10, the s2nv step would see the uncommitted s1alter
# change, but now it waits.
permutation s1alter s2nv s1commit

# Prior to PG10, the s2nv step would see the uncommitted s1restart
# change, but now it waits.
permutation s1restart s2nv s1commit

# In contrast to ALTER setval() is non-transactional, so it doesn't
# have to wait.
permutation s1restart s2nv s1commit

# nextval doesn't release lock until transaction end, so s1alter2 has
# to wait for s2commit.
permutation s2begin s2nv s1alter2 s2commit s1commit

# Even if the first call was in an aborted subtransaction, DDL must wait
# for the top-level transaction while cached values are still being used.
# After the DDL commits, the next call must check the restarted storage.
permutation s2begin s2save s2cached s2rollback s1restart s2cached s2commit s1commit s2cached

# Another session's setval does not invalidate already-reserved values.
permutation s2begin s2cached s1setval s1commit s2cached s2commit
