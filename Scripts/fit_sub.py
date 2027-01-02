#!/usr/bin/env python3
"""Rank measured L+sub / R+sub REW responses. No audio I/O or settings changes."""
import argparse
import bisect
import csv
import json
import math
import re
import statistics as stats
from pathlib import Path


def finite(s):
    n = float(s)
    if not math.isfinite(n):
        raise ValueError(f"non-finite number {s!r}")
    return n


def curve(root, name):
    """Read REW SPL text, with optional one-based trace selector e.g. all.txt#5."""
    path, _, index = name.strip().partition("#")
    if not path:
        raise ValueError("empty trace path")
    raw = (root / path).read_text(encoding="utf-8-sig")
    blocks = re.split(r"(?mi)^\* Measurement data measured by REW[^\n]*", raw)
    if len(blocks) > 1:
        blocks = blocks[1:]
    if len(blocks) > 1 and not index:
        raise ValueError(f"{name}: specify trace number with #1, #2, ...")
    trace = int(index or "1")
    if not 1 <= trace <= len(blocks):
        raise ValueError(f"{name}: trace number out of range")
    xs, ys = [], []
    for line in blocks[trace - 1].splitlines():
        line = line.strip()
        if not line or line.startswith(("*", "#", ";")):
            continue
        cols = line.replace(",", " ").split()
        if len(cols) < 2:
            raise ValueError(f"{name}: missing SPL column")
        hz, db = map(finite, cols[:2])
        if hz <= 0 or (xs and hz <= xs[-1]):
            raise ValueError(f"{name}: frequencies must be positive and increasing")
        xs.append(hz)
        ys.append(db)
    if not xs or xs[0] > 35 or xs[-1] < 800:
        raise ValueError(f"{name}: need 35–800 Hz coverage")
    if any(b / a > 2**(1/11) for a, b in zip(xs, xs[1:]) if b >= 35 and a <= 800):
        raise ValueError(f"{name}: sparse data or gap, export REW at 96 PPO")
    def at(hz):
        i = bisect.bisect_left(xs, hz)
        if xs[i] == hz:
            return ys[i]
        return ys[i-1] + (ys[i]-ys[i-1]) * math.log(hz/xs[i-1]) / math.log(xs[i]/xs[i-1])
    # Sample equally in octaves. Each LF value averages a 1/6 octave window.
    ref = stats.median(at(250 * 2**(n/48)) for n in range(80))
    bass = [stats.mean(at(h * 2**(n/96)) for n in range(-8, 9)) for h in HZ]
    return ref, bass


HZ = [40 * 2**(n/12) for n in range(27)]   # 40–180 Hz
FIELDS = ("crossover_hz", "polarity", "delay_ms", "bass_db", "left", "right")


def score(pair, refs, fc):
    residual = [[value - ref for value in row[1]] for row, ref in zip(pair, refs)]
    rms = math.sqrt(stats.mean(v*v for row in residual for v in row))
    lows = [stats.median(x for x, hz in zip(row, HZ) if hz <= 56.6) for row in residual]
    mismatch = max(map(abs, lows))
    dip = max(0., -min(x for row in residual for x, hz in zip(row, HZ)
                       if abs(math.log2(hz/fc)) <= 0.35))
    peak = max(0., max(max(row) for row in residual))
    # Prefer broad integration and penalize a cancellation on either side.
    cost = rms + 0.35*dip + 0.25*mismatch + 0.15*peak
    return dict(score=round(cost, 3), rms_db=round(rms, 2), dip_db=round(dip, 2),
                peak_db=round(peak, 2), lf_offsets_db=[round(v, 2) for v in lows])


def rank(path):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        rows = list(csv.DictReader(stream))
    if not rows or any(k not in rows[0] for k in FIELDS):
        raise ValueError("need CSV header " + ",".join(FIELDS) + " and at least one row")
    candidates = []
    used = set()
    for n, row in enumerate(rows, 2):
        if any(not row[k] for k in FIELDS):
            raise ValueError(f"row {n}: missing field")
        fc, delay, gain = map(finite, (row['crossover_hz'], row['delay_ms'], row['bass_db']))
        polarity = row['polarity'].strip()
        if not 55 <= fc <= 120 or not 0 <= delay <= 100 or not -60 <= gain <= 10 or polarity not in ("normal", "inverted"):
            raise ValueError(f"row {n}: use 55–120 Hz, delay 0–100 ms, gain −60 to +10 dB, normal or inverted")
        left, right = [curve(path.parent, row[c]) for c in ("left", "right")]
        if left == right:
            raise ValueError(f"row {n}: left and right are identical, check source files")
        for side in (left, right):
            key = (side[0], tuple(side[1]))
            if key in used:
                raise ValueError(f"row {n}: identical curve reused across trials")
            used.add(key)
        candidates.append((dict(crossover_hz=fc, polarity=polarity, delay_ms=delay,
                                bass_db=gain, left=row["left"], right=row["right"]), (left, right)))
    channels = list(zip(*(pair for _, pair in candidates)))
    refs = [stats.median(r[0] for r in side) for side in channels]
    if any(max(r[0] for r in side) - min(r[0] for r in side) > 1.5 for side in channels):
        raise ValueError("reference level changed >1.5 dB between trials; check gain and mic position")
    results = [dict(row, **score(data, refs, row["crossover_hz"])) for row, data in candidates]
    results.sort(key=lambda row: row["score"])
    warnings = []
    best = results[0]
    if len(set(row["crossover_hz"] for row in results)) < 2:
        warnings.append("只测了一个分频点，无法择优")
    if len(results) >= 2 and results[1]["score"] - best["score"] < .5:
        warnings.append("前两组接近，分别复测并优先采用较小延时")
    if best["dip_db"] > 6 or best["peak_db"] > 8:
        warnings.append("仍有明显凹陷或峰值，检查相位、摆位与硬件低通")
    if max(map(abs, best["lf_offsets_db"])) > 3:
        warnings.append("低频与参考段仍有落差，检查炮的实际输出与分频")
    return dict(reference_db=[round(x, 2) for x in refs], warnings=warnings, results=results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path, help="CSV fields: " + ",".join(FIELDS))
    args = parser.parse_args()
    try:
        print(json.dumps(rank(args.csv), ensure_ascii=False, indent=2, allow_nan=False))
    except (ValueError, OSError, csv.Error) as error:
        parser.error(str(error))
