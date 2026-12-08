# Rolling back SET CONSTRAINTS releases the lock taken by the foreign key
# check.  A later update must still check the replacement tuple.

setup
{
  CREATE TABLE pktable (id int PRIMARY KEY);
  INSERT INTO pktable VALUES (1), (2);
  CREATE TABLE fktable (a int REFERENCES pktable DEFERRABLE INITIALLY DEFERRED);
  INSERT INTO fktable VALUES (1);
}

teardown
{
  DROP TABLE fktable, pktable;
}

session s1
step s1b		{ BEGIN; }
step s1upd		{ UPDATE fktable SET a = 2; }
step s1save		{ SAVEPOINT s; }
step s1check		{ SET CONSTRAINTS ALL IMMEDIATE; }
step s1rollback	{ ROLLBACK TO SAVEPOINT s; }
step s1retouch	{ UPDATE fktable SET a = a; }
step s1c		{ COMMIT; }

session s2
step s2del		{ DELETE FROM pktable WHERE id = 2; }

permutation s1b s1upd s1save s1check s1rollback s2del s1retouch s1c
