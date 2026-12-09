-- ============================================================================
-- Optional Citus bonus · distribute.sql
--
-- Distribute the hot event table by offering_id.  The distribution column is
-- also the predicate used by Q1 (section roster), so that query can be pruned
-- to a single shard.  Q2 (grade < 10) has no distribution-key predicate and
-- therefore fans out to every shard — the classic per-shard vs cross-shard
-- comparison.
--
-- Eight shards across two workers keeps the task count small enough that the
-- coordinator's fixed overhead is visible but not absurd at 162k rows.
-- ============================================================================

\set ON_ERROR_STOP on

SELECT create_distributed_table('univ.enrolment', 'offering_id', shard_count => 8);

-- The pre-distribution local copy is no longer visible; remove it so the
-- storage measurement is not polluted by a second copy.
SELECT truncate_local_data_after_distributing_table('univ.enrolment');

ANALYZE univ.enrolment;

\echo 'univ.enrolment distributed by offering_id into 8 shards.'
