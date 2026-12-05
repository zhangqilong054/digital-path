"""独立的关卡多样性分析（只读，仅标准库）。

不修改 main.py 的分析逻辑，不回写任何既有文件。输出：
  diversity.json    —— 三项 Jaccard、端点漂移、空间偏置零模型
  similar_pairs.json —— Top-K 近似重复关卡对

用法：
    python experiments/analysis/diversity.py \
        --input experiments/baseline/M1-after-20261205.jsonl \
        --manifest experiments/baseline/M1-after-20261205.manifest.json \
        --out experiments/analysis/out-diversity
"""

from __future__ import annotations

import argparse
import json
import math
import statistics
from itertools import combinations
from pathlib import Path
from typing import Any


def describe(values: list[float]) -> dict[str, float]:
    """与 main.py:describe 同口径（p90 = ceil(0.9*n)-1 位置）。"""
    if not values:
        return {k: 0.0 for k in ("min", "mean", "median", "p90", "max")}
    s = sorted(values)
    idx = min(len(s) - 1, max(0, math.ceil(0.9 * len(s)) - 1))
    return {
        "min": float(s[0]),
        "mean": round(statistics.fmean(s), 4),
        "median": float(statistics.median(s)),
        "p90": float(s[idx]),
        "max": float(s[-1]),
    }


def jaccard(a: frozenset, b: frozenset) -> float:
    union = len(a | b)
    return len(a & b) / union if union else 0.0


def chebyshev(a: int, b: int, w: int) -> int:
    return max(abs(a % w - b % w), abs(a // w - b // w))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--input", required=True, type=Path)
    ap.add_argument("--manifest", required=True, type=Path)
    ap.add_argument("--out", default=Path("experiments/analysis/out-diversity"), type=Path)
    ap.add_argument("--top-k", default=10, type=int)
    args = ap.parse_args()

    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    w, h = manifest["grid"]
    n = int(w) * int(h)

    with args.input.open(encoding="utf-8") as f:
        records = [json.loads(line) for line in f if line.strip()]
    records = [r for r in records if r.get("status") == "success"]
    if not records:
        raise ValueError("输入中没有 status=success 的记录")

    # 为每张关卡预计算三种集合与数字位置表
    position_sets: list[frozenset[int]] = []
    path_sets: list[frozenset[tuple[int, int]]] = []
    keyvalue_sets: list[frozenset[tuple[int, int]]] = []
    pos_of: list[list[int]] = []
    heat = [0] * n
    clue_count = 0

    for r in records:
        clues = [int(v) for v in r["clues"]]
        solution = [int(v) for v in r["solution"]]
        pos = [0] * (n + 1)
        for c, k in enumerate(solution):
            pos[k] = c
        pos_of.append(pos)

        cells = [c for c, v in enumerate(clues) if v]
        for c in cells:
            heat[c] += 1
        clue_count = len(cells)

        position_sets.append(frozenset(cells))
        path_sets.append(
            frozenset(tuple(sorted((pos[k], pos[k + 1]))) for k in range(1, n))
        )
        keyvalue_sets.append(frozenset((c, clues[c]) for c in cells))

    # 两两统计：三种 Jaccard、端点漂移、键值重合计数
    endpoints = (1, 2, n - 1, n)
    drift_vals: dict[int, list[int]] = {k: [] for k in endpoints}
    pos_j: list[float] = []
    path_j: list[float] = []
    key_j: list[float] = []
    pairs: list[dict[str, Any]] = []
    shared_cells = 0  # 两关同一格都有线索的格子对数
    shared_keys = 0   # 其中数字也相同的对数

    for i, j in combinations(range(len(records)), 2):
        p, q = position_sets[i], position_sets[j]
        e, f = path_sets[i], path_sets[j]
        m, o = keyvalue_sets[i], keyvalue_sets[j]

        inter = len(p & q)
        shared_cells += inter
        shared_keys += len(m & o)

        pv = jaccard(p, q)
        ev = jaccard(e, f)
        kv = jaccard(m, o)
        pos_j.append(pv)
        path_j.append(ev)
        key_j.append(kv)

        for k in endpoints:
            drift_vals[k].append(chebyshev(pos_of[i][k], pos_of[j][k], w))

        pairs.append({
            "seed_a": records[i]["seed"],
            "seed_b": records[j]["seed"],
            "key_jaccard": round(kv, 4),
            "path_jaccard": round(ev, 4),
            "position_jaccard": round(pv, 4),
        })

    # 空间偏置零模型：固定边缘概率 p_c = heat[c]/N，独立抽样下的 Jaccard 期望
    total = len(records)
    sum_p_sq = sum((v / total) ** 2 for v in heat)
    zero_expect = sum_p_sq / (2 * clue_count - sum_p_sq)
    pos_mean = statistics.fmean(pos_j)
    delta = pos_mean - zero_expect

    # 键值的平凡值参照：同轴有线索时数字相同的条件概率 → 期望 Jaccard
    cond_prob = shared_keys / shared_cells if shared_cells else 0.0
    trivial_expect = (sum_p_sq * cond_prob) / (2 * clue_count - sum_p_sq * cond_prob)

    # Top-K：键值、路径双键降序
    pairs.sort(key=lambda d: (d["key_jaccard"], d["path_jaccard"]), reverse=True)
    top = pairs[: args.top_k]
    alerts = [d for d in top if d["key_jaccard"] > 0.25 and d["path_jaccard"] > 0.60]

    diversity = {
        "source": args.input.name,
        "sample_count": total,
        "pair_count": len(pos_j),
        "jaccard": {
            "position": describe(pos_j),
            "path_edges": describe(path_j),
            "key_values": describe(key_j),
        },
        "endpoint_drift": {str(k): describe(v) for k, v in drift_vals.items()},
        "zero_model": {
            "sum_p_squared": round(sum_p_sq, 4),
            "expected_jaccard": round(zero_expect, 4),
            "observed_jaccard": round(pos_mean, 4),
            "delta": round(delta, 4),
            "threshold": 0.02,
            "verdict": "由边缘分布解释" if abs(delta) < 0.02 else "超出边缘分布，需聚类",
        },
        "key_value_trivial": {
            "shared_cells": shared_cells,
            "shared_keys": shared_keys,
            "conditional_probability": round(cond_prob, 6),
            "expected_jaccard": round(trivial_expect, 4),
            "note": "键值 Jaccard ≈ 平凡期望，不能单独作为多样性证据；仅用于 Top-K 排序",
        },
    }

    similar = {
        "criteria": "键值 Jaccard > 0.25 且 路径边 Jaccard > 0.60 → 人工复核",
        "alert_count": len(alerts),
        "top_pairs": top,
    }

    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "diversity.json").write_text(
        json.dumps(diversity, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    (args.out / "similar_pairs.json").write_text(
        json.dumps(similar, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )

    print(
        f"[diversity] {total} 张 / {len(pos_j)} 对："
        f"位置 {diversity['jaccard']['position']['mean']:.4f} / "
        f"路径 {diversity['jaccard']['path_edges']['mean']:.4f} / "
        f"键值 {diversity['jaccard']['key_values']['mean']:.4f}；"
        f"零模型 {zero_expect:.4f}（Δ={delta:+.4f}），预警 {len(alerts)} 对"
    )


if __name__ == "__main__":
    main()
