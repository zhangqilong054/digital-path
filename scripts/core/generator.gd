## 运行时关卡生成器（纯逻辑，不依赖引擎节点）
##
## 移植自原 number-path 的 tools/gen-levels.mjs（Warnsdorff + 挖空 + 解数计数）。
## 只做「生成 + 唯一解校验」，不负责调度与线程；调用方可在后台线程里跑本文件。
##
## 产出与 data/levels.json 的单个关卡结构一致：
##   { "id", "difficulty", "clues": Array[int], "solution": Array[int] }

extends RefCounted

const Board = preload("res://scripts/core/board.gd")

const PATH_BUDGET := 400000
const SOLVE_BUDGET := 300000
const MAX_LEVEL_ATTEMPTS := 24


# ---------- 随机哈密顿路径 ----------

static func random_path(nb: Array, n: int, rng: RandomNumberGenerator, budget: int = PATH_BUDGET) -> Array:
	var vis: Array = []
	vis.resize(n)
	vis.fill(false)
	var path: Array = []
	path.resize(n)
	path.fill(0)
	var left: Array = [budget]
	var start: int = rng.randi_range(0, n - 1)
	vis[start] = true
	path[0] = start
	if _path_dfs(1, start, nb, vis, path, rng, left, n):
		return path
	return []


static func _path_dfs(dep: int, cur: int, nb: Array, vis: Array, path: Array, rng: RandomNumberGenerator, left: Array, n: int) -> bool:
	if dep == n:
		return true
	var cands: Array = []
	for t in nb[cur]:
		if vis[t]:
			continue
		var deg: int = 0
		for tt in nb[t]:
			if not vis[tt]:
				deg += 1
		cands.append({"c": t, "d": deg, "r": rng.randf()})
	# Warnsdorff：优先走「出口最少」的格子，度数相同按随机数排
	cands.sort_custom(func(a, b):
		if a["d"] != b["d"]:
			return a["d"] < b["d"]
		return a["r"] < b["r"])
	for item in cands:
		left[0] -= 1
		if left[0] < 0:
			return false
		vis[item["c"]] = true
		path[dep] = item["c"]
		if _path_dfs(dep + 1, item["c"], nb, vis, path, rng, left, n):
			return true
		vis[item["c"]] = false
	return false


# ---------- 解数计数（最多数到 limit） ----------

## 返回 { "count": 解数, "nodes": 搜索节点数, "exhausted": 预算是否耗尽,
##         "backtracks": 失败分支数, "max_depth": 最深搜索数字, "max_branching": 单节点最大候选数 }
## 预算耗尽时 count 不可信，调用方应按「不唯一」保守处理。
## 附加统计是轻量难度模型的原料（与 tools/gen-levels.mjs 的求解统计同口径）；
## 运行时 difficulty 仍保持普通档 1，不做运行时打标（与审查建议一致）。
static func count_solutions(nb: Array, n: int, clue_at: Array, limit: int = 2, budget: int = SOLVE_BUDGET, stats: Dictionary = {}) -> Dictionary:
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
			var bad: Dictionary = {"count": 0, "nodes": 0, "exhausted": false,
				"backtracks": 0, "max_depth": 0, "max_branching": 0, "trial_nodes": 0}
			_note_solve(stats, bad)
			return bad
		cell_of[v] = c
		num_of[c] = v
	var state: Array = [0, 0, false, 0, 0, 0, 0]  # count, nodes, exhausted, backtracks, max_depth, max_branching, trial_nodes
	var conn: Dictionary = _build_conn_state(n, clue_at, num_of)
	_solve(2, n, nb, num_of, cell_of, limit, state, budget, conn)
	var res: Dictionary = {"count": state[0], "nodes": state[1], "exhausted": state[2],
		"backtracks": state[3], "max_depth": state[4], "max_branching": state[5],
		"trial_nodes": state[6]}
	_note_solve(stats, res)
	return res


## 实验统计专用：不消耗随机数，也不改变求解流程。
## trial_nodes 与 tools/gen-levels.mjs 的 nodes 同口径（只数非线索格的尝试），
## 因此 gf = trial_nodes / 空格数 才与 README 的难度阈值可比。
static func _note_solve(stats: Dictionary, res: Dictionary) -> void:
	if stats.is_empty():
		return
	stats["solver_calls"] = int(stats.get("solver_calls", 0)) + 1
	stats["solver_nodes_total"] = int(stats.get("solver_nodes_total", 0)) + int(res["nodes"])



## 返回 true 表示「停止搜索」（达到 limit / 预算耗尽 / 提前截断），false 表示继续。
## 连通性剪枝状态：later_count[k] = 数字 >= k 的线索个数；seen/queue 为 BFS 复用缓冲。
static func _build_conn_state(n: int, clue_at: Array, num_of: Array) -> Dictionary:
	var later: Array = []
	later.resize(n + 2)
	later[n + 1] = 0
	# clue_at 是「格 -> 数字」；later[k] 按数字统计数字 >= k 的线索个数
	var is_clue: Array = []
	is_clue.resize(n + 1)
	is_clue.fill(false)
	for c in range(n):
		var v: int = int(clue_at[c])
		if v > 0 and v <= n:
			is_clue[v] = true
	for k in range(n, 0, -1):
		later[k] = int(later[k + 1]) + (1 if is_clue[k] else 0)
	var seen: Array = []
	seen.resize(n)
	seen.fill(0)
	var queue: Array = []
	queue.resize(n)
	return {"later": later, "seen": seen, "queue": queue, "stamp": 0}


## 落子 k 在 c 后的连通性必要条件（与 Node 版 gen-levels.mjs:connectedAfter 同口径）：
## 从 c 出发沿「空格 + 数字 > k 的已占格」BFS，必须能到达
## 「当前格 + 所有空格 + 数字 > k 的线索格」。
static func _connected_after(c: int, k: int, n: int, nb: Array, num_of: Array, conn: Dictionary) -> bool:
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


static func _solve(k: int, n: int, nb: Array, num_of: Array, cell_of: Array, limit: int, state: Array, budget: int, conn: Dictionary = {}) -> bool:
	if state[0] >= limit:
		return true
	if state[1] > budget:
		state[2] = true
		return true
	if k > n:
		state[0] += 1
		return state[0] >= limit
	state[1] += 1
	if k > int(state[4]):
		state[4] = k
	var prev: int = cell_of[k - 1]
	if prev == -1:
		return false
	var fixed: int = cell_of[k]
	if fixed != -1:
		if not (fixed in nb[prev]):
			return false
		return _solve(k + 1, n, nb, num_of, cell_of, limit, state, budget, conn)
	state[6] += 1  # 与 Node 版 nodes 同口径：一次非线索格尝试
	var placed: int = 0
	for nx in nb[prev]:
		if num_of[nx] != 0:
			continue
		cell_of[k] = nx
		num_of[nx] = k
		placed += 1
		if placed > int(state[5]):
			state[5] = placed
		var before: int = int(state[0])
		# 连通性剪枝：仅当 conn 有效时启用（count_solutions 总是构建）
		var ok: bool = conn.is_empty() or _connected_after(nx, k, n, nb, num_of, conn)
		if ok and _solve(k + 1, n, nb, num_of, cell_of, limit, state, budget, conn):
			return true
		if int(state[0]) == before:
			state[3] += 1  # 子树没找到解：记一次失败分支
		cell_of[k] = -1
		num_of[nx] = 0
	return false


# ---------- 线索分布 ----------

static func _path_links(path: Array, n: int) -> Dictionary:
	var prev: Array = []
	prev.resize(n)
	prev.fill(-1)
	var nxt: Array = []
	nxt.resize(n)
	nxt.fill(-1)
	for k in range(path.size()):
		var c: int = int(path[k])
		if k > 0:
			prev[c] = int(path[k - 1])
		if k < path.size() - 1:
			nxt[c] = int(path[k + 1])
	return {"prev": prev, "nxt": nxt}


## 该格在解路上有几个相邻线索：2=夹在中间，0=孤立
static func _adj_penalty(c: int, clues: Array, links: Dictionary) -> int:
	var p: int = int(links["prev"][c])
	var q: int = int(links["nxt"][c])
	var score: int = 0
	if p >= 0 and int(clues[p]) != 0:
		score += 1
	if q >= 0 and int(clues[q]) != 0:
		score += 1
	return score


static func _clue_count(clues: Array) -> int:
	var total: int = 0
	for v in clues:
		if int(v) != 0:
			total += 1
	return total


# ---------- 挖空 / 补线索 ----------

## 从「全线索」开始挖空，挖掉后仍唯一才保留；挖到 floor 条即停。
static func carve(nb: Array, n: int, path: Array, rng: RandomNumberGenerator, floor_clues: int, budget: int, stats: Dictionary = {}) -> Array:
	var clues: Array = []
	clues.resize(n)
	clues.fill(0)
	for k in range(path.size()):
		clues[int(path[k])] = k + 1
	var keep: int = int(path[0])
	# 与 Node 版 gen-levels.mjs 对齐：随机顺序挖空 + 4 passes。
	# 原实现按 _adj_penalty 降序排序，初始全线索时 penalty 几乎全相等，
	# 实际退化为按格子索引（行优先）顺序；配合 count<=floor 提前返回，
	# 造成上方行先被挖空的结构性偏置（实测上两象限 0.80/0.84、下两象限 0.38/0.39）。
	var order: Array = []
	for c in range(n):
		order.append(c)
	for i in range(order.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: Variant = order[i]
		order[i] = order[j]
		order[j] = tmp
	var count: int = n
	for _pass in range(4):
		var changed: bool = false
		for c in order:
			if count <= floor_clues:
				return clues
			if c == keep:
				continue
			var saved: int = int(clues[c])
			if saved == 0:
				continue
			clues[c] = 0
			var res: Dictionary = count_solutions(nb, n, clues, 2, budget, stats)
			if int(res["count"]) == 1 and not bool(res["exhausted"]):
				count -= 1
				changed = true
			else:
				clues[c] = saved
		if not changed:
			break
	return clues


static func _cheb(w: int, a: int, b: int) -> int:
	return maxi(absi(a % w - b % w), absi(floori(float(a) / float(w)) - floori(float(b) / float(w))))


## 补线索到 target 条：优先离现有线索远、且在解路上不与线索相邻的格子。
static func densify(w: int, n: int, clues: Array, path: Array, target: int, rng: RandomNumberGenerator) -> void:
	var solution: Array = []
	solution.resize(n)
	solution.fill(0)
	for k in range(path.size()):
		solution[int(path[k])] = k + 1
	var links: Dictionary = _path_links(path, n)
	var count: int = _clue_count(clues)
	while count < target:
		var best: int = -1
		var best_score: float = -1e9
		for c in range(n):
			if int(clues[c]) != 0:
				continue
			var dmin: int = 0
			var first: bool = true
			for x in range(n):
				if int(clues[x]) == 0:
					continue
				var d: int = _cheb(w, c, x)
				if first or d < dmin:
					dmin = d
					first = false
			# 连续线索会直接把路径送给玩家，权重高于空间距离
			var score: float = float(dmin) - 2.5 * float(_adj_penalty(c, clues, links)) + rng.randf() * 0.5
			if score > best_score:
				best_score = score
				best = c
		if best < 0:
			break
		clues[best] = solution[best]
		count += 1


# ---------- 对外入口 ----------

## 生成一关并校验唯一解；失败返回空字典。
static func generate_level(w: int, h: int, clues_target: int, rng: RandomNumberGenerator, stats: Dictionary = {}) -> Dictionary:
	var t0: int = Time.get_ticks_usec()
	var grid: Dictionary = Board.build_grid(w, h)
	var nb: Array = grid["nb"]
	var n: int = int(grid["n"])
	var floor_clues: int = maxi(2, clues_target - 4)
	var reason: String = "unknown"
	for _attempt in range(MAX_LEVEL_ATTEMPTS):
		stats["attempts"] = int(stats.get("attempts", 0)) + 1
		var path: Array = random_path(nb, n, rng)
		if path.is_empty():
			reason = "path_budget"
			_bump(stats, "path_failures")
			continue
		var clues: Array = carve(nb, n, path, rng, floor_clues, SOLVE_BUDGET, stats)
		if _clue_count(clues) > clues_target:
			reason = "carve_too_dead"
			_bump(stats, "carve_failures")
			continue  # 这条路径太死，挖不到目标密度
		densify(w, n, clues, path, clues_target, rng)
		# 最终校验：limit=2 完整重证唯一性；超预算视为未证明，保守丢弃
		var probe: Dictionary = count_solutions(nb, n, clues, 2, SOLVE_BUDGET, stats)
		stats["final_probe"] = probe.duplicate()
		if int(probe["count"]) != 1 or bool(probe["exhausted"]):
			reason = "uniqueness_%s" % ("budget" if bool(probe["exhausted"]) else "multi")
			_bump(stats, "budget_failures" if bool(probe["exhausted"]) else "uniqueness_failures")
			continue
		var solution: Array = []
		solution.resize(n)
		solution.fill(0)
		for k in range(path.size()):
			solution[int(path[k])] = k + 1
		stats["failure_reason"] = "success"
		stats["generation_time_us"] = Time.get_ticks_usec() - t0
		return {
			"id": "gen-%dx%d-%d" % [w, h, Time.get_ticks_usec()],
			"difficulty": 1,
			"clues": clues,
			"solution": solution,
		}
	push_warning("generate_level %dx%d target=%d 全部 %d 次尝试失败，最后原因: %s"
		% [w, h, clues_target, MAX_LEVEL_ATTEMPTS, reason])
	stats["failure_reason"] = reason
	stats["generation_time_us"] = Time.get_ticks_usec() - t0
	return {}


static func _bump(stats: Dictionary, key: String) -> void:
	if stats.is_empty():
		return
	stats[key] = int(stats.get(key, 0)) + 1


## 实验专用接口：复用同一生成流程，只额外累计不消耗 RNG 的统计。
static func generate_level_experimental(w: int, h: int, clues_target: int, rng: RandomNumberGenerator) -> Dictionary:
	var stats: Dictionary = {}
	var level: Dictionary = generate_level(w, h, clues_target, rng, stats)
	var probe: Dictionary = stats.get("final_probe", {})
	var metrics: Dictionary = {
		"attempts": int(stats.get("attempts", 0)),
		"path_failures": int(stats.get("path_failures", 0)),
		"carve_failures": int(stats.get("carve_failures", 0)),
		"uniqueness_failures": int(stats.get("uniqueness_failures", 0)),
		"budget_failures": int(stats.get("budget_failures", 0)),
		"solver_calls": int(stats.get("solver_calls", 0)),
		"solver_nodes_total": int(stats.get("solver_nodes_total", 0)),
		"solver_nodes_final": int(probe.get("nodes", 0)),
		"trial_nodes_final": int(probe.get("trial_nodes", 0)),
		"backtracks_final": int(probe.get("backtracks", 0)),
		"max_depth_final": int(probe.get("max_depth", 0)),
		"max_branching_final": int(probe.get("max_branching", 0)),
		"generation_time_us": int(stats.get("generation_time_us", 0)),
		"failure_reason": String(stats.get("failure_reason", "unknown")),
	}
	return {"level": level, "metrics": metrics}

