## 类人逻辑求解器（GDScript 移植，实验/难度评价用）
##
## 与 experiments/logic_solver/solver.py 同规则、同优先级、同计数口径：
##   R0 相邻传播 -> R4 双向推理 -> R3 区间距离 -> R2 唯一位置 -> R1 唯一候选
## 不使用 DFS 猜测/回溯。三态：SOLVED / STUCK / INVALID。
##
## 返回 { status, solved, total, steps, max_chain, rule_counts, stuck_remaining }
## steps 是推理步数（不保留逐步日志，避免运行时常驻大数组）。

extends RefCounted

const RULES := [
	"R0_ADJACENCY_PROPAGATION",
	"R4_BIDIRECTIONAL",
	"R3_INTERVAL_DISTANCE",
	"R2_UNIQUE_POSITION",
	"R1_UNIQUE_CANDIDATE",
]


static func solve(clues: Array, w: int = 10, h: int = 10, max_passes: int = 60) -> Dictionary:
	var n: int = w * h
	var neighbors: Array = []
	for y in range(h):
		for x in range(w):
			var list: Array = []
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if dx == 0 and dy == 0:
						continue
					var nx: int = x + dx
					var ny: int = y + dy
					if nx >= 0 and nx < w and ny >= 0 and ny < h:
						list.append(ny * w + nx)
			neighbors.append(list)

	var rule_counts: Dictionary = {}
	for rule in RULES:
		rule_counts[rule] = 0

	var st: Dictionary = {
		"w": w,
		"n": n,
		"neighbors": neighbors,
		"cell_of": {},    # 数字 -> 格
		"num_of": {},     # 格 -> 数字
		"cand_num": [],   # 数字 -> Dictionary(格 -> true)
		"cand_cell": [],  # 格 -> Dictionary(数字 -> true)
		"chain": [],
		"rule_counts": rule_counts,
		"steps": 0,
	}
	var cand_num: Array = st["cand_num"]
	var cand_cell: Array = st["cand_cell"]
	var chain: Array = st["chain"]
	cand_num.resize(n + 1)
	cand_cell.resize(n)
	chain.resize(n + 1)
	chain.fill(0)

	var cell_of: Dictionary = st["cell_of"]
	var num_of: Dictionary = st["num_of"]
	var used_nums: Dictionary = {}
	for c in range(n):
		var k: int = int(clues[c])
		if k > 0:
			cell_of[k] = c
			num_of[c] = k
			used_nums[k] = true
	for k in range(1, n + 1):
		var d: Dictionary = {}
		if cell_of.has(k):
			d[int(cell_of[k])] = true
		else:
			for c in range(n):
				if not num_of.has(c):
					d[c] = true
		cand_num[k] = d
	for c in range(n):
		var d: Dictionary = {}
		if num_of.has(c):
			d[int(num_of[c])] = true
		else:
			for k in range(1, n + 1):
				if not used_nums.has(k):
					d[k] = true
		cand_cell[c] = d

	for _pass in range(max_passes):
		if cell_of.size() == n:
			return _result("SOLVED", st)
		for k in range(1, n + 1):
			if not cell_of.has(k) and cand_num[k].is_empty():
				return _result("INVALID", st)

		var changed: bool = false
		changed = _r0(st) or changed
		changed = _r4(st) or changed
		changed = _r3(st) or changed
		changed = _r2(st) or changed
		changed = _r1(st) or changed
		if not changed:
			return _result("STUCK", st)
	return _result("STUCK", st)


static func _result(status: String, st: Dictionary) -> Dictionary:
	var chain: Array = st["chain"]
	var max_chain: int = 0
	for v in chain:
		if int(v) > max_chain:
			max_chain = int(v)
	var solved: int = st["cell_of"].size()
	var n: int = int(st["n"])
	return {
		"status": status,
		"solved": solved,
		"total": n,
		"steps": int(st["steps"]),
		"max_chain": max_chain,
		"rule_counts": st["rule_counts"].duplicate(),
		"stuck_remaining": n - solved,
	}


static func _cheb(w: int, a: int, b: int) -> int:
	return maxi(absi(a % w - b % w), absi(floori(float(a) / float(w)) - floori(float(b) / float(w))))


static func _bump(st: Dictionary, rule: String) -> void:
	var rc: Dictionary = st["rule_counts"]
	rc[rule] = int(rc.get(rule, 0)) + 1


## 把数字 k 固定在格 c；成功返回 true，矛盾返回 false。
static func _assign(st: Dictionary, k: int, c: int, rule: String) -> bool:
	var cell_of: Dictionary = st["cell_of"]
	var num_of: Dictionary = st["num_of"]
	var cand_num: Array = st["cand_num"]
	var cand_cell: Array = st["cand_cell"]
	if not cand_num[k].has(c):
		return false
	if cell_of.has(k):
		return false
	if num_of.has(c):
		return false
	cell_of[k] = c
	num_of[c] = k
	cand_num[k] = {c: true}
	cand_cell[c] = {k: true}
	for other in range(1, cand_num.size()):
		if other != k:
			cand_num[other].erase(c)
	for cell in range(cand_cell.size()):
		if cell != c:
			cand_cell[cell].erase(k)
	# 推理链深度：取相关数字的最大链 +1（与 Python 版一致）
	var best: int = 0
	var w: int = int(st["w"])
	var chain: Array = st["chain"]
	for j in cell_of.keys():
		var jj: int = int(j)
		if jj != k and _cheb(w, int(cell_of[jj]), c) <= absi(jj - k):
			best = maxi(best, int(chain[jj]))
	chain[k] = best + 1
	_bump(st, rule)
	st["steps"] = int(st["steps"]) + 1
	return true


static func _r0(st: Dictionary) -> bool:
	var cell_of: Dictionary = st["cell_of"]
	var cand_num: Array = st["cand_num"]
	var cand_cell: Array = st["cand_cell"]
	var neighbors: Array = st["neighbors"]
	var changed: bool = false
	var known: Array = cell_of.keys()
	for kk in known:
		var k: int = int(kk)
		var c: int = int(cell_of[k])
		for delta in [-1, 1]:
			var nxt: int = k + int(delta)
			if nxt < 1 or nxt >= cand_num.size() or cell_of.has(nxt):
				continue
			var allowed: Dictionary = {}
			for cell in neighbors[c]:
				if cand_num[nxt].has(int(cell)):
					allowed[int(cell)] = true
			if allowed.size() != cand_num[nxt].size():
				cand_num[nxt] = allowed
				for cell in range(cand_cell.size()):
					if not allowed.has(cell):
						cand_cell[cell].erase(nxt)
				_bump(st, "R0_ADJACENCY_PROPAGATION")
				st["steps"] = int(st["steps"]) + 1
				changed = true
	return changed


static func _r4(st: Dictionary) -> bool:
	var cell_of: Dictionary = st["cell_of"]
	var cand_num: Array = st["cand_num"]
	var cand_cell: Array = st["cand_cell"]
	var neighbors: Array = st["neighbors"]
	var changed: bool = false
	for k in range(2, cand_num.size() - 1):
		if cell_of.has(k):
			continue
		var has_lo: bool = cell_of.has(k - 1)
		var has_hi: bool = cell_of.has(k + 1)
		if not has_lo and not has_hi:
			continue
		var allowed: Dictionary = cand_num[k].duplicate()
		if has_lo:
			var lo: int = int(cell_of[k - 1])
			for cell in allowed.keys():
				if not (int(cell) in neighbors[lo]):
					allowed.erase(cell)
		if has_hi:
			var hi: int = int(cell_of[k + 1])
			for cell in allowed.keys():
				if not (int(cell) in neighbors[hi]):
					allowed.erase(cell)
		if allowed.size() != cand_num[k].size():
			cand_num[k] = allowed
			for cell in range(cand_cell.size()):
				if not allowed.has(cell):
					cand_cell[cell].erase(k)
			_bump(st, "R4_BIDIRECTIONAL")
			st["steps"] = int(st["steps"]) + 1
			changed = true
	return changed


static func _r3(st: Dictionary) -> bool:
	var w: int = int(st["w"])
	var n: int = int(st["n"])
	var cell_of: Dictionary = st["cell_of"]
	var cand_num: Array = st["cand_num"]
	var cand_cell: Array = st["cand_cell"]
	var changed: bool = false
	var known: Array = cell_of.keys()
	known.sort()
	for i in range(known.size() - 1):
		var a: int = int(known[i])
		var b: int = int(known[i + 1])
		var ca: int = int(cell_of[a])
		var cb: int = int(cell_of[b])
		for k in range(a + 1, b):
			if cell_of.has(k):
				continue
			var allowed: Dictionary = {}
			for cell in cand_num[k].keys():
				var cc: int = int(cell)
				if _cheb(w, ca, cc) <= k - a and _cheb(w, cc, cb) <= b - k:
					allowed[cc] = true
			if allowed.size() != cand_num[k].size():
				cand_num[k] = allowed
				for cell in range(n):
					if not allowed.has(cell):
						cand_cell[cell].erase(k)
				_bump(st, "R3_INTERVAL_DISTANCE")
				st["steps"] = int(st["steps"]) + 1
				changed = true
			if allowed.is_empty():
				return changed
	return changed


static func _r2(st: Dictionary) -> bool:
	var cell_of: Dictionary = st["cell_of"]
	var num_of: Dictionary = st["num_of"]
	var cand_cell: Array = st["cand_cell"]
	var changed: bool = false
	for c in range(cand_cell.size()):
		if num_of.has(c):
			continue
		if cand_cell[c].size() == 1:
			var k: int = int(cand_cell[c].keys()[0])
			if not cell_of.has(k) and _assign(st, k, c, "R2_UNIQUE_POSITION"):
				changed = true
	return changed


static func _r1(st: Dictionary) -> bool:
	var cell_of: Dictionary = st["cell_of"]
	var cand_num: Array = st["cand_num"]
	var changed: bool = false
	for k in range(1, cand_num.size()):
		if cell_of.has(k):
			continue
		if cand_num[k].size() == 1:
			var c: int = int(cand_num[k].keys()[0])
			if _assign(st, k, c, "R1_UNIQUE_CANDIDATE"):
				changed = true
	return changed
