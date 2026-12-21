# Distributed Banking Ledger on a 5-Node CockroachDB Cluster

**Cluster setup, schema, fault-tolerance and concurrency testing, ACID verification**

- **Author:** Nour Eldeen Ali
- **Institution:** Faculty of Computers and Data Science, Alexandria University
- **Date:** December 21, 2026
- **Engine:** CockroachDB CCL v26.4.3 (`go1.26.11`, built 2026/12/09)
- **Cluster ID:** `4144767a-b955-4e4a-a160-97b6ba5f84a7`
- **Database:** `bank_db`

This report is a Markdown transcription of the supplied seven-page project report. The reported measurements came from local terminal runs on a 14-inch MacBook Pro (M3). The original PDF binary was not available through the repository upload interface.

## 1. Overview

The project implements a double-entry, append-only banking ledger on a local five-node CockroachDB cluster. It demonstrates that the cluster can continue serving transactional traffic while a node is stopped, and that ACID behavior and double-entry invariants hold under concurrent writes.

## 2. Cluster setup

All nodes were started locally with `--insecure` and joined using `--join=localhost:26257,localhost:26258,localhost:26259`. The cluster was initialized with `cockroach init --insecure --host=localhost:26257`.

| Node | Store | SQL/RPC | DB Console | Startup | Role / outcome |
| --- | --- | --- | --- | ---: | --- |
| 1 | `fault-node1` | `localhost:26257` | `http://localhost:8080` | 150.6 s | Initialized cluster; client target during tests |
| 2 | `fault-node2` | `localhost:26258` | `http://localhost:8081` | 94.5 s | Peer; remained live |
| 3 | `fault-node3` | `localhost:26259` | `http://localhost:8082` | 79.9 s | Peer; gracefully stopped during Test 1 |
| 4 | `fault-node5` | `localhost:26261` | `http://localhost:8085` | 55.9 s | Peer; remained live |
| 5 | `fault-node4` | `localhost:26260` | `http://localhost:8084` | 68.1 s | Peer; remained live |

## 3. Schema and design

The schema is in [`../schema.sql`](../schema.sql), and the diagram source is [`../docs/erd.mmd`](../docs/erd.mmd).

Design choices include UUID primary keys to avoid monotonic-key hotspots, `INT8` cents for exact money arithmetic, a unique transfer idempotency key, and append-only ledger entries.

Invariants:

- Each transfer produces exactly two ledger lines: a negative debit and a positive credit.
- The entries for each transfer sum to zero, so the complete ledger is zero-sum.
- The transfer and both ledger rows are inserted together in one SQL statement/transaction.
- CockroachDB's default transaction isolation is serializable.

## 4. Seeding process

The seed script creates 10,000 accounts and attempts 50,000 random transfer pairs. Three self-transfers were filtered out, resulting in 49,997 transfers and 99,994 ledger rows.

| Operation | Measured time |
| --- | ---: |
| Create database | 122 ms |
| Create `accounts` table | 93 ms |
| Create `transfers` table | 353 ms |
| Create `ledger_entries` table | 582 ms |
| Insert 10,000 accounts with `generate_series` | 389 ms |
| Transfers and ledger load (`INSERT 0 99994`) | 19.529 s |

The first CTE insert failed with `ERROR: floor(): unsupported binary operator: <float> * <int> (SQLSTATE: 22023)`. `random()` returns a floating-point value while `array_length(ids, 1)` returns an integer. The corrected expression casts the array length to `FLOAT` and uses `49900.0` as the floating-point multiplier bound.

After seeding, the report recorded 10,000 accounts, 49,997 transfers, 99,994 ledger entries, and a ledger sum of zero. Five concurrent background loops ran for 60 seconds; transfers increased to 51,373 (+1,376), and the ledger sum remained zero.

## 5. Stress test 1: single-node failover

A continuous workload connected to Node 1 (`localhost:26257`) and attempted one atomic transfer per second while Node 3 (`fault-node3`, port 26259) was gracefully shut down after draining.

| Marker | Timestamp | Result |
| --- | --- | --- |
| Start | 11:06:54 | OK; total transfers: 51,374 |
| End | 11:08:16 | OK; total transfers: 51,437 |

The report states that 64 consecutive transfers succeeded with no reported errors, crashes, or lost writes. With replication factor three, the remaining replicas retained Raft quorum. **The reported counter values differ by 63** (51,437 - 51,374); both the count delta and the report's stated 64 successful writes are retained without inferring which figure is incorrect.

## 6. Stress test 2: concurrent insertions

Starting from 51,437 transfers, ten workers each ran 50 atomic transfers, for 500 transfers and 1,000 ledger rows.

| Workers | Succeeded each | Failed each | Total succeeded | Total failed | Elapsed |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1-10 | 50 | 0 | 500 | 0 | 47 s |

Post-test checks recorded 51,937 transfers (+500), 103,874 ledger rows (exactly twice the transfer count), and a zero ledger sum.

## 7. ACID integrity checkpoints

| Stage | Accounts | Transfers | Ledger entries | `SUM(amount_cents)` |
| --- | ---: | ---: | ---: | ---: |
| Initial seed | 10,000 | 49,997 | 99,994 | 0 |
| Background workload (5 workers, 60 s) | 10,000 | 51,373 | 102,746 | 0 |
| Node failover test | 10,000 | 51,437 | 102,874 | 0 |
| Concurrency burst (10 workers x 50 transfers) | 10,000 | 51,937 | 103,874 | 0 |

The report interprets these checkpoints as follows:

- **Atomicity:** each checkpoint has exactly two ledger entries per transfer.
- **Consistency:** each ledger sum is zero, and foreign keys, positive amounts, and unique idempotency keys held.
- **Isolation:** 500 concurrent transfers completed without reported failures or anomalies.
- **Durability:** transfers committed during node failover remained visible afterward.

Run [`../scripts/verify_integrity.sql`](../scripts/verify_integrity.sql) to check the current database state.

## 8. Conclusion and limitations

The five-node local cluster remained available and consistent during the reported single-node shutdown and concurrent burst. The cluster was run insecure and locally for educational purposes only. The stress scripts in this repository are reconstructed implementations of the documented procedures; the timings and counts above are transcribed from the report and are not guarantees for future environments.
