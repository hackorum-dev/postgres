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

-- The polygon operators for directions have no tolerance, unlike those of
-- boxes.  Polygons 1 and 2 end just below and above 110, and 3 and 4 start
-- just above and below 200.
create table spgist_poly_tbl (id int, p polygon);
insert into spgist_poly_tbl
  select 0, polygon(box(point(x, y), point(x + 1, y + 1)))
  from generate_series(0, 39) x, generate_series(0, 39) y;
insert into spgist_poly_tbl values
  (1, '((100,100),(109.9999995,100),(109.9999995,109.9999995))'),
  (2, '((100,100),(110.0000005,100),(110.0000005,110.0000005))'),
  (3, '((200.0000005,200.0000005),(210,200.0000005),(210,210))'),
  (4, '((199.9999995,199.9999995),(210,199.9999995),(210,210))');
create index spgist_poly_tbl_p on spgist_poly_tbl using spgist (p);
set enable_seqscan = off;
select array(select id from spgist_poly_tbl where p << q1 and id > 0) as l,
       array(select id from spgist_poly_tbl where p &< q2 and id > 0) as ol,
       array(select id from spgist_poly_tbl where p <<| q1 and id > 0) as b,
       array(select id from spgist_poly_tbl where p &<| q2 and id > 0) as ob,
       array(select id from spgist_poly_tbl where p >> q2 and id > 0) as r,
       array(select id from spgist_poly_tbl where p &> q1 and id > 0) as "or",
       array(select id from spgist_poly_tbl where p |>> q2 and id > 0) as a,
       array(select id from spgist_poly_tbl where p |&> q1 and id > 0) as oa
  from (values (polygon '((110,110),(120,110),(120,120))',
                polygon '((90,90),(110,90),(110,110))'),
               ('((200,200),(300,200),(300,300))',
                '((150,150),(200,150),(200,200))')) v(q1, q2);
-- ~= has the tolerance for a vertex without a NaN, whatever the others have
insert into spgist_poly_tbl values (5, '((0,0),(1,NaN),(2,2))');
reindex index spgist_poly_tbl_p;
create table spgist_poly_one_tbl as select * from spgist_poly_tbl where id = 5;
create index spgist_poly_one_tbl_p on spgist_poly_one_tbl using spgist (p);
select id from spgist_poly_one_tbl
  where p ~= polygon '((0,0),(1,NaN),(2.0000005,2))';
reset enable_seqscan;
drop table spgist_poly_tbl;
drop table spgist_poly_one_tbl;

-- KNN with a NaN in a key or in the query point
create table spgist_nan_knn_tbl (b box, p polygon);
insert into spgist_nan_knn_tbl
  select b, polygon(b)
  from (select box(point(i, j), point(i + 1, j + 1)) as b
        from generate_series(0, 29) i, generate_series(0, 29) j) s;
insert into spgist_nan_knn_tbl values ('(1,NaN),(0,0)', null);
create index spgist_nan_knn_tbl_b on spgist_nan_knn_tbl using spgist (b);
create index spgist_nan_knn_tbl_p on spgist_nan_knn_tbl using spgist (p);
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
-- a box leaf needs the exact distance to a NaN query point: NaN sorts last
create table spgist_nan_point_tbl (b box);
insert into spgist_nan_point_tbl
  values ('(Infinity,1),(Infinity,0)'), ('(1,1),(0,0)'), ('(2,2),(0,0)');
create index spgist_nan_point_tbl_b on spgist_nan_point_tbl using spgist (b);
select b, b <-> point '(Infinity,NaN)' as d from spgist_nan_point_tbl
  order by b <-> point '(Infinity,NaN)';
-- Boxes with a NaN below inner nodes.  Two thirds of the rows have a NaN in
-- the upper y, so the centroids have it too.
create table spgist_nan_box_tbl (b box);
insert into spgist_nan_box_tbl
  select case i % 3
           when 0 then box(point(x, y), point(x + 1, y + 1))
           when 1 then box(point(x, y), point(x + 1, 'NaN'))
           else box(point(x, y), point('NaN', 'NaN')) end
  from generate_series(0, 5999) i,
       lateral (select i / 3 % 45 as x, i / 3 % 44 as y) s;
create index spgist_nan_box_tbl_b on spgist_nan_box_tbl using spgist (b);
-- rows that the index returns after a farther row: none
select q, count(*) filter (where d < prev) as out_of_order, count(*)
  from (values ('(99,99)'), ('(22.5,22.5)'), ('(99,-50)'), ('(-50,99)')) v(q),
  lateral (select d, lag(d) over (order by n) as prev
           from (select row_number() over () as n, d
                 from (select b <-> q::point as d from spgist_nan_box_tbl
                       order by b <-> q::point) s1) s2) s3
  group by q order by q collate "C";
-- The distance to a polygon with a NaN can be zero although its inner node is
-- far away.  The search finds it too late, which is not to go unnoticed.
insert into spgist_nan_knn_tbl (p)
  values ('((NaN,NaN))'), ('((28,28),(29,28),(29,NaN))');
select p <-> point '(28.5,28.5)' from spgist_nan_knn_tbl
  where p is not null order by p <-> point '(28.5,28.5)' offset 900;
reset enable_seqscan;
reset enable_bitmapscan;
drop table spgist_nan_knn_tbl;
drop table spgist_nan_point_tbl;
drop table spgist_nan_box_tbl;

-- Searches for boxes and polygons with a NaN, below inner nodes.  In the
-- second table few rows have one, so the centroids don't.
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
create table spgist_few_nan_tbl (b box, p polygon);
insert into spgist_few_nan_tbl
  select b, p from spgist_nan_tbl where p::text !~ 'NaN';
insert into spgist_few_nan_tbl
  select box(point(x, x), point('NaN', 'NaN')),
         format('((%s,%s),(NaN,NaN),(%s,%s))', x, x, x + 1, x + 1)::polygon
  from generate_series(0, 44, 4) x;
-- not |&> the query below, by less than the tolerance of the box operator
insert into spgist_few_nan_tbl values
  (null, '((0,29.9999995),(1,NaN),(2,31))');
create index spgist_nan_tbl_b on spgist_nan_tbl using spgist (b);
create index spgist_nan_tbl_p on spgist_nan_tbl using spgist (p);
create index spgist_few_nan_tbl_b on spgist_few_nan_tbl using spgist (b);
create index spgist_few_nan_tbl_p on spgist_few_nan_tbl using spgist (p);
create function spgist_nan_counts(tbl regclass, col text, q text, nan text)
returns table (op text, n bigint) language plpgsql as $$
begin
  foreach op in array array['<<', '&<', '&&', '&>', '>>', '@>', '<@',
                            '<<|', '&<|', '|&>', '|>>', '~=', '~= NaN'] loop
    execute format('select count(*) from %s where %I %s %L', tbl, col,
                   split_part(op, ' ', 1),
                   case op when '~= NaN' then nan else q end) into n;
    return next;
  end loop;
end $$;
-- the same rows as with a sequential scan
set enable_indexscan = off;
set enable_indexonlyscan = off;
set enable_bitmapscan = off;
create table spgist_nan_seq_tbl as
  select t, c, s.* from (values ('spgist_nan_tbl'), ('spgist_few_nan_tbl')) t(t),
    (values ('b', '(20,20),(30,30)', '(8,8),(NaN,NaN)'),
            ('p', '((20,20),(20,30),(30,30),(30,20))',
                  '((8,8),(NaN,NaN),(9,9))')) c(c, q, nan),
    lateral spgist_nan_counts(t::regclass, c, q, nan) s;
reset enable_indexscan;
reset enable_indexonlyscan;
reset enable_bitmapscan;
set enable_seqscan = off;
create table spgist_nan_idx_tbl as
  select t, c, s.* from (values ('spgist_nan_tbl'), ('spgist_few_nan_tbl')) t(t),
    (values ('b', '(20,20),(30,30)', '(8,8),(NaN,NaN)'),
            ('p', '((20,20),(20,30),(30,30),(30,20))',
                  '((8,8),(NaN,NaN),(9,9))')) c(c, q, nan),
    lateral spgist_nan_counts(t::regclass, c, q, nan) s;
reset enable_seqscan;
select t, c, op, s.n as seqscan, i.n as index
  from spgist_nan_seq_tbl s join spgist_nan_idx_tbl i using (t, c, op)
  where s.n <> i.n order by t, c, op;
select t, c, count(*), sum(n) from spgist_nan_idx_tbl group by t, c order by t, c;
drop table spgist_nan_tbl;
drop table spgist_few_nan_tbl;
drop table spgist_nan_seq_tbl;
drop table spgist_nan_idx_tbl;
drop function spgist_nan_counts;
