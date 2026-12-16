CREATE EXTENSION test_read_stream_hints;

CREATE TABLE rsh_test (a int, pad text) WITH (fillfactor = 10);
INSERT INTO rsh_test SELECT g, repeat('x', 100) FROM generate_series(1, 2000) g;

-- Pairwise combinations of block count, pause interval, resume point,
-- per-buffer data size and block pattern.  The hint ring is 12 deep with
-- stages at 6 and 3, so the values sit on and around those boundaries.
-- resume_after -1 resumes only once the stream has run dry.
CREATE TABLE rsh_cases (nblocks int, pause_every int, resume_after int,
						pbsize int, pattern text);
INSERT INTO rsh_cases VALUES
(13,6,1,0,'seq'), (3,0,-1,8,'dup'), (3,6,2,0,'random'), (13,50,2,8,'dup'),
(4,50,1,8,'random'), (13,12,0,0,'random'), (100,3,20,8,'seq'), (100,1,-1,0,'random'),
(1,12,5,8,'dup'), (100,13,1,0,'dup'), (100,12,11,0,'seq'), (4,0,5,0,'seq'),
(1000,13,-1,8,'seq'), (12,13,0,8,'random'), (1,0,20,0,'random'), (1000,13,20,0,'dup'),
(12,50,11,0,'seq'), (12,6,11,8,'dup'), (3,1,0,0,'seq'), (13,1,5,8,'dup'),
(1,3,1,0,'seq'), (1000,3,1,0,'random'), (3,12,11,0,'random'), (4,12,20,0,'dup'),
(1,50,-1,8,'random'), (4,6,-1,0,'dup'), (1000,0,11,0,'random'), (12,1,20,0,'dup'),
(4,3,0,8,'dup'), (3,3,5,8,'random'), (1,1,11,8,'dup'), (100,0,2,8,'seq'),
(12,12,1,0,'dup'), (12,3,-1,0,'dup'), (13,3,11,8,'random'), (100,13,5,0,'dup'),
(1,6,0,0,'seq'), (1000,6,5,0,'random'), (13,13,-1,0,'seq'), (1000,3,2,0,'seq'),
(1000,1,1,8,'dup'), (4,13,2,8,'seq'), (4,1,2,8,'dup'), (4,13,11,0,'seq'),
(100,50,0,8,'random'), (13,0,1,8,'seq'), (1000,50,20,0,'seq'), (1000,0,0,0,'seq'),
(12,0,2,8,'dup'), (1000,12,2,0,'random'), (12,50,5,0,'dup'), (3,50,20,8,'seq'),
(100,6,20,8,'dup'), (13,0,20,0,'random'), (1,13,2,0,'random'), (100,12,-1,0,'random'),
(3,13,1,8,'seq');

-- Each query runs every case with the table cached and again starting from
-- evicted buffers, where the stream looks ahead and starts I/O.

-- Without the flag, as a check of the test itself
SELECT count(*) AS cases,
	   count(*) FILTER (WHERE test_read_stream_hints('rsh_test', nblocks,
			pause_every, resume_after, pbsize, pattern, false, evict) = nblocks) AS passed
FROM rsh_cases, (VALUES (false), (true)) e(evict);

-- Prefetch and pin by the peeked buffer ID
SET read_stream_hints = pin;
SELECT count(*) AS cases,
	   count(*) FILTER (WHERE test_read_stream_hints('rsh_test', nblocks,
			pause_every, resume_after, pbsize, pattern, true, evict) = nblocks) AS passed
FROM rsh_cases, (VALUES (false), (true)) e(evict);

-- Prefetch only
SET read_stream_hints = prefetch;
SELECT count(*) AS cases,
	   count(*) FILTER (WHERE test_read_stream_hints('rsh_test', nblocks,
			pause_every, resume_after, pbsize, pattern, true, evict) = nblocks) AS passed
FROM rsh_cases, (VALUES (false), (true)) e(evict);

-- Flag set but hints disabled
SET read_stream_hints = off;
SELECT count(*) AS cases,
	   count(*) FILTER (WHERE test_read_stream_hints('rsh_test', nblocks,
			pause_every, resume_after, pbsize, pattern, true, evict) = nblocks) AS passed
FROM rsh_cases, (VALUES (false), (true)) e(evict);

-- With the table cached, most blocks are pinned in the buffer the ring
-- peeked, and none when the setting forbids it.  -1 means that the server
-- has no injection points and cannot tell.
SELECT count(*) > 0 AS cached FROM rsh_test;
SET read_stream_hints = pin;
SELECT test_read_stream_hints('rsh_test', 100, 0, 0, 8, 'seq', true, false);
SELECT n = -1 OR n >= 80 AS pinned_by_hint FROM test_read_stream_hint_pins() n;
-- The same without per-buffer data, which is what lets the stream use its
-- fast path
SELECT test_read_stream_hints('rsh_test', 100, 0, 0, 0, 'seq', true, false);
SELECT n = -1 OR n >= 80 AS pinned_by_hint_fast FROM test_read_stream_hint_pins() n;
SET read_stream_hints = prefetch;
SELECT test_read_stream_hints('rsh_test', 100, 0, 0, 8, 'seq', true, false);
SELECT n = -1 OR n = 0 AS not_pinned_by_hint FROM test_read_stream_hint_pins() n;
SET read_stream_hints = pin;

-- A block that comes again six blocks later is peeked while the read of its
-- first occurrence may still be in flight, so the suggested buffer is one
-- this backend has pinned and that is not valid yet.
SELECT test_read_stream_hints('rsh_test', 400, 0, 0, pbsize, 'far', true, true)
FROM (VALUES (0), (8)) p(pbsize);
RESET read_stream_hints;

-- StartReadBuffers() told to try right, wrong and impossible buffers
SELECT test_read_buffers_try_recent('rsh_test', 5, 9) >= 10 AS ok;

DROP TABLE rsh_cases;
DROP TABLE rsh_test;
DROP EXTENSION test_read_stream_hints;
