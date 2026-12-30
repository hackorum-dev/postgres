--
-- Test SP-GiST indexes.
--
-- There are other tests to test different SP-GiST opclasses. This is for
-- testing SP-GiST code itself.

create table spgist_point_tbl(id int4, p point);
create index spgist_point_idx on spgist_point_tbl using spgist(p) with (fillfactor = 75);

-- Test vacuum-root operation. It gets invoked when the root is also a leaf,
-- i.e. the index is very small.
insert into spgist_point_tbl (id, p)
select g, point(g*10, g*10) from generate_series(1, 10) g;
delete from spgist_point_tbl where id < 5;
vacuum spgist_point_tbl;

-- Insert more data, to make the index a few levels deep.
insert into spgist_point_tbl (id, p)
select g,      point(g*10, g*10) from generate_series(1, 10000) g;
insert into spgist_point_tbl (id, p)
select g+100000, point(g*10+1, g*10+1) from generate_series(1, 10000) g;

-- To test vacuum, delete some entries from all over the index.
delete from spgist_point_tbl where id % 2 = 1;

-- And also delete some concentration of values. (SP-GiST doesn't currently
-- attempt to delete pages even when they become empty, but if it did, this
-- would exercise it)
delete from spgist_point_tbl where id < 10000;

vacuum spgist_point_tbl;

-- Test rescan paths (cf. bug #15378)
-- use box and && rather than point, so that rescan happens when the
-- traverse stack is non-empty

create table spgist_box_tbl(id serial, b box);
insert into spgist_box_tbl(b)
select box(point(i,j),point(i+s,j+s))
  from generate_series(1,100,5) i,
       generate_series(1,100,5) j,
       generate_series(1,10) s;
create index spgist_box_idx on spgist_box_tbl using spgist (b);

select count(*)
  from (values (point(5,5)),(point(8,8)),(point(12,12))) v(p)
 where exists(select * from spgist_box_tbl b where b.b && box(v.p,v.p));

-- The point opclass's choose method only uses the spgMatchNode action,
-- so the other actions are not tested by the above. Create an index using
-- text opclass, which uses the others actions.

create table spgist_text_tbl(id int4, t text);
create index spgist_text_idx on spgist_text_tbl using spgist(t);

insert into spgist_text_tbl (id, t)
select g, 'f' || repeat('o', 100) || g from generate_series(1, 10000) g
union all
select g, 'baaaaaaaaaaaaaar' || g from generate_series(1, 1000) g;

-- Do a lot of insertions that have to split an existing node. Hopefully
-- one of these will cause the page to run out of space, causing the inner
-- tuple to be moved to another page.
insert into spgist_text_tbl (id, t)
select -g, 'f' || repeat('o', 100-g) || 'surprise' from generate_series(1, 100) g;

-- Test out-of-range fillfactor values
create index spgist_point_idx2 on spgist_point_tbl using spgist(p) with (fillfactor = 9);
create index spgist_point_idx2 on spgist_point_tbl using spgist(p) with (fillfactor = 101);

-- Modify fillfactor in existing index
alter index spgist_point_idx set (fillfactor = 90);
reindex index spgist_point_idx;

-- Test index over a domain
create domain spgist_text as varchar;
create table spgist_domain_tbl (f1 spgist_text);
create index spgist_domain_idx on spgist_domain_tbl using spgist(f1);
insert into spgist_domain_tbl values('fee'), ('fi'), ('fo'), ('fum');
explain (costs off)
select * from spgist_domain_tbl where f1 = 'fo';
select * from spgist_domain_tbl where f1 = 'fo';

-- test an unlogged table, mostly to get coverage of spgistbuildempty
create unlogged table spgist_unlogged_tbl(id serial, b box);
create index spgist_unlogged_idx on spgist_unlogged_tbl using spgist (b);
insert into spgist_unlogged_tbl(b)
select box(point(i,j))
  from generate_series(1,100,5) i,
       generate_series(1,10,5) j;
-- leave this table around, to help in testing dump/restore

-- Bug #19597: coverage of getQuadrant for a point just over EPSILON from the centroid
create table spgist_quad_fp_tbl(p point);
insert into spgist_quad_fp_tbl select point(i, 5) from generate_series(1, 300) i;
create index spgist_quad_fp_idx on spgist_quad_fp_tbl using spgist(p);
insert into spgist_quad_fp_tbl values (point(3, 5 + 1e-6));

-- Bug #19597: needs exact comparison on one axis, within EPSILON on the other
insert into spgist_quad_fp_tbl values (point(114 - 5e-7, 5 + 1e-6));
set enable_seqscan = off;
select count(*) from spgist_quad_fp_tbl
  where p <@ box(point(113.999999, 5.0000004), point(113.9999999, 5.0000016));

-- test top of box within EPSILON of the centroid
insert into spgist_quad_fp_tbl values (point(200, 5 - 5e-6));
select count(*) from spgist_quad_fp_tbl
  where p <@ box(point(0, 4.99999), point(400, 4.9999995));

-- test ~= match in a different quadrant from the query point
insert into spgist_quad_fp_tbl values (point(0, 5 + 1.5e-6));
select count(*) from spgist_quad_fp_tbl where p ~= point(0, 5 + 6e-7);

-- near zero, ~= can accept points slightly more than EPSILON apart
create table spgist_quad_round_tbl(p point);
insert into spgist_quad_round_tbl
  select point(-i, 1.9073486328125e-06) from generate_series(1, 300) i;
create index spgist_quad_round_idx on spgist_quad_round_tbl using spgist(p);
insert into spgist_quad_round_tbl values (point(0, 9.073486328125e-07));
select count(*) from spgist_quad_round_tbl
  where p ~= point(0, -9.26513671875e-08);
drop table spgist_quad_round_tbl;
reset enable_seqscan;

-- KNN with a NaN in a key or in the query point
create table spgist_nan_knn_tbl (b box, p polygon);
insert into spgist_nan_knn_tbl
  select b, polygon(b)
  from (select box(point(i, j), point(i + 1, j + 1)) as b
        from generate_series(0, 29) i, generate_series(0, 29) j) s;
insert into spgist_nan_knn_tbl values ('(1,NaN),(0,0)', null);
create index spgist_nan_knn_tbl_b on spgist_nan_knn_tbl using spgist (b);
create index spgist_nan_knn_tbl_p on spgist_nan_knn_tbl using spgist (p);
create table spgist_nan_poly_tbl (p polygon);
insert into spgist_nan_poly_tbl values ('((NaN,NaN))');
create index spgist_nan_poly_tbl_p on spgist_nan_poly_tbl using spgist (p);
set enable_seqscan = off;
set enable_bitmapscan = off;
-- a box with a NaN is a leaf key, so its distance comes from the operator
select b <-> point '(0.5,0.5)' from spgist_nan_knn_tbl
  order by b <-> point '(0.5,0.5)' limit 5;
-- a NaN query point gives no bound for the polygons, neither in the leaves nor
-- above them, so all with d1 = 0 have to be found before the first is returned
select p <-> point '(5,NaN)' as d1, p <-> point '(25,25)' as d2
  from spgist_nan_knn_tbl
  order by p <-> point '(5,NaN)', p <-> point '(25,25)' limit 3;
-- the bounding box of this polygon is all NaN, which is no lower bound
select q, (select p <-> q from spgist_nan_poly_tbl order by p <-> q)
  from (values (point '(10,10)'), ('(0.5,0.5)'), ('(1e308,1e308)'),
               ('(Infinity,0)'), ('(-Infinity,-Infinity)'),
               ('(Infinity,Infinity)')) v(q);
-- a box leaf needs the exact distance to a NaN query point: NaN sorts last
create table spgist_nan_point_tbl (b box);
insert into spgist_nan_point_tbl
  values ('(Infinity,1),(Infinity,0)'), ('(1,1),(0,0)'), ('(2,2),(0,0)');
create index spgist_nan_point_tbl_b on spgist_nan_point_tbl using spgist (b);
select b, b <-> point '(Infinity,NaN)' as d from spgist_nan_point_tbl
  order by b <-> point '(Infinity,NaN)';
reset enable_seqscan;
reset enable_bitmapscan;
drop table spgist_nan_knn_tbl;
drop table spgist_nan_poly_tbl;
drop table spgist_nan_point_tbl;

-- Boxes and polygons with a NaN, below inner nodes.  Two thirds of the rows
-- have a NaN in the upper y, so the centroids have it too.
create table spgist_nan_tbl (b box, p polygon);
insert into spgist_nan_tbl
  select case i % 3
           when 0 then box(point(x, y), point(x + 1, y + 1))
           when 1 then box(point(x, y), point(x + 1, 'NaN'))
           else box(point(x, y), point('NaN', 'NaN')) end,
         case i % 3
           when 0 then polygon(box(point(x, y), point(x + 1, y + 1)))
           when 1 then format('((%s,%s),(%s,NaN),(%s,%s))',
                              x, y, x + 1, x + 1, y + 1)::polygon
           else format('((%s,%s),(NaN,NaN),(%s,%s))',
                       x, y, x + 1, y + 1)::polygon end
  from generate_series(0, 5999) i,
       lateral (select i / 3 % 45 as x, i / 3 % 44 as y) s;
-- and a table with just one of them
create table spgist_one_nan_tbl (p polygon);
insert into spgist_one_nan_tbl
  select p from spgist_nan_tbl where p::text !~ 'NaN';
insert into spgist_one_nan_tbl values ('((28,28),(29,NaN),(29,29))');
create index spgist_nan_tbl_b on spgist_nan_tbl using spgist (b);
create index spgist_nan_tbl_p on spgist_nan_tbl using spgist (p);
create index spgist_one_nan_tbl_p on spgist_one_nan_tbl using spgist (p);
set enable_seqscan = off;
set enable_bitmapscan = off;
-- rows that the index returns after a farther row: none
select q, count(*) filter (where d < prev) as out_of_order, count(*)
  from (values ('(99,99)'), ('(22.5,22.5)'), ('(99,-50)'), ('(-50,99)')) v(q),
  lateral (select d, lag(d) over (order by n) as prev
           from (select row_number() over () as n, d
                 from (select b <-> q::point as d from spgist_nan_tbl
                       order by b <-> q::point) s1) s2) s3
  group by q order by q collate "C";
select q, count(*) filter (where d < prev) as out_of_order, count(*)
  from (values ('(99,99)'), ('(22.5,22.5)'), ('(99,-50)'), ('(-50,99)')) v(q),
  lateral (select d, lag(d) over (order by n) as prev
           from (select row_number() over () as n, d
                 from (select p <-> q::point as d from spgist_nan_tbl
                       order by p <-> q::point) s1) s2) s3
  group by q order by q collate "C";
-- <-> is zero for the polygon with a NaN, although the point is not near it
select p, p <-> point '(0,35.5)' as d from spgist_one_nan_tbl
  order by p <-> point '(0,35.5)', p <-> point '(28,28)' limit 1;
-- The other searches have to find the same rows as a sequential scan
set enable_indexscan = off;
set enable_indexonlyscan = off;
set enable_seqscan = on;
select count(*) filter (where b << box '(20,20),(30,30)') as l,
       count(*) filter (where b >> box '(20,20),(30,30)') as r,
       count(*) filter (where b <<| box '(20,20),(30,30)') as below,
       count(*) filter (where b |>> box '(20,20),(30,30)') as above,
       count(*) filter (where b && box '(20,20),(30,30)') as over,
       count(*) filter (where b <@ box '(20,20),(30,30)') as within,
       count(*) filter (where b ~= box '(7,NaN),(6,6)') as same
  from spgist_nan_tbl;
reset enable_indexscan;
reset enable_indexonlyscan;
set enable_seqscan = off;
select (select count(*) from spgist_nan_tbl where b << q) as l,
       (select count(*) from spgist_nan_tbl where b >> q) as r,
       (select count(*) from spgist_nan_tbl where b <<| q) as below,
       (select count(*) from spgist_nan_tbl where b |>> q) as above,
       (select count(*) from spgist_nan_tbl where b && q) as over,
       (select count(*) from spgist_nan_tbl where b <@ q) as within,
       (select count(*) from spgist_nan_tbl where b ~= '(7,NaN),(6,6)') as same
  from (values (box '(20,20),(30,30)')) v(q);
-- If the first boxes are all NaN, so is the centroid of the root.  It must not
-- hide the other boxes.
create table spgist_nan_first_tbl (b box);
create index spgist_nan_first_tbl_b on spgist_nan_first_tbl using spgist (b);
insert into spgist_nan_first_tbl
  select box(point('NaN', 'NaN'), point('NaN', 'NaN'))
  from generate_series(1, 150);
insert into spgist_nan_first_tbl
  select box(point(i, j), point(i + 1, j + 1))
  from generate_series(0, 44) i, generate_series(0, 44) j;
select (select count(*) from spgist_nan_first_tbl where b && q) as over,
       (select count(*) from spgist_nan_first_tbl where b <@ q) as within
  from (values (box '(20,20),(30,30)')) v(q);
reset enable_seqscan;
reset enable_bitmapscan;
drop table spgist_nan_tbl;
drop table spgist_nan_first_tbl;
drop table spgist_one_nan_tbl;
