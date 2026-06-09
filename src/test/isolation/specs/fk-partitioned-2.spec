# Make sure that FKs referencing partitioned tables actually work.
setup {
  drop table if exists ppk, pfk, pfk1;
  create table ppk (a int primary key) partition by list (a);
  create table ppk1 partition of ppk for values in (1);
  insert into ppk values (1);
  create table pfk (a int references ppk) partition by list (a);
  create table pfk1 partition of pfk for values in (1);
}

session s0
step s0 {
  ALTER TABLE pfk DROP CONSTRAINT pfk_a_fkey;
  ALTER TABLE pfk ADD CONSTRAINT pfk_a_fkey FOREIGN KEY (a) REFERENCES ppk (a) LOCK KEY INDEX;
}
# Foreign key defined only on partition pfk1, not on its parent pfk
step s0r {
  ALTER TABLE pfk DROP CONSTRAINT pfk_a_fkey;
  ALTER TABLE pfk1 ADD CONSTRAINT pfk1_a_fkey FOREIGN KEY (a) REFERENCES ppk (a);
}
step s0p {
  ALTER TABLE pfk DROP CONSTRAINT pfk_a_fkey;
  ALTER TABLE pfk1 ADD CONSTRAINT pfk1_a_fkey FOREIGN KEY (a) REFERENCES ppk (a) LOCK KEY INDEX;
}

session s1
step s1b	{	begin; }
step s1d	{	delete from ppk where a = 1; }
step s1dl	{	delete from ppk1 where a = 1; }
step s1c	{	commit; }

session s2
step s2b	{	begin; }
step s2bs	{	begin isolation level serializable; select 1; }
step s2i	{	insert into pfk values (1); }
step s2c	{	commit; }
step s2s	{	select f.a, exists (select from ppk p where p.a = f.a) as has_pk from pfk f; }

teardown	{	drop table ppk, pfk, pfk1; }

permutation    s1b s1d  s2b  s2i s1c s2c
permutation s0 s1b s1d  s2b  s2i s1c s2c
permutation    s1b s1d  s2bs s2i s1c s2c
permutation s0 s1b s1d  s2bs s2i s1c s2c
permutation    s1b s2b  s1d  s2i s1c s2c
permutation s0 s1b s2b  s1d  s2i s1c s2c
permutation    s1b s2bs s1d  s2i s1c s2c
permutation s0 s1b s2bs s1d  s2i s1c s2c
permutation    s1b s2b  s2i  s1d s2c s1c
permutation s0 s1b s2b  s2i  s1d s2c s1c
permutation    s1b s2bs s2i  s1d s2c s1c
permutation s0 s1b s2bs s2i  s1d s2c s1c

# Same, but deleting directly from the referenced leaf partition rather than
# through the partitioned root.
permutation    s1b s1dl s2b  s2i s1c s2c s2s
permutation s0 s1b s1dl s2b  s2i s1c s2c s2s
permutation    s1b s1dl s2bs s2i s1c s2c s2s
permutation s0 s1b s1dl s2bs s2i s1c s2c s2s
permutation    s1b s2b  s1dl s2i s1c s2c s2s
permutation s0 s1b s2b  s1dl s2i s1c s2c s2s
permutation    s1b s2bs s1dl s2i s1c s2c s2s
permutation s0 s1b s2bs s1dl s2i s1c s2c s2s
permutation    s1b s2b  s2i  s1dl s2c s1c s2s
permutation s0 s1b s2b  s2i  s1dl s2c s1c s2s
permutation    s1b s2bs s2i  s1dl s2c s1c s2s
permutation s0 s1b s2bs s2i  s1dl s2c s1c s2s

# The foreign key exists only on partition pfk1, and the insert reaches pfk1
# through its parent pfk, so only pfk's statement-level triggers fire.
permutation s0r s1b s1d  s2b s2i  s1c s2c s2s
permutation s0p s1b s1d  s2b s2i  s1c s2c s2s
permutation s0r s1b s2b  s2i s1d  s2c s1c s2s
permutation s0p s1b s2b  s2i s1d  s2c s1c s2s
permutation s0r s1b s1dl s2b s2i  s1c s2c s2s
permutation s0p s1b s1dl s2b s2i  s1c s2c s2s
permutation s0r s1b s2b  s2i s1dl s2c s1c s2s
permutation s0p s1b s2b  s2i s1dl s2c s1c s2s
