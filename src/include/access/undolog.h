/*-------------------------------------------------------------------------
 *
 * undolog.h
 *	  Definitions for undolog module of PostgresSQL
 *
 * Copyright (c) 2000-2024, PostgreSQL Global Development Group
 *
 * src/include/access/undolog.h
 *
 *-------------------------------------------------------------------------
 */
#ifndef UNDOLOG_H
#define UNDOLOG_H

#include "access/transam.h"
#include "access/xlogreader.h"

#ifndef FRONTEND
#include "storage/lwlock.h"
#endif

/* Directory for storing undo logs */
#define UNDOLOG_DIR	"pg_ulog"

typedef struct ULogFileHeader
{
	int32 magic;			/* fixed ULOG file magic number */
	bool  crashed;			/* did this undolog go through a crash? */
	/* ULogRecord follows */
} ULogFileHeader;

typedef struct ULogRecord
{
	uint32		ul_tot_len;		/* total length of entire record */
	RmgrId		ul_rmid;		/* resource manager for this record */
	uint8		ul_info;		/* record info */
	FullTransactionId ul_xid;	/* subtransaction id */
	/* rmgr-specific data follow, no padding */
} ULogRecord;

/*
 * Operation contexts and actions for calling rm_undo() resource manager
 * routines.
 *
 * These two classifications are intended to describe "where" the undo record
 * is being processed and "what" operation should be applied to it. They are
 * not completely orthogonal, but they provide a compact and reasonably
 * intuitive way to represent the cases we currently need.
 */
typedef enum ULogContext
{
	ULOGCXT_INRECOVERY,		/* on-commit action */
	ULOGCXT_RECOVERY_CLEANUP,	/* end-of-recovery cleanup */
	ULOGCXT_CRASHED_PREPARED,	/* action for prepared transactions */
} ULogContext;

typedef enum ULogAction
{
	ULOGACT_COMMIT,		/* on-commit action */
	ULOGACT_ABORT,		/* on-abort action */
	ULOGACT_PROCESS_PREPARED,	/* action for prepared transactions */
} ULogAction;

/*
 * The high 4 bits in ul_info may be used freely by rmgr. The lower 4 bits are
 * not used for now.
 */
#define ULR_INFO_MASK			0x0F
#define ULR_RMGR_INFO_MASK		0xF0

/* XLOG stuff */
#define XLOG_ULOG_CREATE		0x00
#define XLOG_ULOG_WRITE			0x10

typedef struct xl_ulog_create
{
	FullTransactionId	xid;
	XLogRecPtr			lsn;
} xl_ulog_create;

typedef struct xl_ulog_write
{
	FullTransactionId	topxid;
	FullTransactionId	subxid;
	off_t	off;
	Size	len;
	unsigned char bytes[FLEXIBLE_ARRAY_MEMBER];
} xl_ulog_write;

extern void InitUndoLog(void);
extern void UndoLogWrite(RmgrId rmgr, uint8 info, void *data, int len);
extern void AtEOXact_UndoLog(TransactionId xid, bool isCommit);
extern void AtPrepare_UndoLog(void);
extern void AtCommitPrepared_UndoLog(TransactionId xid, bool isCommit);
extern void UndoLogCleanup(void);
extern void RemoveOldUndoLogs(XLogRecPtr redo_lsn);
extern void CheckPointUndoLog(void);

extern void undolog_redo(XLogReaderState *record);
extern void undolog_desc(StringInfo buf, XLogReaderState *record);
extern const char *undolog_identify(uint8 info);

#define ULogRecGetData(record) ((char *)record + sizeof(ULogRecord))
#define ULogRecGetInfo(record) ((record)->ul_info)

/*
 * UndoLogSetFilename()
 *
 * Generates undo log file name for the xid. Used in undolog.c and
 * undologdesc.c.
 */
static inline void
UndoLogSetXidFilename(char *buf, FullTransactionId xid)
{
	StaticAssertDecl(sizeof(FullTransactionId) == 8,
					 "width of FullTransactionId is not 8");
	Assert(FullTransactionIdIsValid(xid));

	if (FullTransactionIdIsValid(xid))
		snprintf(buf, MAXPGPATH, "%s/%016" PRIx64,
				 UNDOLOG_DIR, U64FromFullTransactionId(xid));
}

#endif							/* UNDOLOG_H */
