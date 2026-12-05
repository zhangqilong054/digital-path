"""统一难度模型（Python 移植）。

与 scripts/core/difficulty.gd、tools/difficulty.mjs 共享 data/difficulty-model.json：
  gf        四个对称变换下 trial_nodes / 空格数 的中位数，再 log1p
  logic     LogicSolver 的 stuck_ratio = stuck_remaining / n
  score     w_gf * z(log_gf) + w_logic * z(stuck_ratio)
  tier      按配置阈值切 1/2/3；预算耗尽（censored）一律 3
"""

from __future__ import annotations

import json
import math
from pathlib import Path

from gf_solver import count_solutions
from solver import LogicSolver

TRANSFORMS = ("identity", "rot180", "flip_h", "flip_v")
MODEL_VERSION = "difficulty-v1"
DEFAULT_MODEL_PATH = Path(__file__).resolve().parents[2] / "data" / "difficulty-model.json"


def load_model(path: Path | str | None = None) -> dict:
    p = Path(path) if path else DEFAULT_MODEL_PATH
    model = json.loads(p.read_text(encoding="utf-8"))
    if model.get("version") != MODEL_VERSION:
        raise ValueError(f"难度模型版本不匹配：{model.get('version')}（期望 {MODEL_VERSION}）")
    return model


def transform_clues(clues: list[int], w: int, h: int, kind: str) -> list[int]:
    out = [0] * (w * h)
    for y in range(h):
        for x in range(w):
            src = y * w + x
            if kind == "rot180":
                src = (h - 1 - y) * w + (w - 1 - x)
            elif kind == "flip_h":
                src = y * w + (w - 1 - x)
            elif kind == "flip_v":
                src = (h - 1 - y) * w + x
            out[y * w + x] = int(clues[src] or 0)
    return out


def _median(values: list[float]) -> float:
    if not values:
        return 0.0
    s = sorted(values)
    m = len(s) // 2
    return s[m] if len(s) % 2 else (s[m - 1] + s[m]) / 2


def compute_features(clues, w: int = 10, h: int = 10, grid=None, model: dict | None = None) -> dict:
    m = model or load_model()
    n = w * h
    solver = m.get("solver", {})
    limit = int(solver.get("limit", 1))
    budget = int(solver.get("budget", 200000))

    blanks = sum(1 for c in range(n) if not int(clues[c] or 0))
    gf_by: dict[str, float | None] = {}
    gf_values: list[float] = []
    censored = False
    for kind in TRANSFORMS:
        t = transform_clues(clues, w, h, kind)
        res = count_solutions(t, w, h, limit=limit, budget=budget)
        if res["hit_budget"] or res["count"] < 1:
            censored = True
            gf_by[kind] = None
            continue
        gf = res["trial_nodes"] / max(1, blanks)
        gf_by[kind] = gf
        gf_values.append(gf)

    gf = _median(gf_values) if gf_values else float(max(1, blanks))
    logic = LogicSolver(clues, w=w, h=h).solve(max_passes=int(solver.get("logic_max_passes", 60)))
    stuck_ratio = (n - logic.solved) / max(1, n)
    return {
        "gf": gf,
        "log_gf": math.log1p(gf),
        "gf_by_transform": gf_by,
        "logic_status": logic.status,
        "logic_solved": logic.solved,
        "logic_total": logic.total,
        "logic_steps": len(logic.steps),
        "logic_max_chain": logic.max_chain,
        "logic_rule_counts": logic.rule_counts,
        "stuck_ratio": stuck_ratio,
        "censored": censored,
        "model": m.get("version", MODEL_VERSION),
    }


def _z(value: float, norm: dict) -> float:
    std = float(norm.get("std", 0.0))
    return (value - float(norm.get("mean", 0.0))) / std if std > 0 else 0.0


def score_features(feats: dict, model: dict | None = None) -> dict:
    m = model or load_model()
    if feats.get("censored"):
        return {"score": 999.0, "tier": 3}
    norm = m.get("normalization", {})
    weights = m.get("weights", {})
    thresholds = m.get("thresholds", {})
    score = (
        float(weights.get("log_gf", 0.7)) * _z(feats["log_gf"], norm.get("log_gf", {}))
        + float(weights.get("stuck_ratio", 0.3)) * _z(feats["stuck_ratio"], norm.get("stuck_ratio", {}))
    )
    t1 = float(thresholds.get("tier1_max", 0.0))
    t3 = float(thresholds.get("tier3_min", 0.0))
    tier = 1
    if score >= t3:
        tier = 3
    elif score >= t1:
        tier = 2
    return {"score": score, "tier": tier}


def evaluate_level(clues, w: int = 10, h: int = 10, grid=None, model: dict | None = None) -> dict:
    m = model or load_model()
    feats = compute_features(clues, w, h, grid, m)
    scored = score_features(feats, m)
    return {
        "difficulty": scored["tier"],
        "difficulty_score": scored["score"],
        "difficulty_model": m.get("version", MODEL_VERSION),
        "difficulty_features": feats,
    }
