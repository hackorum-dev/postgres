# Test sequence usage and concurrent sequence DDL

setup
{
    CREATE SEQUENCE seq1;
    CREATE SEQUENCE seq2 CACHE 10;
}

teardown
{
    DROP SEQUENCE seq1, seq2;
}

session s1
setup           { BEGIN; }
step s1alter    { ALTER SEQUENCE seq1 MAXVALUE 10; }
step s1alter2   { ALTER SEQUENCE seq1 MAXVALUE 20; }
step s1restart  { ALTER SEQUENCE seq1 RESTART WITH 5; }
step s1restart2 { ALTER SEQUENCE seq2 RESTART WITH 5; }
step s1setval   { SELECT setval('seq1', 5); }
step s1setval2  { SELECT setval('seq2', 100); }
step s1commit   { COMMIT; }

session s2
step s2begin    { BEGIN; }
step s2save     { SAVEPOINT s; }
step s2rollback { ROLLBACK TO s; }
step s2nv       { SELECT nextval('seq1') FROM generate_series(1, 15); }
step s2nv2      { SELECT nextval('seq2'); }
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
permutation s1setval s2nv s1commit

# nextval doesn't release lock until transaction end, so s1alter2 has
# to wait for s2commit.
permutation s2begin s2nv s1alter2 s2commit s1commit

# setval() does not affect values already cached by another session.
permutation s2nv2 s1setval2 s1commit s2nv2

# The lock taken by nextval() is held until the end of the top-level
# transaction, even if the subtransaction that took it is rolled back.
# Once the restart is committed, s2 must discard its cached values.
permutation s2begin s2save s2nv2 s2rollback s1restart2 s2nv2 s2commit s1commit s2nv2

# Values cached by an earlier transaction don't exempt nextval() from
# taking the lock, so s1restart2 has to wait for s2commit.
permutation s2nv2 s2begin s2nv2 s1restart2 s2commit s1commit
