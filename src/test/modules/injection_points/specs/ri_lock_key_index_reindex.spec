# Reindex may swap the referenced index while an FK check still holds its
# lock.  The lock must protect the constraint independently of the index OID.

setup
{
    CREATE EXTENSION injection_points;
    CREATE TABLE rli_pk (id int PRIMARY KEY);
    INSERT INTO rli_pk VALUES (1);
    CREATE TABLE rli_fk (id int REFERENCES rli_pk LOCK KEY INDEX);
    CREATE TABLE rli_old_index AS
        SELECT conindid FROM pg_constraint WHERE conname = 'rli_fk_id_fkey';
}

teardown
{
    DROP TABLE rli_fk, rli_pk, rli_old_index;
    DROP EXTENSION injection_points;
}

session reindexer
setup
{
    SELECT injection_points_set_local();
    SELECT injection_points_attach('reindex-relation-concurrently-before-swap', 'wait');
    SELECT injection_points_attach('reindex-relation-concurrently-before-set-dead', 'wait');
}
step reindex { REINDEX INDEX CONCURRENTLY rli_pk_pkey; }
step reindexed { }

session inserter
step begin_insert { BEGIN; }
step insert_fk { INSERT INTO rli_fk VALUES (1); }
step commit_insert { COMMIT; }

session deleter
step delete_pk { DELETE FROM rli_pk WHERE id = 1; }

session controller
step check_lock
{
    SELECT mode, fastpath FROM pg_locks
      WHERE locktype = 'object' AND mode = 'RowExclusiveLock';
}
step wake_swap
{
    SELECT injection_points_detach('reindex-relation-concurrently-before-swap');
    SELECT injection_points_wakeup('reindex-relation-concurrently-before-swap');
}
step await_swap
{
    DO $$
    BEGIN
        FOR i IN 1..100 LOOP
            PERFORM 1 FROM pg_stat_activity
              WHERE wait_event = 'reindex-relation-concurrently-before-set-dead';
            IF FOUND THEN
                RETURN;
            END IF;
            PERFORM pg_sleep(.1);
        END LOOP;
        RAISE EXCEPTION 'reindex did not reach before-set-dead';
    END
    $$;
    SELECT conindid <> (SELECT conindid FROM rli_old_index) AS constraint_moved
      FROM pg_constraint WHERE conname = 'rli_fk_id_fkey';
}
step wake_reindex
{
    SELECT injection_points_detach('reindex-relation-concurrently-before-set-dead');
    SELECT injection_points_wakeup('reindex-relation-concurrently-before-set-dead');
}
step final_rows
{
    SELECT * FROM rli_pk;
    SELECT * FROM rli_fk;
    SELECT count(*) AS orphans FROM rli_fk f
      WHERE NOT EXISTS (SELECT FROM rli_pk p WHERE p.id = f.id);
}

permutation reindex begin_insert insert_fk check_lock wake_swap await_swap delete_pk commit_insert wake_reindex reindexed final_rows
