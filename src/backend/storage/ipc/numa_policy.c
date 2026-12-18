/*-------------------------------------------------------------------------
 *
 * numa_policy.c
 *	  Restrict the server to a set of NUMA nodes.
 *
 * On a machine with more than one processor socket, letting an instance
 * spread over every NUMA node can cost a large fraction of its throughput.
 * The cost is in remote memory latency rather than in bandwidth, so adding
 * the CPUs of a second socket can reduce throughput rather than increase it.
 *
 * When "numa_nodes" is set, the postmaster restricts its CPU affinity to the
 * CPUs of the listed nodes, and every child process inherits that affinity
 * when it is forked.
 *
 * Only CPU affinity is set, and that is deliberate: once the CPUs are
 * confined, the default first-touch policy allocates memory on the nodes
 * those CPUs belong to, so an explicit memory policy on top of it is
 * redundant.  Placement of shared memory within a node set is a separate
 * question, and a more careful one than a single interleave call can answer.
 *
 * The policy is applied once, before the first child exists.
 * sched_setaffinity() affects only the calling process, so a policy applied
 * later would reach only backends forked after it - which, on a workload that
 * uses a connection pool, means none of them - and the alternative of one
 * process rewriting another process's CPU mask is not something the server
 * should be doing.
 *
 * Nothing here monitors the running system.  Deciding how many nodes a
 * workload should occupy, and moving it when that changes, is the kernel's
 * job; this is only a way to tell the kernel what the server may use.
 *
 * Portions Copyright (c) 1996-2025, PostgreSQL Global Development Group
 * Portions Copyright (c) 1994, Regents of the University of California
 *
 * IDENTIFICATION
 *	  src/backend/storage/ipc/numa_policy.c
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#ifdef USE_LIBNUMA
#include <numa.h>
#endif

#include "miscadmin.h"
#include "storage/numa_policy.h"

/*
 * GUC: the NUMA nodes the server may use, in the same syntax numactl accepts
 * for --cpunodebind (for example "0,1" or "0-3").  Empty means no NUMA policy is
 * applied, which is the default and leaves behaviour unchanged.
 */
char	   *numa_nodes = "";

#ifdef USE_LIBNUMA

/*
 * parse_numa_nodes - parse the GUC string into a node mask.
 *
 * Returns NULL if the value is empty, does not parse, or selects no node that
 * this process is permitted to use.  The caller frees the result with
 * numa_bitmask_free().
 */
static struct bitmask *
parse_numa_nodes(const char *str)
{
	struct bitmask *nodes;

	if (str == NULL || str[0] == '\0')
		return NULL;

	/*
	 * numa_parse_nodestring() implements exactly the syntax of numactl's
	 * --cpunodebind, and intersects the result with the nodes this process is
	 * allowed to use, so a value naming a node outside an enclosing cpuset is
	 * reported as invalid rather than silently ignored.
	 */
	nodes = numa_parse_nodestring(str);
	if (nodes == NULL)
		return NULL;

	if (numa_bitmask_weight(nodes) == 0)
	{
		numa_bitmask_free(nodes);
		return NULL;
	}

	return nodes;
}

#endif							/* USE_LIBNUMA */

/*
 * check_numa_nodes - GUC check hook for "numa_nodes".
 */
bool
check_numa_nodes(char **newval, void **extra, GucSource source)
{
	if (*newval == NULL || (*newval)[0] == '\0')
		return true;			/* no policy requested */

#ifdef USE_LIBNUMA
	{
		struct bitmask *nodes;

		if (numa_available() == -1)
		{
			GUC_check_errdetail("NUMA support is not available on this system.");
			return false;
		}

		nodes = parse_numa_nodes(*newval);
		if (nodes == NULL)
		{
			GUC_check_errdetail("\"numa_nodes\" must be a list of NUMA nodes this server may use, for example \"0,1\" or \"0-3\".");
			GUC_check_errhint("This system has NUMA nodes 0 to %d.",
							  numa_max_node());
			return false;
		}

		numa_bitmask_free(nodes);
		return true;
	}
#else
	GUC_check_errdetail("\"numa_nodes\" requires a server built with --with-libnuma.");
	return false;
#endif
}

/*
 * NumaPolicyApplyCpuAffinity - restrict the postmaster to the CPUs of the
 * configured nodes.
 *
 * Must be called from the postmaster before any child process is forked, so
 * that children inherit the affinity.
 */
void
NumaPolicyApplyCpuAffinity(void)
{
#ifdef USE_LIBNUMA
	struct bitmask *nodes;

	if (numa_nodes == NULL || numa_nodes[0] == '\0')
		return;

	Assert(!IsUnderPostmaster);

	if (numa_available() == -1)
	{
		ereport(LOG,
				errmsg("NUMA support is not available, ignoring \"numa_nodes\""));
		return;
	}

	nodes = parse_numa_nodes(numa_nodes);
	if (nodes == NULL)
		return;					/* rejected by check_numa_nodes() already */

	/*
	 * numa_run_on_node_mask() confines the calling process to the CPUs of the
	 * given nodes, and honours an enclosing cpuset rather than overriding it.
	 */
	if (numa_run_on_node_mask(nodes) != 0)
		ereport(WARNING,
				errmsg("could not restrict the server to NUMA nodes \"%s\": %m",
					   numa_nodes));
	else
	{
		struct bitmask *cpus = numa_allocate_cpumask();
		int			ncpus = 0;

		/*
		 * Report the affinity that is actually in effect.  Do not use
		 * numa_num_task_cpus() here: it reports how many CPUs an enclosing
		 * cpuset permits, not how many the call above left us with, so on a
		 * machine with no cpuset restriction it reports every CPU present.
		 */
		if (numa_sched_getaffinity(0, cpus) > 0)
			ncpus = numa_bitmask_weight(cpus);
		numa_free_cpumask(cpus);

		ereport(LOG,
				errmsg("server restricted to %d CPUs of NUMA nodes \"%s\"",
					   ncpus, numa_nodes),
				errdetail("Child processes inherit this affinity."));
	}

	numa_bitmask_free(nodes);
#endif
}
