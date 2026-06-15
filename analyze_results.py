#!/usr/bin/env python3
import re, sys, csv
from pathlib import Path

RESULTS_DIR = Path(sys.argv[1] if len(sys.argv) > 1 else "results")
OUT_CSV = Path(sys.argv[2] if len(sys.argv) > 2 else "summary.csv")

LINE_RE = re.compile(
    r"^\s*([\d,]+)\s+([\w\-:.]+)\s+\(\s*\+-\s*([\d.]+)%\s*\)"
)
TIME_RE = re.compile(
    r"^\s*([\d.]+)\s*\+-\s*[\d.]+\s*seconds time elapsed\s*\(\s*\+-\s*([\d.]+)%\s*\)"
)

FNAME_RE = re.compile(r"^(.*?)_(noindex|withindex)_(.+)\.txt$")

rows = []

for f in sorted(RESULTS_DIR.glob("*.txt")):
    m = FNAME_RE.match(f.name)
    if not m:
        continue
    query, mode, group = m.groups()

    text = f.read_text()
    for line in text.splitlines():
        lm = LINE_RE.match(line)
        if lm:
            value = int(lm.group(1).replace(",", ""))
            event = lm.group(2)
            stddev_pct = float(lm.group(3))
            rows.append({
                "query": query,
                "mode": mode,
                "event": event,
                "value": value,
                "stddev_pct": stddev_pct,
            })
            continue
        tm = TIME_RE.match(line)
        if tm:
            rows.append({
                "query": query,
                "mode": mode,
                "event": "time_seconds",
                "value": float(tm.group(1)),
                "stddev_pct": float(tm.group(2)),
            })

if not rows:
    print("[-] No data parsed. Check filename/format assumptions.")
    sys.exit(1)

with open(OUT_CSV, "w", newline="") as f:
    writer = csv.DictWriter(f, fieldnames=["query", "mode", "event", "value", "stddev_pct"])
    writer.writeheader()
    writer.writerows(rows)

print(f"[+] Wrote {len(rows)} rows to {OUT_CSV}")

print("\n--- Comparison (noindex vs withindex) ---")
by_key = {}
for r in rows:
    key = (r["query"], r["event"])
    by_key.setdefault(key, {})[r["mode"]] = r["value"]

for (query, event), modes in sorted(by_key.items()):
    ni = modes.get("noindex")
    wi = modes.get("withindex")
    if ni is not None and wi is not None and wi != 0:
        ratio = ni / wi
        print(f"{query:30s} {event:25s} noindex={ni:>15,.4g}  withindex={wi:>15,.4g}  speedup={ratio:.2f}x")

import matplotlib
matplotlib.use("Agg") 
import matplotlib.pyplot as plt

import os

CHART_DIR = "charts"
os.makedirs(CHART_DIR, exist_ok=True)

CHART_EVENTS = sorted(set(r["event"] for r in rows))

queries = sorted(set(r["query"] for r in rows))

for event in CHART_EVENTS:
    noindex_vals = []
    withindex_vals = []
    labels = []

    for q in queries:
        ni = by_key.get((q, event), {}).get("noindex")
        wi = by_key.get((q, event), {}).get("withindex")
        if ni is None or wi is None:
            continue
        labels.append(q.replace("_", "\n", 1))
        noindex_vals.append(ni)
        withindex_vals.append(wi)

    if not labels:
        continue

    x = range(len(labels))
    width = 0.35

    fig, ax = plt.subplots(figsize=(10, 5))
    ax.bar([i - width/2 for i in x], noindex_vals, width, label="No Index")
    ax.bar([i + width/2 for i in x], withindex_vals, width, label="With Index")

    ax.set_ylabel(event)
    ax.set_title(f"{event}: No Index vs With Index")
    ax.set_xticks(list(x))
    ax.set_xticklabels(labels, rotation=0, fontsize=8)
    ax.legend()

    if max(noindex_vals + withindex_vals) / (min(v for v in noindex_vals + withindex_vals if v > 0) or 1) > 50:
        ax.set_yscale("log")
        ax.set_ylabel(f"{event} (log scale)")

    fig.tight_layout()
    safe_event = event.replace(":", "_")
    fig.savefig(f"{CHART_DIR}/chart_{safe_event}.png", dpi=150)
    plt.close(fig)
    print(f"[+] Saved chart_{safe_event}.png")