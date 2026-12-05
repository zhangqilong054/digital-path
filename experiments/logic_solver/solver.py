"""类人逻辑求解器原型（P1，仅标准库，只读分析）。

按固定优先级执行四条规则，不使用 DFS 猜测/回溯：
  R1 唯一候选   —— 数字 k 只剩一个合法格子
  R2 唯一位置   —— 格子 c 只能放数字 k
  R3 区间距离   —— 两已知数字之间必须放得下中间数字（切比雪夫距离）
  R4 双向推理   —— 同时用前后已知数字约束中间数字的候选格

三态：SOLVED / STUCK / INVALID。STUCK 只代表规则能力不足，不代表关卡无解。
每条推理写入日志，供难度评价使用。
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any


@dataclass
class Step:
    step: int
    rule: str
    target: int
    removed: int
    remaining: int
    reason: str


@dataclass
class Result:
    status: str
    steps: list[Step] = field(default_factory=list)
    solved: int = 0
    total: int = 0
    max_chain: int = 0

    @property
    def rule_counts(self) -> dict[str, int]:
        out: dict[str, int] = {}
        for s in self.steps:
            out[s.rule] = out.get(s.rule, 0) + 1
        return out


class LogicSolver:
    def __init__(self, clues: list[int], w: int = 10, h: int = 10):
        self.w, self.h = w, h
        self.n = w * h
        self.clues = list(clues)
        self.fixed = {c: k for c, k in enumerate(clues) if k}
        self.neighbors = self._build_neighbors()
        # 数字 -> 候选格集合；格子 -> 候选数字集合
        self.cell_of: dict[int, int] = {k: c for c, k in self.fixed.items()}  # k -> c
        self.num_of: dict[int, int] = {c: k for k, c in self.cell_of.items()}  # c -> k
        self.cand_num: dict[int, set[int]] = {k: set() for k in range(1, self.n + 1)}
        self.cand_cell: dict[int, set[int]] = {c: set() for c in range(self.n)}
        self._init_candidates()
        self.steps: list[Step] = []
        self.chain: dict[int, int] = {k: 0 for k in range(1, self.n + 1)}

    def _build_neighbors(self) -> list[set[int]]:
        nb: list[set[int]] = [set() for _ in range(self.n)]
        for y in range(self.h):
            for x in range(self.w):
                c = y * self.w + x
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        if dy == 0 and dx == 0:
                            continue
                        nx, ny = x + dx, y + dy
                        if 0 <= nx < self.w and 0 <= ny < self.h:
                            nb[c].add(ny * self.w + nx)
        return nb

    def _cheb(self, a: int, b: int) -> int:
        return max(abs(a % self.w - b % self.w), abs(a // self.w - b // self.w))

    def _init_candidates(self) -> None:
        occupied_cells = set(self.num_of)
        used_nums = set(self.cell_of)
        for k in range(1, self.n + 1):
            if k in used_nums:
                self.cand_num[k] = {self.cell_of[k]}
            else:
                self.cand_num[k] = set(range(self.n)) - occupied_cells
        for c in range(self.n):
            if c in self.num_of:
                self.cand_cell[c] = {self.num_of[c]}
            else:
                self.cand_cell[c] = set(range(1, self.n + 1)) - used_nums

    def _log(self, rule: str, k: int, removed: int, reason: str) -> None:
        self.steps.append(Step(
            step=len(self.steps) + 1, rule=rule, target=k,
            removed=removed, remaining=len(self.cand_num[k]), reason=reason,
        ))

    def _assign(self, k: int, c: int, rule: str, reason: str) -> bool:
        """把数字 k 固定在格 c；成功返回 True，矛盾返回 False。"""
        before = len(self.cand_num[k])
        if c not in self.cand_num[k]:
            return False
        if k in self.cell_of:
            return False
        if c in self.num_of:
            return False
        self.cell_of[k] = c
        self.num_of[c] = k
        self.cand_num[k] = {c}
        self.cand_cell[c] = {k}
        # 从其他数字候选中移除该格，从其他格子候选中移除该数字
        for other in range(1, self.n + 1):
            if other != k:
                self.cand_num[other].discard(c)
        for cell in range(self.n):
            if cell != c:
                self.cand_cell[cell].discard(k)
        # 推理链深度：取相关数字的最大链 +1
        self.chain[k] = max(
            (self.chain[j] for j in range(1, self.n + 1) if j in self.cell_of and self._cheb(self.cell_of[j], c) <= abs(j - k)),
            default=0,
        ) + 1
        self._log(rule, k, before - 1, reason)
        return True

    def _r1_unique_candidate(self) -> bool:
        changed = False
        for k in range(1, self.n + 1):
            if k in self.cell_of:
                continue
            if len(self.cand_num[k]) == 1:
                c = next(iter(self.cand_num[k]))
                if self._assign(k, c, "R1_UNIQUE_CANDIDATE", "single_remaining_cell"):
                    changed = True
        return changed

    def _r2_unique_position(self) -> bool:
        changed = False
        for c in range(self.n):
            if c in self.num_of:
                continue
            if len(self.cand_cell[c]) == 1:
                k = next(iter(self.cand_cell[c]))
                if k not in self.cell_of and self._assign(k, c, "R2_UNIQUE_POSITION", "single_remaining_number"):
                    changed = True
        return changed

    def _r3_interval_distance(self) -> bool:
        """对每对已知数字 a<b，限制中间数字 k 的候选满足距离上下界。"""
        changed = False
        known = sorted(k for k in self.cell_of)
        for a, b in zip(known, known[1:]):
            ca, cb = self.cell_of[a], self.cell_of[b]
            span = b - a
            for k in range(a + 1, b):
                if k in self.cell_of:
                    continue
                before = len(self.cand_num[k])
                allowed = {
                    c for c in self.cand_num[k]
                    if self._cheb(ca, c) <= k - a and self._cheb(c, cb) <= b - k
                }
                if allowed != self.cand_num[k]:
                    self.cand_num[k] = allowed
                    self._log("R3_INTERVAL_DISTANCE", k, before - len(allowed), f"between_{a}_{b}")
                    # 同步格子候选
                    for c in set(range(self.n)) - allowed:
                        self.cand_cell[c].discard(k)
                    changed = True
                if not self.cand_num[k]:
                    return changed
        return changed

    def _r0_adjacency_propagation(self) -> bool:
        """相邻约束：k 确定在 c 后，k±1 的候选必须落在 c 的八方向邻居内。"""
        changed = False
        for k, c in list(self.cell_of.items()):
            for nxt in (k - 1, k + 1):
                if nxt < 1 or nxt > self.n or nxt in self.cell_of:
                    continue
                before = len(self.cand_num[nxt])
                allowed = self.cand_num[nxt] & self.neighbors[c]
                if allowed != self.cand_num[nxt]:
                    self.cand_num[nxt] = allowed
                    self._log("R0_ADJACENCY_PROPAGATION", nxt, before - len(allowed), f"neighbor_of_{k}")
                    for cell in range(self.n):
                        if cell not in allowed:
                            self.cand_cell[cell].discard(nxt)
                    changed = True
        return changed

    def _r4_bidirectional(self) -> bool:
        """已知 k-1 与 k+1 时，k 必须同时与两者相邻。"""
        changed = False
        for k in range(2, self.n):
            if k in self.cell_of:
                continue
            lo = self.cell_of.get(k - 1) if k - 1 >= 1 else None
            hi = self.cell_of.get(k + 1) if k + 1 <= self.n else None
            if lo is None and hi is None:
                continue
            before = len(self.cand_num[k])
            allowed = set(self.cand_num[k])
            if lo is not None:
                allowed &= self.neighbors[lo]
            if hi is not None:
                allowed &= self.neighbors[hi]
            if allowed != self.cand_num[k]:
                self.cand_num[k] = allowed
                self._log("R4_BIDIRECTIONAL", k, before - len(allowed), "both_ends_constraint")
                for c in set(range(self.n)) - allowed:
                    self.cand_cell[c].discard(k)
                changed = True
        return changed

    def solve(self, max_passes: int = 60) -> Result:
        for _ in range(max_passes):
            if len(self.cell_of) == self.n:
                return self._result("SOLVED")
            # 矛盾检查
            if any(not self.cand_num[k] for k in range(1, self.n + 1) if k not in self.cell_of):
                return self._result("INVALID")
            # 固定优先级：R4 → R3 → R2 → R1（先约束后确定）
            changed = False
            changed |= self._r0_adjacency_propagation()
            changed |= self._r4_bidirectional()
            changed |= self._r3_interval_distance()
            changed |= self._r2_unique_position()
            changed |= self._r1_unique_candidate()
            if not changed:
                return self._result("STUCK")
        return self._result("STUCK")

    def _result(self, status: str) -> Result:
        return Result(
            status=status, steps=self.steps,
            solved=len(self.cell_of), total=self.n,
            max_chain=max(self.chain.values(), default=0),
        )
