# CockroachDB Distributed Banking Ledger

A double-entry, append-only banking ledger on a local five-node CockroachDB cluster. The project demonstrates node-failure tolerance and ACID/double-entry integrity under concurrent transfer workloads.

- **Author:** Nour Eldeen Ali
- **Institution:** Faculty of Computers and Data Science, Alexandria University
- **Date:** December 21, 2026
- **Environment used for reported measurements:** 14-inch MacBook Pro (M3), macOS
- **Database engine:** CockroachDB CCL v26.4.3 (`go1.26.11`, built 2026/12/09)
- **Cluster ID:** `4144767a-b955-4e4a-a160-97b6ba5f84a7`
- **Database:** `bank_db`

> **Educational use only.** The documented cluster uses `--insecure` and localhost ports. Do not use this configuration for production or expose it to untrusted networks.

## Project goals

- Store money as integer cents (`INT8`) for exact arithmetic.
- Write each transfer as one transfer record plus a debit and credit ledger entry.
- Use unique idempotency keys to make retries safe.
- Verify that every transfer has exactly two entries and that all ledger entries sum to zero.
- Exercise the cluster during a graceful shutdown of one node and during a concurrent insertion burst.

## Design and invariants

UUID primary keys avoid monotonically increasing key hotspots. `transfers.idempotency_key` is unique. Ledger rows are intended to be append-only. CockroachDB's default serializable transactions provide the transaction isolation used in the documented workloads.

The integrity checks are:

1. `COUNT(ledger_entries) = 2 * COUNT(transfers)`.
2. Each transfer has exactly one negative debit and one positive credit whose sum is zero.
3. `SUM(ledger_entries.amount_cents) = 0` across the complete ledger.
4. A transfer and both ledger entries are committed atomically.

`accounts.balance_cents` is included in the schema, but the documented seed and stress scripts record transfers in the append-only ledger; they do not update this cached account balance.

## Entity-relationship diagram

```mermaid
erDiagram
    ACCOUNTS ||--o{ TRANSFERS : "source_account_id"
    ACCOUNTS ||--o{ TRANSFERS : "dest_account_id"
    ACCOUNTS ||--o{ LEDGER_ENTRIES : "account_id"
    TRANSFERS ||--|{ LEDGER_ENTRIES : "transfer_id (exactly 2)"

    ACCOUNTS {
        UUID account_id PK
        STRING owner_name
        STRING_3 currency
        INT8 balance_cents
        TIMESTAMPTZ created_at
    }
    TRANSFERS {
        UUID transfer_id PK
        STRING idempotency_key UK
        UUID source_account_id FK
        UUID dest_account_id FK
        INT8 amount_cents "CHECK > 0"
        STRING status
        TIMESTAMPTZ created_at
    }
    LEDGER_ENTRIES {
        UUID entry_id PK
        UUID transfer_id FK
        UUID account_id FK
        INT8 amount_cents "debit < 0, credit > 0"
        TIMESTAMPTZ created_at
    }
```

The editable diagram source is [`docs/erd.mmd`](docs/erd.mmd). The supplied raster diagram is not included; GitHub renders the Mermaid diagram above.

## Cluster topology from the test report

Nodes were started with `--insecure` and a join list containing `localhost:26257`, `localhost:26258`, and `localhost:26259`, then initialized with `cockroach init --insecure --host=localhost:26257`.

| Node | Store directory | SQL/RPC address | DB Console | Startup | Reported role/outcome |
| --- | --- | --- | --- | ---: | --- |
| 1 | `fault-node1` | `localhost:26257` | `http://localhost:8080` | 150.6 s | Initialized cluster; client target during tests |
| 2 | `fault-node2` | `localhost:26258` | `http://localhost:8081` | 94.5 s | Peer; remained live |
| 3 | `fault-node3` | `localhost:26259` | `http://localhost:8082` | 79.9 s | Peer; gracefully stopped during failover test |
| 4 | `fault-node5` | `localhost:26261` | `http://localhost:8085` | 55.9 s | Peer; remained live |
| 5 | `fault-node4` | `localhost:26260` | `http://localhost:8084` | 68.1 s | Peer; remained live |

## Repository layout

```text
.
├── README.md
├── schema.sql
├── scripts/
│   ├── seed_data.sql
│   ├── test_node_failover.sh
│   ├── test_concurrency.sh
│   └── verify_integrity.sql
├── docs/
│   └── erd.mmd
└── report/
    └── Distributed_Banking_Report.md
```

The shell test scripts are reproducible implementations of the documented test procedures. The report attachment's content and measurements are transcribed to Markdown in `report/`; the original PDF binary was not available to the repository file-upload interface.

## Quick start

Requires the CockroachDB CLI used by the project and a local five-node cluster. Start each node with its own store, SQL/RPC port, and console port, using the topology above. For example, Node 1:

```bash
cockroach start --insecure --store=fault-node1 \
  --listen-addr=localhost:26257 --http-addr=localhost:8080 \
  --join=localhost:26257,localhost:26258,localhost:26259 --background
```

Repeat for the other four nodes with their respective ports and store directories, then initialize the cluster once:

```bash
cockroach init --insecure --host=localhost:26257
```

Create and seed the database, then check its invariants:

```bash
cockroach sql --insecure --host=localhost:26257 -f schema.sql
cockroach sql --insecure --host=localhost:26257 -f scripts/seed_data.sql
cockroach sql --insecure --host=localhost:26257 -f scripts/verify_integrity.sql
```

The stress scripts default to the local ports and the reported workload sizes. The concurrency test runs transfer writes. The failover test prompts before gracefully stopping Node 3; it does not restart the node. Run it only against a disposable local cluster and restart Node 3 manually afterward.

```bash
bash scripts/test_concurrency.sh
bash scripts/test_node_failover.sh
```

Override the client host or concurrency workload using `COCKROACH_HOST`, `WORKERS`, and `TRANSFERS_PER_WORKER`. Failover parameters can be overridden with `CLIENT_HOST`, `NODE3_HOST`, and `DURATION_SECONDS`. Both scripts require the `cockroach` CLI and Bash.

## Reported seed and test results

Seed results: 10,000 accounts; 49,997 transfers; 99,994 ledger entries; ledger sum zero. The initial attempt at the transfer CTE failed because it multiplied a `FLOAT` by an `INT`; the corrected query casts `array_length(ids, 1)::FLOAT` and uses `49900.0`. Three self-transfers were excluded from 50,000 generated pairs.

| Checkpoint | Accounts | Transfers | Ledger entries | Sum of ledger cents |
| --- | ---: | ---: | ---: | ---: |
| Initial seed | 10,000 | 49,997 | 99,994 | 0 |
| Background workload (5 workers, 60 s) | 10,000 | 51,373 | 102,746 | 0 |
| Node failover test | 10,000 | 51,437 | 102,874 | 0 |
| Concurrency burst (10 workers x 50 transfers) | 10,000 | 51,937 | 103,874 | 0 |

During the 10-worker burst, all 500 transfers reportedly succeeded in 47 seconds, producing exactly 1,000 ledger entries. In the failover test, writes continued while Node 3 was gracefully shut down, with no reported errors or lost writes. The report describes 64 successful writes; its recorded counters move from 51,374 to 51,437, a difference of 63. Both source figures are preserved here rather than silently reconciled.

See the [full project report](report/Distributed_Banking_Report.md) for seed timings, cluster details, test procedures, ACID interpretation, and the complete results.
