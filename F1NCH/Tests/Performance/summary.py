#!/usr/bin/env python3
"""Summarize external F1NCH process counters. No network or third-party packages."""
import argparse
import csv
from pathlib import Path
from statistics import mean, median

MIB = 1024 ** 2

def load(path):
    with path.open(newline="") as f:
        rows = [{k: float(v) for k,v in row.items()} for row in csv.DictReader(f)]
    if len(rows) < 2 or any(b["wall_s"] <= a["wall_s"] for a,b in zip(rows,rows[1:])):
        raise ValueError(f"{path}: missing or unordered readings")
    return rows

def summarize(rows, start, end):
    if start < 0 or end <= start or end > rows[-1]["wall_s"] + 0.1:
        raise ValueError("Requested window is outside the recording")
    def nearest(t):
        i = min(range(len(rows)), key=lambda i: abs(rows[i]["wall_s"] - t))
        if abs(rows[i]["wall_s"] - t) > .1:
            raise ValueError(f"Missing boundary reading near {t}s")
        return i
    window = rows[nearest(start):nearest(end)+1]
    def delta(key):
        value = window[-1][key] - window[0][key]
        if value < 0:
            raise ValueError(f"Counter decreased: {key}")
        return value
    seconds = delta("wall_s")
    energy = delta("energy_nj")
    if not energy:
        raise ValueError("No process energy readings on this system")
    return {
        "seconds": seconds,
        "CPU ms": delta("cpu_ms"),
        "core %": delta("cpu_ms") / (10 * seconds),
        "footprint MiB": median(x["footprint_bytes"] for x in window) / MIB,
        "resident MiB": median(x["rss_bytes"] for x in window) / MIB,
        "CPU mJ": energy / 1e6,
        "CPU mW": energy / 1e6 / seconds,
        "million instructions": delta("instructions") / 1e6,
        "million cycles": delta("cycles") / 1e6,
        "interrupt wakeups": delta("interrupts"),
        "package wakeups": delta("idle_wakeups"),
        "logical KiB": delta("logical_writes") / 1024,
        "written KiB": delta("disk_writes") / 1024,
    }

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="+", type=Path)
    parser.add_argument("--start", type=int, default=5)
    parser.add_argument("--end", type=int, default=180)
    args = parser.parse_args()
    samples = [summarize(load(f), args.start, args.end) for f in args.files]
    print("metric", *(f.stem for f in args.files), "mean", sep="\t")
    for key in samples[0]:
        vals = [s[key] for s in samples]
        print(key, *(f"{v:.5f}" for v in vals+[mean(vals)]), sep="\t")
