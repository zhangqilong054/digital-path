# -*- coding: utf-8 -*-
"""用 CP-SAT 独立验证关卡解数（与 JS 求解器无共享逻辑）。"""
import json
import sys
from pathlib import Path
from ortools.sat.python import cp_model


def build_pairs(w, h):
    n = w * h
    pairs = []
    for y in range(h):
        for x in range(w):
            c = y * w + x
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if dx == 0 and dy == 0:
                        continue
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h:
                        pairs.append((c, ny * w + nx))
    return n, pairs


def solve_n(file, max_levels=None):
    """返回失败关卡数；0 表示全部唯一。CI 依赖这个退出码。"""
    d = json.loads(Path(file).read_text(encoding='utf-8'))
    w, h = d['grid']['w'], d['grid']['h']
    n, pairs = build_pairs(w, h)
    levels = d['levels'][:max_levels] if max_levels else d['levels']
    bad = 0
    for lv in levels:
        clues = lv['clues']
        model = cp_model.CpModel()
        p = [model.NewIntVar(0, n - 1, f'p{k}') for k in range(n)]
        model.AddAllDifferent(p)
        for c, v in enumerate(clues):
            if v:
                model.Add(p[v - 1] == c)
        for k in range(n - 1):
            model.AddAllowedAssignments([p[k], p[k + 1]], pairs)
        solver = cp_model.CpSolver()
        solver.parameters.max_time_in_seconds = 10
        solver.parameters.num_search_workers = 1
        s1 = solver.Solve(model)
        if s1 == cp_model.INFEASIBLE:
            print(f'{lv["id"]}: 0 解')
            bad += 1
            continue
        first = [solver.Value(p[k]) for k in range(n)]
        # 排除第一个解，问有没有第二个（用显式 BoolVar 表达 !=）
        nogood = []
        for k in range(n):
            b = model.NewBoolVar(f'ng{k}')
            model.Add(p[k] == first[k]).OnlyEnforceIf(b.Not())
            model.Add(p[k] != first[k]).OnlyEnforceIf(b)
            nogood.append(b)
        model.AddBoolOr(nogood)
        s2 = solver.Solve(model)
        if s2 == cp_model.INFEASIBLE:
            print(f'{lv["id"]}: 唯一')
        else:
            print(f'{lv["id"]}: 多解/未知({solver.StatusName(s2)})')
            bad += 1
    print(f'\nCP-SAT 独立校验：{len(levels)} 关，唯一 {len(levels) - bad}，失败 {bad}')
    return bad


if __name__ == '__main__':
    _bad = solve_n(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else None)
    sys.exit(1 if _bad else 0)
