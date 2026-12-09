/*-------------------------------------------------------------------------
 *
 * outbinfuncs.c
 *	  Binary output functions for Postgres tree nodes.
 *
 * Portions Copyright (c) 1996-2026, PostgreSQL Global Development Group
 * Portions Copyright (c) 1994, Regents of the University of California
 *
 *
 * IDENTIFICATION
 *	  src/backend/nodes/outbinfuncs.c
 *
 * NOTES
 *	  The binary format is meant for node trees that will be read back by
 *	  the same version of the server.  It is much smaller and much cheaper to
 *	  read than the text format written by outfuncs.c, but it is not meant to
 *	  be looked at.  Only the node types that can be part of a stored node
 *	  tree (see @stored_files in gen_node_support.pl) can be written.
 *
 *	  A tree starts with a marker byte, which is followed by its top node.
 *	  A node is written as its node tag and then, for most node types, the
 *	  fields that do not hold their default value.  Each of those is written
 *	  as the field's number followed by its value, and a zero ends the node.
 *	  The default value is -1 for location fields and zero, false, or NULL
 *	  for everything else.  A null pointer in place of a node is written as a
 *	  zero, which is not a valid node tag.
 *
 *	  Lists, value nodes, and bitmapsets have no numbered fields.  Their
 *	  node tag is followed directly by their contents.
 *
 *	  Integers, including node tags, field numbers, and lengths, are written
 *	  with seven bits per byte, least significant bits first, with the high
 *	  bit set in all but the last byte.  Signed integers are first mapped to
 *	  unsigned ones such that values near zero stay short.  Strings are
 *	  written as their length followed by their bytes.  Floats and
 *	  pass-by-reference datums are copied as they are in memory.
 *
 *	  Field numbers are assigned by gen_node_support.pl in the order of the
 *	  fields in the node struct, and the node types that can be written get
 *	  the lowest node tags.  Hence adding, removing, or reordering those node
 *	  types or their fields changes the format, while changes to other node
 *	  types do not.  Since the system catalogs store node trees in this
 *	  format, such changes require a catversion bump.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include <math.h>

#include "lib/stringinfo.h"
#include "miscadmin.h"
#include "nodes/bitmapset.h"
#include "nodes/nodes.h"
#include "nodes/pg_list.h"
#include "utils/datum.h"
#include "varatt.h"

/*
 * State flag that determines how nodeToBinary() treats location fields.  As
 * in readfuncs.c, they are only kept for debugging.
 */
#ifdef DEBUG_NODE_TESTS_ENABLED
static bool write_location_fields = false;
#endif

static void outbinNode(StringInfo str, const void *obj);
static void outbinBitmapset(StringInfo str, const Bitmapset *bms);


/*
 * Write an unsigned integer.
 */
static void
outbinUInt(StringInfo str, uint64 value)
{
	while (value >= 0x80)
	{
		appendStringInfoCharMacro(str, (char) (value | 0x80));
		value >>= 7;
	}
	appendStringInfoCharMacro(str, (char) value);
}

/*
 * Write a signed integer.  The sign is moved to the lowest bit so that
 * small negative values are as short as small positive ones.
 */
static void
outbinInt(StringInfo str, int64 value)
{
	outbinUInt(str, ((uint64) value << 1) ^ (uint64) (value >> 63));
}

/*
 * Write a string, which must not be NULL.
 */
static void
outbinString(StringInfo str, const char *s)
{
	size_t		len = strlen(s);

	outbinUInt(str, len);
	appendBinaryStringInfoNT(str, s, len);
}


/*
 * Functions to write a field's number followed by its value.  The WRITE
 * macros below call these for every field of every node type, so they are
 * kept out of line to keep the generated code small.
 */

static pg_noinline void
outbinIntField(StringInfo str, int fldno, int64 value)
{
	outbinUInt(str, fldno);
	outbinInt(str, value);
}

static pg_noinline void
outbinUIntField(StringInfo str, int fldno, uint64 value)
{
	outbinUInt(str, fldno);
	outbinUInt(str, value);
}

static pg_noinline void
outbinCharField(StringInfo str, int fldno, char value)
{
	outbinUInt(str, fldno);
	appendStringInfoChar(str, value);
}

static pg_noinline void
outbinFloatField(StringInfo str, int fldno, double value)
{
	outbinUInt(str, fldno);
	appendBinaryStringInfoNT(str, &value, sizeof(double));
}

/* A boolean field is only written if it is true, so its number is enough. */
static pg_noinline void
outbinBoolField(StringInfo str, int fldno)
{
	outbinUInt(str, fldno);
}

static pg_noinline void
outbinStringField(StringInfo str, int fldno, const char *value)
{
	outbinUInt(str, fldno);
	outbinString(str, value);
}

static pg_noinline void
outbinNodeField(StringInfo str, int fldno, const void *value)
{
	outbinUInt(str, fldno);
	outbinNode(str, value);
}

static pg_noinline void
outbinBitmapsetField(StringInfo str, int fldno, const Bitmapset *value)
{
	outbinUInt(str, fldno);
	outbinBitmapset(str, value);
}


/*
 * Macros to simplify output of different kinds of fields.  Use these
 * wherever possible to reduce the chance for silly typos.  Note that these
 * hard-wire conventions about the names of the local variables in an Out
 * routine.
 *
 * Each macro takes the field's number and writes nothing if the field holds
 * its default value.
 */

/* Write a signed integer field of any width */
#define WRITE_INT_FIELD(fldno, fldname) \
	do { \
		if (node->fldname != 0) \
			outbinIntField(str, fldno, node->fldname); \
	} while (0)

/* Write an unsigned integer field of any width (including OIDs) */
#define WRITE_UINT_FIELD(fldno, fldname) \
	do { \
		if (node->fldname != 0) \
			outbinUIntField(str, fldno, node->fldname); \
	} while (0)

/* Write a char field (ie, one ascii character) */
#define WRITE_CHAR_FIELD(fldno, fldname) \
	do { \
		if (node->fldname != 0) \
			outbinCharField(str, fldno, node->fldname); \
	} while (0)

/* Write an enumerated-type field as an integer code */
#define WRITE_ENUM_FIELD(fldno, fldname, enumtype) \
	do { \
		if (node->fldname != 0) \
			outbinIntField(str, fldno, (int) node->fldname); \
	} while (0)

/* Write a float field (only positive zero is the default) */
#define WRITE_FLOAT_FIELD(fldno, fldname) \
	do { \
		if (node->fldname != 0 || signbit(node->fldname)) \
			outbinFloatField(str, fldno, node->fldname); \
	} while (0)

/* Write a boolean field */
#define WRITE_BOOL_FIELD(fldno, fldname) \
	do { \
		if (node->fldname) \
			outbinBoolField(str, fldno); \
	} while (0)

/* Write a character-string (possibly NULL) field */
#define WRITE_STRING_FIELD(fldno, fldname) \
	do { \
		if (node->fldname != NULL) \
			outbinStringField(str, fldno, node->fldname); \
	} while (0)

/* Write a parse location field */
#ifdef DEBUG_NODE_TESTS_ENABLED
#define WRITE_LOCATION_FIELD(fldno, fldname) \
	do { \
		if (write_location_fields && node->fldname != -1) \
			outbinIntField(str, fldno, node->fldname); \
	} while (0)
#else
#define WRITE_LOCATION_FIELD(fldno, fldname) \
	((void) 0)
#endif

/* Write a Node field */
#define WRITE_NODE_FIELD(fldno, fldname) \
	do { \
		if (node->fldname != NULL) \
			outbinNodeField(str, fldno, node->fldname); \
	} while (0)

/* Write a bitmapset field */
#define WRITE_BITMAPSET_FIELD(fldno, fldname) \
	do { \
		if (node->fldname != NULL) \
			outbinBitmapsetField(str, fldno, node->fldname); \
	} while (0)


/*
 * Write a List of any kind as its length and then its elements.
 */
static void
_outbinList(StringInfo str, const List *node)
{
	const ListCell *lc;

	outbinUInt(str, list_length(node));

	foreach(lc, node)
	{
		if (IsA(node, List))
			outbinNode(str, lfirst(lc));
		else if (IsA(node, IntList))
			outbinInt(str, lfirst_int(lc));
		else if (IsA(node, OidList))
			outbinUInt(str, lfirst_oid(lc));
		else if (IsA(node, XidList))
			outbinUInt(str, lfirst_xid(lc));
		else
			elog(ERROR, "unrecognized list node type: %d",
				 (int) node->type);
	}
}

/*
 * Write a Bitmapset as its number of members and then the members.
 */
static void
outbinBitmapset(StringInfo str, const Bitmapset *bms)
{
	int			x;

	outbinUInt(str, bms_num_members(bms));

	x = -1;
	while ((x = bms_next_member(bms, x)) >= 0)
		outbinUInt(str, x);
}

/*
 * Write a datum.  A pass-by-value datum is written as an integer, and a
 * pass-by-reference datum as its length followed by its bytes.
 */
static void
outbinDatum(StringInfo str, Datum value, int typlen, bool typbyval)
{
	if (typbyval)
		outbinInt(str, DatumGetInt64(value));
	else
	{
		Size		length = datumGetSize(value, typbyval, typlen);

		/* datumGetSize() only checks this for varlena and cstring values. */
		if (DatumGetPointer(value) == NULL)
			elog(ERROR, "invalid Datum pointer");

		outbinUInt(str, length);
		appendBinaryStringInfoNT(str, DatumGetPointer(value), length);
	}
}


#include "outbinfuncs.funcs.c"


/*
 * Support functions for nodes with custom_binary attribute
 */

static void
_outbinConst(StringInfo str, const Const *node)
{
	WRITE_UINT_FIELD(1, consttype);
	WRITE_INT_FIELD(2, consttypmod);
	WRITE_UINT_FIELD(3, constcollid);
	WRITE_INT_FIELD(4, constlen);
	WRITE_BOOL_FIELD(5, constbyval);
	WRITE_BOOL_FIELD(6, constisnull);
	WRITE_LOCATION_FIELD(7, location);

	if (!node->constisnull)
	{
		outbinUInt(str, 8);
		outbinDatum(str, node->constvalue, node->constlen, node->constbyval);
	}
}

static void
_outbinExtensibleNode(StringInfo str, const ExtensibleNode *node)
{
	char	   *s;

	/*
	 * The node's methods only know how to write its private fields as text,
	 * so we store the node in text format.
	 */
#ifdef DEBUG_NODE_TESTS_ENABLED
	if (write_location_fields)
		s = nodeToStringWithLocations(node);
	else
#endif
		s = nodeToString(node);
	outbinStringField(str, 1, s);
	pfree(s);
}

static void
_outbinA_Const(StringInfo str, const A_Const *node)
{
	if (!node->isnull)
	{
		outbinUInt(str, 1);
		outbinNode(str, &node->val);
	}
	WRITE_BOOL_FIELD(2, isnull);
	WRITE_LOCATION_FIELD(3, location);
}


/*
 * outbinNode -
 *	  converts a Node into binary form and appends it to a string
 */
static void
outbinNode(StringInfo str, const void *obj)
{
	/* Guard against stack overflow due to overly complex expressions */
	check_stack_depth();

	if (obj == NULL)
	{
		outbinUInt(str, T_Invalid);
		return;
	}

	outbinUInt(str, nodeTag(obj));

	if (IsA(obj, List) || IsA(obj, IntList) || IsA(obj, OidList) ||
		IsA(obj, XidList))
		_outbinList(str, obj);
	else if (IsA(obj, Integer))
		outbinInt(str, ((const Integer *) obj)->ival);
	else if (IsA(obj, Float))
		outbinString(str, ((const Float *) obj)->fval);
	else if (IsA(obj, Boolean))
		outbinUInt(str, ((const Boolean *) obj)->boolval);
	else if (IsA(obj, String))
		outbinString(str, ((const String *) obj)->sval);
	else if (IsA(obj, BitString))
		outbinString(str, ((const BitString *) obj)->bsval);
	else if (IsA(obj, Bitmapset))
		outbinBitmapset(str, (const Bitmapset *) obj);
	else
	{
		switch (nodeTag(obj))
		{
#include "outbinfuncs.switch.c"

			default:
				elog(ERROR, "unrecognized node type: %d",
					 (int) nodeTag(obj));
				break;
		}

		/* end of fields */
		outbinUInt(str, 0);
	}
}

/*
 * nodeToBinaryInternal -
 *	   returns the binary representation of the Node as a palloc'd bytea
 *
 * write_loc_fields determines whether location fields are written.  See
 * nodeToStringInternal() for why they usually are not.
 */
static bytea *
nodeToBinaryInternal(const void *obj, bool write_loc_fields)
{
	StringInfoData str;
#ifdef DEBUG_NODE_TESTS_ENABLED
	bool		save_write_location_fields;

	save_write_location_fields = write_location_fields;
	write_location_fields = write_loc_fields;
#endif

	/* Leave room for the varlena header, which is filled in at the end. */
	initStringInfo(&str);
	appendStringInfoSpaces(&str, VARHDRSZ);

	appendStringInfoChar(&str, (char) NODE_BINARY_MARKER);
	outbinNode(&str, obj);

#ifdef DEBUG_NODE_TESTS_ENABLED
	write_location_fields = save_write_location_fields;
#endif

	SET_VARSIZE(str.data, str.len);

	return (bytea *) str.data;
}

/*
 * nodeToBinary -
 *	   returns the binary representation of the Node as a palloc'd bytea
 *
 * Location fields are not written, so they will read back as -1.
 */
bytea *
nodeToBinary(const void *obj)
{
	return nodeToBinaryInternal(obj, false);
}

#ifdef DEBUG_NODE_TESTS_ENABLED

/*
 * nodeToBinaryWithLocations -
 *	   like nodeToBinary(), but location fields are written too
 */
bytea *
nodeToBinaryWithLocations(const void *obj)
{
	return nodeToBinaryInternal(obj, true);
}

#endif
