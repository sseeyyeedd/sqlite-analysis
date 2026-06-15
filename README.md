# SQLite Index Performance Analysis using Linux Perf

## Overview

This project evaluates the impact of database indexes on SQLite query performance. The experiments compare query execution in two configurations:

1. **Without indexes (No Index)**
2. **With indexes (With Index)**

Performance was measured not only by execution time but also by hardware performance counters collected using Linux Perf. This allows analysis of CPU behavior, memory hierarchy efficiency, cache utilization, and overall system performance.

---

# Project Structure

## 1. Query Generator Script

```bash
./script/generate_queries.sh
```

Purpose:

* Generates all SQL workload files.
* Sets SQLite cache size using `PRAGMA cache_size`.
* Creates the benchmark queries used throughout the experiments.

Generated queries:

* Q1: COUNT with equality filter
* Q2: AVG with range filter
* Q3: JOIN + GROUP BY
* Q4: LIKE pattern matching
* Q5: UPDATE operation

---

## 2. Benchmark Script

```bash
taskset -c 2 ./script/run_perf_all.sh test.db queries results
```

Purpose:

* Creates and removes indexes automatically.
* Executes every query in both No-Index and Indexed configurations.
* Runs Linux Perf measurements.
* Collects hardware performance counters.
* Stores results in the `results/` directory.

Key features:

* Warm-up execution before measurements.
* Multiple repetitions for statistical stability.
* User-space-only measurements using `:u`.
* Temporary NMI watchdog disabling to reduce measurement noise.
* Counter grouping to avoid PMU multiplexing overhead.

---

## 3. Result Parser

```bash
python3 analyze_results.py results summary.csv
```

Purpose:

* Parses Perf output files.
* Produces a consolidated CSV dataset.
* Computes No-Index vs Indexed comparisons.
* Generates charts automatically.

Outputs:

* `summary.csv`
* Performance charts in `charts/`

---

# Experimental Setup

## Database Generator Script

```bash
python3 generate_db.py
```

## Database Tables

### logs

Contains application log records:

* user_id
* status_code
* response_time
* payload

### users

Contains user information:

* user_id
* city

---

## Created Indexes

```sql
CREATE INDEX idx_logs_status_code
ON logs(status_code);

CREATE INDEX idx_logs_user_id
ON logs(user_id);

CREATE INDEX idx_users_user_id
ON users(user_id);

CREATE INDEX idx_logs_status_user
ON logs(status_code, user_id);
```

### Index Design Rationale

The indexes were selected according to columns used in:

* WHERE clauses
* JOIN conditions

Specifically:

| Index                | Purpose                                  |
| -------------------- | ---------------------------------------- |
| idx_logs_status_code | Accelerate filtering by status code      |
| idx_logs_user_id     | Accelerate JOIN access from logs         |
| idx_users_user_id    | Accelerate JOIN access from users        |
| idx_logs_status_user | Cover both filtering and JOIN operations |

No index was intentionally created on:

* response_time
* payload

This allows direct comparison between indexed and non-indexed workloads.

---

# Linux Perf Methodology

The benchmark uses:

```bash
perf stat
```

rather than simple wall-clock timing.

Measured hardware counters include:

* cycles
* instructions
* branches
* branch-misses
* cache-references
* cache-misses
* dTLB-load-misses
* LLC-load-misses
* page-faults

The benchmark records user-space counters only:

```bash
cycles:u
instructions:u
cache-misses:u
```

This minimizes interference from kernel activity and focuses measurements on SQLite execution.

---

# Query Analysis

## Query 1

```sql
SELECT COUNT(*)
FROM logs
WHERE status_code = 500;
```

### Results

| Metric         | Improvement |
| -------------- | ----------- |
| Execution Time | 9.52×       |
| Cycles         | 11.88×      |
| Instructions   | 12.46×      |
| Cache Misses   | 9.74×       |
| Branch Misses  | 6.42×       |
| dTLB Misses    | 3.05×       |
| LLC Misses     | 4.85×       |

### Analysis

This query directly uses the indexed `status_code` column.

Without indexes SQLite performs a full table scan.

With indexes SQLite performs a B-Tree lookup and accesses only the relevant rows.

The significant reductions in cycles, instructions, and cache misses demonstrate that the index eliminates unnecessary row scanning and improves memory locality.

This query achieved the highest performance gain of all workloads.

---

## Query 2

```sql
SELECT AVG(response_time)
FROM logs
WHERE response_time BETWEEN 100 AND 500;
```

### Results

| Metric         | Improvement |
| -------------- | ----------- |
| Execution Time | 0.97×       |
| Cycles         | 1.00×       |
| Instructions   | 1.00×       |
| Cache Misses   | 1.08×       |
| Branch Misses  | 0.97×       |

### Analysis

No index exists on `response_time`.

Therefore SQLite performs essentially the same execution plan in both configurations.

The performance counters remain almost identical.

This demonstrates an important database principle:

> An index only improves performance when the query can actually use it.

The experiment confirms that unrelated indexes provide little or no benefit.

---

## Query 3

```sql
SELECT users.city, COUNT(*)
FROM logs
JOIN users
ON logs.user_id = users.user_id
WHERE logs.status_code = 500
GROUP BY users.city;
```

### Results

| Metric         | Improvement |
| -------------- | ----------- |
| Execution Time | 2.03×       |
| Cycles         | 1.69×       |
| Instructions   | 1.33×       |
| Cache Misses   | 10.45×      |
| dTLB Misses    | 11.63×      |
| LLC Misses     | 8.17×       |
| Branch Misses  | 1.87×       |

### Analysis

This query benefits from multiple indexes simultaneously:

* status_code
* logs.user_id
* users.user_id
* composite index (status_code, user_id)

The dramatic reduction in cache and TLB misses indicates significantly improved memory locality.

Although execution time improves by approximately 2×, the memory subsystem improvements are substantially larger because aggregation and grouping operations still consume part of the execution cost.

---

## Query 4

```sql
SELECT COUNT(*)
FROM logs
WHERE payload LIKE '%abc%';
```

### Results

| Metric         | Improvement |
| -------------- | ----------- |
| Execution Time | 0.96×       |
| Cycles         | 1.01×       |
| Instructions   | 1.00×       |
| Cache Misses   | 1.10×       |

### Analysis

This query cannot effectively utilize a traditional B-Tree index because the pattern begins with:

```sql
%abc%
```

SQLite must inspect nearly every row.

As a result:

* Full table scanning remains necessary.
* Hardware counter values remain almost unchanged.
* Performance is effectively identical in both configurations.

This experiment demonstrates a common limitation of B-Tree indexes for substring searches.

---

## Query 5

```sql
UPDATE logs
SET status_code = 200
WHERE status_code BETWEEN 50 AND 450
AND status_code <> 200;
```

### Results

| Metric         | Improvement |
| -------------- | ----------- |
| Execution Time | 1.66×       |
| Cache Misses   | 4.28×       |
| Branch Misses  | 2.86×       |
| LLC Misses     | 2.62×       |
| dTLB Misses    | 1.68×       |

### Analysis

The index accelerates row identification.

However, UPDATE operations must also maintain index structures after modifying rows.

Consequently, the performance improvement is smaller than Query 1.

This demonstrates the trade-off of indexing:

* Faster searches
* Additional maintenance cost during updates

---

# Conclusions

The results clearly show that indexes provide substantial benefits when query predicates match indexed columns.

The largest improvement was observed in Query 1, where execution time improved by approximately **9.5×** and instruction count improved by more than **12×**.

Queries that did not use indexed columns showed almost no improvement, proving that indexes are not universally beneficial.

Linux Perf measurements confirmed that performance gains were not solely reflected in execution time but were also visible in:

* Reduced CPU cycles
* Reduced instruction count
* Reduced cache misses
* Reduced TLB misses
* Improved memory locality

Overall, the experiments demonstrate the strong relationship between database index design, query execution plans, CPU behavior, and memory subsystem efficiency.

---
# Generated Charts

The following charts were automatically generated from the Perf measurements and compare the No-Index and Indexed configurations across all benchmark queries.

---

## Execution Time

![Execution Time](charts/chart_time_seconds.png)

---

## CPU Cycles

![CPU Cycles](charts/chart_cycles_u.png)

---

## Instructions Executed

![Instructions](charts/chart_instructions_u.png)

---

## Branch Instructions

![Branches](charts/chart_branches_u.png)

---

## Branch Mispredictions

![Branch Misses](charts/chart_branch-misses_u.png)

---

## Cache References

![Cache References](charts/chart_cache-references_u.png)

---

## Cache Misses

![Cache Misses](charts/chart_cache-misses_u.png)

---

## L1 Data Cache Loads

![L1 Data Cache Loads](charts/chart_L1-dcache-loads_u.png)

---

## L1 Data Cache Load Misses

![L1 Data Cache Load Misses](charts/chart_L1-dcache-load-misses_u.png)

---

## L1 Instruction Cache Misses

![L1 Instruction Cache Misses](charts/chart_L1-icache-load-misses_u.png)

---

## dTLB Loads

![dTLB Loads](charts/chart_dTLB-loads_u.png)

---

## dTLB Load Misses

![dTLB Load Misses](charts/chart_dTLB-load-misses_u.png)

---

## iTLB Loads

![iTLB Loads](charts/chart_iTLB-loads_u.png)

---

## iTLB Load Misses

![iTLB Load Misses](charts/chart_iTLB-load-misses_u.png)

---

## L2 Cache References

![L2 References](charts/chart_l2_rqsts.references_u.png)

---

## L2 Cache Misses

![L2 Misses](charts/chart_l2_rqsts.miss_u.png)

---

## LLC Loads

![LLC Loads](charts/chart_LLC-loads_u.png)

---

## LLC Load Misses

![LLC Load Misses](charts/chart_LLC-load-misses_u.png)

---

## LLC Stores

![LLC Stores](charts/chart_LLC-stores_u.png)

---

## LLC Store Misses

![LLC Store Misses](charts/chart_LLC-store-misses_u.png)

---

## Context Switches

![Context Switches](charts/chart_context-switches.png)

---

## Page Faults

![Page Faults](charts/chart_page-faults.png)

---

# Interpretation

The charts collectively demonstrate how indexing affects both query execution time and low-level hardware behavior. Significant reductions in cycles, instructions, cache misses, TLB misses, and LLC misses indicate improved data locality and reduced memory-access overhead. Queries that utilize indexed columns show substantial performance improvements, while queries that cannot leverage indexes exhibit nearly identical behavior in both configurations.