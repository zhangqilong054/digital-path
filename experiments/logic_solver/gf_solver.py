"""DFS 唯一解 / 搜索统计（Python 移植，零依赖）。

与 scripts/core/solver.gd 和 tools/difficulty.mjs 的 countSolutions 同口径：
  trial_nodes 只统计非线索格尝试次数，gf = trial_nodes / 空格数。
返回 dict：count / nodes / trial_nodes / solution / hit_budget / backtracks /
          max_depth / max_branching。
"""

from __future__ import annotations


def build_grid(w: int, h: int):
    n = w * h
    nb: list[list[int]] = [[] for _ in range(n)]
    adj = [False] * (n * n)
    for y in range(h):
        for x in range(w):
            c = y * w + x
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if dx == 0 and dy == 0:
                        continue
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h:
                        t = ny * w + nx
                        nb[c].append(t)
                        adj[c * n + t] = True
    return n, nb, adj


def count_solutions(clues, w: int = 10, h: int = 10, limit: int = 2,
                    budget: int = 300000) -> dict:
    n = w * h
    _, nb, adj = build_grid(w, h)
    clues = [int(v) for v in clues]

    num_of = [0] * n
    cell_of = [-1] * (n + 1)
    clue_cell = [-1] * (n + 1)
    occ = [0]
    for c in range(n):
        v = clues[c]
        if v:
            if v > n or cell_of[v] >= 0:
                return {
                    "count": 0, "nodes": 0, "trial_nodes": 0, "solution": None,
                    "hit_budget": False, "backtracks": 0, "max_depth": 0,
                    "max_branching": 0,
                }
            num_of[c] = v
            cell_of[v] = c
            clue_cell[v] = c
            occ[0] += 1

    cell_x = [c % w for c in range(n)]
    cell_y = [c // w for c in range(n)]

    later_clues: list[list[tuple[int, int]]] = [[] for _ in range(n + 2)]
    later_count = [0] * (n + 2)
    for k in range(n, 0, -1):
        later_count[k] = later_count[k + 1] + (1 if clue_cell[k] >= 0 else 0)
        if clue_cell[k] >= 0:
            later_clues[k] = [(clue_cell[k], k)] + later_clues[k + 1]
        else:
            later_clues[k] = later_clues[k + 1]

    seen = [0] * n
    queue = [0] * n
    stamp = [0]

    def feasible(k: int, c: int) -> bool:
        if num_of[c] != 0:
            return False
        if clues[c] != 0 and clues[c] != k:
            return False
        if k > 1:
            p = cell_of[k - 1]
            if p >= 0 and not adj[c * n + p]:
                return False
        if k < n:
            q = cell_of[k + 1]
            if q >= 0 and not adj[c * n + q]:
                return False
        ax, ay = cell_x[c], cell_y[c]
        for cj, j in later_clues[k]:
            if max(abs(ax - cell_x[cj]), abs(ay - cell_y[cj])) > j - k:
                return False
        return True

    def connected_after(c: int, k: int) -> bool:
        stamp[0] += 1
        s = stamp[0]
        head = 0
        tail = 0
        cnt = 0
        seen[c] = s
        queue[tail] = c
        tail += 1
        cnt += 1
        while head < tail:
            u = queue[head]
            head += 1
            for t in nb[u]:
                if (num_of[t] == 0 or num_of[t] > k) and seen[t] != s:
                    seen[t] = s
                    queue[tail] = t
                    tail += 1
                    cnt += 1
        need = 1 + (n - occ[0]) + max(0, later_count[k + 1])
        return cnt == need

    state = {
        "count": 0, "nodes": 0, "stop": False, "solution": None,
        "backtracks": 0, "max_depth": 0, "max_branching": 0,
    }
    all_cells = list(range(n))

    def dfs(k: int) -> bool:
        while k <= n and cell_of[k] >= 0:
            k += 1
        if state["stop"]:
            return True
        if k > n:
            state["count"] += 1
            if state["solution"] is None:
                state["solution"] = list(num_of)
            if state["count"] >= limit:
                state["stop"] = True
            return True
        state["nodes"] += 1
        if state["nodes"] > budget:
            state["stop"] = True
            return True
        if k > state["max_depth"]:
            state["max_depth"] = k
        cands = all_cells if k == 1 else nb[cell_of[k - 1]]
        placed = 0
        for c in cands:
            if not feasible(k, c):
                continue
            num_of[c] = k
            cell_of[k] = c
            occ[0] += 1
            placed += 1
            if placed > state["max_branching"]:
                state["max_branching"] = placed
            found = connected_after(c, k) and dfs(k + 1)
            num_of[c] = 0
            cell_of[k] = -1
            occ[0] -= 1
            if not found:
                state["backtracks"] += 1
            if state["stop"]:
                return True
        return False

    dfs(1)
    return {
        "count": state["count"],
        "nodes": state["nodes"],
        "trial_nodes": state["nodes"],
        "solution": state["solution"],
        "hit_budget": state["stop"] and state["count"] < limit,
        "backtracks": state["backtracks"],
        "max_depth": state["max_depth"],
        "max_branching": state["max_branching"],
    }
