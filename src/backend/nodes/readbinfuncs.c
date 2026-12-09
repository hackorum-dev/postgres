/*-------------------------------------------------------------------------
 *
 * readbinfuncs.c
 *	  Binary reader functions for Postgres tree nodes.
 *
 * Portions Copyright (c) 1996-2026, PostgreSQL Global Development Group
 * Portions Copyright (c) 1994, Regents of the University of California
 *
 *
 * IDENTIFICATION
 *	  src/backend/nodes/readbinfuncs.c
 *
 * NOTES
 *	  See outbinfuncs.c for a description of the format.
 *
 *	  The input is expected to come from nodeToBinary() in a server with the
 *	  same catalog version.  We check enough to avoid reading past the end
 *	  of the input, but a tree that was written from different node
 *	  definitions is not necessarily detected.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "fmgr.h"
#include "miscadmin.h"
#include "nodes/bitmapset.h"
#include "nodes/nodes.h"
#include "nodes/pg_list.h"
#include "varatt.h"

/*
 * State for reading a node tree in binary format
 */
typedef struct ReadBinaryContext
{
	const unsigned char *ptr;	/* next byte to read */
	const unsigned char *end;	/* end of the input */

	/*
	 * Number of the next field in the input for the node being read, or zero
	 * if the node has no more fields.
	 */
	uint64		next_field;
} ReadBinaryContext;

static void *readbinNode(ReadBinaryContext *ctx);
static Bitmapset *readbinBitmapset(ReadBinaryContext *ctx);


/*
 * Report that the input ended before the tree did.
 */
pg_noreturn static void
readbinTruncated(void)
{
	elog(ERROR, "unexpected end of binary node tree");
}

/*
 * Read one byte.
 */
static inline unsigned char
readbinByte(ReadBinaryContext *ctx)
{
	if (unlikely(ctx->ptr >= ctx->end))
		readbinTruncated();

	return *ctx->ptr++;
}

/*
 * Copy the next len bytes to dst.
 */
static void
readbinBytes(ReadBinaryContext *ctx, void *dst, uint64 len)
{
	if (unlikely(len > (uint64) (ctx->end - ctx->ptr)))
		readbinTruncated();

	memcpy(dst, ctx->ptr, len);
	ctx->ptr += len;
}

/*
 * Read an unsigned integer that takes more than one byte, or report that
 * there is none.
 */
static pg_noinline uint64
readbinUIntSlow(ReadBinaryContext *ctx)
{
	uint64		value = 0;

	for (int shift = 0; shift < 64; shift += 7)
	{
		unsigned char b = readbinByte(ctx);

		/* The tenth byte only has room for one more bit. */
		if (shift == 63 && b > 1)
			break;

		value |= (uint64) (b & 0x7F) << shift;
		if ((b & 0x80) == 0)
			return value;
	}

	elog(ERROR, "invalid integer in binary node tree");
	return 0;					/* keep compiler quiet */
}

/*
 * Read an unsigned integer.
 */
static inline uint64
readbinUInt(ReadBinaryContext *ctx)
{
	/* Most integers fit in one byte. */
	if (likely(ctx->ptr < ctx->end && *ctx->ptr < 0x80))
		return *ctx->ptr++;

	return readbinUIntSlow(ctx);
}

/*
 * Read a signed integer.
 */
static inline int64
readbinInt(ReadBinaryContext *ctx)
{
	uint64		value = readbinUInt(ctx);

	return (int64) (value >> 1) ^ -(int64) (value & 1);
}

/*
 * Read the number of items that follow.  Every item takes at least one
 * byte, so a larger number than there are bytes left is bogus, and checking
 * for that here keeps a damaged tree from requesting a huge allocation.
 */
static uint64
readbinCount(ReadBinaryContext *ctx)
{
	uint64		count = readbinUInt(ctx);

	if (unlikely(count > (uint64) (ctx->end - ctx->ptr)))
		readbinTruncated();

	return count;
}

/*
 * Read a string into palloc'd memory.
 */
static char *
readbinString(ReadBinaryContext *ctx)
{
	uint64		len = readbinCount(ctx);
	char	   *result;

	result = palloc(len + 1);
	readbinBytes(ctx, result, len);
	result[len] = '\0';

	return result;
}


/*
 * Functions to read a field's value and then the number of the field that
 * follows it.  The READ macros below call these for every field of every
 * node type, so they are kept out of line to keep the generated code small.
 */

static pg_noinline int64
readbinIntField(ReadBinaryContext *ctx)
{
	int64		value = readbinInt(ctx);

	ctx->next_field = readbinUInt(ctx);
	return value;
}

static pg_noinline uint64
readbinUIntField(ReadBinaryContext *ctx)
{
	uint64		value = readbinUInt(ctx);

	ctx->next_field = readbinUInt(ctx);
	return value;
}

static pg_noinline char
readbinCharField(ReadBinaryContext *ctx)
{
	char		value = (char) readbinByte(ctx);

	ctx->next_field = readbinUInt(ctx);
	return value;
}

static pg_noinline double
readbinFloatField(ReadBinaryContext *ctx)
{
	double		value;

	readbinBytes(ctx, &value, sizeof(double));
	ctx->next_field = readbinUInt(ctx);
	return value;
}

/* A boolean field is only written if it is true, so it has no value. */
static pg_noinline bool
readbinBoolField(ReadBinaryContext *ctx)
{
	ctx->next_field = readbinUInt(ctx);
	return true;
}

static pg_noinline char *
readbinStringField(ReadBinaryContext *ctx)
{
	char	   *value = readbinString(ctx);

	ctx->next_field = readbinUInt(ctx);
	return value;
}

static pg_noinline void *
readbinNodeField(ReadBinaryContext *ctx)
{
	void	   *value = readbinNode(ctx);

	ctx->next_field = readbinUInt(ctx);
	return value;
}

static pg_noinline Bitmapset *
readbinBitmapsetField(ReadBinaryContext *ctx)
{
	Bitmapset  *value = readbinBitmapset(ctx);

	ctx->next_field = readbinUInt(ctx);
	return value;
}


/*
 * Macros for declaring appropriate local variables.
 */

#define READ_LOCALS(nodeTypeName) \
	nodeTypeName *local_node = makeNode(nodeTypeName)

/*
 * Macros to simplify reading of different kinds of fields.  Use these
 * wherever possible to reduce the chance for silly typos.  Note that these
 * hard-wire conventions about the names of the local variables in a Read
 * routine.
 *
 * Fields are written in order of their numbers and only if they don't hold
 * their default value, so each macro reads its field only if that is the
 * next one in the input.  Otherwise, the field keeps the zero that
 * makeNode() gave it.  readbinNode() fetches the number of a node's first
 * field before calling the Read routine.
 */

/* Read a signed integer field of any width */
#define READ_INT_FIELD(fldno, fldname) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = readbinIntField(ctx); \
	} while (0)

/* Read an unsigned integer field of any width (including OIDs) */
#define READ_UINT_FIELD(fldno, fldname) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = readbinUIntField(ctx); \
	} while (0)

/* Read a char field (ie, one ascii character) */
#define READ_CHAR_FIELD(fldno, fldname) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = readbinCharField(ctx); \
	} while (0)

/* Read an enumerated-type field that was written as an integer code */
#define READ_ENUM_FIELD(fldno, fldname, enumtype) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = (enumtype) readbinIntField(ctx); \
	} while (0)

/* Read a float field */
#define READ_FLOAT_FIELD(fldno, fldname) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = readbinFloatField(ctx); \
	} while (0)

/* Read a boolean field */
#define READ_BOOL_FIELD(fldno, fldname) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = readbinBoolField(ctx); \
	} while (0)

/* Read a character-string field */
#define READ_STRING_FIELD(fldno, fldname) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = readbinStringField(ctx); \
	} while (0)

/*
 * Read a parse location field, which is unknown unless it was written.  As
 * in readfuncs.c, that is only done for debugging.
 */
#ifdef DEBUG_NODE_TESTS_ENABLED
#define READ_LOCATION_FIELD(fldno, fldname) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = readbinIntField(ctx); \
		else \
			local_node->fldname = -1; \
	} while (0)
#else
#define READ_LOCATION_FIELD(fldno, fldname) \
	local_node->fldname = -1
#endif

/* Read a Node field */
#define READ_NODE_FIELD(fldno, fldname) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = readbinNodeField(ctx); \
	} while (0)

/* Read a bitmapset field */
#define READ_BITMAPSET_FIELD(fldno, fldname) \
	do { \
		if (ctx->next_field == (fldno)) \
			local_node->fldname = readbinBitmapsetField(ctx); \
	} while (0)

/* Routine exit */
#define READ_DONE() \
	return local_node


/*
 * Read a List of any kind.
 */
static List *
_readbinList(ReadBinaryContext *ctx, NodeTag tag)
{
	uint64		count = readbinCount(ctx);
	List	   *result = NIL;

	for (uint64 i = 0; i < count; i++)
	{
		if (tag == T_List)
			result = lappend(result, readbinNode(ctx));
		else if (tag == T_IntList)
			result = lappend_int(result, readbinInt(ctx));
		else if (tag == T_OidList)
			result = lappend_oid(result, readbinUInt(ctx));
		else
			result = lappend_xid(result, readbinUInt(ctx));
	}

	return result;
}

/*
 * Read a Bitmapset.
 */
static Bitmapset *
readbinBitmapset(ReadBinaryContext *ctx)
{
	uint64		count = readbinCount(ctx);
	Bitmapset  *result = NULL;

	for (uint64 i = 0; i < count; i++)
		result = bms_add_member(result, readbinUInt(ctx));

	return result;
}

/*
 * Read a datum.  A pass-by-reference datum is read into palloc'd memory.
 */
static Datum
readbinDatum(ReadBinaryContext *ctx, bool typbyval)
{
	uint64		length;
	char	   *s;

	if (typbyval)
		return Int64GetDatum(readbinInt(ctx));

	length = readbinCount(ctx);
	s = palloc(length);
	readbinBytes(ctx, s, length);

	return PointerGetDatum(s);
}


#include "readbinfuncs.funcs.c"


/*
 * Support functions for nodes with custom_binary attribute
 */

static Const *
_readbinConst(ReadBinaryContext *ctx)
{
	READ_LOCALS(Const);

	READ_UINT_FIELD(1, consttype);
	READ_INT_FIELD(2, consttypmod);
	READ_UINT_FIELD(3, constcollid);
	READ_INT_FIELD(4, constlen);
	READ_BOOL_FIELD(5, constbyval);
	READ_BOOL_FIELD(6, constisnull);
	READ_LOCATION_FIELD(7, location);

	if (ctx->next_field == 8)
	{
		local_node->constvalue = readbinDatum(ctx, local_node->constbyval);
		ctx->next_field = readbinUInt(ctx);
	}

	READ_DONE();
}

static ExtensibleNode *
_readbinExtensibleNode(ReadBinaryContext *ctx)
{
	ExtensibleNode *local_node;
	char	   *s;

	/* The node was written in text format; see outbinfuncs.c. */
	if (ctx->next_field != 1)
		elog(ERROR, "missing field %d for node type %d in binary node tree",
			 1, (int) T_ExtensibleNode);
	s = readbinStringField(ctx);
#ifdef DEBUG_NODE_TESTS_ENABLED
	local_node = stringToNodeWithLocations(s);
#else
	local_node = stringToNode(s);
#endif
	pfree(s);

	READ_DONE();
}

static A_Const *
_readbinA_Const(ReadBinaryContext *ctx)
{
	READ_LOCALS(A_Const);

	if (ctx->next_field == 1)
	{
		union ValUnion *tmp = readbinNodeField(ctx);

		if (tmp == NULL)
			elog(ERROR, "unrecognized node type: %d", (int) T_Invalid);

		/* To forestall valgrind complaints, copy only the valid data */
		switch (nodeTag(tmp))
		{
			case T_Integer:
				memcpy(&local_node->val, tmp, sizeof(Integer));
				break;
			case T_Float:
				memcpy(&local_node->val, tmp, sizeof(Float));
				break;
			case T_Boolean:
				memcpy(&local_node->val, tmp, sizeof(Boolean));
				break;
			case T_String:
				memcpy(&local_node->val, tmp, sizeof(String));
				break;
			case T_BitString:
				memcpy(&local_node->val, tmp, sizeof(BitString));
				break;
			default:
				elog(ERROR, "unrecognized node type: %d",
					 (int) nodeTag(tmp));
				break;
		}
	}
	READ_BOOL_FIELD(2, isnull);
	READ_LOCATION_FIELD(3, location);

	READ_DONE();
}


/*
 * readbinNode -
 *	  reads the next Node from the input
 */
static void *
readbinNode(ReadBinaryContext *ctx)
{
	uint64		tag;
	void	   *result;

	/* Guard against stack overflow due to overly complex expressions */
	check_stack_depth();

	tag = readbinUInt(ctx);

	/* These have no numbered fields. */
	switch (tag)
	{
		case T_Invalid:
			return NULL;
		case T_List:
		case T_IntList:
		case T_OidList:
		case T_XidList:
			return _readbinList(ctx, (NodeTag) tag);
		case T_Integer:
			return makeInteger(readbinInt(ctx));
		case T_Float:
			return makeFloat(readbinString(ctx));
		case T_Boolean:
			return makeBoolean(readbinUInt(ctx) != 0);
		case T_String:
			return makeString(readbinString(ctx));
		case T_BitString:
			return makeBitString(readbinString(ctx));
		case T_Bitmapset:
			return readbinBitmapset(ctx);
		default:
			break;
	}

	/*
	 * Fetch the number of the node's first field, and let the function for
	 * its type read the fields it knows about.
	 */
	ctx->next_field = readbinUInt(ctx);

	switch (tag)
	{
#include "readbinfuncs.switch.c"

		default:
			elog(ERROR, "unrecognized node type: %" PRIu64, tag);
			result = NULL;		/* keep compiler quiet */
			break;
	}

	/*
	 * The zero that ends the node must be all that is left.  Anything else
	 * means that the tree was not written from the same node definitions.
	 */
	if (unlikely(ctx->next_field != 0))
		elog(ERROR, "unexpected field %" PRIu64 " for node type %d in binary node tree",
			 ctx->next_field, (int) tag);

	return result;
}

/*
 * binaryToNode -
 *	  builds a Node tree from its binary representation
 *
 * The input can be a toasted datum.  Like stringToNode(), this must not be
 * used on input that didn't come from this server; see pg_node_tree_in().
 */
void *
binaryToNode(const bytea *data)
{
	bytea	   *detoasted;
	ReadBinaryContext ctx;
	void	   *result;

	/* must cast away const, just in case it needs detoasting */
	detoasted = pg_detoast_datum_packed(unconstify(bytea *, data));

	ctx.ptr = (const unsigned char *) VARDATA_ANY(detoasted);
	ctx.end = ctx.ptr + VARSIZE_ANY_EXHDR(detoasted);

	/*
	 * The marker keeps us from making sense of something else, most likely a
	 * node tree in text format.
	 */
	if (readbinByte(&ctx) != NODE_BINARY_MARKER)
		elog(ERROR, "invalid binary node tree");

	result = readbinNode(&ctx);

	if (ctx.ptr != ctx.end)
		elog(ERROR, "unexpected data after binary node tree");

	if (detoasted != data)
		pfree(detoasted);

	return result;
}
