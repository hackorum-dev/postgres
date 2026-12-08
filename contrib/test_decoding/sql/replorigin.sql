-- predictability
SET synchronous_commit = on;

-- superuser required by default
CREATE ROLE regress_origin_replication REPLICATION;
SET ROLE regress_origin_replication;
SELECT pg_replication_origin_advance('regress_test_decoding: perm', '0/1');
SELECT pg_replication_origin_create('regress_test_decoding: perm');
SELECT pg_replication_origin_drop('regress_test_decoding: perm');
SELECT pg_replication_origin_oid('regress_test_decoding: perm');
SELECT pg_replication_origin_progress('regress_test_decoding: perm', false);
SELECT pg_replication_origin_session_is_setup();
SELECT pg_replication_origin_session_progress(false);
SELECT pg_replication_origin_session_reset();
SELECT pg_replication_origin_session_setup('regress_test_decoding: perm');
SELECT pg_replication_origin_xact_reset();
SELECT pg_replication_origin_xact_setup('0/1', '2013-01-01 00:00');
SELECT pg_show_replication_origin_status();
RESET ROLE;
DROP ROLE regress_origin_replication;

CREATE TABLE origin_tbl(id serial primary key, data text);
CREATE TABLE target_tbl(id serial primary key, data text);

SELECT pg_replication_origin_create('regress_test_decoding: regression_slot');
-- ensure duplicate creations fail
SELECT pg_replication_origin_create('regress_test_decoding: regression_slot');

-- ensure inactive origin cannot be set as session one if pid is specified
SELECT pg_replication_origin_session_setup('regress_test_decoding: regression_slot', -1);

--ensure deletions work (once)
SELECT pg_replication_origin_create('regress_test_decoding: temp');
SELECT pg_replication_origin_drop('regress_test_decoding: temp');
SELECT pg_replication_origin_drop('regress_test_decoding: temp');

-- specifying reserved origin names is not supported
SELECT pg_replication_origin_create('any');
SELECT pg_replication_origin_create('none');
SELECT pg_replication_origin_create('pg_replication_origin');

-- various failure checks for undefined slots
select pg_replication_origin_advance('regress_test_decoding: temp', '0/1');
select pg_replication_origin_session_setup('regress_test_decoding: temp');
select pg_replication_origin_progress('regress_test_decoding: temp', true);

SELECT 'init' FROM pg_create_logical_replication_slot('regression_slot', 'test_decoding');

-- origin tx
INSERT INTO origin_tbl(data) VALUES ('will be replicated and decoded and decoded again');
INSERT INTO target_tbl(data)
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1');

-- as is normal, the insert into target_tbl shows up
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1');

INSERT INTO origin_tbl(data) VALUES ('will be replicated, but not decoded again');

-- mark session as replaying
SELECT pg_replication_origin_session_setup('regress_test_decoding: regression_slot');

-- ensure we prevent duplicate setup
SELECT pg_replication_origin_session_setup('regress_test_decoding: regression_slot');

SELECT '' FROM pg_logical_emit_message(false, 'test', 'this message will not be decoded');

BEGIN;
-- setup transaction origin
SELECT pg_replication_origin_xact_setup('0/aabbccdd', '2013-01-01 00:00');
INSERT INTO target_tbl(data)
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'only-local', '1');
COMMIT;

-- check replication progress for the session is correct
SELECT pg_replication_origin_session_progress(false);
SELECT pg_replication_origin_session_progress(true);

SELECT pg_replication_origin_session_reset();

SELECT local_id, external_id, remote_lsn, local_lsn <> '0/0' FROM pg_replication_origin_status;

-- check replication progress identified by name is correct
SELECT pg_replication_origin_progress('regress_test_decoding: regression_slot', false);
SELECT pg_replication_origin_progress('regress_test_decoding: regression_slot', true);

-- ensure reset requires previously setup state
SELECT pg_replication_origin_session_reset();

-- and magically the replayed xact will be filtered!
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'only-local', '1');

--but new original changes still show up
INSERT INTO origin_tbl(data) VALUES ('will be replicated');
SELECT data FROM pg_logical_slot_get_changes('regression_slot', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1',  'only-local', '1');

SELECT pg_drop_replication_slot('regression_slot');
SELECT pg_replication_origin_drop('regress_test_decoding: regression_slot');

-- Set of transactions with no origin LSNs and commit timestamps set for
-- this session.
SELECT 'init' FROM pg_create_logical_replication_slot('regression_slot_no_lsn', 'test_decoding');
SELECT pg_replication_origin_create('regress_test_decoding: regression_slot_no_lsn');
-- mark session as replaying
SELECT pg_replication_origin_session_setup('regress_test_decoding: regression_slot_no_lsn');
-- Simple transactions
BEGIN;
INSERT INTO origin_tbl(data) VALUES ('no_lsn, commit');
COMMIT;
BEGIN;
INSERT INTO origin_tbl(data) VALUES ('no_lsn, rollback');
ROLLBACK;
-- 2PC transactions
BEGIN;
INSERT INTO origin_tbl(data) VALUES ('no_lsn, commit prepared');
PREPARE TRANSACTION 'replorigin_prepared';
COMMIT PREPARED 'replorigin_prepared';
BEGIN;
INSERT INTO origin_tbl(data) VALUES ('no_lsn, rollback prepared');
PREPARE TRANSACTION 'replorigin_prepared';
ROLLBACK PREPARED 'replorigin_prepared';
SELECT local_id, external_id,
       remote_lsn <> '0/0' AS valid_remote_lsn,
       local_lsn <> '0/0' AS valid_local_lsn
       FROM pg_replication_origin_status;
SELECT data FROM pg_logical_slot_get_changes('regression_slot_no_lsn', NULL, NULL, 'skip-empty-xacts', '1', 'include-xids', '0');
-- Clean up
SELECT pg_replication_origin_session_reset();
SELECT pg_drop_replication_slot('regression_slot_no_lsn');
SELECT pg_replication_origin_drop('regress_test_decoding: regression_slot_no_lsn');

-- Test that the pgoutput correctly filters changes corresponding to the provided origin value.
SELECT 'init' FROM pg_create_logical_replication_slot('regression_slot', 'pgoutput');
CREATE PUBLICATION pub FOR TABLE target_tbl;
SELECT pg_replication_origin_create('regress_test_decoding: regression_slot');

-- mark session as replaying
SELECT pg_replication_origin_session_setup('regress_test_decoding: regression_slot');

INSERT INTO target_tbl(data) VALUES ('test data');

-- invalid proto_version
SELECT pg_logical_slot_peek_binary_changes('regression_slot', NULL, NULL, 'proto_version', '', 'publication_names', 'pub', 'origin', 'none');

-- The replayed change will be filtered.
SELECT count(*) = 0 FROM pg_logical_slot_peek_binary_changes('regression_slot', NULL, NULL, 'proto_version', '4', 'publication_names', 'pub', 'origin', 'none');

-- The replayed change will be output if the origin value is not specified.
SELECT count(*) != 0 FROM pg_logical_slot_peek_binary_changes('regression_slot', NULL, NULL, 'proto_version', '4', 'publication_names', 'pub');

-- Clean up
SELECT pg_replication_origin_session_reset();
SELECT pg_drop_replication_slot('regression_slot');
SELECT pg_replication_origin_drop('regress_test_decoding: regression_slot');
DROP PUBLICATION pub;

-- A transaction can be streamed before its commit record shows that it has
-- to be skipped because of its origin.  The streamed changes must then be
-- followed by exactly one stream abort each for the subtransaction and the
-- transaction.
CREATE TABLE origin_stream_tbl(id int);
SELECT 'init' FROM pg_create_logical_replication_slot('regression_slot_stream', 'test_decoding');
SELECT pg_replication_origin_create('regress_test_decoding: stream');
BEGIN;
INSERT INTO origin_stream_tbl SELECT generate_series(1, 2000);
SAVEPOINT s1;
INSERT INTO origin_stream_tbl SELECT generate_series(1, 2000);
RELEASE SAVEPOINT s1;
SELECT pg_replication_origin_session_setup('regress_test_decoding: stream');
INSERT INTO origin_stream_tbl VALUES (0);
COMMIT;
SELECT pg_replication_origin_session_reset();
SELECT count(*) FILTER (WHERE data LIKE 'opening a streamed block%') > 0 AS streamed,
       count(*) FILTER (WHERE data LIKE 'aborting streamed%') AS stream_aborts,
       count(*) FILTER (WHERE data LIKE 'committing streamed%') AS stream_commits
  FROM pg_logical_slot_get_changes('regression_slot_stream', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'stream-changes', '1', 'only-local', '1');
SELECT pg_drop_replication_slot('regression_slot_stream');
SELECT pg_replication_origin_drop('regress_test_decoding: stream');
DROP TABLE origin_stream_tbl;

-- COMMIT PREPARED and ROLLBACK PREPARED must follow the origin of the
-- PREPARE, not their own: they are output if and only if the PREPARE is.
CREATE TABLE origin_2pc_tbl(id int);
SELECT 'init' FROM pg_create_logical_replication_slot('regression_slot_2pc', 'test_decoding', false, true);
SELECT pg_replication_origin_create('regress_test_decoding: 2pc');
-- PREPARE filtered out, COMMIT PREPARED without origin: nothing is output.
SELECT pg_replication_origin_session_setup('regress_test_decoding: 2pc');
BEGIN;
INSERT INTO origin_2pc_tbl VALUES (1);
PREPARE TRANSACTION 'origin_2pc_1';
SELECT pg_replication_origin_session_reset();
COMMIT PREPARED 'origin_2pc_1';
-- PREPARE filtered out, ROLLBACK PREPARED without origin: nothing is output.
SELECT pg_replication_origin_session_setup('regress_test_decoding: 2pc');
BEGIN;
INSERT INTO origin_2pc_tbl VALUES (2);
PREPARE TRANSACTION 'origin_2pc_2';
SELECT pg_replication_origin_session_reset();
ROLLBACK PREPARED 'origin_2pc_2';
-- PREPARE output, COMMIT PREPARED with origin: COMMIT PREPARED is output.
BEGIN;
INSERT INTO origin_2pc_tbl VALUES (3);
PREPARE TRANSACTION 'origin_2pc_3';
SELECT pg_replication_origin_session_setup('regress_test_decoding: 2pc');
COMMIT PREPARED 'origin_2pc_3';
SELECT pg_replication_origin_session_reset();
-- PREPARE output, ROLLBACK PREPARED with origin: ROLLBACK PREPARED is output.
BEGIN;
INSERT INTO origin_2pc_tbl VALUES (4);
PREPARE TRANSACTION 'origin_2pc_4';
SELECT pg_replication_origin_session_setup('regress_test_decoding: 2pc');
ROLLBACK PREPARED 'origin_2pc_4';
SELECT pg_replication_origin_session_reset();
SELECT data FROM pg_logical_slot_get_changes('regression_slot_2pc', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'only-local', '1');
-- A streamed transaction whose PREPARE is filtered out gets a stream abort
-- when the PREPARE is decoded, and nothing at COMMIT PREPARED.
BEGIN;
INSERT INTO origin_2pc_tbl SELECT generate_series(1, 4000);
SELECT pg_replication_origin_session_setup('regress_test_decoding: 2pc');
INSERT INTO origin_2pc_tbl VALUES (0);
PREPARE TRANSACTION 'origin_2pc_5';
SELECT pg_replication_origin_session_reset();
SELECT count(*) FILTER (WHERE data LIKE 'opening a streamed block%') > 0 AS streamed,
       count(*) FILTER (WHERE data LIKE 'aborting streamed%') AS stream_aborts,
       count(*) FILTER (WHERE data LIKE 'preparing streamed%') AS stream_prepares,
       count(*) FILTER (WHERE data LIKE 'COMMIT PREPARED%') AS commit_prepared
  FROM pg_logical_slot_get_changes('regression_slot_2pc', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'stream-changes', '1', 'only-local', '1');
COMMIT PREPARED 'origin_2pc_5';
SELECT count(*) FILTER (WHERE data LIKE 'opening a streamed block%') > 0 AS streamed,
       count(*) FILTER (WHERE data LIKE 'aborting streamed%') AS stream_aborts,
       count(*) FILTER (WHERE data LIKE 'preparing streamed%') AS stream_prepares,
       count(*) FILTER (WHERE data LIKE 'COMMIT PREPARED%') AS commit_prepared
  FROM pg_logical_slot_get_changes('regression_slot_2pc', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'stream-changes', '1', 'only-local', '1');
-- A streamed transaction whose PREPARE is output gets its COMMIT PREPARED
-- even with a filtered origin, and no stream abort after its stream prepare.
BEGIN;
INSERT INTO origin_2pc_tbl SELECT generate_series(1, 4000);
PREPARE TRANSACTION 'origin_2pc_7';
SELECT pg_replication_origin_session_setup('regress_test_decoding: 2pc');
COMMIT PREPARED 'origin_2pc_7';
SELECT pg_replication_origin_session_reset();
SELECT count(*) FILTER (WHERE data LIKE 'opening a streamed block%') > 0 AS streamed,
       count(*) FILTER (WHERE data LIKE 'aborting streamed%') AS stream_aborts,
       count(*) FILTER (WHERE data LIKE 'preparing streamed%') AS stream_prepares,
       count(*) FILTER (WHERE data LIKE 'COMMIT PREPARED%') AS commit_prepared
  FROM pg_logical_slot_get_changes('regression_slot_2pc', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'stream-changes', '1', 'only-local', '1');
-- A PREPARE output in an earlier call is skipped as already sent when it is
-- decoded again, but its COMMIT PREPARED, here with an origin, must still be
-- output.
BEGIN;
INSERT INTO origin_2pc_tbl VALUES (6);
PREPARE TRANSACTION 'origin_2pc_6';
SELECT data FROM pg_logical_slot_get_changes('regression_slot_2pc', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'only-local', '1');
SELECT pg_replication_origin_session_setup('regress_test_decoding: 2pc');
COMMIT PREPARED 'origin_2pc_6';
SELECT pg_replication_origin_session_reset();
SELECT data FROM pg_logical_slot_get_changes('regression_slot_2pc', NULL, NULL, 'include-xids', '0', 'skip-empty-xacts', '1', 'only-local', '1');
SELECT pg_drop_replication_slot('regression_slot_2pc');
SELECT pg_replication_origin_drop('regress_test_decoding: 2pc');
DROP TABLE origin_2pc_tbl;
