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

#include "access/xlogreader.h"

typedef struct ULogRecord
{
} ULogRecord;

extern void undolog_redo(XLogReaderState *record);
extern void undolog_desc(StringInfo buf, XLogReaderState *record);
extern const char *undolog_identify(uint8 info);

#endif							/* UNDOLOG_H */
