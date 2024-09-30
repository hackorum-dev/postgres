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

typedef struct ULogDescData
{
	const char *rm_name;
	void	(*rm_undodesc) (StringInfo buf, ULogRecord *record);
	const char *(*rm_undoidentify) (uint8 info);
} ULogDescData;

#define PG_RMGR(symname,name,redo,desc,identify,startup,cleanup,mask,decode,undo,undo_desc,undo_identify,undo_cleanup) \
	{ name, undo_desc, undo_identify },

void
undolog_desc(StringInfo buf, XLogReaderState *record)
{
}

const char *
undolog_identify(uint8 info)
{
	const char *id = NULL;

	return id;
}
