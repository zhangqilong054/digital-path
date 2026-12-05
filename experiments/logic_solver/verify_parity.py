"""Node golden 与 Python 难度模型的一致性回归（不依赖 ortools）。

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


def close(a: float, b: float) -> bool:
    return abs(float(a) - float(b)) <= TOL


def main() -> int:
    if not GOLDEN.exists():
        print(f"缺少 {GOLDEN}，请先运行 node tools/difficulty.mjs --golden ...")
        return 2
    golden = json.loads(GOLDEN.read_text(encoding="utf-8"))
    model = load_model()
    failures = 0
    for case in golden["cases"]:
        w, h = case["width"], case["height"]
        feats = compute_features(case["clues"], w, h, model=model)
        scored = score_features(feats, model)
        exp = case["expected"]
        ef = exp["difficulty_features"]
        checks = [
            ("gf", feats["gf"], ef["gf"]),
            ("log_gf", feats["log_gf"], ef["log_gf"]),
            ("stuck_ratio", feats["stuck_ratio"], ef["stuck_ratio"]),
            ("score", scored["score"], exp["difficulty_score"]),
        ]
        for name, got, want in checks:
            if not close(got, want):
                failures += 1
                print(f"✗ {case['id']} {name}: Python={got!r} Node={want!r}")
        if scored["tier"] != exp["difficulty"]:
            failures += 1
            print(f"✗ {case['id']} tier: Python={scored['tier']} Node={exp['difficulty']}")
        if feats["logic_status"] != ef["logic_status"]:
            failures += 1
            print(f"✗ {case['id']} logic_status: Python={feats['logic_status']} Node={ef['logic_status']}")
        if int(feats["logic_solved"]) != int(ef["logic_solved"]):
            failures += 1
            print(f"✗ {case['id']} logic_solved: Python={feats['logic_solved']} Node={ef['logic_solved']}")
        if int(feats["logic_steps"]) != int(ef["logic_steps"]):
            failures += 1
            print(f"✗ {case['id']} logic_steps: Python={feats['logic_steps']} Node={ef['logic_steps']}")
        for kind in ("identity", "rot180", "flip_h", "flip_v"):
            pg = feats["gf_by_transform"].get(kind)
            ng = (ef.get("gf_by_transform") or {}).get(kind)
            if pg is None or ng is None:
                if pg is not ng:
                    failures += 1
                    print(f"✗ {case['id']} gf[{kind}]: Python={pg} Node={ng}")
            elif not close(pg, ng):
                failures += 1
                print(f"✗ {case['id']} gf[{kind}]: Python={pg} Node={ng}")
    total = len(golden["cases"])
    print(f"[parity] {total} 关，失败 {failures} 项（容差 {TOL}）")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
