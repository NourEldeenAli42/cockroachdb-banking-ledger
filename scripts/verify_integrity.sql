-- =============================================================================
-- ACID / double-entry integrity checks
-- Run:
--   cockroach sql --insecure --host=localhost:26257 -f scripts/verify_integrity.sql
-- =============================================================================

USE bank_db;

-- Row counts
SELECT
    (SELECT count(*) FROM accounts)       AS accounts,
    (SELECT count(*) FROM transfers)      AS total_transfers,
    (SELECT count(*) FROM ledger_entries) AS total_ledger_entries;

-- I2: the ledger must be zero-sum (expected: 0)
SELECT sum(amount_cents) AS ledger_balance_check FROM ledger_entries;

-- I1: ledger entries must equal two times transfers (expected: TRUE)
SELECT
    (SELECT count(*) FROM ledger_entries) =
    2 * (SELECT count(*) FROM transfers) AS entries_equal_2x_transfers;

-- Every transfer has exactly two entries (expected: zero rows)
SELECT transfer_id, count(*) AS n_entries
FROM ledger_entries
GROUP BY transfer_id
HAVING count(*) != 2;

-- Every transfer nets to zero (expected: zero rows)
SELECT transfer_id, sum(amount_cents) AS net
FROM ledger_entries
GROUP BY transfer_id
HAVING sum(amount_cents) != 0;

-- Orphan check (expected: zero)
SELECT count(*) AS orphan_entries
FROM ledger_entries l
LEFT JOIN transfers t ON t.transfer_id = l.transfer_id
WHERE t.transfer_id IS NULL;

-- Duplicate idempotency keys (expected: zero rows; also enforced by UNIQUE)
SELECT idempotency_key, count(*)
FROM transfers
GROUP BY idempotency_key
HAVING count(*) > 1;
