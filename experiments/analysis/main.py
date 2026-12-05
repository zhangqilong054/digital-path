"""Python 端实验分析（仅标准库）。

用法：
    python experiments/analysis/main.py \
        --input experiments/baseline/M1-after-20261205.jsonl \
        --manifest experiments/baseline/M1-after-20261205.manifest.json \
        --out experiments/analysis/out

产出：derived.jsonl / summary.json / heatmap.json / jaccard_sample.json / validation.json
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import statistics
from collections import Counter
from pathlib import Path
from typing import Any

from loader import load_manifest, load_records, validate


def histogram(values: list[float], bins: int = 12) -> dict[str, Any]:
    if not values:
        return {"edges": [], "counts": [], "min": 0, "max": 0}
    lo, hi = min(values), max(values)
    if hi == lo:
        hi = lo + 1
    width = (hi - lo) / bins
    edges = [lo + i * width for i in range(bins + 1)]
    counts = [0] * bins
    for v in values:
        idx = min(bins - 1, max(0, int((v - lo) / width)))
        counts[idx] += 1
    return {"edges": [round(e, 4) for e in edges], "counts": counts, "min": lo, "max": hi}


def describe(values: list[float]) -> dict[str, float]:
    if not values:
        return {k: 0.0 for k in ("min", "mean", "median", "p90", "max")}
    s = sorted(values)
    def q(frac: float) -> float:
        idx = min(len(s) - 1, max(0, math.ceil(frac * len(s)) - 1))
        return float(s[idx])
    return {
        "min": float(s[0]),
        "mean": round(statistics.fmean(s), 4),
        "median": float(statistics.median(s)),
        "p90": q(0.9),
        "max": float(s[-1]),
    }


def pearson(xs: list[float], ys: list[float]) -> float | None:
    if len(xs) < 3 or len(xs) != len(ys):
        return None
    mx, my = statistics.fmean(xs), statistics.fmean(ys)
    num = sum((a - mx) * (b - my) for a, b in zip(xs, ys))
    dx = math.sqrt(sum((a - mx) ** 2 for a in xs))
    dy = math.sqrt(sum((b - my) ** 2 for b in ys))
    return round(num / (dx * dy), 4) if dx and dy else None


def derive(row: dict[str, Any], w: int, h: int) -> dict[str, Any]:
    clues = [int(v) for v in row["clues"]]
    solution = [int(v) for v in row["solution"]]
    n = w * h
    positions = [c for c, v in enumerate(clues) if v]
    clue_count = len(positions)
    empty_count = n - clue_count

    row_cov = len({c // w for c in positions}) / h
    col_cov = len({c % w for c in positions}) / w
    mid_x, mid_y = w / 2, h / 2
    quad = [0, 0, 0, 0]
    for c in positions:
        x, y = c % w, c // w
        quad[(0 if y < mid_y else 2) + (0 if x < mid_x else 1)] += 1
    quad_density = [round(v / ((w // 2) * (h // 2)), 4) for v in quad]

    total = 0.0
    for i in range(len(positions)):
        a = positions[i]
        for j in range(i + 1, len(positions)):
            b = positions[j]
            total += max(abs(a % w - b % w), abs(a // w - b // w))
    pairs = len(positions) * (len(positions) - 1) / 2
    mean_clue_distance = round(total / pairs, 4) if pairs else 0.0

    numbers = sorted(v for v in clues if v)
    gaps = [b - a for a, b in zip(numbers, numbers[1:])]
    clue_gap_mean = round(statistics.fmean(gaps), 4) if gaps else 0.0
    clue_gap_std = round(statistics.pstdev(gaps), 4) if gaps else 0.0
    clue_gap_max = max(gaps) if gaps else 0

    layout = hashlib.sha256(",".join(map(str, positions)).encode("ascii")).hexdigest()[:16]
    nodes = int(row.get("solver_nodes_final") or 0)
    trial = row.get("trial_nodes_final")
    gf_nodes = int(trial) if trial is not None else nodes
    out: dict[str, Any] = {
        "seed": int(row["seed"]),
        "level_id": row["level_id"],
        "clue_count": clue_count,
        "empty_count": empty_count,
        "row_coverage": round(row_cov, 4),
        "column_coverage": round(col_cov, 4),
        "quadrant_density": quad_density,
        "mean_clue_distance": mean_clue_distance,
        "clue_gap_mean": clue_gap_mean,
        "clue_gap_std": clue_gap_std,
        "clue_gap_max": clue_gap_max,
        "duplicate_key": layout,
        "clue_positions": positions,
        "gf": round(gf_nodes / empty_count, 4) if empty_count else 0.0,
        "gf_basis": "trial_nodes_final" if trial is not None else "solver_nodes_final",
        "trial_nodes_final": trial,
        "solver_nodes_final": nodes,
        "backtracks_final": int(row.get("backtracks_final") or 0),
        "max_depth_final": int(row.get("max_depth_final") or 0),
        "max_branching_final": int(row.get("max_branching_final") or 0),
        "attempts": row.get("attempts"),
        "solver_calls": row.get("solver_calls"),
        "solver_nodes_total": row.get("solver_nodes_total"),
        "generation_time_us": row.get("generation_time_us"),
    }
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--input", required=True, type=Path)
    ap.add_argument("--manifest", required=True, type=Path)
    ap.add_argument("--out", default=Path("experiments/analysis/out"), type=Path)
    ap.add_argument("--jaccard-sample", default=40, type=int)
    args = ap.parse_args()

    manifest = load_manifest(args.manifest)
    records = [r for r in load_records(args.input) if r.get("status") == "success"]
    issues = validate(load_records(args.input), manifest)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "validation.json").write_text(
        json.dumps({"issues": issues, "issue_count": len(issues)}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"[analysis] 校验问题数: {len(issues)}")
    for msg in issues[:10]:
        print(f"  {msg}")

    w, h = manifest["grid"]
    derived = [derive(r, w, h) for r in records]
    with (args.out / "derived.jsonl").open("w", encoding="utf-8") as f:
        for d in derived:
            f.write(json.dumps(d, ensure_ascii=False) + "\n")

    # 线索布局重复率
    keys = Counter(d["duplicate_key"] for d in derived)
    dup_groups = {k: v for k, v in keys.items() if v > 1}

    # 两两 Jaccard 相似度（线索位置集合）
    set_list = [set(d["clue_positions"]) for d in derived]
    pair_count = 0
    jac_total = 0.0
    jac_sum = [0.0] * len(derived)
    jac_values = []
    k = min(args.jaccard_sample, len(derived))
    matrix = [[0.0] * k for _ in range(k)]
    for i in range(len(derived)):
        for j in range(i + 1, len(derived)):
            a, b = set_list[i], set_list[j]
            sim = len(a & b) / len(a | b) if a | b else 0.0
            pair_count += 1
            jac_total += sim
            jac_sum[i] += sim
            jac_sum[j] += sim
            if i < k and j < k:
                matrix[i][j] = matrix[j][i] = round(sim, 4)
            jac_values.append(sim)
    for i, d in enumerate(derived):
        d["jaccard_mean"] = round(jac_sum[i] / (len(derived) - 1), 4) if len(derived) > 1 else 0.0
    with (args.out / "derived.jsonl").open("w", encoding="utf-8") as f:
        for d in derived:
            f.write(json.dumps(d, ensure_ascii=False) + "\n")

    # 线索热力图
    heat = [0] * (w * h)
    for d in derived:
        for c in d["clue_positions"]:
            heat[c] += 1
    (args.out / "heatmap.json").write_text(
        json.dumps({"width": w, "height": h, "counts": heat, "max": max(heat, default=0)}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    (args.out / "jaccard_sample.json").write_text(
        json.dumps({"size": k, "matrix": matrix}, ensure_ascii=False) + "\n", encoding="utf-8"
    )

    def series(field: str) -> list[float]:
        return [float(d[field]) for d in derived if d.get(field) is not None]

    gf = series("gf")
    corr = {
        "gf_vs_clue_gap_std": pearson(gf, series("clue_gap_std")),
        "gf_vs_clue_gap_max": pearson(gf, series("clue_gap_max")),
        "gf_vs_mean_clue_distance": pearson(gf, series("mean_clue_distance")),
        "gf_vs_jaccard_mean": pearson(gf, series("jaccard_mean")),
        "gf_vs_backtracks_final": pearson(gf, series("backtracks_final")),
        "backtracks_vs_nodes": pearson(series("backtracks_final"), series("solver_nodes_final")),
    }
    # gf 口径标注随基线版本变化：baseline_003 起接入连通性剪枝，与 Node 版同口径。
    # baseline_001/002 无剪枝，保留旧标注；这样重跑旧基线不产生漂移。
    exp_id = str(manifest.get("experiment_id", ""))
    if exp_id == "baseline_003":
        gf_note = (
            "改造后按 trial_nodes_final / 空格数计算（与 tools/gen-levels.mjs 的 nodes 同口径）；"
            "baseline_003 已接入连通性剪枝，绝对值可直接与 README 的 Node 版 6/12 难度阈值比较。"
        )
    else:
        gf_note = (
            "改造后按 trial_nodes_final / 空格数计算（计数规则与 tools/gen-levels.mjs 的 nodes 一致）；"
            "但 GDScript 求解器没有连通性剪枝，绝对值仍不可直接与 README 的 Node 版难度阈值比较。"
            "基准快照无 trial_nodes_final，回退用 solver_nodes_final，仅作分布参考。"
        )
    summary = {
        "manifest": manifest,
        "metric_notes": {
            "gf": gf_note,
            "clue_gap": "clue_gap_mean 在本实验固定为 1.678（60 个线索且必含 1 与 100 时等于 (100-1)/59），"
                        "是退化常量，不能用于区分难度；改用 clue_gap_std / clue_gap_max。",
        },
        "success_count": len(derived),
        "failed_count": len(load_records(args.input)) - len(derived),
        "validation_issue_count": len(issues),
        "duplicate_group_count": len(dup_groups),
        "duplicate_row_count": sum(dup_groups.values()),
        "duplicate_rate": round(sum(dup_groups.values()) / len(derived), 4) if derived else 0.0,
        "jaccard_pair_count": pair_count,
        "jaccard_mean": round(jac_total / pair_count, 4) if pair_count else 0.0,
        "jaccard": describe(jac_values),
        "distributions": {
            "solver_nodes_final": describe(series("solver_nodes_final")),
            "gf": describe(gf),
            "backtracks_final": describe(series("backtracks_final")),
            "max_branching_final": describe(series("max_branching_final")),
            "clue_gap_std": describe(series("clue_gap_std")),
            "clue_gap_max": describe(series("clue_gap_max")),
            "mean_clue_distance": describe(series("mean_clue_distance")),
            "attempts": describe(series("attempts")),
            "solver_nodes_total": describe(series("solver_nodes_total")),
            "generation_time_ms": describe([v / 1000 for v in series("generation_time_us")]),
        },
        "histograms": {
            name: histogram([v / 1000 for v in series(field)] if field == "generation_time_us" else series(field))
            for name, field in (
                ("solver_nodes_final", "solver_nodes_final"),
                ("gf", "gf"),
                ("backtracks_final", "backtracks_final"),
                ("clue_gap_std", "clue_gap_std"),
                ("generation_time_ms", "generation_time_us"),
            )
        },
        "coverage": {
            "row_coverage_mean": round(statistics.fmean(series("row_coverage")), 4) if derived else 0,
            "column_coverage_mean": round(statistics.fmean(series("column_coverage")), 4) if derived else 0,
            "quadrant_density_mean": [
                round(statistics.fmean([d["quadrant_density"][i] for d in derived]), 4) if derived else 0
                for i in range(4)
            ],
        },
        "correlations": corr,
    }
    (args.out / "summary.json").write_text(
        json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    print(
        f"[analysis] 成功 {len(derived)} 张，重复布局组 {len(dup_groups)}，"
        f"Jaccard 均值 {summary['jaccard_mean']}，gf 中位数 {summary['distributions']['gf']['median']}"
    )


if __name__ == "__main__":
    main()
