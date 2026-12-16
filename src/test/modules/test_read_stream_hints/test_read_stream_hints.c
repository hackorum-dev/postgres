/*--------------------------------------------------------------------------
 *
 * test_read_stream_hints.c
 *		Test read streams opened with READ_STREAM_HIT_HINTS.
 *
 * A read stream consumer that checks block order, per-buffer data and
 * pause/resume behavior.  The callback pauses the stream every pause_every
 * blocks; the consumer resumes it after reading resume_after more buffers,
 * or only once the stream runs dry when resume_after is negative.  With
 * evict, the relation's buffers are evicted first; keep_every then reads
 * every keep_every'th block back in, for a mix of hits and misses.
 *
 * stream_flags is ORed into the stream's flags.  The stream is reset after
 * reset_after buffers and started over (never if negative), and ended after
 * stop_after buffers (if not negative).  The consumer keeps the latest hold
 * buffers pinned.  bulkread passes a BAS_BULKREAD strategy.
 *
 * Copyright (c) 2026, PostgreSQL Global Development Group
 *
 * IDENTIFICATION
 *		src/test/modules/test_read_stream_hints/test_read_stream_hints.c
 *
 * -------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/relation.h"
#include "common/pg_prng.h"
#include "fmgr.h"
#include "storage/bufmgr.h"
#include "storage/ipc.h"
#include "storage/read_stream.h"
#include "utils/builtins.h"
#include "utils/injection_point.h"
#include "utils/memdebug.h"
#include "utils/rel.h"

PG_MODULE_MAGIC;

/*
 * Where the server is built with injection points, count the blocks that
 * StartReadBuffers() pins in the buffer it was told to try, so that the
 * tests can tell that path from the fallback to a normal lookup.
 */
#define RECENT_HIT_POINT "read-buffers-recent-buffer-hit"

static int	recent_hits = 0;

#ifdef USE_INJECTION_POINTS
extern PGDLLEXPORT void hint_test_recent_hit(const char *name,
											 const void *private_data,
											 void *arg);

void
hint_test_recent_hit(const char *name, const void *private_data, void *arg)
{
	recent_hits++;
}

static void
hint_test_detach(int code, Datum arg)
{
	InjectionPointDetach(RECENT_HIT_POINT);
}
#endif

/* Start counting.  Returns false if the server cannot count. */
static bool
hint_test_count_hits(void)
{
#ifdef USE_INJECTION_POINTS
	static bool attached = false;

	if (!attached)
	{
		InjectionPointAttach(RECENT_HIT_POINT, "test_read_stream_hints",
							 "hint_test_recent_hit", NULL, 0);
		before_shmem_exit(hint_test_detach, (Datum) 0);
		attached = true;
	}
	recent_hits = 0;
	return true;
#else
	return false;
#endif
}

typedef struct HintTestState
{
	BlockNumber *blocks;
	int			n;
	int			next;
	int			pause_every;
	int			paused_at;		/* value of next at the latest pause */
	bool		paused;
	size_t		pbsize;
} HintTestState;

/* Byte i of the per-buffer data of the seq'th block. */
static inline uint8
hint_test_byte(int64 seq, size_t i)
{
	return (uint8) (seq * 31 + i * 7 + 1);
}

static BlockNumber
hint_test_cb(ReadStream *stream, void *callback_private_data, void *per_buffer_data)
{
	HintTestState *s = callback_private_data;

	if (s->paused)
		elog(ERROR, "callback called while paused, next=%d", s->next);
	if (s->next >= s->n)
		return InvalidBlockNumber;
	if (s->pause_every > 0 && s->next > 0 &&
		s->next % s->pause_every == 0 && s->paused_at != s->next)
	{
		s->paused = true;
		s->paused_at = s->next;
		return read_stream_pause(stream);
	}
	for (size_t i = 0; i < s->pbsize; i++)
		((uint8 *) per_buffer_data)[i] = hint_test_byte(s->next, i);
	return s->blocks[s->next++];
}

#define HINT_TEST_MAX_HOLD 4
#define HINT_TEST_STREAM_FLAGS \
	(READ_STREAM_MAINTENANCE | READ_STREAM_SEQUENTIAL | READ_STREAM_FULL | \
	 READ_STREAM_USE_BATCHING)

PG_FUNCTION_INFO_V1(test_read_stream_hints);
Datum
test_read_stream_hints(PG_FUNCTION_ARGS)
{
	Oid			relid = PG_GETARG_OID(0);
	int			n = PG_GETARG_INT32(1);
	int			pause_every = PG_GETARG_INT32(2);
	int			resume_after = PG_GETARG_INT32(3);
	int			pbsize = PG_GETARG_INT32(4);
	char	   *pattern = text_to_cstring(PG_GETARG_TEXT_PP(5));
	bool		hints = PG_GETARG_BOOL(6);
	bool		evict = PG_GETARG_BOOL(7);
	int			stream_flags = PG_GETARG_INT32(8);
	int			reset_after = PG_GETARG_INT32(9);
	int			stop_after = PG_GETARG_INT32(10);
	int			hold = PG_GETARG_INT32(11);
	int			keep_every = PG_GETARG_INT32(12);
	bool		bulkread = PG_GETARG_BOOL(13);
	Relation	rel = relation_open(relid, AccessShareLock);
	BlockNumber nblocks = RelationGetNumberOfBlocks(rel);
	HintTestState s = {0};
	pg_prng_state prng;
	ReadStream *stream;
	BufferAccessStrategy strategy = NULL;
	int			flags = READ_STREAM_DEFAULT;
	int64		consumed = 0;
	int			since = 0;
	Buffer		held[HINT_TEST_MAX_HOLD];
	int			nheld = 0;

	if (nblocks == 0 || n < 0 || pbsize < 0 || pbsize > 64 ||
		(stream_flags & ~HINT_TEST_STREAM_FLAGS) != 0 ||
		hold < 0 || hold > HINT_TEST_MAX_HOLD || keep_every < 0)
		elog(ERROR, "bad arguments");

	pg_prng_seed(&prng, 42);
	s.blocks = palloc(sizeof(BlockNumber) * Max(n, 1));
	for (int i = 0; i < n; i++)
	{
		if (strcmp(pattern, "seq") == 0)
			s.blocks[i] = i % nblocks;
		else if (strcmp(pattern, "dup") == 0 && (i % 2) == 1)
			s.blocks[i] = s.blocks[i - 1];
		else if (strcmp(pattern, "far") == 0 && (i % 8) == 7)
			s.blocks[i] = s.blocks[i - 6];
		else
			s.blocks[i] = pg_prng_uint64_range(&prng, 0, nblocks - 1);
	}
	s.n = n;
	s.pause_every = pause_every;
	s.paused_at = -1;
	s.pbsize = pbsize;

	flags |= stream_flags;
	if (hints)
		flags |= READ_STREAM_HIT_HINTS;
	if (bulkread)
		strategy = GetAccessStrategy(BAS_BULKREAD);

	/* Start from misses, so that the stream looks ahead and does I/O. */
	if (evict)
	{
		int32		evicted;
		int32		flushed;
		int32		skipped;

		EvictRelUnpinnedBuffers(rel, &evicted, &flushed, &skipped);
		for (int i = 0; keep_every > 0 && i < n; i += keep_every)
			ReleaseBuffer(ReadBuffer(rel, s.blocks[i]));
	}
	stream = read_stream_begin_relation(flags, strategy, rel, MAIN_FORKNUM,
										hint_test_cb, &s, pbsize);

	/*
	 * Take some buffers and start over, so that the case also resets a stream
	 * whose ring holds blocks.
	 */
	if (n > 1 && reset_after >= 0)
	{
		for (int i = 0; i < reset_after; i++)
		{
			Buffer		buf = read_stream_next_buffer(stream, NULL);

			if (!BufferIsValid(buf))
				break;
			ReleaseBuffer(buf);
		}
		read_stream_reset(stream);
		s.next = 0;
		s.paused = false;
		s.paused_at = -1;
	}
	(void) hint_test_count_hits();

	while (stop_after < 0 || consumed < stop_after)
	{
		void	   *pbd = NULL;
		Buffer		buf = read_stream_next_buffer(stream, pbsize ? &pbd : NULL);

		if (!BufferIsValid(buf))
		{
			if (!s.paused)
				break;
			s.paused = false;
			since = 0;
			read_stream_resume(stream);
			continue;
		}
		if (consumed >= n)
			elog(ERROR, "stream returned more than %d buffers", n);
		if (BufferGetBlockNumber(buf) != s.blocks[consumed])
			elog(ERROR, "buffer %lld is block %u, expected %u",
				 (long long) consumed, BufferGetBlockNumber(buf), s.blocks[consumed]);
		if (pbsize > 0)
			VALGRIND_CHECK_MEM_IS_DEFINED(pbd, pbsize);
		for (int i = 0; i < pbsize; i++)
		{
			if (((uint8 *) pbd)[i] != hint_test_byte(consumed, i))
				elog(ERROR, "buffer %lld carries wrong per-buffer data at byte %d",
					 (long long) consumed, i);
		}
		if (hold > 0)
		{
			if (nheld == hold)
			{
				ReleaseBuffer(held[0]);
				memmove(&held[0], &held[1], sizeof(Buffer) * --nheld);
			}
			held[nheld++] = buf;
		}
		else
			ReleaseBuffer(buf);
		consumed++;

		if (s.paused && resume_after >= 0)
		{
			if (since++ >= resume_after)
			{
				s.paused = false;
				since = 0;
				read_stream_resume(stream);
			}
		}
		else
			since = 0;
	}

	read_stream_end(stream);
	while (nheld > 0)
		ReleaseBuffer(held[--nheld]);
	if (strategy)
		FreeAccessStrategy(strategy);
	relation_close(rel, AccessShareLock);
	PG_RETURN_INT64(consumed);
}

/*
 * Number of blocks that the latest test_read_stream_hints() call in this
 * session pinned in the buffer the hint ring suggested, or -1 if the server
 * is built without injection points and cannot tell, or has no hint ring.
 */
PG_FUNCTION_INFO_V1(test_read_stream_hint_pins);
Datum
test_read_stream_hint_pins(PG_FUNCTION_ARGS)
{
#if defined(USE_INJECTION_POINTS) && defined(PG_HAVE_PREFETCH_MEM)
	PG_RETURN_INT32(recent_hits);
#else
	PG_RETURN_INT32(-1);
#endif
}

/* Read blkno with READ_BUFFERS_TRY_RECENT and the given guess. */
static Buffer
read_with_guess(Relation rel, BlockNumber blkno, Buffer guess)
{
	ReadBuffersOperation op = {0};
	Buffer		buf = InvalidBuffer;

	op.rel = rel;
	op.smgr = RelationGetSmgr(rel);
	op.persistence = rel->rd_rel->relpersistence;
	op.forknum = MAIN_FORKNUM;
	op.recent_buffer = guess;
	if (StartReadBuffer(&op, &buf, blkno, READ_BUFFERS_TRY_RECENT))
		WaitReadBuffers(&op);
	if (BufferGetBlockNumber(buf) != blkno)
		elog(ERROR, "guess %d for block %u returned block %u",
			 guess, blkno, BufferGetBlockNumber(buf));
	return buf;
}

/*
 * Check that StartReadBuffers() with READ_BUFFERS_TRY_RECENT returns the
 * right block whatever buffer it is told to try: the right one, one holding
 * another block, one that has been evicted, one whose read this backend has
 * started and not waited for, and values that are not shared buffers at all.  Returns the number of guesses tried.
 */
PG_FUNCTION_INFO_V1(test_read_buffers_try_recent);
Datum
test_read_buffers_try_recent(PG_FUNCTION_ARGS)
{
	Oid			relid = PG_GETARG_OID(0);
	BlockNumber blkno = PG_GETARG_INT32(1);
	BlockNumber other_blkno = PG_GETARG_INT32(2);
	Relation	rel = relation_open(relid, AccessShareLock);
	Buffer		right = ReadBuffer(rel, blkno);
	Buffer		other = ReadBuffer(rel, other_blkno);
	Buffer		guesses[] = {right, other, InvalidBuffer, 1, NBuffers,
	NBuffers + 1, PG_INT32_MAX, -1, PG_INT32_MIN};
	bool		flushed;
	Buffer		buf;
	int			tried = 0;

	if (blkno == other_blkno)
		elog(ERROR, "bad arguments");

	for (int i = 0; i < lengthof(guesses); i++)
	{
		bool		counting = hint_test_count_hits();

		buf = read_with_guess(rel, blkno, guesses[i]);
		/* The block cannot have moved, since it is pinned. */
		if (buf != right)
			elog(ERROR, "guess %d returned buffer %d, expected %d",
				 guesses[i], buf, right);
		/* Only the right guess may have been used. */
		if (counting && recent_hits != (guesses[i] == right ? 1 : 0))
			elog(ERROR, "guess %d was used %d times", guesses[i], recent_hits);
		ReleaseBuffer(buf);
		tried++;
	}

	/* A guess whose buffer has been evicted */
	ReleaseBuffer(right);
	ReleaseBuffer(other);
	if (EvictUnpinnedBuffer(right, &flushed))
	{
		ReleaseBuffer(read_with_guess(rel, blkno, right));
		tried++;
	}

	/*
	 * A guess naming a buffer that this backend has pinned and started to
	 * read, but not waited for.  Depending on io_method the buffer may be
	 * valid by now; where it is not, it must not be pinned by the guess.
	 */
	right = ReadBuffer(rel, blkno);
	ReleaseBuffer(right);
	if (EvictUnpinnedBuffer(right, &flushed))
	{
		ReadBuffersOperation op = {0};
		Buffer		reading = InvalidBuffer;

		op.rel = rel;
		op.smgr = RelationGetSmgr(rel);
		op.persistence = rel->rd_rel->relpersistence;
		op.forknum = MAIN_FORKNUM;
		if (StartReadBuffer(&op, &reading, blkno, 0))
		{
			buf = read_with_guess(rel, blkno, reading);
			if (buf != reading)
				elog(ERROR, "block %u is in buffers %d and %d",
					 blkno, reading, buf);
			ReleaseBuffer(buf);
			WaitReadBuffers(&op);
		}
		ReleaseBuffer(reading);
		tried++;
	}

	/* A guess holding another block, pinned by this backend */
	right = ReadBuffer(rel, blkno);
	buf = read_with_guess(rel, other_blkno, right);
	if (buf == right)
		elog(ERROR, "a buffer holding another block was returned");
	ReleaseBuffer(buf);
	ReleaseBuffer(right);
	tried++;

	relation_close(rel, AccessShareLock);
	PG_RETURN_INT32(tried);
}
