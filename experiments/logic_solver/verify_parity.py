"""Node golden 与 Python 难度模型的一致性回归（不依赖 ortools）。

覆盖两类样本：
  cases           普通关卡（含与 GDScript 共享的 6 关）
  boundary_cases  口径边界样本：紧预算 censored 判定、缺线索 1 时的搜索起点

用法：
    python experiments/logic_solver/verify_parity.py
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

from difficulty_model import compute_features, load_model, score_features

ROOT = Path(__file__).resolve().parents[2]
GOLDEN = ROOT / "tools" / "difficulty_golden.json"
TOL = 1e-6
TRANSFORMS = ("identity", "rot180", "flip_h", "flip_v")


def close(a: float, b: float) -> bool:
    return abs(float(a) - float(b)) <= TOL


def with_solver(model: dict, solver: dict) -> dict:
    """按案例的 solver 覆盖生成一份模型副本（不改磁盘配置）。"""
    merged = dict(model)
    merged["solver"] = {**model.get("solver", {}), **solver}
    return merged


def check_case(case: dict, model: dict) -> int:
    failures = 0
    cid = case["id"]
    w, h = case["width"], case["height"]
    feats = compute_features(case["clues"], w, h, model=model)
    scored = score_features(feats, model)
    exp = case["expected"]
    ef = exp["difficulty_features"]

    def fail(what: str, got, want) -> None:
        nonlocal failures
        failures += 1
        print(f"✗ {cid} {what}: Python={got!r} Node={want!r}")

    for name, got, want in (
        ("gf", feats["gf"], ef["gf"]),
        ("log_gf", feats["log_gf"], ef["log_gf"]),
        ("stuck_ratio", feats["stuck_ratio"], ef["stuck_ratio"]),
        ("score", scored["score"], exp["difficulty_score"]),
    ):
        if not close(got, want):
            fail(name, got, want)
    if scored["tier"] != exp["difficulty"]:
        fail("tier", scored["tier"], exp["difficulty"])
    if bool(feats["censored"]) != bool(ef["censored"]):
        fail("censored", feats["censored"], ef["censored"])
    if feats["logic_status"] != ef["logic_status"]:
        fail("logic_status", feats["logic_status"], ef["logic_status"])
    if int(feats["logic_solved"]) != int(ef["logic_solved"]):
        fail("logic_solved", feats["logic_solved"], ef["logic_solved"])
    if int(feats["logic_steps"]) != int(ef["logic_steps"]):
        fail("logic_steps", feats["logic_steps"], ef["logic_steps"])
    for kind in TRANSFORMS:
        pg = feats["gf_by_transform"].get(kind)
        ng = (ef.get("gf_by_transform") or {}).get(kind)
        if pg is None or ng is None:
            if pg is not ng:
                fail(f"gf[{kind}]", pg, ng)
        elif not close(pg, ng):
            fail(f"gf[{kind}]", pg, ng)
    return failures


def main() -> int:
    if not GOLDEN.exists():
        print(f"缺少 {GOLDEN}，请先运行 node tools/difficulty.mjs --golden ... --boundary")
        return 2
    golden = json.loads(GOLDEN.read_text(encoding="utf-8"))
    model = load_model()
    failures = 0

    for case in golden["cases"]:
        failures += check_case(case, model)
    for case in golden.get("boundary_cases", []):
        failures += check_case(case, with_solver(model, case.get("solver") or {}))

    normal = len(golden["cases"])
    boundary = len(golden.get("boundary_cases", []))
    print(f"[parity] {normal} 关 + {boundary} 条边界样本，失败 {failures} 项（容差 {TOL}）")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
