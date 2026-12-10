# An insertion must update the summary of a range summarized concurrently,
# even if the summarization extended the revmap after the statement started.

setup
{
    -- 1360 pages, one row each: all the first revmap page can map
    CREATE TABLE brin_revmap (value int, pad text)
        WITH (fillfactor = 10, autovacuum_enabled = off);
    INSERT INTO brin_revmap SELECT 1, repeat('x', 1000) FROM generate_series(1, 1360);
    CREATE INDEX brin_revmap_idx ON brin_revmap USING brin (value)
        WITH (pages_per_range = 1, autosummarize = off);
    CREATE FUNCTION brin_revmap_wait(int) RETURNS int LANGUAGE plpgsql AS
    $$ BEGIN PERFORM pg_advisory_lock(4242); PERFORM pg_advisory_unlock(4242); RETURN $1; END $$;
}

teardown
{
    DROP TABLE brin_revmap;
    DROP FUNCTION brin_revmap_wait(int);
}

session s1
# inserts the first row into a new page, then waits before the others
step s1i
{
    INSERT INTO brin_revmap
    SELECT CASE WHEN g = 1 THEN 1 ELSE brin_revmap_wait(1000) END, NULL
    FROM generate_series(1, 10) g;
}

session s2
step s2lock		{ SELECT pg_advisory_lock(4242); }
step s2summ		{ SELECT brin_summarize_new_values('brin_revmap_idx') >= 0 AS ok; }
step s2unlock	{ SELECT pg_advisory_unlock(4242); }
step s2check
{
    SET enable_seqscan = off;
    SELECT count(*) FROM brin_revmap WHERE value = 1000;
}

permutation s2lock s1i s2summ s2unlock s2check
