#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
number-path 离线关卡生成器（OR-Tools CP-SAT 版）

与 tools/gen-levels.mjs 的区别：
  - 挖空阶段用 CP-SAT 判定唯一解，带冲突学习 / 非时序回退 / 重启，
    低线索密度时比手写 DFS 更不容易爆炸。
  - 判定方式：已知解 S 仍然满足题面，只需证明「不存在任何与 S 不同的解」。
    模型加 AddBoolOr(d_k) + d_k => p[k] != S[k]，INFEASIBLE 即唯一。
  - UNKNOWN（超时）一律保守视为不唯一，保留该线索，绝不产出未验证关卡。
  - 挖空/补线索时按解路相邻关系打分：优先拆散连续线索，避免把路径直接送给玩家。

用法（在 .workbuddy/venv-cpsat 环境里）：
  .workbuddy/venv-cpsat/Scripts/python.exe tools/gen-levels-cpsat.py --per 1
  .workbuddy/venv-cpsat/Scripts/python.exe tools/gen-levels-cpsat.py --seed 77123 --per 8 \
      --target-clues 44 --time-limit 2.0 --out assets/resources/data/levels-cpsat.json

产出格式与 levels.json 完全一致，可直接交给 node tools/gen-levels.mjs --validate 交叉校验。
difficulty 不再按构造偏移硬编码，而是由 experiments/logic_solver/difficulty_model.py
按 data/difficulty-model.json 统一计算，与运行时 / Node 评价器同口径。
"""

import argparse
import json
import random
import sys
import time
from pathlib import Path

try:
    from ortools.sat.python import cp_model
except ImportError:
    sys.exit("缺少 ortools。请先在虚拟环境中安装：pip install ortools")

HERE = Path(__file__).resolve().parent
DEFAULT_OUT = HERE.parent / "assets" / "resources" / "data" / "levels-cpsat.json"

# 与运行时 / Node 共用同一难度模型。
sys.path.insert(0, str(HERE.parent / "experiments" / "logic_solver"))
try:
    from difficulty_model import evaluate_level as evaluate_difficulty
except Exception as exc:  # pragma: no cover - 环境缺文件时给出明确提示
    sys.exit(f"无法加载难度模型：{exc}")


def build_grid(w, h):
    n = w * h
    nb = [[] for _ in range(n)]
    for y in range(h):
        for x in range(w):
            c = y * w + x
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if dx == 0 and dy == 0:
                        continue
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h:
                        nb[c].append(ny * w + nx)
    pairs = sorted(
        (a, b) for a in range(n) for b in nb[a]
    )
    return n, nb, pairs


def random_path(n, nb, rng, budget=400000):
    """Warnsdorff 启发式生成八方向哈密顿路径。"""
    vis = [False] * n
    path = [0] * n
    left = [budget]

    def deg(c):
        return sum(1 for t in nb[c] if not vis[t])

    def dfs(dep, cur):
        if dep == n:
            return True
        cands = sorted((deg(t), rng.random(), t) for t in nb[cur] if not vis[t])
        for _, _, t in cands:
            left[0] -= 1
            if left[0] < 0:
                return False
            vis[t] = True
            path[dep] = t
            if dfs(dep + 1, t):
                return True
            vis[t] = False
        return False

    start = rng.randrange(n)
    vis[start] = True
    path[0] = start
    return path if dfs(1, start) else None


def path_neighbors(path):
    """返回每格在解路上的前驱/后继，用于衡量线索是否连续扎堆。"""
    n = len(path)
    prev = [-1] * n
    nxt = [-1] * n
    for k, c in enumerate(path):
        if k > 0:
            prev[c] = path[k - 1]
        if k < n - 1:
            nxt[c] = path[k + 1]
    return prev, nxt


def adj_penalty(c, clues, prev, nxt):
    """该线索在解路上有几个相邻线索：2=夹在中间，0=孤立。"""
    return (1 if prev[c] >= 0 and clues[prev[c]] else 0) + (
        1 if nxt[c] >= 0 and clues[nxt[c]] else 0
    )


def adjacent_clue_pairs(clues, path):
    """解路上连续两个格都是线索的对数：越低越需要玩家自己推。"""
    return sum(1 for k in range(1, len(path)) if clues[path[k - 1]] and clues[path[k]])


def refine(clues, by_cell, path, checker, rng, max_rounds=60):
    """局部搜索：把扎堆的线索搬到解路上不与线索相邻的空位。

    每次搬迁都经 CP-SAT 确认仍然唯一，且必须降低连续线索对数；
    线索总数不变，绝不产出未验证的题面。
    """
    n = len(path)
    prev, nxt = path_neighbors(path)
    cur = adjacent_clue_pairs(clues, path)
    keep = path[0]
    swaps = 0
    for _ in range(max_rounds):
        donors = [c for c in range(n)
                  if clues[c] and c != keep and adj_penalty(c, clues, prev, nxt) > 0]
        if not donors:
            break
        rng.shuffle(donors)
        moved = False
        for c in donors[:12]:
            saved = clues[c]
            clues[c] = 0
            targets = [d for d in range(n)
                       if not clues[d] and d != keep
                       and adj_penalty(d, clues, prev, nxt) == 0]
            rng.shuffle(targets)
            for d in targets[:24]:
                clues[d] = by_cell[d]
                unique, _, _ = checker.unique(clues, by_cell)
                if unique:
                    new = adjacent_clue_pairs(clues, path)
                    if new < cur:
                        cur = new
                        swaps += 1
                        moved = True
                        break
                clues[d] = 0
            if moved:
                break
            clues[c] = saved
        if not moved:
            break
    return clues, swaps


class UniqueChecker:
    """判定题面是否恰有唯一解（相对已知解 S）。"""

    def __init__(self, n, pairs, time_limit, workers=1):
        self.n = n
        self.pairs = pairs
        self.time_limit = time_limit
        self.workers = workers
        self.calls = 0
        self.seconds = 0.0
        self.unknown = 0

    def unique(self, clues, solution):
        n = self.n
        sol_pos = [0] * n
        for c, v in enumerate(solution):
            if v:
                sol_pos[v - 1] = c

        model = cp_model.CpModel()
        p = [model.NewIntVar(0, n - 1, f"p{k}") for k in range(n)]
        model.AddAllDifferent(p)

        fixed = [False] * n
        for c, v in enumerate(clues):
            if v:
                model.Add(p[v - 1] == c)
                fixed[v - 1] = True

        for k in range(n - 1):
            model.AddAllowedAssignments([p[k], p[k + 1]], self.pairs)

        # 至少有一个非线索数字偏离已知解 → 才是「第二个解」
        diff = []
        for k in range(n):
            if fixed[k]:
                continue
            b = model.NewBoolVar(f"d{k}")
            model.Add(p[k] != sol_pos[k]).OnlyEnforceIf(b)
            diff.append(b)
        if not diff:
            return True, 0.0, "all-fixed"

        model.AddBoolOr(diff)

        solver = cp_model.CpSolver()
        solver.parameters.max_time_in_seconds = self.time_limit
        solver.parameters.num_search_workers = self.workers
        t0 = time.perf_counter()
        status = solver.Solve(model)
        wall = time.perf_counter() - t0
        self.calls += 1
        self.seconds += wall
        if status == cp_model.UNKNOWN:
            self.unknown += 1
        return status == cp_model.INFEASIBLE, wall, solver.StatusName(status)


def densify(w, n, clues, path, target, rng):
    """加回到 target 条：空间上分散，且尽量避免在解路上形成连续线索。"""
    pos = [0] * n
    for k, c in enumerate(path):
        pos[c] = k + 1
    prev, nxt = path_neighbors(path)
    count = sum(1 for v in clues if v)

    def cheb(a, b):
        return max(abs(a % w - b % w), abs(a // w - b // w))

    while count < target:
        best, best_score = -1, -1e9
        for c in range(n):
            if clues[c]:
                continue
            dmin = min((cheb(c, x) for x in range(n) if clues[x]), default=0)
            # 连续线索会直接把路径送给玩家，权重高于空间距离
            score = dmin - 2.5 * adj_penalty(c, clues, prev, nxt) + rng.random() * 0.5
            if score > best_score:
                best, best_score = c, score
        if best < 0:
            break
        clues[best] = pos[best]
        count += 1
    return clues


def carve(n, path, by_cell, checker, rng, floor, passes, max_attempts):
    """挖空：优先挖掉解路上夹在其他线索之间的格子，CP-SAT 证明唯一才保留。"""
    clues = list(by_cell)  # 格索引 → 数字
    keep = path[0]  # path[k] = 数字 k+1 所在格
    prev, nxt = path_neighbors(path)
    attempts = 0
    for _ in range(passes):
        changed = False
        # 每轮重算：优先拆散连续线索，而不是纯随机挖
        order = [c for c in range(n) if c != keep and clues[c]]
        order.sort(key=lambda c: -(adj_penalty(c, clues, prev, nxt) + rng.random() * 0.75))
        for c in order:
            if sum(1 for v in clues if v) <= floor:
                return clues, attempts
            saved = clues[c]
            clues[c] = 0
            unique, _, _ = checker.unique(clues, by_cell)
            attempts += 1
            if unique:
                changed = True
            else:
                clues[c] = saved
            if attempts >= max_attempts:
                return clues, attempts
        if not changed:
            break
    return clues, attempts


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--w", type=int, default=10)
    ap.add_argument("--h", type=int, default=10)
    ap.add_argument("--seed", type=int, default=77123)
    ap.add_argument("--per", type=int, default=8, help="每档难度关卡数")
    ap.add_argument("--target-clues", type=int, default=44, help="挖空下限")
    ap.add_argument("--time-limit", type=float, default=2.0, help="单次 CP-SAT 秒数上限")
    ap.add_argument("--workers", type=int, default=1)
    ap.add_argument("--passes", type=int, default=2)
    ap.add_argument("--max-attempts", type=int, default=400)
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    args = ap.parse_args()

    n, nb, pairs = build_grid(args.w, args.h)
    checker = UniqueChecker(n, pairs, args.time_limit, args.workers)
    rng = random.Random(args.seed)
    levels = []
    stats = []
    t0 = time.perf_counter()

    for diff, label, offset in ((1, "e", 8), (2, "m", 4), (3, "h", 0)):
        picked = []
        for i in range(args.per):
            path = None
            for _ in range(40):
                path = random_path(n, nb, rng)
                if path:
                    break
            if not path:
                print(f"警告：难度 {diff} 第 {i+1} 关找不到哈密顿路径", file=sys.stderr)
                continue
            by_cell = [0] * n
            for k, c in enumerate(path):
                by_cell[c] = k + 1
            clues, attempts = carve(
                n, path, by_cell, checker, rng, args.target_clues, args.passes, args.max_attempts
            )
            minimal = sum(1 for v in clues if v)
            target = min(n, minimal + offset)
            if target > minimal:
                clues = densify(args.w, n, clues, path, target, rng)
            clues, swaps = refine(clues, by_cell, path, checker, rng)
            count = sum(1 for v in clues if v)
            adj = adjacent_clue_pairs(clues, path)
            evaluated = evaluate_difficulty(clues, args.w, args.h)
            lv = {
                "id": f"np-{args.w}x{args.h}-{label}{i+1:02d}",
                "difficulty": evaluated["difficulty"],
                "difficulty_score": evaluated["difficulty_score"],
                "difficulty_model": evaluated["difficulty_model"],
                "clues": clues,
                "solution": by_cell,
            }
            picked.append((adj, count, lv))
            stats.append((lv["id"], count, adj, attempts))
            print(
                f"  {lv['id']}  线索 {count}（极小 {minimal}）  连续线索对 {adj}  "
                f"搬迁 {swaps} 次  判定 {attempts} 次  → 难度 {lv['difficulty']}",
                flush=True,
            )

        # 连续线索对越少越难：同档内从难到易排列
        picked.sort(key=lambda x: (x[0], x[1]))
        levels.extend(x[2] for x in picked)

    data = {
        "version": 1,
        "grid": {"w": args.w, "h": args.h},
        "generator": "tools/gen-levels-cpsat.py",
        "seed": args.seed,
        "levels": levels,
    }
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    elapsed = time.perf_counter() - t0
    counts = [s[1] for s in stats]
    dist = {1: 0, 2: 0, 3: 0}
    for lv in levels:
        dist[lv["difficulty"]] += 1
    print(f"\n共 {len(levels)} 关，难度分布 {dist}，用时 {elapsed:.1f}s")
    if counts:
        print(f"线索数：最少 {min(counts)}，中位 {sorted(counts)[len(counts)//2]}，最多 {max(counts)}")
        adjs = [s[2] for s in stats]
        print(f"解路连续线索对：最少 {min(adjs)}，中位 {sorted(adjs)[len(adjs)//2]}，最多 {max(adjs)}")
    print(
        f"CP-SAT 判定 {checker.calls} 次，累计 {checker.seconds:.1f}s，"
        f"超时未知 {checker.unknown} 次（一律保守保留线索）"
    )
    print(f"已写入 {args.out}")


if __name__ == "__main__":
    main()
