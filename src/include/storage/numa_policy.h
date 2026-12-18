/*-------------------------------------------------------------------------
 *
 * numa_policy.h
 *	  Restrict the server to a set of NUMA nodes.
 *
 * Portions Copyright (c) 1996-2025, PostgreSQL Global Development Group
 * Portions Copyright (c) 1994, Regents of the University of California
 *
 * src/include/storage/numa_policy.h
 *
 *-------------------------------------------------------------------------
 */
#ifndef NUMA_POLICY_H
#define NUMA_POLICY_H

#include "utils/guc.h"

/* GUC */
extern PGDLLIMPORT char *numa_nodes;

extern bool check_numa_nodes(char **newval, void **extra, GucSource source);
extern void NumaPolicyApplyCpuAffinity(void);

#endif							/* NUMA_POLICY_H */
