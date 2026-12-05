"""实验数据加载与 fail-fast 校验（仅用标准库）。"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any


def load_manifest(path: Path) -> dict[str, Any]:
    return json.loads(Path(path).read_text(encoding="utf-8"))


def load_records(path: Path) -> list[dict[str, Any]]:
    rows = []
    with Path(path).open(encoding="utf-8") as f:
        for lineno, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            row = json.loads(line)
            row["_lineno"] = lineno
            rows.append(row)
    return rows


def _is_int(v: Any) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def validate(records: list[dict[str, Any]], manifest: dict[str, Any]) -> list[str]:
    """返回问题列表；空列表表示全部通过。口径对齐 levels.gd:_check_level。"""
    issues: list[str] = []
    w, h = manifest["grid"]
    n = int(w) * int(h)
    seen: set[int] = set()
    for r in records:
        where = f"line {r.get('_lineno', '?')} seed={r.get('seed')}"
        if int(r.get("schema_version", -1)) != 1:
            issues.append(f"{where}: schema_version != 1")
            continue
        seed = r.get("seed")
        if not _is_int(seed):
            issues.append(f"{where}: seed 非整数")
            continue
        if seed in seen:
            issues.append(f"{where}: seed 重复")
        seen.add(seed)
        if str(r.get("level_id")) != f"{manifest['experiment_id']}_{seed}":
            issues.append(f"{where}: level_id 与 seed 派生规则不符")
        if r.get("status") not in ("success", "failed"):
            issues.append(f"{where}: status 非法")
        if r.get("status") == "failed":
            if not r.get("failure_reason"):
                issues.append(f"{where}: 失败行缺少 failure_reason")
            continue

        clues, solution = r.get("clues"), r.get("solution")
        if not isinstance(clues, list) or len(clues) != n:
            issues.append(f"{where}: clues 长度不是 {n}")
            continue
        if not isinstance(solution, list) or len(solution) != n:
            issues.append(f"{where}: solution 长度不是 {n}")
            continue
        if not all(_is_int(v) for v in clues + solution):
            issues.append(f"{where}: 数组含非整数")
            continue
        if sorted(solution) != list(range(1, n + 1)):
            issues.append(f"{where}: solution 不是 1..{n} 的排列")
            continue
        pos = [0] * (n + 1)
        for c, k in enumerate(solution):
            pos[k] = c
        for k in range(1, n):
            a, b = pos[k], pos[k + 1]
            if max(abs(a % w - b % w), abs(a // w - b // w)) != 1:
                issues.append(f"{where}: solution 路径断裂 {k}->{k+1}")
                break
        for c, k in enumerate(clues):
            if k < 0 or k > n:
                issues.append(f"{where}: clues[{c}] 越界")
                break
            if k and k != solution[c]:
                issues.append(f"{where}: clues[{c}] 与 solution 不符")
                break
        if clues[pos[1]] != 1:
            issues.append(f"{where}: 违反「1 必须是线索」")
        if int(r.get("clue_count", -1)) != sum(1 for v in clues if v):
            issues.append(f"{where}: clue_count 与 clues 不符")

        keys, lock = r.get("keys"), r.get("lock")
        if not isinstance(keys, list) or len(keys) != 3 or not all(_is_int(c) for c in keys):
            issues.append(f"{where}: keys 非法")
        elif len(set(keys)) != 3:
            issues.append(f"{where}: keys 重复")
        elif not _is_int(lock) or lock in keys:
            issues.append(f"{where}: lock 非法或与钥匙重复")
        else:
            cells = keys + [lock]
            if not all(0 <= c < n and clues[c] == 0 for c in cells):
                issues.append(f"{where}: 钥匙/锁必须落在空格")
            elif any(solution[c] >= solution[lock] for c in keys):
                issues.append(f"{where}: 钥匙解序不早于锁")

        if bool(r.get("solver_exhausted")) or int(r.get("solution_count", -1)) != 1 or not r.get("valid"):
            issues.append(f"{where}: 未证明唯一解或 valid=false")
    return issues
