## 唯一解 / 搜索统计内核（纯逻辑，不依赖引擎节点）
##
## 从 generator.gd 抽出，供生成器、难度评价器和回归脚本共用同一套搜索口径。
##
## 与 tools/difficulty.mjs:countSolutions / Python gf_solver.count_solutions 对齐的部分：
##   count        解数（到 limit 即停）
##   exhausted    == Node 的 hitBudget：预算耗尽，count 不可信
##   trial_nodes  == Node 的 nodes：只统计非线索格的尝试次数，gf = trial_nodes / 空格数
##   backtracks / max_depth / max_branching
## 本实现额外统计 nodes = 所有搜索层数（含线索层），仅供本地实验观察，
## 与 Node 的 nodes 不是同一口径；跨实现比较只用 trial_nodes。
##
## 搜索从 k=1 起，不假设「数字 1 必为线索」：若 1 无固定线索，会在全盘枚举它的落点，
## 与 Node / Python 完全一致（关卡包仍由 levels.gd 强制 1 必须是线索）。

extends RefCounted

const DEFAULT_BUDGET := 300000


## 搜索过程计数器。原来是 [count, nodes, exhausted, backtracks, max_depth, max_branching, trial_nodes]
## 七元数组，靠 state[3] 这类下标读写；改成具名字段后，字段含义与 Node/Python 的键一一对应。
class SolveStats:
	var count: int = 0
	var nodes: int = 0
	var exhausted: bool = false
	var backtracks: int = 0
	var max_depth: int = 0
	var max_branching: int = 0
	var trial_nodes: int = 0

	func to_dict() -> Dictionary:
		return {
			"count": count, "nodes": nodes, "exhausted": exhausted,
			"backtracks": backtracks, "max_depth": max_depth,
			"max_branching": max_branching, "trial_nodes": trial_nodes,
		}


## 返回 { count, nodes, exhausted, backtracks, max_depth, max_branching, trial_nodes }
## 预算耗尽时 count 不可信，调用方应按「未证明」保守处理。
static func count_solutions(nb: Dictionary, n: int, clue_at: Array, limit: int = 2, budget: int = DEFAULT_BUDGET, stats: Dictionary = {}, w: int = 0) -> Dictionary:
	var num_of: Array = []
	num_of.resize(n)
	num_of.fill(0)
	var cell_of: Array = []
	cell_of.resize(n + 1)
	cell_of.fill(-1)
	for c in range(n):
		var v: int = int(clue_at[c])
		if v <= 0:
			continue
		if cell_of[v] != -1:
			var bad: Dictionary = SolveStats.new().to_dict()
			note_solve(stats, bad)
			return bad
		cell_of[v] = c
		num_of[c] = v
	# 距离剪枝需要棋盘宽度；方阵可自动推断，非方阵由调用方显式传入。
	var width: int = w
	if width <= 0:
		width = int(round(sqrt(float(n))))
	if width <= 0 or width * width != n:
		width = 0
	var st := SolveStats.new()
	var conn: Dictionary = build_conn_state(n, clue_at, num_of, width)
	solve_dfs(1, n, nb, num_of, cell_of, limit, st, budget, conn)
	var res: Dictionary = st.to_dict()
	note_solve(stats, res)
	return res


## 实验统计专用：不消耗随机数，也不改变求解流程。
static func note_solve(stats: Dictionary, res: Dictionary) -> void:
	if stats.is_empty():
		return
	stats["solver_calls"] = int(stats.get("solver_calls", 0)) + 1
	stats["solver_nodes_total"] = int(stats.get("solver_nodes_total", 0)) + int(res["nodes"])


## 连通性剪枝状态：later[k] = 数字 >= k 的线索个数；seen/queue 为 BFS 复用缓冲。
## later_cells[k] 为数字 > k 的线索 [格, 数字] 列表，用于与 Node 版一致的剩余距离剪枝。
static func build_conn_state(n: int, clue_at: Array, _num_of: Array, w: int = 0) -> Dictionary:
	if w <= 0:
		w = int(round(sqrt(float(n))))
		if w <= 0 or w * w != n:
			w = 0
	var later: Array = []
	later.resize(n + 2)
	later[n + 1] = 0
	var is_clue: Array = []
	is_clue.resize(n + 1)
	is_clue.fill(false)
	var cell_of: Array = []
	cell_of.resize(n + 1)
	cell_of.fill(-1)
	for c in range(n):
		var v: int = int(clue_at[c])
		if v > 0 and v <= n:
			is_clue[v] = true
			cell_of[v] = c
	for k in range(n, 0, -1):
		later[k] = int(later[k + 1]) + (1 if is_clue[k] else 0)
	var later_cells: Array = []
	if w > 0:
		later_cells.resize(n + 2)
		later_cells[n] = []
		later_cells[n + 1] = []
		for k in range(n - 1, 0, -1):
			var arr: Array = (later_cells[k + 1] as Array).duplicate()
			if cell_of[k + 1] != -1:
				arr.append([cell_of[k + 1], k + 1])
			later_cells[k] = arr
		later_cells[0] = later_cells[1]
	var seen: Array = []
	seen.resize(n)
	seen.fill(0)
	var queue: Array = []
	queue.resize(n)
	return {"later": later, "later_cells": later_cells, "w": w,
		"seen": seen, "queue": queue, "stamp": 0}


## 落子 k 在 c 后的连通性必要条件（与 tools/gen-levels.mjs:connectedAfter 同口径）：
## 从 c 出发沿「空格 + 数字 > k 的已占格」BFS，必须能到达
## 「当前格 + 所有空格 + 数字 > k 的线索格」。
static func connected_after(c: int, k: int, n: int, nb: Dictionary, num_of: Array, conn: Dictionary) -> bool:
	conn["stamp"] = int(conn["stamp"]) + 1
	var stamp: int = int(conn["stamp"])
	var seen: Array = conn["seen"]
	var queue: Array = conn["queue"]
	var head: int = 0
	var tail: int = 0
	var cnt: int = 0
	seen[c] = stamp
	queue[tail] = c
	tail += 1
	cnt += 1
	while head < tail:
		var u: int = int(queue[head])
		head += 1
		for t in nb[u]:
			var nv: int = int(num_of[t])
			if (nv == 0 or nv > k) and int(seen[t]) != stamp:
				seen[t] = stamp
				queue[tail] = t
				tail += 1
				cnt += 1
	var occupied_now: int = 0
	for v in num_of:
		if int(v) != 0:
			occupied_now += 1
	var empty: int = n - occupied_now
	var need: int = 1 + empty + maxi(0, int(conn["later"][k + 1]))
	return cnt == need


## 与 Node 版 feasible 一致的候选剪枝：下一线索必须相邻，剩余步数必须够走到所有更靠后的线索。
## conn 为空时只保留邻接约束（供分布回归的「关闭剪枝」对照组使用）。
static func candidate_ok(c: int, k: int, n: int, nb: Dictionary, cell_of: Array, conn: Dictionary) -> bool:
	if k < n:
		var q: int = int(cell_of[k + 1])
		if q != -1 and not (q in nb[c]):
			return false
	if conn.is_empty():
		return true
	var later_cells: Array = conn.get("later_cells", [])
	var w: int = int(conn.get("w", 0))
	if later_cells.is_empty() or w <= 0:
		return true
	var cx: int = c % w
	var cy: int = floori(float(c) / float(w))
	for pair in later_cells[k]:
		var cj: int = int(pair[0])
		var j: int = int(pair[1])
		var d: int = maxi(absi(cx - cj % w), absi(cy - floori(float(cj) / float(w))))
		if d > j - k:
			return false
	return true


## 返回 true 表示「停止搜索」（达到 limit / 预算耗尽 / 提前截断），false 表示继续。
static func solve_dfs(k: int, n: int, nb: Dictionary, num_of: Array, cell_of: Array, limit: int, st: SolveStats, budget: int, conn: Dictionary = {}) -> bool:
	if st.count >= limit:
		return true
	if k > n:
		st.count += 1
		return st.count >= limit
	st.nodes += 1
	if k > st.max_depth:
		st.max_depth = k
	# k == 1 没有前驱（cell_of[0] 恒为 -1），候选是全盘；其余层从前一格扩散。
	var prev: int = int(cell_of[k - 1])
	var fixed: int = int(cell_of[k])
	if fixed != -1:
		if prev != -1 and not (fixed in nb[prev]):
			return false
		return solve_dfs(k + 1, n, nb, num_of, cell_of, limit, st, budget, conn)
	st.trial_nodes += 1  # 与 Node 版 nodes 同口径：一次非线索格尝试
	# 预算按 trial_nodes 判定（Node/Python 同口径）；用含线索层的 st.nodes 会让 censored 提前分叉。
	if st.trial_nodes > budget:
		st.exhausted = true
		return true
	var placed: int = 0
	var cands: PackedInt32Array = nb[prev] if prev != -1 else _all_cells(n)
	for nx in cands:
		if num_of[nx] != 0:
			continue
		if not candidate_ok(nx, k, n, nb, cell_of, conn):
			continue
		cell_of[k] = nx
		num_of[nx] = k
		placed += 1
		if placed > st.max_branching:
			st.max_branching = placed
		var before: int = st.count
		var ok: bool = conn.is_empty() or connected_after(nx, k, n, nb, num_of, conn)
		if ok and solve_dfs(k + 1, n, nb, num_of, cell_of, limit, st, budget, conn):
			return true
		if st.count == before:
			st.backtracks += 1  # 子树没找到解：记一次失败分支
		cell_of[k] = -1
		num_of[nx] = 0
	return false


## 数字 1 没有固定线索时的候选全集（全盘）。
static func _all_cells(n: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(n)
	for i in range(n):
		out[i] = i
	return out
