/*-------------------------------------------------------------------------
 *
 * proxy_protocol.c
 *	  Parse the PROXY protocol, versions 1 and 2.
 *	  https://www.haproxy.org/download/2.9/doc/proxy-protocol.txt
 *
 * Portions Copyright (c) 1996-2026, PostgreSQL Global Development Group
 * Portions Copyright (c) 1994, Regents of the University of California
 *
 * IDENTIFICATION
 *	  src/backend/libpq/proxy_protocol.c
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include <arpa/inet.h>
#include <ctype.h>
#include <netinet/in.h>

#include "common/ip.h"
#include "libpq/ifaddr.h"
#include "libpq/libpq.h"
#include "libpq/proxy_protocol.h"
#include "port/pg_bswap.h"
#include "utils/guc.h"
#include "utils/guc_hooks.h"
#include "utils/memutils.h"
#include "utils/varlena.h"

char	   *ProxyNetworks = NULL;

int			ProxyPortNumber = 0;

/*
 * Pre-parsed form of proxy_networks, produced by the check hook and
 * installed by the assign hook.  Stored with guc_malloc() so that the GUC
 * machinery owns its lifetime.
 */
typedef struct ProxyNet
{
	struct sockaddr_storage addr;
	struct sockaddr_storage mask;
} ProxyNet;

typedef struct ProxyNets
{
	bool		trust_unix;		/* trust Unix-socket peers to send a header */
	int			nnets;
	ProxyNet	nets[FLEXIBLE_ARRAY_MEMBER];
} ProxyNets;

/*
 * The special proxy_networks token to trust Unix-domain socket peers
 * to send a PROXY header.
 */
#define PROXY_UNIX_TOKEN	"unix"

static ProxyNets *proxy_networks = NULL;

static const uint8 v2_signature[12] =
"\x0d\x0a\x0d\x0a\x00\x0d\x0a\x51\x55\x49\x54\x0a";

/* Largest possible v1 header line, including the trailing CRLF. */
#define PROXY_V1_MAX_LEN	107

/* Source and destination addresses, then source and destination ports */
#define PROXY_V1_NFIELDS	4

#define PROXY_V2_AF_UNSPEC	0x00
#define PROXY_V2_TCP4		0x11
#define PROXY_V2_TCP6		0x21
#define PROXY_V2_UNIX_STREAM	0x31

/*
 * Length of the leading address block for each supported v2 family.
 * Any bytes beyond these lengths are TLV vectors and are skipped.
 */
#define PROXY_V2_TCP4_ADDRLEN	12	/* 2 x 4-byte addr + 2 x 2-byte port */
#define PROXY_V2_TCP6_ADDRLEN	36	/* 2 x 16-byte addr + 2 x 2-byte port */

#define PROXY_V2_CMD_LOCAL 0x0
#define PROXY_V2_CMD_PROXY 0x1

typedef enum ProxyParseResult
{
	PROXY_PARSE_OK,
	PROXY_PARSE_EOF,			/* connection closed within the header */
	PROXY_PARSE_INVALID,
} ProxyParseResult;

/* RFC 4291 section 2.5.5.2 */
static bool
is_v4_mapped(const struct sockaddr_storage *addr)
{
	static const uint8 prefix[12] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff};

	return addr->ss_family == AF_INET6 &&
		memcmp(((const struct sockaddr_in6 *) addr)->sin6_addr.s6_addr,
			   prefix, sizeof(prefix)) == 0;
}

/* A network inside ::ffff:0:0/96 contains only IPv4-mapped addresses */
static bool
is_v4_mapped_network(const ProxyNet *net)
{
	static const uint8 ones[12] = {0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
	0xff, 0xff, 0xff, 0xff, 0xff, 0xff};

	return is_v4_mapped(&net->addr) &&
		memcmp(((const struct sockaddr_in6 *) &net->mask)->sin6_addr.s6_addr,
			   ones, sizeof(ones)) == 0;
}

/*
 * Parse an "address" or "address/masklen" network specification into a
 * ProxyNet.  It resolves no host names, so a GUC check hook can call it.
 */
static bool
parse_proxy_network(const char *spec, ProxyNet *net)
{
	char	   *str = pstrdup(spec);
	char	   *slash;
	struct addrinfo hints;
	struct addrinfo *gai_result = NULL;
	bool		ok = false;

	memset(net, 0, sizeof(*net));

	slash = strchr(str, '/');
	if (slash)
		*slash = '\0';

	MemSet(&hints, 0, sizeof(hints));
	hints.ai_flags = AI_NUMERICHOST;
	hints.ai_family = AF_UNSPEC;

	if (pg_getaddrinfo_all(str, NULL, &hints, &gai_result) == 0 &&
		gai_result != NULL &&
		gai_result->ai_addrlen <= sizeof(net->addr))
	{
		memcpy(&net->addr, gai_result->ai_addr, gai_result->ai_addrlen);

		ok = pg_sockaddr_cidr_mask(&net->mask, slash ? slash + 1 : NULL,
								   net->addr.ss_family) >= 0;
	}

	if (gai_result)
		pg_freeaddrinfo_all(hints.ai_family, gai_result);
	pfree(str);
	return ok;
}

/*
 * GUC check hook for proxy_networks.  Parses the comma-separated
 * list of networks into a ProxyNets structure stored in *extra.
 */
bool
check_proxy_networks(char **newval, void **extra, GucSource source)
{
	char	   *rawstring;
	List	   *elemlist;
	ListCell   *l;
	int			nnets;
	int			i;
	ProxyNets  *result;

	/* Need a modifiable copy of the string */
	rawstring = pstrdup(*newval);

	if (!SplitGUCList(rawstring, ',', &elemlist))
	{
		GUC_check_errdetail("List syntax is invalid.");
		pfree(rawstring);
		list_free(elemlist);
		return false;
	}

	nnets = list_length(elemlist);

	result = (ProxyNets *) guc_malloc(LOG,
									  offsetof(ProxyNets, nets) +
									  nnets * sizeof(ProxyNet));
	if (result == NULL)
	{
		pfree(rawstring);
		list_free(elemlist);
		return false;
	}
	result->nnets = 0;
	result->trust_unix = false;

	i = 0;
	foreach(l, elemlist)
	{
		char	   *tok = (char *) lfirst(l);

		if (pg_strcasecmp(tok, PROXY_UNIX_TOKEN) == 0)
		{
			result->trust_unix = true;
			continue;
		}

		if (!parse_proxy_network(tok, &result->nets[i]))
		{
			GUC_check_errdetail("Invalid network specification: \"%s\".", tok);
			guc_free(result);
			pfree(rawstring);
			list_free(elemlist);
			return false;
		}

		/* IPv6 listen sockets are IPV6_V6ONLY, so IPv4 peers stay IPv4 */
		if (is_v4_mapped_network(&result->nets[i]))
		{
			GUC_check_errdetail("IPv4-mapped address \"%s\" never matches.", tok);
			GUC_check_errhint("Use the IPv4 form of the address.");
			guc_free(result);
			pfree(rawstring);
			list_free(elemlist);
			return false;
		}
		i++;
	}
	result->nnets = i;

	pfree(rawstring);
	list_free(elemlist);

	*extra = result;
	return true;
}

/*
 * GUC assign hook for proxy_networks.
 */
void
assign_proxy_networks(const char *newval, void *extra)
{
	proxy_networks = (ProxyNets *) extra;
}

/*
 * Reports whether the given peer address falls within one of the trusted
 * proxy networks.
 */
static bool
proxy_source_trusted(const SockAddr *raddr)
{
	int			i;

	if (proxy_networks == NULL)
		return false;

	if (raddr->addr.ss_family == AF_UNIX)
		return proxy_networks->trust_unix;

	if (raddr->addr.ss_family != AF_INET &&
		raddr->addr.ss_family != AF_INET6)
		return false;

	for (i = 0; i < proxy_networks->nnets; i++)
	{
		if (raddr->addr.ss_family == proxy_networks->nets[i].addr.ss_family &&
			pg_range_sockaddr(&raddr->addr,
							  &proxy_networks->nets[i].addr,
							  &proxy_networks->nets[i].mask))
			return true;
	}
	return false;
}

/*
 * Parse a PROXY v1 port.  The specification allows only decimal digits,
 * without leading zeros.
 */
static bool
parse_v1_port(const char *str, uint16 *port)
{
	size_t		len = strlen(str);
	int			val = 0;

	if (len == 0 || len > 5 || (len > 1 && str[0] == '0'))
		return false;

	for (size_t i = 0; i < len; i++)
	{
		if (!isdigit((unsigned char) str[i]))
			return false;
		val = val * 10 + (str[i] - '0');
	}

	if (val > PG_UINT16_MAX)
		return false;

	*port = (uint16) val;
	return true;
}

/*
 * Build the client SockAddr from the fields of a PROXY v1 TCP4 or TCP6
 * header.  The destination is validated but otherwise unused.
 */
static bool
make_v1_sockaddr(int family, char **fields, SockAddr *sa)
{
	uint16		src_port;
	uint16		dst_port;
	struct in6_addr dst_addr;

	if (!parse_v1_port(fields[2], &src_port) ||
		!parse_v1_port(fields[3], &dst_port) ||
		inet_pton(family, fields[1], &dst_addr) != 1)
		return false;

	memset(&sa->addr, 0, sizeof(sa->addr));

	if (family == AF_INET)
	{
		struct sockaddr_in *sin = (struct sockaddr_in *) &sa->addr;

		if (inet_pton(AF_INET, fields[0], &sin->sin_addr) != 1)
			return false;
		sin->sin_family = AF_INET;
		sin->sin_port = pg_hton16(src_port);
		sa->salen = sizeof(struct sockaddr_in);
	}
	else
	{
		struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *) &sa->addr;

		if (inet_pton(AF_INET6, fields[0], &sin6->sin6_addr) != 1)
			return false;
		sin6->sin6_family = AF_INET6;
		sin6->sin6_port = pg_hton16(src_port);
		sa->salen = sizeof(struct sockaddr_in6);
	}

	return true;
}

/*
 * Parse a human-readable PROXY header (version 1).
 */
static ProxyParseResult
parse_proxy_v1(bool *have_client, SockAddr *client)
{
	char		line[PROXY_V1_MAX_LEN + 1];
	int			len = 0;
	char	   *proto;
	char	   *fields[PROXY_V1_NFIELDS];
	int			nfields = 0;
	char	   *p;
	int			family;

	/* The caller consumed the first four bytes ("PROX") */
	line[len++] = 'P';
	line[len++] = 'R';
	line[len++] = 'O';
	line[len++] = 'X';

	for (;;)
	{
		int			c = pq_getbyte();

		if (c == EOF)
			return PROXY_PARSE_EOF;
		if (len >= PROXY_V1_MAX_LEN)
			return PROXY_PARSE_INVALID; /* no CRLF within the size limit */
		line[len++] = (char) c;
		if (c == '\n')
			break;
	}

	if (len < 2 || line[len - 2] != '\r')
		return PROXY_PARSE_INVALID;

	/* A NUL byte would silently truncate the fields parsed below */
	if (memchr(line, '\0', len) != NULL)
		return PROXY_PARSE_INVALID;
	line[len - 2] = '\0';

	if (strncmp(line, "PROXY ", 6) != 0)
		return PROXY_PARSE_INVALID;
	proto = line + 6;

	/* The specification lets UNKNOWN be followed by text to ignore */
	if (strcmp(proto, "UNKNOWN") == 0 || strncmp(proto, "UNKNOWN ", 8) == 0)
	{
		*have_client = false;
		return PROXY_PARSE_OK;
	}

	if (strncmp(proto, "TCP4 ", 5) == 0)
		family = AF_INET;
	else if (strncmp(proto, "TCP6 ", 5) == 0)
		family = AF_INET6;
	else
		return PROXY_PARSE_INVALID;

	/* Fields are separated by exactly one space, so none can be empty */
	p = proto + 5;
	for (;;)
	{
		if (nfields == PROXY_V1_NFIELDS || *p == '\0' || *p == ' ')
			return PROXY_PARSE_INVALID;
		fields[nfields++] = p;
		p = strchr(p, ' ');
		if (p == NULL)
			break;
		*p++ = '\0';
	}

	if (nfields != PROXY_V1_NFIELDS ||
		!make_v1_sockaddr(family, fields, client))
		return PROXY_PARSE_INVALID;

	*have_client = true;
	return PROXY_PARSE_OK;
}

/*
 * Parse a binary PROXY header (version 2).
 */
static ProxyParseResult
parse_proxy_v2(bool *have_client, SockAddr *client)
{
	uint8		sigrest[8];
	uint8		hdr[4];
	uint8		ver,
				cmd,
				fam;
	uint16		datalen;
	uint16		toread;
	uint8		data[PROXY_V2_TCP6_ADDRLEN];	/* largest supported address
												 * block */

	/* The caller consumed the first four bytes of the signature */
	if (pq_getbytes(sigrest, sizeof(sigrest)) == EOF)
		return PROXY_PARSE_EOF;

	if (memcmp(sigrest, v2_signature + 4, sizeof(sigrest)) != 0)
		return PROXY_PARSE_INVALID;

	/* Read version+command, family+protocol, and the 2-byte length. */
	if (pq_getbytes(hdr, sizeof(hdr)) == EOF)
		return PROXY_PARSE_EOF;

	ver = hdr[0] >> 4;
	cmd = hdr[0] & 0x0f;
	fam = hdr[1];
	datalen = ((uint16) hdr[2] << 8) | hdr[3];

	if (ver != 0x2)
		return PROXY_PARSE_INVALID;

	/*
	 * Only the leading address bytes are needed.  Trailing TLV vectors are
	 * discarded so that the stream stays in sync for the startup packet.
	 */
	toread = Min(datalen, (uint16) sizeof(data));

	if (toread > 0 && pq_getbytes(data, toread) == EOF)
		return PROXY_PARSE_EOF;

	if (datalen > toread && pq_discardbytes(datalen - toread) == EOF)
		return PROXY_PARSE_EOF;

	switch (cmd)
	{
		case PROXY_V2_CMD_LOCAL:	/* mainly used for health checks */
			{
				*have_client = false;
				return PROXY_PARSE_OK;
			}
		case PROXY_V2_CMD_PROXY:
			break;
		default:
			return PROXY_PARSE_INVALID;

	}

	memset(&client->addr, 0, sizeof(client->addr));

	switch (fam)
	{
		case PROXY_V2_TCP4:
			{
				struct sockaddr_in *sin = (struct sockaddr_in *) &client->addr;

				/* The address block must be present.  TLVs may follow it. */
				if (datalen < PROXY_V2_TCP4_ADDRLEN)
					return PROXY_PARSE_INVALID;
				sin->sin_family = AF_INET;
				memcpy(&sin->sin_addr, data, 4);	/* source address */
				memcpy(&sin->sin_port, data + 8, 2);	/* source port */
				client->salen = sizeof(struct sockaddr_in);
				*have_client = true;
				break;
			}
		case PROXY_V2_TCP6:
			{
				struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *) &client->addr;

				/* The address block must be present.  TLVs may follow it. */
				if (datalen < PROXY_V2_TCP6_ADDRLEN)
					return PROXY_PARSE_INVALID;
				sin6->sin6_family = AF_INET6;
				memcpy(&sin6->sin6_addr, data, 16); /* source address */
				memcpy(&sin6->sin6_port, data + 32, 2); /* source port */
				client->salen = sizeof(struct sockaddr_in6);
				*have_client = true;
				break;
			}
		case PROXY_V2_AF_UNSPEC:
		case PROXY_V2_UNIX_STREAM:
			*have_client = false;
			break;
		default:
			return PROXY_PARSE_INVALID;
	}

	return PROXY_PARSE_OK;
}

/*
 * Convert an IPv4-mapped client address to IPv4, as pg_hba.conf matches
 * addresses of the same family only.
 */
static void
unmap_v4_client(SockAddr *client)
{
	struct sockaddr_in6 sin6;
	struct sockaddr_in *sin = (struct sockaddr_in *) &client->addr;

	if (!is_v4_mapped(&client->addr))
		return;

	memcpy(&sin6, &client->addr, sizeof(sin6));
	memset(&client->addr, 0, sizeof(client->addr));
	sin->sin_family = AF_INET;
	sin->sin_port = sin6.sin6_port;
	memcpy(&sin->sin_addr, sin6.sin6_addr.s6_addr + 12, 4);
	client->salen = sizeof(struct sockaddr_in);
}

/*
 * Read the PROXY header that must start every connection accepted on a
 * proxy_port socket.  Failures use COMMERROR, which is not sent to the
 * client, so the detailed messages reveal nothing to the peer.
 */
int
ProcessProxyProtocol(Port *port)
{
	char		firstbytes[4];
	bool		have_client = false;
	int			version = 0;
	ProxyParseResult result;
	SockAddr	client;

	pq_startmsgread();

	/*
	 * Closing untrusted peers at once keeps them from holding connection
	 * slots.  Logging only those that already sent data keeps port scans out
	 * of the log.
	 */
	if (!proxy_source_trusted(&port->raddr))
	{
		unsigned char c;

		if (pq_getbyte_if_available(&c) == 1)
			ereport(COMMERROR,
					(errcode(ERRCODE_INVALID_AUTHORIZATION_SPECIFICATION),
					 errmsg("PROXY protocol connection rejected from untrusted address \"%s\"",
							port->remote_host),
					 errhint("Add the address to \"proxy_networks\" if it is a trusted proxy.")));
		return STATUS_ERROR;
	}

	/* Like the regular port, stay quiet when the peer sends nothing at all */
	if (pq_peekbyte() == EOF)
		return STATUS_ERROR;

	if (pq_getbytes(firstbytes, sizeof(firstbytes)) == EOF)
		result = PROXY_PARSE_EOF;
	else if (memcmp(firstbytes, "PROX", 4) == 0)
	{
		version = 1;
		result = parse_proxy_v1(&have_client, &client);
	}
	else if (memcmp(firstbytes, v2_signature, 4) == 0)
	{
		version = 2;
		result = parse_proxy_v2(&have_client, &client);
	}
	else
	{
		ereport(COMMERROR,
				(errcode(ERRCODE_PROTOCOL_VIOLATION),
				 errmsg("invalid PROXY protocol header"),
				 errdetail("The connection does not start with a PROXY protocol signature.")));
		return STATUS_ERROR;
	}

	if (result == PROXY_PARSE_EOF)
	{
		ereport(COMMERROR,
				(errcode(ERRCODE_PROTOCOL_VIOLATION),
				 errmsg("incomplete PROXY protocol header")));
		return STATUS_ERROR;
	}
	if (result == PROXY_PARSE_INVALID)
	{
		ereport(COMMERROR,
				(errcode(ERRCODE_PROTOCOL_VIOLATION),
				 errmsg("invalid PROXY protocol version %d header", version)));
		return STATUS_ERROR;
	}

	pq_endmsgread();

	if (have_client)
	{
		unmap_v4_client(&client);
		port->proxy_addr = port->raddr;
		port->raddr = client;
	}

	return STATUS_OK;
}
