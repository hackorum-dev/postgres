/*-------------------------------------------------------------------------
 *
 * undologdesc.c
 *	  rmgr descriptor routines for access/transam/undolog.c
 *
 * Portions Copyright (c) 1996-2024, PostgreSQL Global Development Group
 *
 *
 * IDENTIFICATION
 *	  src/backend/access/rmgrdesc/undologdesc.c
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/undolog.h"
#include "catalog/storage_ulog.h"

typedef struct ULogDescData
{
	const char *rm_name;
	void	(*rm_undodesc) (StringInfo buf, ULogRecord *record);
	const char *(*rm_undoidentify) (uint8 info);
} ULogDescData;

#define PG_RMGR(symname,name,redo,desc,identify,startup,cleanup,mask,decode,undo,undo_desc,undo_identify,undo_cleanup) \
	{ name, undo_desc, undo_identify },

static ULogDescData	UndoRoutines[RM_MAX_ID + 1] = {
#include "access/rmgrlist.h"
};
#undef PG_RMGR

void
undolog_desc(StringInfo buf, XLogReaderState *record)
{
	char	   *rec  = XLogRecGetData(record);
	uint8		info = XLogRecGetInfo(record) & ~XLR_INFO_MASK;

	if (info == XLOG_ULOG_CREATE)
	{
		xl_ulog_create *crec = (xl_ulog_create *) rec;
		char fname[MAXPGPATH];

		/*
		 * The file is not actually created until slot flush, but we show the
		 * filename to make it easier to access once it exists.
		 */
		UndoLogSetXidFilename(fname, crec->xid);
		appendStringInfo(buf, "\"%s\"", fname);
	}
	else if (info == XLOG_ULOG_WRITE)
	{
		xl_ulog_write  *wrec = (xl_ulog_write *) rec;
		ULogRecord	   *urec = (ULogRecord *) (rec + sizeof(*wrec));
		ULogDescData	rmgr = UndoRoutines[urec->ul_rmid];
		const char	   *id   = rmgr.rm_undoidentify(ULogRecGetInfo(urec));

		/* We shouldn't have a XLOG_ULOG_WRITE record for the file header. */
		Assert(wrec->off > 0);

		if (id == NULL)
			appendStringInfo(buf, "UNKNOWN (%X): ",
							 ULogRecGetInfo(urec));
		else
			appendStringInfo(buf, "%s: topxid:%" PRIu64", off/len: %5ld/%5lu, ", id, U64FromFullTransactionId(wrec->topxid), wrec->off, wrec->len);

		if (UndoRoutines[urec->ul_rmid].rm_undodesc)
			UndoRoutines[urec->ul_rmid].rm_undodesc(buf, urec);
	}
}

const char *
undolog_identify(uint8 info)
{
	const char *id = NULL;

	switch (info & ~XLR_INFO_MASK)
	{
		case XLOG_ULOG_CREATE:
			id = "CREATE";
			break;
		case XLOG_ULOG_WRITE:
			id = "WRITE";
			break;
	}

	return id;
}
