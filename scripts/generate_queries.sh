#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${1:-queries}"

CACHE_KB="${CACHE_KB:-2000}"

mkdir -p "$OUT_DIR"

write_query() {
  local path="$1"
  shift
  cat > "$path" <<SQL
PRAGMA cache_size = -${CACHE_KB};
$*
SQL
}

# Q1
write_query "${OUT_DIR}/q1_count_status_500.sql" \
"SELECT COUNT(*) FROM logs WHERE status_code = 500;"

# Q2
write_query "${OUT_DIR}/q2_avg_response_100_500.sql" \
"SELECT AVG(response_time) FROM logs WHERE response_time BETWEEN 100 AND 500;"

# Q3
cat > "${OUT_DIR}/q3_join_city_count_500.sql" <<SQL
PRAGMA cache_size = -${CACHE_KB};
SELECT users.city, COUNT(*)
FROM logs
JOIN users ON logs.user_id = users.user_id
WHERE logs.status_code = 500
GROUP BY users.city;
SQL

# Q4
write_query "${OUT_DIR}/q4_payload_like_abc.sql" \
"SELECT COUNT(*) FROM logs WHERE payload LIKE '%abc%';"

# Q5 
cat > "${OUT_DIR}/q5_update_status_50_450_to_200.sql" <<SQL
PRAGMA cache_size = -${CACHE_KB};
BEGIN;

UPDATE logs
SET status_code = 200
WHERE status_code BETWEEN 50 AND 450
  AND status_code <> 200;

SELECT changes() AS updated_rows;

ROLLBACK;
SQL

echo "[+] Generated queries in: ${OUT_DIR}"
echo "[+] cache_size set to: -${CACHE_KB} KiB"
