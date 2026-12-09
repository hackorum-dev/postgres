/*-------------------------------------------------------------------------
 *
 * proxy_protocol.h
 *    Interface of libpq/proxy_protocol.c
 *
 * src/include/libpq/proxy_protocol.h
 *
 *-------------------------------------------------------------------------
 */
#ifndef PROXY_PROTOCOL_H
#define PROXY_PROTOCOL_H

#include "libpq/libpq-be.h"

/* Comma-separated list of networks allowed to send PROXY headers. */
extern PGDLLIMPORT char *ProxyNetworks;

/* TCP port number accepting PROXY connections, 0 to disable. */
extern PGDLLIMPORT int ProxyPortNumber;

extern int	ProcessProxyProtocol(Port *port);

#endif
