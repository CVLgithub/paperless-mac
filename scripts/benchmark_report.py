#!/usr/bin/env python3
"""Merge benchmark rounds (median per metric) and print a Markdown comparison.

Usage: benchmark_report.py <base-dir> [<head-dir>]   (directories contain round-*.json)
"""
import glob
import json
import statistics
import sys


def load(directory):
    rounds = [json.load(open(path)) for path in sorted(glob.glob(directory + "/round-*.json"))]
    if not rounds:
        sys.exit("no results in " + directory)
    metrics = {
        name: {k: statistics.median(r["metrics"][name][k] for r in rounds) for k in rounds[0]["metrics"][name]}
        for name in rounds[0]["metrics"]
    }
    values = {k: statistics.median(r["values"][k] for r in rounds) for k in rounds[0]["values"]}
    checks = {k: all(r["checks"][k] for r in rounds) for k in rounds[0]["checks"]}
    return {"rounds": len(rounds), "os": rounds[0]["os"], "metrics": metrics, "values": values, "checks": checks}


base = load(sys.argv[1])
head = load(sys.argv[2]) if len(sys.argv) > 2 else None
print("### UI benchmark ({} rounds, {})\n".format(base["rounds"], base["os"]))


def row(name, old, new, fmt="{:.1f}"):
    if head is None:
        print("| {} | {} |".format(name, fmt.format(old)))
    elif new is None:
        print("| {} | {} | – | – |".format(name, fmt.format(old)))
    else:
        change = "{:+.0f} %".format((new - old) / old * 100) if old else "–"
        print("| {} | {} | {} | {} |".format(name, fmt.format(old), fmt.format(new), change))


print("| Metric | Base |" if head is None else "| Metric | Base | Head | Change |")
print("|---|---:|" if head is None else "|---|---:|---:|---:|")
for name, data in base["metrics"].items():
    for key in ("wall_p50", "wall_p95", "cpu_p50", "over_16_7ms_percent"):
        if key in data:
            other = head["metrics"].get(name, {}).get(key) if head else None
            row(name + " " + key, data[key], other)
for name, value in base["values"].items():
    row(name, value, head["values"].get(name) if head else None)
for name, value in base["checks"].items():
    cells = [name, str(value)] + ([str(head["checks"].get(name)), ""] if head else [])
    print("| " + " | ".join(cells) + " |")
