#!/usr/bin/env bash
set -euo pipefail

DB="${1:-test.db}"
QUERIES_DIR="${2:-queries}"
RESULTS_DIR="${3:-results}"
REPEAT_INNER="${REPEAT_INNER:-20}"
PERF_RUNS="${PERF_RUNS:-3}"
DISABLE_NMI="${DISABLE_NMI:-1}"

mkdir -p "$RESULTS_DIR"

log()  { echo "[+] $*"; }
warn() { echo "[!] $*" >&2; }

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || { echo "[-] Required command not found: $1" >&2; exit 1; }
}

require_cmd sqlite3
require_cmd perf
require_cmd bash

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

PERF_LIST_CACHE="$(mktemp)"
perf list > "$PERF_LIST_CACHE" 2>/dev/null || true

SUPPORTED_EVENTS=()

add_if_supported() {
  local ev="$1"

  if perf stat -e "$ev" -- true >/dev/null 2>&1; then
    SUPPORTED_EVENTS+=("$ev")
    return
  fi

  if perf stat -e "${ev}:u" -- true >/dev/null 2>&1; then
    SUPPORTED_EVENTS+=("${ev}:u")
  fi
}
drop_os_cache() {
  sync

  if sudo test -w /proc/sys/vm/drop_caches 2>/dev/null; then
    echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null
  else
    warn "Cannot drop page cache"
  fi
}
BASE_CANDIDATES=(
  cycles:u
  instructions:u
  branches:u
  branch-misses:u
  cache-references:u
  cache-misses:u
  context-switches
  page-faults
)

OPTIONAL_CANDIDATES=(
  L1-dcache-loads:u
  L1-dcache-load-misses:u
  L1-icache-load-misses:u
  dTLB-loads:u
  dTLB-load-misses:u
  iTLB-loads:u
  iTLB-load-misses:u
  LLC-loads:u
  LLC-load-misses:u
  LLC-stores:u
  LLC-store-misses:u
)

L2_CANDIDATES=(
  L2_RQSTS:REFERENCES:u
  L2_RQSTS:MISS:u
  l2_rqsts.references:u
  l2_rqsts.miss:u
)

for ev in "${BASE_CANDIDATES[@]}";     do add_if_supported "$ev"; done
for ev in "${OPTIONAL_CANDIDATES[@]}"; do add_if_supported "$ev"; done
for ev in "${L2_CANDIDATES[@]}";       do add_if_supported "$ev"; done

if [[ ${#SUPPORTED_EVENTS[@]} -eq 0 ]]; then
  echo "[-] No supported perf events found."
  exit 1
fi

EVENT_GROUPS=()

append_group_if_any() {
  local found=()
  shift
  for ev in "$@"; do
    if printf '%s\n' "${SUPPORTED_EVENTS[@]}" | grep -Fxq "$ev"; then
      found+=("$ev")
    fi
  done
  if [[ ${#found[@]} -gt 0 ]]; then
    EVENT_GROUPS+=("$(IFS=,; echo "${found[*]}")")
  fi
}
append_group_if_any "core" \
  cycles:u instructions:u branches:u branch-misses:u

append_group_if_any "misc" \
  cache-references:u cache-misses:u context-switches page-faults

append_group_if_any "l1" \
  L1-dcache-loads:u L1-dcache-load-misses:u L1-icache-load-misses:u

append_group_if_any "tlb" \
  dTLB-loads:u dTLB-load-misses:u iTLB-loads:u iTLB-load-misses:u

append_group_if_any "llc" \
  LLC-loads:u LLC-load-misses:u LLC-stores:u LLC-store-misses:u

append_group_if_any "l2" \
  L2_RQSTS:REFERENCES:u L2_RQSTS:MISS:u \
  l2_rqsts.references:u l2_rqsts.miss:u

if [[ ${#EVENT_GROUPS[@]} -eq 0 ]]; then
  echo "[-] No event groups could be built."
  exit 1
fi

NMI_OLD=""

disable_nmi_watchdog() {
  [[ "$DISABLE_NMI" != "1" ]] && return
  if sudo test -w /proc/sys/kernel/nmi_watchdog 2>/dev/null; then
    NMI_OLD="$(cat /proc/sys/kernel/nmi_watchdog || true)"
    if [[ "$NMI_OLD" != "0" ]]; then
      log "Disabling NMI watchdog temporarily"
      echo 0 | sudo tee /proc/sys/kernel/nmi_watchdog >/dev/null
    fi
  else
    warn "Cannot write /proc/sys/kernel/nmi_watchdog; skipping"
  fi
}

restore_nmi_watchdog() {
  [[ "$DISABLE_NMI" != "1" ]] && return
  if [[ -n "${NMI_OLD:-}" ]] && sudo test -w /proc/sys/kernel/nmi_watchdog 2>/dev/null; then
    log "Restoring NMI watchdog to $NMI_OLD"
    echo "$NMI_OLD" | sudo tee /proc/sys/kernel/nmi_watchdog >/dev/null
  fi
}

trap 'restore_nmi_watchdog; rm -f "$PERF_LIST_CACHE"' EXIT

run_perf_group() {
  local sqlfile="$1"
  local mode="$2"
  local events="$3"
  local base out

  base="$(basename "$sqlfile" .sql)"
  out="${RESULTS_DIR}/${base}_${mode}_$(echo "$events" | tr ',:' '__' | tr -cd '[:alnum:]_.-').txt"

  local cmd="for i in \$(seq 1 $REPEAT_INNER); do sqlite3 \"$DB\" < \"$sqlfile\" > /dev/null; done"

  # warm up OS page cache
  bash -lc "$cmd"

  # warm up perf's own first-invocation overhead (discard)
  perf stat -r 1 -e "$events" -- bash -lc "$cmd" >/dev/null 2>/dev/null

  perf stat -r "$PERF_RUNS" -e "$events" -- \
      bash -lc "$cmd" \
      2> "$out"
}
run_perf_for_sqlfile() {
  local sqlfile="$1"

  log "Running NOINDEX for $(basename "$sqlfile")"
  apply_drop_indexes
  for group in "${EVENT_GROUPS[@]}"; do
    run_perf_group "$sqlfile" "noindex" "$group"
  done

  log "Running WITHINDEX for $(basename "$sqlfile")"
  create_indexes
  for group in "${EVENT_GROUPS[@]}"; do
    run_perf_group "$sqlfile" "withindex" "$group"
  done
}

log "DB: $DB"
log "Queries dir: $QUERIES_DIR"
log "Results dir: $RESULTS_DIR"
log "REPEAT_INNER: $REPEAT_INNER"
log "PERF_RUNS: $PERF_RUNS"
log "Supported events: ${SUPPORTED_EVENTS[*]}"
echo

disable_nmi_watchdog

shopt -s nullglob
sql_files=("$QUERIES_DIR"/*.sql)

if [[ ${#sql_files[@]} -eq 0 ]]; then
  echo "[-] No .sql files found in $QUERIES_DIR"
  exit 1
fi

for f in "${sql_files[@]}"; do
  echo "[*] Running perf for: $f"
  run_perf_for_sqlfile "$f"
done

echo
log "Done. Results written to: $RESULTS_DIR"