/*-------------------------------------------------------------------------
 *
 * undolog.c
 *		Undo log manager for PostgreSQL
 *
 * This module logs the cleanup procedures required during a transaction abort.
 * The information is recorded in WAL-logged files to ensure post-crash
 * recovery runs the necessary cleanup procedures.
 *
 * Checkpoint-lifetime undo logs are stored separately in durable files
 * identified by WAL record LSNs. They are not WAL-logged and are removed
 * once the durable redo pointer has advanced past their LSNs.
 *
 * Portions Copyright (c) 1996-2024, PostgreSQL Global Development Group
 * Portions Copyright (c) 1994, Regents of the University of California
 *
 * src/backend/access/transam/undolog.c
 *
 *-------------------------------------------------------------------------
 */

#include "postgres.h"

#include <sys/stat.h>

#include "lib/stringinfo.h"
#include "access/parallel.h"
#include "access/undolog.h"
#include "access/twophase_rmgr.h"
#include "access/twophase.h"
#include "access/xact.h"
#include "access/xlog.h"
#include "access/xloginsert.h"
#include "catalog/storage_ulog.h"
#include "miscadmin.h"
#include "storage/fd.h"
#include "storage/procarray.h"
#include "storage/subsystems.h"
#include "utils/memutils.h"


#define ULOG_FILE_MAGIC 0x474f4c55	/* 'ULOG' in little-endian */

/* Resource manager definition */
typedef struct RmgrUndoData
{
	const char *rm_name;
	void	(*rm_undo) (ULogRecord *record,
						ULogContext context, ULogAction action);
	void	(*rm_undo_cleanup) (void);
} RmgrUndoData;

#define PG_RMGR(symname,name,redo,desc,identify,startup,cleanup,mask,decode,undo,undo_desc,undo_identify,undo_cleanup) \
	{ name, undo, undo_cleanup },

static RmgrUndoData	RmgrUndo[RM_MAX_ID + 1] = {
#include "access/rmgrlist.h"
};
#undef PG_RMGR

/*
 * Undo log shared data.
 *
 * Undo log records are first stored in a fixed number of fixed-length slots,
 * each placed in shared memory and keyed by top transaction IDs. When a slot
 * becomes full, its data is flushed to a file named after the full transaction
 * ID, and the slot then stores the subsequent part. During each checkpoint,
 * all slots are flushed to disk then emptied. If a new transaction arrives and
 * no slot is available, the slot with the oldest transaction ID is
 * evicted. Although the number of slots and the buffer length could be made
 * configurable, they are currently fixed.
 */
#define ULOG_SLOT_NUM	    32
#define ULOG_SLOT_BUF_LEN 1024

typedef struct ULogSlot
{
	LWLock				lock;
	FullTransactionId	xid;	/* Full XID of the slot-owning transaction */
	off_t				off;	/* offset of in-memory data in file */
	int					len;	/* in-memory data length */
	bool				crashed;/* the xid is prepared and experienced a crash*/
	uint8				buf[ULOG_SLOT_BUF_LEN]; /* in-memory data */
} ULogSlot;

/* struct for data stored in shared memory */
typedef struct ULogSharedData
{
	ULogSlot			slots[ULOG_SLOT_NUM];
} ULogSharedData;

/*
 * Struct for top-level management local variables.
 *
 * Stored in local memory. current_slot is the ID of the slot (described later)
 * that this backend currently considers itself to be using. current_xid is the
 * transaction ID that the slot should hold. Since another process can steal a
 * slot under use, current_xid is used to verify if the slot pointed by
 * current_slot is indeed the one this process is using.
 */
typedef struct ULogLocalData
{
	int					current_slot;	/* slot id used by current xact */
	FullTransactionId	current_xid;	/* full xid of the current xact */
	ULogSharedData	   *shared_area;	/* undolog shared memory area */
} ULogLocalData;

static ULogLocalData ULogLocal;

static void UndoLogShmemRequest(void *arg);
static void UndoLogShmemInit(void *arg);

const ShmemCallbacks UndoLogShmemCallbacks = {
	.request_fn = UndoLogShmemRequest,
	.init_fn = UndoLogShmemInit,
};

/* short cut macros */
#define ULogShared			(ULogLocal.shared_area)
#define SlotIsInMemory(s)	((s)->off == sizeof(ULogFileHeader))

static void undolog_process_ulog_slot(ULogSlot *slot,
									  ULogContext cxt, ULogAction action);

/*
 * Shared memory initializer functions
 */
static void
UndoLogShmemRequest(void *arg)
{
	ShmemRequestStruct(.name = "Undolog Shared State",
					   .size = MAXALIGN(sizeof(ULogSharedData)),
					   .ptr = (void **) &ULogShared,
		);
}

static void
UndoLogShmemInit(void *arg)
{
	/* initialize all slots as unused */
	for (int i = 0 ; i < ULOG_SLOT_NUM ; i++)
	{
		ULogSlot *slot = &ULogShared->slots[i];

		slot->xid = InvalidFullTransactionId;
		LWLockInitialize(&slot->lock, LWTRANCHE_UNDOLOG_DATA);
	}
}

/*
 * InitUndoLog() – perform per-process initialization of the undo log system
 */
void
InitUndoLog(void)
{
	/* shouldn't be called from postmaster */
	Assert(IsUnderPostmaster || !IsPostmasterEnvironment);

	ULogLocal.current_slot = -1;
	ULogLocal.current_xid = InvalidFullTransactionId;
}

/* Generate the file name for a checkpoint-lifetime undo log. */
static inline void
UndoLogSetLSNFilename(char *buf, XLogRecPtr lsn)
{
	Assert(XLogRecPtrIsValid(lsn));
	snprintf(buf, MAXPGPATH, "%s/%08X_%08X",
			 UNDOLOG_DIR, LSN_FORMAT_ARGS(lsn));
}

/*
 * undolog_file_size()
 *
 * Returns the size of the file corresponding to the specified xid.
 * Returns 0 if the file does not exist.
 * If the file exists, this function always returns a positive value.
 */
static Size
undolog_file_size(FullTransactionId xid)
{
	char fname[MAXPGPATH];
	struct stat statbuf;

	UndoLogSetXidFilename(fname, xid);

	if (stat(fname, &statbuf) < 0)
	{
		if (errno != ENOENT)
			ereport(FATAL,
					errcode_for_file_access(),
					errmsg("failed to stat ulog file \"%s\": %m", fname));
		return 0;
	}

	if (statbuf.st_size < sizeof(ULogFileHeader))
		ereport(FATAL,
				errcode_for_file_access(),
				errmsg("unexpected undo log file size %d, expected at least %d: \"%s\"",
					   (int) statbuf.st_size, (int) sizeof(ULogFileHeader),
					   fname));

	return statbuf.st_size;
}

/*
 * undolog_flush_slot - flushes a slot into file
 *
 * Flushes the slot data to the undo log file, then clears the slot.
 * The caller must ensure that the slot is not modified while this function is
 * executing.
 * Creates the file if it does not already exist.
 * If keep is true, the emptied slot remains assigned to the previous xid.
 */
static void
undolog_flush_slot(ULogSlot *slot, bool keep, bool header_update)
{
	char fname[MAXPGPATH];
	int fd;
	int ret;

	/* return if no data */
	if (slot->len == 0)
		return;

	UndoLogSetXidFilename(fname, slot->xid);

	fd = BasicOpenFile(fname, PG_BINARY | O_WRONLY | O_CREAT);
	if (fd < 0)
		ereport(FATAL,
				errcode_for_file_access(),
				errmsg("failed to open or create undo file \"%s\": %m", fname));

	/*
	 * Write the file header if this is the first time the undo log is
	 * being written. The slot buffer doesn't include the header part, so we
	 * write it manually.
	 */
	if (slot->off == sizeof(ULogFileHeader) || header_update)
	{
		ULogFileHeader fheader;
		Size		   len = sizeof(fheader);

		fheader.magic = ULOG_FILE_MAGIC;
		fheader.crashed = slot->crashed;
		ret = pg_pwrite(fd, &fheader, len, 0);
		if (ret != len)
			ereport(FATAL,
					errcode_for_file_access(),
					errmsg("failed to write undo file \"%s\": %m", fname));
	}

	ret = pg_pwrite(fd,	slot->buf, slot->len, slot->off);

	if (ret != slot->len)
		ereport(FATAL,
				errcode_for_file_access(),
				errmsg("failed to write undo file \"%s\": %m", fname));

	if (pg_fdatasync(fd) != 0)
		ereport(FATAL,
				errcode_for_file_access(),
				errmsg("failed to sync undo file \"%s\": %m", fname));
	close(fd);

	/* clear the slot buffer */
	slot->off += slot->len;
	slot->len = 0;

	/* release this slot */
	if (!keep)
		slot->xid = InvalidFullTransactionId;

	return;
}

/*
 * undolog_find_slot() - returns a slot for the specified top-level xid
 *
 * The returned slot is exclusively locked. If create is true, a new slot is
 * created and returned if the undo log does not exist; otherwise, NULL is
 * returned.  If redo is true, XLOG writes are skipped.
 */
static ULogSlot *
undolog_find_slot(FullTransactionId xid, bool create, bool redo)
{
	ULogSlot   *slot;
	int			slot_to_use;
	int			invalid_slot;
	int			oldest_slot;
	off_t		file_off = 0;

	Assert(FullTransactionIdIsValid(xid));

	/* fast path for currently active slot */
	if (ULogLocal.current_slot > -1)
	{
		slot = &ULogShared->slots[ULogLocal.current_slot];

		LWLockAcquire(&slot->lock, LW_EXCLUSIVE);

		/* return the slot if it is still used for the xid */
		if (FullTransactionIdEquals(slot->xid, xid))
		{
			Assert(slot->off >= sizeof(ULogFileHeader));
			return slot;
		}

		LWLockRelease(&slot->lock);

		/*
		 * No other processes are expected to acquire a slot for this xid.
		 * Continue searching for an available slot.
		 */
		ULogLocal.current_slot = -1;
		ULogLocal.current_xid = InvalidFullTransactionId;
	}

	/*
	 * During normal operation, no slots are in use for the target xid at this
	 * point. If we are not creating an undo log and the ongoing on-disk file
	 * is not present, return NULL without looping over the slots.  In
	 * contrast, during recovery, since a slot may be in use for the target
	 * xid, avoid querying the file system and search the slot array instead.
	 */
	if (!redo)
	{
		file_off = undolog_file_size(xid);
		if (file_off == 0 && !create)
			return NULL;
	}

	/* Search the slot array */
	slot_to_use = -1;
	invalid_slot = -1;
	oldest_slot = -1;
	for (int i = 0 ; i < ULOG_SLOT_NUM ; i++)
	{
		slot = &ULogShared->slots[i];

		LWLockAcquire(&slot->lock, LW_EXCLUSIVE);

		/*
		 * A slot may be in use for the xid during recovery. If found, set it
		 * as the current slot and return it immediately.
		 */
		if (redo)
		{
			if (FullTransactionIdEquals(slot->xid, xid))
			{
				/* release any locked candidate slot, if any */
				if (oldest_slot >= 0)
				{
					LWLockRelease(&ULogShared->slots[oldest_slot].lock);
					oldest_slot = -1;
				}
				else if (invalid_slot >= 0)
				{
					LWLockRelease(&ULogShared->slots[invalid_slot].lock);
					invalid_slot = -1;
				}

				Assert (oldest_slot < 0 && invalid_slot < 0);
				ULogLocal.current_slot = i;
				ULogLocal.current_xid = xid;
				return slot;
			}

			if (invalid_slot >= 0)
			{
				Assert(redo);
				LWLockRelease(&slot->lock);
				continue;
			}
		}

		if (!FullTransactionIdIsValid(slot->xid))
		{
			/* release oldest_slot, if any */
			if (oldest_slot >= 0)
			{
				LWLockRelease(&ULogShared->slots[oldest_slot].lock);
				oldest_slot = -1;
			}

			invalid_slot = i;

			/* use it outside recovery */
			if (!redo)
				break;
		}
		else if (oldest_slot < 0)
			oldest_slot = i;
		else if (FullTransactionIdPrecedes(slot->xid,
										   ULogShared->slots[oldest_slot].xid))
		{
			/* switch to the new candidate */
			Assert(oldest_slot >= 0);
			LWLockRelease(&ULogShared->slots[oldest_slot].lock);
			oldest_slot = i;
		}
		else
			LWLockRelease(&slot->lock); /* keep the current candidate */
	}

	/* exactly one of invalid_slot or oldest_slot must be valid */
	Assert((invalid_slot < 0) != (oldest_slot < 0));

	if (invalid_slot >= 0)
		slot_to_use = invalid_slot;
	else
		slot_to_use = oldest_slot;

	/*
	 * If we reach this point during recovery, it means no slots are in use for
	 * the target XID, and slot_to_use holds a slot available for
	 * eviction. Check for the on-disk file to determine whether to create a
	 * new slot, reuse the existing one to continue writing, or skip the XID if
	 * creating a new slot is not allowed.
	 */
	if (redo)
	{
		file_off = undolog_file_size(xid);

		if (file_off == 0 && !create)
		{
			LWLockRelease(&ULogShared->slots[slot_to_use].lock);
			return NULL;
		}
	}

	slot = &ULogShared->slots[slot_to_use];

	/* flush the buffered data if any */
	if (FullTransactionIdIsValid(slot->xid))
		undolog_flush_slot(slot, false, false);

	/*
	 * A partially written file may exist for this xid. In that case, set the
	 * offset based on the file size.
	 */
	ULogLocal.current_slot = slot_to_use;
	ULogLocal.current_xid = slot->xid = xid;
	slot->off = file_off;
	slot->len = 0;

	if (slot->off > 0)
	{
		/* load the header information */
		char fname[MAXPGPATH];
		int  fd;
		ULogFileHeader fheader;

		Assert(slot->off >= sizeof(ULogFileHeader));

		UndoLogSetXidFilename(fname, xid);
		fd = BasicOpenFile(fname, PG_BINARY | O_RDONLY);
		if (read(fd, &fheader, sizeof(ULogFileHeader))
			!= sizeof(ULogFileHeader))
			ereport(FATAL,
					errcode_for_file_access(),
					errmsg("failed to read undo log file \"%s\": %m", fname));
		close(fd);

		slot->crashed = fheader.crashed;
	}
	else
	{
		if (!redo)
		{
			/*
			 * Since slot->off == 0, this is the first time we're going to
			 * write an undo record for this xid, so emit a WAL record for undo
			 * log creation.  We don't waste slot or WAL space for the header
			 * part. It will be written by undolog_flush_slot().
			 */
			xl_ulog_create crec;
			XLogRecPtr	recptr;
		
			crec.xid = xid;

			XLogBeginInsert();
			XLogRegisterData((char *) &crec, sizeof(crec));
			recptr = XLogInsert(RM_ULOG_ID, XLOG_ULOG_CREATE);

			XLogFlush(recptr);
		}

		/* Set the offset past the file header, which will be written later. */
		slot->off = sizeof(ULogFileHeader);
	}

	return slot;
}

/*
 * undolog_mark_xid_as_crashed() - Mark an undo log file as "crashed"
 *
 * When executing an undo log file, this attribute will be passed to the "undo"
 * rmgr callback functions.
 */
static void
undolog_mark_xid_as_crashed(FullTransactionId xid)
{
	ULogSlot	*slot;

	slot = undolog_find_slot(xid, false, true);
	if (!slot)
		return;

	Assert(!slot->crashed);
	slot->crashed = true;
	undolog_flush_slot(slot, false, true);
	LWLockRelease(&slot->lock);
}

/*
 * undolog_remove_file() - Removes a file identified by a full XID or LSN.
 *
 * The file must already have been closed.
 */
static void
undolog_remove_file(FullTransactionId xid, XLogRecPtr lsn)
{
	char		fname[MAXPGPATH];
	struct stat statbuf;
	bool		undo_by_xid = FullTransactionIdIsValid(xid);
	int			elevel;

	/*
	 * Failure to remove a transactional undo log is fatal, whereas obsolete
	 * checkpoint-lifetime undo logs can safely be left behind.
	 */
	elevel = (undo_by_xid ? FATAL : WARNING);

	Assert(undo_by_xid != XLogRecPtrIsValid(lsn));

	if (undo_by_xid)
		UndoLogSetXidFilename(fname, xid);
	else
		UndoLogSetLSNFilename(fname, lsn);

	if (stat(fname, &statbuf) < 0)
	{
		if (errno != ENOENT)
			ereport(elevel,
					errcode_for_file_access(),
					errmsg("stat failed for undo file \"%s\": %m", fname));

		return;
	}

	durable_unlink(fname, elevel);
}

/*
 * undolog_drop_ulog() - Releases slot then remove file if any.
 */
static void
undolog_drop_ulog(FullTransactionId xid, bool redo)
{
	bool		found = false;

	Assert(FullTransactionIdIsValid(xid));

	/*
	 * If the shortcut is dangling, it means our slot has been reassigned to
	 * another xid, and no slot is currently associated with our xid outside
	 * recovery. In this case, any contents have already been written to the
	 * corresponding file. In contrast, during recovery, we need to continue
	 * searching the slot array for the xid.
	 */
	if (ULogLocal.current_slot >= 0)
	{
		ULogSlot *slot = &ULogShared->slots[ULogLocal.current_slot];

		LWLockAcquire(&slot->lock, LW_EXCLUSIVE);

		if (FullTransactionIdEquals(slot->xid, xid))
		{
			slot->xid = InvalidFullTransactionId;
			found = true;
		}

		LWLockRelease(&slot->lock);

		/*
		 * Reset ULogLocal values only during normal operation. During
		 * recovery, it may point to an active transaction other than the
		 * current target.
		 */
		if (!redo || found)
		{
			ULogLocal.current_slot = -1;
			ULogLocal.current_xid = InvalidFullTransactionId;
		}
	}

	/*
	 * During recovery, ULogLocal may switch between values from multiple
	 * concurrently running transactions. If it doesn't currently point to the
	 * slot for the target transaction, we have to take the hard way and scan
	 * all slots to find it. Since the checkpointer may access the same slots
	 * at the same time, the lock is required.
	 */
	if (redo && !found)
	{
		/* assuming the number of slots is quite small */
		for (int i = 0 ; i < ULOG_SLOT_NUM ; i++)
		{
			ULogSlot *slot = &ULogShared->slots[i];

			LWLockAcquire(&slot->lock, LW_EXCLUSIVE);
			if (FullTransactionIdEquals(slot->xid, xid))
			{
				slot->xid = InvalidFullTransactionId;
				LWLockRelease(&slot->lock);
				break;
			}

			LWLockRelease(&slot->lock);
		}
	}

	/* remove the file if any */
	undolog_remove_file(xid, InvalidXLogRecPtr);
}

/*
 * undolog_write_bytes(): common routine for writing data into a slot.
 */
static void
undolog_write_bytes(ULogSlot *slot, const void *data, int len)
{
	int			remain;
	const char *p;

	/* append the record to the slot */
	remain = len;
	p = data;
	while (remain > 0)
	{
		int writelen;

		/* flush if the slot is full */
		if (slot->len >= ULOG_SLOT_BUF_LEN)
			undolog_flush_slot(slot, true, false);

		writelen = Min(ULOG_SLOT_BUF_LEN - slot->len, remain);

		memcpy(slot->buf + slot->len, p , writelen);

		remain -= writelen;
		p += writelen;
		slot->len += writelen;
	}
}

/*
 * UndoLogWrite() - Writes an undolog record
 *
 * This write is WAL-logged.
 */
void
UndoLogWrite(RmgrId rmgr, uint8 info, void *data, int len)
{
	FullTransactionId topxid;
	FullTransactionId subxid;
	xl_ulog_write	wrec;
	ULogRecord		urec;
	XLogRecPtr		recptr;
	ULogSlot	   *slot;
	int				ureclen;

	Assert(!RecoveryInProgress());
	Assert(!IsParallelWorker());

	if (!IsUnderPostmaster)
		return;

	/*
	 * The following lines may assign new transaction IDs. While this is
	 * somewhat clumsy, the caller needs to assign them soon.
	 */
	topxid = GetTopFullTransactionId();
	subxid = GetCurrentFullTransactionId();

	/* the caller may set rmgr bits only */
	Assert((info & ~ULR_RMGR_INFO_MASK) == 0);

	/* acquire a slot for this xid */
	slot =  undolog_find_slot(topxid, true, false);

	/* build undo record */
	ureclen = sizeof(ULogRecord) + len;
	urec.ul_tot_len = ureclen;
	urec.ul_rmid = rmgr;
	urec.ul_info = info;
	urec.ul_xid = subxid;

	/* Build the XLOG record for this undo log record. */
	wrec.topxid = topxid;
	wrec.subxid = subxid;
	wrec.off = slot->off + slot->len;
	wrec.len = ureclen;

	XLogBeginInsert();
	XLogRegisterData((char *) &wrec, sizeof(wrec));
	XLogRegisterData((char *) &urec, sizeof(urec));
	XLogRegisterData((char *) data, len);
	recptr = XLogInsert(RM_ULOG_ID, XLOG_ULOG_WRITE);

	/*
	 * It is crucial to flush the XLOG record immediately, as it is needed to
	 * cancel the action taken if this transaction crashes before the commit.
	 */
	XLogFlush(recptr);

	undolog_write_bytes(slot, (void *)&urec, sizeof(urec));
	undolog_write_bytes(slot, data, len);
	LWLockRelease(&slot->lock);
}

/*
 * UndoLogWriteLSN() - Write a checkpoint-lifetime undo log.
 *
 * Each LSN identifies a single complete record. The caller must serialize
 * writes for the same LSN and ensure that the log is not already obsolete.
 * Publish the file atomically so that recovery never sees a partial record.
 * Unlike transactional undo logs, these writes are not WAL-logged.
 */
void
UndoLogWriteLSN(XLogRecPtr lsn, RmgrId rmgr, uint8 info, void *data, int len)
{
	char		fname[MAXPGPATH];
	char		tmpname[MAXPGPATH];
	ULogFileHeader fheader = {0};
	ULogRecord	urec = {0};
	Size		filesize;
	char	   *buf;
	int			fd;

	Assert(XLogRecPtrIsValid(lsn));
	Assert((info & ~ULR_RMGR_INFO_MASK) == 0);
	Assert(len >= 0);

	if (len < 0 || (Size) len > MaxAllocSize - sizeof(fheader) - sizeof(urec))
		elog(ERROR, "invalid checkpoint-lifetime undo log record length: %d", len);

	UndoLogSetLSNFilename(fname, lsn);
	snprintf(tmpname, sizeof(tmpname), "%s/%08X_%08X.tmp",
			 UNDOLOG_DIR, LSN_FORMAT_ARGS(lsn));

	fheader.magic = ULOG_FILE_MAGIC;
	urec.ul_tot_len = sizeof(urec) + len;
	urec.ul_rmid = rmgr;
	urec.ul_info = info;
	urec.ul_xid = InvalidFullTransactionId;

	filesize = sizeof(fheader) + urec.ul_tot_len;
	buf = palloc(filesize);
	memcpy(buf, &fheader, sizeof(fheader));
	memcpy(buf + sizeof(fheader), &urec, sizeof(urec));
	if (len > 0)
		memcpy(buf + sizeof(fheader) + sizeof(urec), data, len);

	/* A previous crash may have left an incomplete temporary file. */
	fd = BasicOpenFile(tmpname, PG_BINARY | O_WRONLY | O_CREAT | O_TRUNC);
	if (fd < 0)
		ereport(FATAL,
				(errcode_for_file_access(),
				 errmsg("failed to open or create undo file \"%s\": %m", tmpname)));

	if (pg_pwrite(fd, buf, filesize, 0) != filesize)
		ereport(FATAL,
				(errcode_for_file_access(),
				 errmsg("failed to write undo file \"%s\": %m", tmpname)));

	if (close(fd) != 0)
		ereport(FATAL,
				(errcode_for_file_access(),
				 errmsg("failed to close undo file \"%s\": %m", tmpname)));

	pfree(buf);

	/* durable_rename() syncs the file and the containing directory. */
	durable_rename(tmpname, fname, FATAL);
}

/*
 * ulog_process_ulog() - Processes the undo log for an xid.
 *
 * This function is called during recovery to process commit/abort records,
 * and in normal operation to finish prepared transactions.
 */
static void
undolog_process_ulog(FullTransactionId xid, bool isCommit, bool prepared)
{
	ULogSlot *slot;

	slot = undolog_find_slot(xid, false, true);
	if (slot)
	{
		ULogContext cxt;
		ULogAction action;

		if (isCommit)
			action = ULOGACT_COMMIT;
		else
			action = ULOGACT_ABORT;

		/*
		 * Invoke undo handlers in the following cases:
		 *
		 * - always during recovery;
		 * - outside recovery, only for prepared transactions that survived
		 *   a crash.
		 *
		 * This function is called outside recovery only for finishing prepared
		 * transactions, so the latter case is represented by slot->crashed.
		 */
		if (!prepared || slot->crashed)
		{
			if (slot->crashed)
				cxt = ULOGCXT_CRASHED_PREPARED;
			else
				cxt = ULOGCXT_INRECOVERY;

			undolog_process_ulog_slot(slot, cxt, action);
		}

		LWLockRelease(&slot->lock);
	}
}

/*
 * ulog_process_ulog_slot() - Processes an undo log slot.
 *
 * This function is intended to be used when the caller has already acquired a
 * locked undo log slot and wants to process it.
 */
static void
undolog_process_ulog_slot(ULogSlot *slot, ULogContext cxt, ULogAction action)
{
	char *buf = NULL;
	const char *p;
	char *endptr;

	/*
	 * If the entire undo log fits within the slot buffer, simply pass it to
	 * the undo callbacks.
	 */
	if (SlotIsInMemory(slot))
	{
		p = (const char *) slot->buf;
		endptr = (char *) slot->buf + slot->len;
	}
	else
	{
		/*
		 * The slot has spilled to the on-disk file. Assemble the complete undo
		 * log image in a temporary memory block, then pass it to the undo
		 * callbacks.
		 */
		char fname[MAXPGPATH];
		int fd = -1;
		struct stat sb;
		ULogFileHeader *phead;
		Size		nread = 0;

		UndoLogSetXidFilename(fname, slot->xid);

		fd = BasicOpenFile(fname, PG_BINARY | O_RDONLY);
		if (stat(fname, &sb) < 0)
			ereport(FATAL,
					errcode_for_file_access(),
					errmsg("could not stat undo log file \"%s\": %m", fname));
		buf = palloc(sb.st_size + slot->len);
		while (nread < sb.st_size)
		{
			ssize_t r;

			r = read(fd, buf + nread, sb.st_size - nread);
			if (r < 0)
				ereport(FATAL,
						errcode_for_file_access(),
						errmsg("failed to read undo log file \"%s\": %m",
							   fname));
			if (r == 0)
				ereport(FATAL,
						errcode_for_file_access(),
						errmsg("unexpected EOF while reading undo log file \"%s\"", fname));
			nread += r;
		}

		close(fd);

		memcpy(buf + sb.st_size, slot->buf, slot->len);

		p = buf;
		endptr = buf + sb.st_size + slot->len;
		phead = (ULogFileHeader *) p;
		p += sizeof(*phead);
		if (phead->magic != ULOG_FILE_MAGIC)
			ereport(FATAL,
					errcode_for_file_access(),
					errmsg("magic does not match for undo log file \"%s\"", fname));
	}

	/* loop over all undo log records */
	while (p < endptr)
	{
		ULogRecord *rec = (ULogRecord *)p;

		RmgrUndo[rec->ul_rmid].rm_undo(rec, cxt, action);

		p += rec->ul_tot_len;
	}

	if (buf)
		pfree(buf);

	/* invoke end-of-xact callbacks */
	for (int rmid = 0; rmid <= RM_MAX_ID; rmid++)
	{
		if (RmgrUndo[rmid].rm_name != NULL &&
			RmgrUndo[rmid].rm_undo_cleanup != NULL)
			RmgrUndo[rmid].rm_undo_cleanup();
	}
}

static FullTransactionId
undolog_get_fxid_from_xid(TransactionId xid)
{
	FullTransactionId	next_fxid;
	TransactionId		next_xid;
	FullTransactionId	fxid;
	uint32				epoch;

	LWLockAcquire(XactTruncationLock, LW_SHARED);
	next_fxid = TransamVariables->nextXid;
	LWLockRelease(XactTruncationLock);

	/* Generate full xid for xid based on next_fxid */
	next_xid = XidFromFullTransactionId(next_fxid);
	epoch = EpochFromFullTransactionId(next_fxid);

	/* adjust epoch for wrapped-around xids */
	if (xid > next_xid)
		epoch--;

	fxid = FullTransactionIdFromEpochAndXid(epoch, xid);

	return fxid;
}

/*
 * AtEOXact_UndoLog() - At end-of-xact processing of undo logs.
 *
 * Cleans up any undo logs emitted by the transaction, if present.
 * During normal operation, the caller should pass InvalidTransactionId as xid.
 * During recovery, it should pass the target transaction ID.
 */
void
AtEOXact_UndoLog(TransactionId xid, bool isCommit)
{
	FullTransactionId fxid = ULogLocal.current_xid;
	bool	redo = false;

	if (TransactionIdIsValid(xid))
	{
		fxid = undolog_get_fxid_from_xid(xid);

		redo = true;
		undolog_process_ulog(fxid, isCommit, false);
	}

	if (FullTransactionIdIsValid(fxid))
		undolog_drop_ulog(fxid, redo);
}

/*
 * AtPrepare_UndoLog()
 *
 * Flush undo log slot if used then blow away the xid list for the current
 * transaction. The file will be removed at commit of the prepared transaction.
 */
void
AtPrepare_UndoLog(void)
{
	FullTransactionId fxid = GetTopFullTransactionId();
	ULogSlot		 *slot = undolog_find_slot(fxid, false, false);

	Assert(!RecoveryInProgress());

	if (slot)
	{
		undolog_flush_slot(slot, false, false);
		LWLockRelease(&slot->lock);
	}
}

/*
 * AtCommitPrepared_UndoLog()
 *
 */
void
AtCommitPrepared_UndoLog(TransactionId xid, bool isCommit)
{
	FullTransactionId fxid = undolog_get_fxid_from_xid(xid);

	Assert(!RecoveryInProgress());

	undolog_process_ulog(fxid, isCommit, true);
	undolog_drop_ulog(fxid, false);
}

/*
 * UndoLogCleanup() - On-recovery cleanup of undo log
 *
 * This function is called after ULOG file consistency is established, either
 * when recovery reaches consistency or after recovery finishes if hot standby
 * is not active.
 *
 * - At end-of-recovery cleanup, dangling prepared transactions are kept,
 *   because their final outcome is still undecided and will be determined by
 *   COMMIT/ROLLBACK PREPARED later. They are marked as crashed so that undo
 *   handlers can distinguish that case when they are eventually processed.
 *
 * - Other dangling transactions cannot commit anymore, so they are treated as
 *   aborted and their undo logs are processed and removed.
 */
void
UndoLogCleanup(void)
{
	FullTransactionId processed_xids[ULOG_SLOT_NUM];
	int				nprocessed_xids = 0;
	DIR			   *dirdesc;
	struct dirent  *de;
	char			fname[MAXPGPATH];
	char		   *p;

	/* process in-memory undo log slots first */
	for (int i = 0 ; i < ULOG_SLOT_NUM ; i++)
	{
		ULogSlot	   *slot = &ULogShared->slots[i];
		ULogAction		action;

		LWLockAcquire(&slot->lock, LW_EXCLUSIVE);
		if (FullTransactionIdIsValid(slot->xid))
		{
			if (TwoPhaseXidExists(slot->xid, false))
				action = ULOGACT_PROCESS_PREPARED;
			else

				action = ULOGACT_ABORT;

			undolog_process_ulog_slot(slot, ULOGCXT_RECOVERY_CLEANUP, action);
			LWLockRelease(&slot->lock);

			processed_xids[nprocessed_xids++] = slot->xid;

			if (action == ULOGACT_ABORT)
				undolog_drop_ulog(slot->xid, true);
			else if (!slot->crashed)
				undolog_mark_xid_as_crashed(slot->xid);
		}
		else
			LWLockRelease(&slot->lock);
	}

	/* then look into on-disk files */
	snprintf(fname, MAXPGPATH, "%s/", UNDOLOG_DIR);
	p = fname + strlen(fname);

	dirdesc = AllocateDir(UNDOLOG_DIR);
	while ((de = ReadDir(dirdesc, UNDOLOG_DIR)) != NULL)
	{
		FullTransactionId	log_fxid;
		TransactionId		log_xid;
		FullTransactionId	oldest_fxid;
		TransactionId		oldest_xid;
		ULogSlot		   *slot;
		ULogAction			action;
		bool				skip = 0;

		if (strlen(de->d_name) != 16 ||
			strspn(de->d_name, "0123456789abcdef") < strlen(de->d_name))
			continue;

		strcpy(p, de->d_name);

		/*
		 *  Make sure the log's xid is valid.
		 */
		log_fxid = FullTransactionIdFromU64(strtou64(de->d_name, NULL, 16));
		log_xid = XidFromFullTransactionId(log_fxid);

		LWLockAcquire(XactTruncationLock, LW_SHARED);
		oldest_xid = TransamVariables->oldestClogXid;
		LWLockRelease(XactTruncationLock);

		oldest_fxid = undolog_get_fxid_from_xid(oldest_xid);

		/* check the ulog xid */
		if (FullTransactionIdPrecedes(log_fxid, oldest_fxid))
			ereport(FATAL,
					errcode_for_file_access(),
					errmsg("undolog found for too-old transaction %llu",
						   (long long unsigned int) U64FromFullTransactionId(log_fxid)));

		/* All transactions with undo log must be in-progress. */
		if (!TransactionIdIsInProgress(log_xid))
			ereport(FATAL,
					errcode_for_file_access(),
					errmsg("undolog found for non-active transaction: %llu",
						   (long long unsigned int) U64FromFullTransactionId(log_fxid)));

		/* skip already-processed xids to avoid processing the same one twice */
		for (int i = 0 ; i < nprocessed_xids ; i++)
		{
			if (FullTransactionIdEquals(log_fxid, processed_xids[i]))
			{
				skip = true;
				break;
			}
		}
		if (skip)
			continue;

		/*
		 * Create a slot for the file then process it. Since the log file is
		 * guaranteed to exist, undolog_find_slot must return a valid slot.
		 */
		slot = undolog_find_slot(log_fxid, false, true);
		Assert(slot);

		if (TwoPhaseXidExists(log_fxid, false))
			action = ULOGACT_PROCESS_PREPARED;
		else
			action = ULOGACT_ABORT;

		undolog_process_ulog_slot(slot, ULOGCXT_RECOVERY_CLEANUP, action);

		LWLockRelease(&slot->lock);

		if (action == ULOGACT_ABORT)
			undolog_drop_ulog(log_fxid, true);
		else if (!slot->crashed)
			undolog_mark_xid_as_crashed(log_fxid);
	}
	FreeDir(dirdesc);
}

/*
 * undolog_redo()
 *
 * Recovery routine for undo logs.
 */
void
undolog_redo(XLogReaderState *record)
{
	uint8		info = XLogRecGetInfo(record) & ~XLR_INFO_MASK;

	if (info == XLOG_ULOG_CREATE)
	{
		ULogSlot	   *slot;
		xl_ulog_create *rec = (xl_ulog_create *) XLogRecGetData(record);

		slot = undolog_find_slot(rec->xid, true, true);
		Assert(slot);
		LWLockRelease(&slot->lock);
	}
	else if (info == XLOG_ULOG_WRITE)
	{
		ULogSlot	   *slot;
		xl_ulog_write  *rec = (xl_ulog_write *) XLogRecGetData(record);

		/* we shouldn't have a record at the beginning of a file */
		Assert(rec->off >= sizeof(ULogFileHeader));

		/*
		 * Acquire the slot for this xid. Don't create a new one if the on-disk
		 * file does not exist, as that means the transaction finished before
		 * the crash and won't need any undo log going forward.  If the file
		 * exists, it may contain undo data from before the crash-time
		 * checkpoint -- such data must be read from the file, as WAL replay
		 * only covers changes made after the checkpoint started.
		 */
		slot = undolog_find_slot(rec->topxid, false, true);

		if (slot)
		{
			/* the record offset may not be go beyond the current slot end */
			Assert(rec->off <= slot->off + slot->len);

			/*
			 * Rewind the slot if the record offset is before the slot
			 * offset. It's safe, since we're just overwriting existing bytes
			 * with the same content.
			 */
			if (rec->off < slot->off)
			{
				slot->off = rec->off;
				slot->len = 0;
			}

			/* after all, this record goes at the end of the slot */
			Assert(rec->off == slot->off + slot->len);

			undolog_write_bytes(slot, rec->bytes, rec->len);
			LWLockRelease(&slot->lock);
		}
	}
}

/*
 * CheckPointUndoLog
 *
 * This is called during a checkpoint.  It must ensure that any undo log writes
 * that were WAL-logged before the start of the checkpoint are securely flushed
 * to disk so that we won't lose their existence and content before this
 * checkpoint start.
 */
void
CheckPointUndoLog(void)
{
	if (!IsUnderPostmaster)
		return;

	for (int i = 0; i < ULOG_SLOT_NUM; i++)
	{
		ULogSlot *slot = &ULogShared->slots[i];

		LWLockAcquire(&slot->lock, LW_EXCLUSIVE);

		if (FullTransactionIdIsValid(slot->xid))
			undolog_flush_slot(slot, true, false);

		slot->xid = InvalidFullTransactionId;

		LWLockRelease(&slot->lock);
	}

	fsync_fname(UNDOLOG_DIR, true);
}

/*
 * RemoveOldUndoLogs
 *
 * Remove checkpoint-lifetime undo logs that are no longer needed for
 * recovery. This must be called only after the new redo pointer has
 * been made durable.
 */
void
RemoveOldUndoLogs(XLogRecPtr redo_lsn)
{
	DIR		   *dirdesc;
	struct dirent *de;
	const char *hex = "0123456789ABCDEF";

	dirdesc = AllocateDir(UNDOLOG_DIR);
	while ((de = ReadDir(dirdesc, UNDOLOG_DIR)) != NULL)
	{
		XLogRecPtr log_lsn;
		uint32		id, off;

		if (strlen(de->d_name) != 17 ||
			strspn(de->d_name, hex) != 8 || de->d_name[8] != '_' ||
			strspn(de->d_name + 9, hex) != 8)
			continue;

		id = (uint32) strtoul(de->d_name, NULL, 16);
		off = (uint32) strtoul(de->d_name + 9, NULL, 16);
		log_lsn = ((uint64) id << 32) | off;

		if (XLogRecPtrIsValid(log_lsn) && log_lsn < redo_lsn)
			undolog_remove_file(InvalidFullTransactionId, log_lsn);
	}
	FreeDir(dirdesc);
}
