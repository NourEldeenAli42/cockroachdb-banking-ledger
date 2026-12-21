#!/usr/bin/env bash
set -euo pipefail

HOST="${COCKROACH_HOST:-localhost:26257}"
WORKERS="${WORKERS:-10}"
TRANSFERS_PER_WORKER="${TRANSFERS_PER_WORKER:-50}"

for value in "$WORKERS" "$TRANSFERS_PER_WORKER"; do
  if [[ ! "$value" =~ ^[1-9][0-9]*$ ]]; then
    printf 'WORKERS and TRANSFERS_PER_WORKER must be positive integers.\n' >&2
    exit 2
  fi
done
command -v cockroach >/dev/null || { echo 'cockroach CLI not found.' >&2; exit 127; }

SQL="WITH account_ids AS (
  SELECT array_agg(account_id) AS ids FROM accounts
), choices AS (
  SELECT ids,
         floor(random() * array_length(ids, 1)::FLOAT)::INT + 1 AS src_idx,
         floor(random() * (array_length(ids, 1) - 1)::FLOAT)::INT + 1 AS offset_idx
  FROM account_ids
), transfer_input AS (
  SELECT gen_random_uuid() AS transfer_id,
         gen_random_uuid()::STRING AS idempotency_key,
         ids[src_idx] AS source_account_id,
         ids[((src_idx - 1 + offset_idx) % array_length(ids, 1)) + 1] AS dest_account_id,
         (100 + floor(random() * 49900.0))::INT8 AS amount_cents
  FROM choices
), inserted AS (
  INSERT INTO transfers
    (transfer_id, idempotency_key, source_account_id, dest_account_id, amount_cents)
  SELECT transfer_id, idempotency_key, source_account_id, dest_account_id, amount_cents
  FROM transfer_input
  RETURNING transfer_id, source_account_id, dest_account_id, amount_cents
)
INSERT INTO ledger_entries (transfer_id, account_id, amount_cents)
SELECT transfer_id, source_account_id, -amount_cents FROM inserted
UNION ALL
SELECT transfer_id, dest_account_id, amount_cents FROM inserted;"

cockroach sql --insecure --host="$HOST" --execute='SELECT 1 FROM bank_db.accounts LIMIT 1' >/dev/null
printf 'Running %s workers x %s transfers against %s\n' "$WORKERS" "$TRANSFERS_PER_WORKER" "$HOST"

pids=()
for ((worker = 1; worker <= WORKERS; worker++)); do
  (
    succeeded=0
    failed=0
    for ((i = 1; i <= TRANSFERS_PER_WORKER; i++)); do
      if cockroach sql --insecure --host="$HOST" --database=bank_db --execute="$SQL" >/dev/null; then
        ((succeeded += 1))
      else
        ((failed += 1))
      fi
    done
    printf 'Worker %s: %s succeeded, %s failed\n' "$worker" "$succeeded" "$failed"
    ((failed == 0))
  ) &
  pids+=("$!")
done

result=0
for pid in "${pids[@]}"; do
  if ! wait "$pid"; then
    result=1
  fi
done
exit "$result"
