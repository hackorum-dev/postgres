# s2 fetches the pg_ts_dict tuple, and then looks up the dictionary's template
# for the first time in its session.  Opening pg_ts_template blocks on s1's
# lock, and acquiring the lock processes the invalidation message of the
# committed ALTER TEXT SEARCH DICTIONARY while the dictionary cache entry of
# s2 is still being built.  s2 must end up with the committed options.
#
# A new template is created for every permutation, because isolationtester
# reuses sessions across permutations and a template that is already cached
# would not need to be looked up in pg_ts_template.

setup
{
	CREATE TEXT SEARCH TEMPLATE public.cache_inval_template
		(INIT = pg_catalog.dsimple_init, LEXIZE = pg_catalog.dsimple_lexize);
	CREATE TEXT SEARCH DICTIONARY public.cache_inval_dict
		(TEMPLATE = public.cache_inval_template, Accept = false);
}

teardown
{
	DROP TEXT SEARCH DICTIONARY public.cache_inval_dict;
	DROP TEXT SEARCH TEMPLATE public.cache_inval_template;
}

session s1
step alter { BEGIN; ALTER TEXT SEARCH DICTIONARY public.cache_inval_dict (Accept = true); LOCK TABLE pg_catalog.pg_ts_template IN ACCESS EXCLUSIVE MODE; }
step commit { COMMIT; }

session s2
step read { SELECT ts_lexize('public.cache_inval_dict', 'Apple') IS NULL AS rejected; }

permutation alter read commit read
permutation alter commit read
