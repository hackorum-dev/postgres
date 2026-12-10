-- Test streaming of two-phase commits

SET synchronous_commit = on;
SELECT 'init' FROM pg_create_logical_replication_slot('regression_slot', 'test_decoding', false, true);

CREATE TABLE stream_test(data text);

-- consume DDL
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1');

-- streaming test with sub-transaction and PREPARE/COMMIT PREPARED
BEGIN;
SAVEPOINT s1;
SELECT 'msg5' FROM pg_logical_emit_message(true, 'test', repeat('a', 50));
INSERT INTO stream_test SELECT repeat('a', 2000) || g.i FROM generate_series(1, 35) g(i);
TRUNCATE table stream_test;
ROLLBACK TO s1;
INSERT INTO stream_test SELECT repeat('a', 10) || g.i FROM generate_series(1, 20) g(i);
PREPARE TRANSACTION 'test1';
-- should show the inserts after a ROLLBACK
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL,NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'stream-changes', '1');

COMMIT PREPARED 'test1';
--should show the COMMIT PREPARED and the other changes in the transaction
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL,NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'stream-changes', '1');

-- streaming test with sub-transaction and PREPARE/COMMIT PREPARED but with
-- filtered gid. gids with '_nodecode' will not be decoded at prepare time.
BEGIN;
SAVEPOINT s1;
SELECT 'msg5' FROM pg_logical_emit_message(true, 'test', repeat('a', 50));
INSERT INTO stream_test SELECT repeat('a', 2000) || g.i FROM generate_series(1, 35) g(i);
TRUNCATE table stream_test;
ROLLBACK to s1;
INSERT INTO stream_test SELECT repeat('a', 10) || g.i FROM generate_series(1, 20) g(i);
PREPARE TRANSACTION 'test1_nodecode';
-- should NOT show inserts after a ROLLBACK
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL,NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'stream-changes', '1');

COMMIT PREPARED 'test1_nodecode';
-- should show the inserts but not show a COMMIT PREPARED but a COMMIT
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL,NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'stream-changes', '1');

DROP TABLE stream_test;
-- A transaction whose PREPARE was output in an earlier call is decoded again,
-- and its PREPARE is skipped as already sent.  It must not be streamed then:
-- nothing would ever close the stream.
CREATE TABLE stream_again (data text);
SELECT count(*) >= 0 FROM pg_logical_slot_get_changes('regression_slot', NULL, NULL);
BEGIN;
INSERT INTO stream_again SELECT repeat('b', 10) || g.i FROM generate_series(1, 300) g(i);
PREPARE TRANSACTION 'test_prepared_stream_again';
SELECT count(*) > 0 AS prepare_output FROM pg_logical_slot_get_changes('regression_slot', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'stream-changes', '1') WHERE data LIKE 'PREPARE TRANSACTION%';
SELECT pg_stat_reset_replication_slot('regression_slot');
-- Its changes are freed when its PREPARE is skipped, so this transaction
-- doesn't exceed logical_decoding_work_mem: nothing is spilled or streamed.
INSERT INTO stream_again SELECT repeat('c', 10) || g.i FROM generate_series(1, 300) g(i);
COMMIT PREPARED 'test_prepared_stream_again';
CREATE TEMP TABLE stream_again_changes AS
  SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL, NULL, 'include-xids', '1', 'skip-empty-xacts', '1', 'stream-changes', '1');
-- every streamed transaction is committed, prepared or aborted
SELECT count(*) AS unterminated_streams FROM (
  SELECT substring(data FROM 'opening a streamed block for transaction TXN (\d+)')
    FROM stream_again_changes WHERE data LIKE 'opening a streamed block%'
  EXCEPT
  SELECT substring(data FROM '(\d+)$')
    FROM stream_again_changes WHERE data ~ '^(committing|preparing|aborting) streamed') s;
SELECT count(*) AS commit_prepared FROM stream_again_changes WHERE data LIKE 'COMMIT PREPARED%';
SELECT spill_txns, stream_txns FROM pg_stat_replication_slots WHERE slot_name = 'regression_slot';
DROP TABLE stream_again_changes;
DROP TABLE stream_again;

SELECT pg_drop_replication_slot('regression_slot');
