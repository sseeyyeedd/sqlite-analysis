#!/usr/bin/env bash
set -euo pipefail

DB="${1:-test.db}"
QUERIES_DIR="${2:-queries}"
RESULTS_DIR="${3:-results_record}"
REPEAT_INNER="${REPEAT_INNER:-50}"

mkdir -p "$RESULTS_DIR"

log()  { echo "[+] $*"; }

apply_drop_indexes() {
  sqlite3 "$DB" "PRAGMA foreign_keys=OFF;"
  sqlite3 "$DB" \
    "SELECT 'DROP INDEX IF EXISTS ' || name || ';'
     FROM sqlite_master
     WHERE type='index' AND tbl_name IN ('logs','users') AND sql IS NOT NULL;" \
  | sqlite3 "$DB"
  sqlite3 "$DB" "ANALYZE;"
}

create_indexes() {
  sqlite3 "$DB" <<'SQL'
BEGIN;
CREATE INDEX IF NOT EXISTS idx_logs_status_code ON logs(status_code);
CREATE INDEX IF NOT EXISTS idx_logs_user_id ON logs(user_id);
CREATE INDEX IF NOT EXISTS idx_users_user_id ON users(user_id);
CREATE INDEX IF NOT EXISTS idx_logs_status_user ON logs(status_code, user_id);
COMMIT;
ANALYZE;
SQL
}

record_one() {
  local sqlfile="$1"
  local mode="$2"
  local base out_data out_txt cmd

  base="$(basename "$sqlfile" .sql)"
  out_data="${RESULTS_DIR}/${base}_${mode}.perf.data"
  out_txt="${RESULTS_DIR}/${base}_${mode}_report.txt"

  cmd="for i in \$(seq 1 $REPEAT_INNER); do sqlite3 \"$DB\" < \"$sqlfile\" > /dev/null; done"

  # warm up
  bash -lc "$cmd"

  log "Recording $base ($mode)"
  perf record -e cache-misses:u --call-graph dwarf \
      -o "$out_data" -- bash -lc "$cmd" 2>/dev/null

  perf report -i "$out_data" --stdio --no-children > "$out_txt" 2>/dev/null

  rm -f "$out_data" "${out_data}.old" 2>/dev/null || true
}

TARGETS=("q1_count_status_500" "q2_avg_response_100_500" "q3_join_city_count_500" "q4_payload_like_abc" "q5_update_status_50_450_to_200")

for name in "${TARGETS[@]}"; do
  sqlfile="${QUERIES_DIR}/${name}.sql"
  [[ -f "$sqlfile" ]] || { echo "[-] Missing $sqlfile"; continue; }

  log "NOINDEX: $name"
  apply_drop_indexes
  record_one "$sqlfile" "noindex"

  log "WITHINDEX: $name"
  create_indexes
  record_one "$sqlfile" "withindex"
done

log "Done. Reports in $RESULTS_DIR/*_report.txt"