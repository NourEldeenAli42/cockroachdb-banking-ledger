#!/usr/bin/env bash
set -euo pipefail

CLIENT_HOST="${CLIENT_HOST:-localhost:26257}"
NODE3_HOST="${NODE3_HOST:-localhost:26259}"
DURATION_SECONDS="${DURATION_SECONDS:-70}"

if [[ ! "$DURATION_SECONDS" =~ ^[1-9][0-9]*$ ]]; then
  printf 'DURATION_SECONDS must be a positive integer.\n' >&2
  exit 2
fi
command -v cockroach >/dev/null || { echo 'cockroach CLI not found.' >&2; exit 127; }
cockroach sql --insecure --host="$CLIENT_HOST" --execute='SELECT 1 FROM bank_db.accounts LIMIT 1' >/dev/null

printf 'This test will gracefully stop the CockroachDB node at %s.\n' "$NODE3_HOST"
printf 'Use only with a disposable local cluster; the node will not be restarted.\n'
read -r -p 'Type STOP-NODE-3 to continue: ' confirmation
if [[ "$confirmation" != 'STOP-NODE-3' ]]; then
  echo 'Cancelled.'
  exit 1
fi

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

succeeded=0
failed=0
(
  deadline=$((SECONDS + DURATION_SECONDS))
  while ((SECONDS < deadline)); do
    if cockroach sql --insecure --host="$CLIENT_HOST" --database=bank_db --execute="$SQL" >/dev/null; then
      ((succeeded += 1))
    else
      ((failed += 1))
    fi
    sleep 1
  done
  printf 'Failover workload: %s succeeded, %s failed\n' "$succeeded" "$failed"
  ((failed == 0 && succeeded > 0))
) &
workload_pid=$!

sleep 2
cockroach quit --insecure --host="$NODE3_HOST"
wait "$workload_pid"
