"""P1 批量验证：300 关跑逻辑求解器，统计可解率与机器搜索指标的相关性。

用法：
    python experiments/logic_solver/evaluate.py \
        --input experiments/baseline/M1-after-20261205.jsonl \
        --manifest experiments/baseline/M1-after-20261205.manifest.json \
        --out experiments/logic_solver/out
"""

from __future__ import annotations

import argparse
import json
import math
import statistics
from pathlib import Path
from typing import Any

from solver import LogicSolver


def spearman(xs: list[float], ys: list[float]) -> float | None:
    """标准库实现的 Spearman 秩相关（并列取平均秩）。"""
    if len(xs) < 3 or len(xs) != len(ys):
        return None

    def rank(v: list[float]) -> list[float]:
        order = sorted(range(len(v)), key=lambda i: v[i])
        r = [0.0] * len(v)
        i = 0
        while i < len(order):
            j = i + 1
            while j < len(order) and v[order[j]] == v[order[i]]:
                j += 1
            avg = (i + 1 + j) / 2
            for t in range(i, j):
                r[order[t]] = avg
            i = j
        return r

    rx, ry = rank(xs), rank(ys)
    mx, my = statistics.fmean(rx), statistics.fmean(ry)
    num = sum((a - mx) * (b - my) for a, b in zip(rx, ry))
    dx = math.sqrt(sum((a - mx) ** 2 for a in rx))
    dy = math.sqrt(sum((b - my) ** 2 for b in ry))
    return round(num / (dx * dy), 4) if dx and dy else None


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--input", required=True, type=Path)
    ap.add_argument("--manifest", required=True, type=Path)
    ap.add_argument("--out", default=Path("experiments/logic_solver/out"), type=Path)
    args = ap.parse_args()

    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    w, h = manifest["grid"]
    with args.input.open(encoding="utf-8") as f:
        rows = [json.loads(line) for line in f if line.strip()]
    rows = [r for r in rows if r.get("status") == "success"]

    records: list[dict[str, Any]] = []
    for r in rows:
        res = LogicSolver(r["clues"], w=w, h=h).solve()
        records.append({
            "seed": r["seed"],
            "status": res.status,
            "solved": res.solved,
            "total": res.total,
            "steps": len(res.steps),
            "max_chain": res.max_chain,
            "rule_counts": res.rule_counts,
            # 口径固定：基线快照无 trial_nodes_final，统一用 solver_nodes_final
            "solver_nodes_final": int(r.get("solver_nodes_final") or 0),
            "backtracks_final": int(r.get("backtracks_final") or 0),
        })

    statuses = [d["status"] for d in records]
    counts = {s: statuses.count(s) for s in ("SOLVED", "STUCK", "INVALID")}
    # 二值化：SOLVED=1，其余=0；判据要求 ρ ≤ -0.3（逻辑可解关卡应更省搜索节点）
    binary = [1.0 if d["status"] == "SOLVED" else 0.0 for d in records]
    nodes = [float(d["solver_nodes_final"]) for d in records]
    backtracks = [float(d["backtracks_final"]) for d in records]
    rho_nodes = spearman(binary, nodes)
    rho_backtracks = spearman(binary, backtracks)

    # 推理步数/链深与搜索节点的相关（SOLVED 子集，避免 STUCK 的 0 步干扰）
    solved = [d for d in records if d["status"] == "SOLVED"]
    rho_steps = spearman([float(d["steps"]) for d in solved], [float(d["solver_nodes_final"]) for d in solved]) if solved else None

    summary = {
        "source": args.input.name,
        "sample_count": len(records),
        "status_counts": counts,
        "solved_rate": round(counts["SOLVED"] / len(records), 4) if records else 0.0,
        "stuck_rate": round(counts["STUCK"] / len(records), 4) if records else 0.0,
        "correlations": {
            "solved_binary_vs_solver_nodes": rho_nodes,
            "solved_binary_vs_backtracks": rho_backtracks,
            "steps_vs_nodes_within_solved": rho_steps,
            "basis": "solver_nodes_final（基线快照无 trial_nodes_final）",
        },
        "criterion": "rho(solved_binary, solver_nodes) <= -0.3 视为规则有效",
        "verdict": (
            "规则有效" if rho_nodes is not None and rho_nodes <= -0.3
            else "规则未达判据，需检查规则实现或样本"
        ),
        "rule_usage": {
            rule: sum(d["rule_counts"].get(rule, 0) for d in records)
            for rule in ("R0_ADJACENCY_PROPAGATION", "R4_BIDIRECTIONAL", "R3_INTERVAL_DISTANCE", "R2_UNIQUE_POSITION", "R1_UNIQUE_CANDIDATE")
        },
        "steps_distribution": {
            "mean": round(statistics.fmean([d["steps"] for d in records]), 2) if records else 0,
            "median": statistics.median([d["steps"] for d in records]) if records else 0,
            "max": max((d["steps"] for d in records), default=0),
        },
    }

    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "logic_results.jsonl").write_text(
        "".join(json.dumps(d, ensure_ascii=False) + "\n" for d in records), encoding="utf-8"
    )
    (args.out / "logic_summary.json").write_text(
        json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    print(
        f"[logic] {len(records)} 关：SOLVED {counts['SOLVED']} / STUCK {counts['STUCK']} / "
        f"INVALID {counts['INVALID']}；ρ(solved,nodes)={rho_nodes}，判据={summary['verdict']}"
    )


if __name__ == "__main__":
    main()
