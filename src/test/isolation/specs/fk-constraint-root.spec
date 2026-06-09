# LOCK KEY INDEX foreign keys lock the root of the constraint's partition
# hierarchy.  Reparenting an intermediate partition constraint changes a
# leaf's root without changing the leaf's own pg_constraint row, so a cached
# leaf entry may keep using the old root after DETACH.  That must not let a
# concurrent delete of a referenced row through.
setup
{
  CREATE TABLE fcr_pk (id int PRIMARY KEY);
  INSERT INTO fcr_pk VALUES (1);
  CREATE TABLE fcr_parent (id int REFERENCES fcr_pk LOCK KEY INDEX)
    PARTITION BY RANGE (id);
  CREATE TABLE fcr_mid (id int REFERENCES fcr_pk LOCK KEY INDEX)
    PARTITION BY RANGE (id);
  CREATE TABLE fcr_leaf PARTITION OF fcr_mid FOR VALUES FROM (0) TO (10);
}

teardown { DROP TABLE fcr_parent, fcr_mid, fcr_pk CASCADE; }

session writer
step warm { INSERT INTO fcr_leaf VALUES (1); }
step begin_writer { BEGIN; }
step insert_leaf { INSERT INTO fcr_leaf VALUES (1); }
step commit_writer { COMMIT; }

session ddl
step begin_ddl { BEGIN; }
step attach_mid { ALTER TABLE fcr_parent ATTACH PARTITION fcr_mid FOR VALUES FROM (0) TO (10); }
step detach_mid { ALTER TABLE fcr_parent DETACH PARTITION fcr_mid; }
step commit_ddl { COMMIT; }

session deleter
step delete_pk { DELETE FROM fcr_pk WHERE id = 1; }

# Attach and detach each change only the intermediate constraint's parent.
permutation warm attach_mid begin_writer insert_leaf delete_pk commit_writer
permutation attach_mid warm detach_mid begin_writer insert_leaf delete_pk commit_writer
# A direct leaf insert prevents detaching an intermediate ancestor until commit.
permutation attach_mid begin_writer insert_leaf detach_mid commit_writer delete_pk
# An insert that waited for detach still conflicts with the delete.
permutation attach_mid warm begin_ddl detach_mid begin_writer insert_leaf commit_ddl delete_pk commit_writer
