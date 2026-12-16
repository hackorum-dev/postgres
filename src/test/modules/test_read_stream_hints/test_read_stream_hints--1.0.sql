/* src/test/modules/test_read_stream_hints/test_read_stream_hints--1.0.sql */

-- complain if script is sourced in psql, rather than via CREATE EXTENSION
\echo Use "CREATE EXTENSION test_read_stream_hints" to load this file. \quit

-- Reads nblocks blocks of rel through a read stream and returns the number
-- of buffers it got; raises an error on any mismatch.  See the C file for
-- the arguments.
CREATE FUNCTION test_read_stream_hints(rel regclass,
	nblocks int,
	pause_every int,
	resume_after int,
	pbsize int,
	pattern text,
	hints bool,
	evict bool,
	stream_flags int DEFAULT 0,
	reset_after int DEFAULT 1,
	stop_after int DEFAULT -1,
	hold int DEFAULT 0,
	keep_every int DEFAULT 0,
	bulkread bool DEFAULT false)
RETURNS bigint
AS 'MODULE_PATHNAME' LANGUAGE C STRICT;

-- Number of blocks the latest test_read_stream_hints() call in this session
-- pinned in the buffer the hint ring suggested; -1 if the server is built
-- without injection points.
CREATE FUNCTION test_read_stream_hint_pins()
RETURNS int
AS 'MODULE_PATHNAME' LANGUAGE C STRICT;

-- Reads block blkno with READ_BUFFERS_TRY_RECENT and right, wrong and
-- impossible buffers to try; returns the number tried, raises an error on
-- any mismatch.
CREATE FUNCTION test_read_buffers_try_recent(rel regclass,
	blkno int,
	other_blkno int)
RETURNS int
AS 'MODULE_PATHNAME' LANGUAGE C STRICT;
