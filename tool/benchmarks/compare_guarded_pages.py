"""Compare two local Windows vault and normalization benchmark reports."""
import argparse
import json
import math
from pathlib import Path
from statistics import median

_CONTEXT = ("schema", "runtime", "system", "mode", "processors")
_METRICS = ("p50_us", "p95_us", "p99_us", "cpu_us_per_page")
_SCENARIOS = {(size, clients) for size in (250, 1000) for clients in (1, 2)}


def _read(report):
    if report.get("schema") != 1 or not all(report.get(k) for k in _CONTEXT):
        raise ValueError("Missing benchmark context or unsupported schema")
    groups = {key: {} for key in _SCENARIOS}
    for row in report["results"]:
        group = groups[row["rows"], row["concurrency"]]
        trial = row["round"]
        if trial in group:
            raise ValueError("Duplicate trial")
        samples = row["samples_us"]
        if len(samples) != 100 or any(type(n) is not int or n <= 0 for n in samples):
            raise ValueError("Expected 100 positive page timings")
        ordered = sorted(samples)
        for p in (50, 95, 99):
            if row[f"p{p}_us"] != ordered[p - 1]:
                raise ValueError("Reported percentile inconsistent with raw samples")
        cpu = row["cpu_us_per_page"]
        if isinstance(cpu, bool) or not math.isfinite(cpu) or cpu <= 0:
            raise ValueError("Invalid CPU time")
        group[trial] = row
    if any(set(group) != set(range(4)) for group in groups.values()):
        raise ValueError("Expected four rounds per scenario")
    return groups


def compare(before, after):
    if any(before.get(k) != after.get(k) for k in _CONTEXT):
        raise ValueError("Runtime or system differs")
    baseline, current = _read(before), _read(after)
    results = []
    for size, clients in sorted(_SCENARIOS):
        for metric in _METRICS:
            def values(groups):
                return [row[metric] for row in groups[size, clients].values()]

            old, new = values(baseline), values(current)
            delta = (median(new) / median(old) - 1) * 100
            # Require separation across all rounds. CPU and p99 are diagnostics.
            status = "observed"
            if metric in ("p50_us", "p95_us") and median(new) * 100 > median(old) * 105:
                status = "regression" if min(new) * 100 > max(old) * 105 else "review"
            results.append((size, clients, metric, median(old), median(new), delta, status))
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("current", type=Path)
    args = parser.parse_args()
    try:
        results = compare(*(json.loads(p.read_text(encoding="utf-8")) for p in (args.baseline, args.current)))
    except (OSError, ValueError, KeyError, TypeError, AttributeError, OverflowError) as exc:
        parser.error(f"Incomparable measurements ({exc})")
    print("Rows Clients Metric Baseline Current Change Signal")
    for size, clients, metric, old, new, delta, status in results:
        print(f"{size} {clients} {metric} {old:.1f} {new:.1f} {delta:+.1f}% {status}")
    return int(any(row[-1] == "regression" for row in results))


if __name__ == "__main__":
    raise SystemExit(main())
