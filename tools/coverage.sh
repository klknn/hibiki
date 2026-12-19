#!/usr/bin/env bash
# Unified Bazel coverage runner and reporter for Hibiki (D + C++ + Java).
#
# Usage:
#   ./tools/coverage.sh                       # Default: gui_d + engine + pb + dproto
#   ./tools/coverage.sh //gui_d/...           # Specific Bazel test targets
#   ./tools/coverage.sh --html //gui_d/...    # Also generate HTML report (if genhtml is installed)
#   ./tools/coverage.sh --report-only         # Summarize last bazel-out/_coverage/_coverage_report.dat
set -euo pipefail

HTML=0
REPORT_ONLY=0
TARGETS=()

for arg in "$@"; do
  case "$arg" in
    --html)
      HTML=1
      ;;
    --report-only)
      REPORT_ONLY=1
      ;;
    *)
      TARGETS+=("$arg")
      ;;
  esac
done

if [[ ${#TARGETS[@]} -eq 0 ]]; then
  TARGETS=(
    "//gui_d:all"
    "//engine/..."
    "//pb:pb_d_interop_test"
    "//dproto:all"
  )
fi

LCOV_PATH="bazel-out/_coverage/_coverage_report.dat"

if [[ $REPORT_ONLY -eq 0 ]]; then
  echo "Running bazel coverage on: ${TARGETS[*]}"
  bazel coverage -c opt \
    --combined_report=lcov \
    --instrumentation_filter="^//(gui_d|engine|pb|dproto)[/:]" \
    "${TARGETS[@]}"
fi

if [[ ! -f "$LCOV_PATH" ]]; then
  echo "ERROR: Coverage report not found at $LCOV_PATH" >&2
  exit 1
fi

python3 - "$LCOV_PATH" <<'PYEOF'
import os
import sys
from collections import defaultdict

lcov_path = sys.argv[1]
files = {}

cur_sf = None
cur_lines = {}

with open(lcov_path, "r", encoding="utf-8", errors="replace") as f:
    for raw in f:
        line = raw.strip()
        if line.startswith("SF:"):
            cur_sf = line[3:].strip()
            if cur_sf.startswith("./"):
                cur_sf = cur_sf[2:]
            cur_lines = files.setdefault(cur_sf, {})
        elif line.startswith("DA:") and cur_sf is not None:
            parts = line[3:].split(",")
            if len(parts) >= 2:
                try:
                    ln = int(parts[0])
                    hits = int(parts[1])
                except ValueError:
                    continue
                cur_lines[ln] = cur_lines.get(ln, 0) + hits
        elif line == "end_of_record":
            cur_sf = None
            cur_lines = {}

# Filter out empty records (LF == 0) and generated/external files.
rows = []
pkg_totals = defaultdict(lambda: [0, 0])

for sf, lines in files.items():
    if not lines:
        continue
    if sf.startswith("external/") or sf.startswith("bazel-out/") or os.path.isabs(sf):
        continue
    lf = len(lines)
    lh = sum(1 for h in lines.values() if h > 0)
    pkg = sf.split("/")[0] if "/" in sf else "."
    pkg_totals[pkg][0] += lh
    pkg_totals[pkg][1] += lf
    rows.append((sf, lh, lf, 100.0 * lh / lf))

if not rows:
    print("No instrumented source lines found in LCOV report.")
    sys.exit(1)

print("\n=== Coverage Summary by Package ===")
print(f"{'Package':<24} {'Hit':>8} {'Total':>8} {'Coverage':>9}")
print("-" * 53)
grand_lh = 0
grand_lf = 0
for pkg in sorted(pkg_totals):
    lh, lf = pkg_totals[pkg]
    grand_lh += lh
    grand_lf += lf
    pct = 100.0 * lh / lf if lf else 0.0
    print(f"{pkg:<24} {lh:>8} {lf:>8} {pct:>8.1f}%")
print("-" * 53)
grand_pct = 100.0 * grand_lh / grand_lf if grand_lf else 0.0
print(f"{'TOTAL':<24} {grand_lh:>8} {grand_lf:>8} {grand_pct:>8.1f}%")

print("\n=== Per-File Coverage (sorted ascending) ===")
print(f"{'File':<54} {'Hit':>6} {'Total':>6} {'Cov':>7}")
print("-" * 77)
for sf, lh, lf, pct in sorted(rows, key=lambda r: (r[3], -r[2], r[0])):
    flag = "LOW" if pct < 30.0 else ("MID" if pct < 65.0 else "OK ")
    print(f"{sf:<54} {lh:>6} {lf:>6} {pct:>6.1f}% [{flag}]")
PYEOF

if [[ $HTML -eq 1 ]]; then
  if command -v genhtml >/dev/null 2>&1; then
    genhtml --output-directory coverage_html "$LCOV_PATH" --ignore-errors inconsistent,source
    echo "HTML report written to coverage_html/index.html"
  else
    echo "genhtml not found (install lcov via brew install lcov to generate HTML)." >&2
  fi
fi
