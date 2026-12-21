-- =============================================================================
-- schema.sql -- Distributed Banking Ledger (CockroachDB v26.4.3)
-- Author: Nour Eldeen Ali
-- Course: Faculty of Computers and Data Science, Alexandria University
-- Date: 2026-12-21
--
-- Usage:
--   cockroach sql --insecure --host=localhost:26257 -f schema.sql
--
-- DESIGN NOTES
-- -----------------------------------------------------------------------------
-- 1. UUID primary keys spread writes across ranges and avoid monotonic-key
--    hotspots in a distributed, range-partitioned keyspace.
-- 2. Money is stored as INT8 cents, not FLOAT, so arithmetic is exact.
-- 3. transfers.idempotency_key is UNIQUE so client retries cannot duplicate a
--    transfer.
-- 4. ledger_entries is intended to be append-only: rows are inserted, not
--    updated or deleted.
--
-- DOUBLE-ENTRY INVARIANTS (verified by scripts/verify_integrity.sql)
-- -----------------------------------------------------------------------------
-- I1. Every transfer produces exactly TWO ledger entries:
--       debit  : (source_account_id, -amount_cents)
--       credit : (dest_account_id,   +amount_cents)
--     Therefore COUNT(ledger_entries) = 2 * COUNT(transfers).
-- I2. The ledger is zero-sum: SUM(ledger_entries.amount_cents) = 0.
-- I3. Both entries are written in one SQL statement/transaction by the supplied
--     seed and test workloads. CockroachDB defaults to serializable isolation.
-- =============================================================================

CREATE DATABASE IF NOT EXISTS bank_db;
USE bank_db;

-- accounts: one row per customer account
CREATE TABLE IF NOT EXISTS accounts (
    account_id    UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_name    STRING      NOT NULL,
    currency      STRING(3)   NOT NULL DEFAULT 'USD',
    balance_cents INT8        NOT NULL DEFAULT 0,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- transfers: one row per money movement
CREATE TABLE IF NOT EXISTS transfers (
    transfer_id       UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    idempotency_key   STRING      NOT NULL UNIQUE,
    source_account_id UUID        NOT NULL REFERENCES accounts(account_id),
    dest_account_id   UUID        NOT NULL REFERENCES accounts(account_id),
    amount_cents      INT8        NOT NULL CHECK (amount_cents > 0),
    status            STRING      NOT NULL DEFAULT 'completed',
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ledger_entries: append-only double-entry lines (two per transfer)
CREATE TABLE IF NOT EXISTS ledger_entries (
    entry_id     UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    transfer_id  UUID        NOT NULL REFERENCES transfers(transfer_id),
    account_id   UUID        NOT NULL REFERENCES accounts(account_id),
    amount_cents INT8        NOT NULL,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    INDEX idx_ledger_account_time (account_id, created_at DESC)
);
