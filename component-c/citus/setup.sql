-- ============================================================================
-- Optional Citus bonus · setup.sql
--
-- Run on the Citus coordinator (database advdb):
--   docker compose exec -T citus psql -U postgres -d advdb \
--       -f /citus-bonus/setup.sql
--
-- The coordinator is `citus`; the two workers are `citus-worker-1` and
-- `citus-worker-2` on the Compose network.  This script is idempotent: it
-- registers each worker only once, then recreates the un-indexed enrolment
-- table used for the distribution comparison.
--
-- The table deliberately has NO secondary indexes and NO primary key.  The
-- comparison isolates distribution: the single-node baseline is forced to a
-- sequential scan, and the Citus table is loaded with the same 162,871 rows.
-- ============================================================================

\set ON_ERROR_STOP on

CREATE EXTENSION IF NOT EXISTS citus;

-- The coordinator's own host name inside the Compose network.
SELECT citus_set_coordinator_host('citus');

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_dist_node WHERE nodename = 'citus-worker-1') THEN
        PERFORM citus_add_node('citus-worker-1', 5432);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_dist_node WHERE nodename = 'citus-worker-2') THEN
        PERFORM citus_add_node('citus-worker-2', 5432);
    END IF;
END
$$;

CREATE SCHEMA IF NOT EXISTS univ;

DROP TABLE IF EXISTS univ.enrolment CASCADE;
DROP SEQUENCE IF EXISTS univ.enrolment_enrolment_id_seq;

-- The pg_dump of the single-node table contains a setval() for this sequence.
CREATE SEQUENCE univ.enrolment_enrolment_id_seq;

CREATE TABLE univ.enrolment (
    enrolment_id  bigint NOT NULL,
    student_id    bigint NOT NULL,
    offering_id   bigint NOT NULL,
    status        text NOT NULL,
    grade         numeric(4,2),
    registered_on date NOT NULL,
    completed_on  date
);

\echo 'Citus coordinator and workers registered; un-indexed enrolment table created.'
