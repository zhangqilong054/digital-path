"""M1 基准快照逐种子对照。

用法：
    python experiments/tools/compare_baseline.py \
        --before experiments/baseline/M1-before-20261205.jsonl \
        --after  experiments/baseline/M1-after-20261205.jsonl \
        --report experiments/reports/M1-acceptance.json

只比较「必须一致」字段；过程指标在基准中为 null，不参与判定。
"""

import argparse
import json
from pathlib import Path

COMPARE_FIELDS = [
    "status",
    "clues",
    "solution",
    "keys",
    "lock",
    "difficulty",
    "solution_count",
    "solver_exhausted",
    "solver_nodes_final",
    "backtracks_final",
    "max_depth_final",
    "max_branching_final",
]


def load(path: Path) -> dict[int, dict]:
    rows = {}
    with path.open(encoding="utf-8") as f:
        for lineno, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            row = json.loads(line)
            seed = int(row["seed"])
            if seed in rows:
                raise ValueError(f"{path}:{lineno} 重复 seed {seed}")
            rows[seed] = row
    return rows


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--before", required=True, type=Path)
    ap.add_argument("--after", required=True, type=Path)
    ap.add_argument("--report", type=Path, default=None)
    args = ap.parse_args()

    before = load(args.before)
    after = load(args.after)
    missing = sorted(set(before) - set(after))
    extra = sorted(set(after) - set(before))
    mismatches = []
    for seed in sorted(set(before) & set(after)):
        for field in COMPARE_FIELDS:
            b, a = before[seed].get(field), after[seed].get(field)
            if b != a:
                mismatches.append({"seed": seed, "field": field, "before": b, "after": a})

    passed = not missing and not extra and not mismatches
    result = {
        "passed": passed,
        "before_count": len(before),
        "after_count": len(after),
        "missing_seeds": missing,
        "extra_seeds": extra,
        "mismatch_count": len(mismatches),
        "mismatches": mismatches[:50],
        "compare_fields": COMPARE_FIELDS,
        "before_file": str(args.before),
        "after_file": str(args.after),
    }
    print(
        f"M1 对照：基准 {len(before)} 行，改造后 {len(after)} 行，"
        f"缺失 {len(missing)}，多余 {len(extra)}，字段差异 {len(mismatches)}，"
        f"结论 {'PASS' if passed else 'FAIL'}"
    )
    if not passed:
        for item in mismatches[:10]:
            print(f"  seed={item['seed']} field={item['field']} before={item['before']!r} after={item['after']!r}")
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"报告已写入 {args.report}")
    raise SystemExit(0 if passed else 1)


if __name__ == "__main__":
    main()
