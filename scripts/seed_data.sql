-- =============================================================================
-- Initial seed: 10,000 accounts and up to 50,000 random transfers.
-- Run after schema.sql:
--   cockroach sql --insecure --host=localhost:26257 -f scripts/seed_data.sql
--
-- Documented result: 10,000 accounts, 49,997 transfers, 99,994 entries.
-- Three of 50,000 generated pairs were self-transfers and were filtered out.
--
-- Type-cast correction from the measured run:
-- random() returns FLOAT while array_length(ids, 1) returns INT. Cast the array
-- length to FLOAT and use a floating-point literal (49900.0).
-- =============================================================================

USE bank_db;

-- 1) Create 10,000 accounts.
INSERT INTO accounts (owner_name, balance_cents)
SELECT 'Customer_' || i::STRING, 100000
FROM generate_series(1, 10000) AS g(i);

-- 2) Create transfers and both ledger lines in one statement.
WITH ids AS (
    SELECT array_agg(account_id) AS ids FROM accounts
),
pairs AS (
    SELECT
        gen_random_uuid() AS transfer_id,
        'seed-' || n::STRING AS idempotency_key,
        ids[1 + floor(random() * array_length(ids, 1)::FLOAT)::INT] AS src_id,
        ids[1 + floor(random() * array_length(ids, 1)::FLOAT)::INT] AS dst_id,
        (100 + floor(random() * 49900.0))::INT8 AS amount_cents
    FROM ids, generate_series(1, 50000) AS g(n)
),
valid AS (
    SELECT * FROM pairs WHERE src_id != dst_id
),
ins_transfers AS (
    INSERT INTO transfers
        (transfer_id, idempotency_key, source_account_id, dest_account_id, amount_cents)
    SELECT transfer_id, idempotency_key, src_id, dst_id, amount_cents FROM valid
    RETURNING transfer_id, source_account_id, dest_account_id, amount_cents
)
INSERT INTO ledger_entries (transfer_id, account_id, amount_cents)
SELECT transfer_id, source_account_id, -amount_cents FROM ins_transfers
UNION ALL
SELECT transfer_id, dest_account_id, amount_cents FROM ins_transfers;

-- 3) Post-seed checks (expected: 10,000 accounts, ~50,000 transfers, zero sum).
SELECT count(*) AS accounts FROM accounts;
SELECT count(*) AS transfers FROM transfers;
SELECT count(*) AS ledger_entries FROM ledger_entries;
SELECT sum(amount_cents) AS ledger_balance_check FROM ledger_entries;
