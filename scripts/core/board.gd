## number-path 棋盘状态机（纯逻辑核）
##
## 铁律：本文件不依赖任何引擎节点，只使用 RefCounted / 基础类型。
## 可在 headless Godot 下由 tools/tests/verify_core.gd 直接加载测试。
## 职责边界：
##   本文件  —— 落子 / 擦除 / 连线 / 笔画提交 / 撤销 / 冲突 / 线段
##   grid.gd —— 棋盘几何与邻接（求解器、生成器、校验、渲染共用）
##   items.gd—— 钥匙锁派生；scoring.gd —— 星级；save.gd —— 存档格式
## 语义与 Cocos 版 assets/scripts/core/board.ts 保持一致，坐标体系与八方向邻接不变。

extends RefCounted

const Grid = preload("res://scripts/core/grid.gd")
const Items = preload("res://scripts/core/items.gd")

const REJECT_RANGE := "range"
const REJECT_OCCUPIED := "occupied"
const REJECT_TAKEN := "taken"
const REJECT_NOT_NEAR := "not-near"
const REJECT_MISS_NEXT := "miss-next"
const REJECT_LOCKED := "locked"

# ---------- 棋盘状态 ----------

var g: Dictionary
var clue_at: PackedInt32Array
var num_at: PackedInt32Array
var cell_of_num: PackedInt32Array
var clue_cell: PackedInt32Array
var clue_numbers: Array[int]
var keys: Array[int]
var lock: int = -1
var edges: Array = []

var _count: int = 0
var _current: Array = []
var _current_active: bool = false
var _history: Array = []
var _taken_keys: Dictionary = {}
var _segments: Array = []
var _segments_dirty: bool = true


func _init(level: Dictionary, grid: Dictionary = {}) -> void:
	var clues: Array = level["clues"]
	var gg: Dictionary = grid
	if gg.is_empty():
		var side: int = int(round(sqrt(clues.size())))
		gg = Grid.build_grid(side, side)
	var n: int = int(gg["n"])
	assert(clues.size() == n, "clues 长度必须是 %d，实际 %d" % [n, clues.size()])
	g = gg
	clue_at = PackedInt32Array()
	clue_at.resize(n)
	num_at = PackedInt32Array()
	num_at.resize(n)
	cell_of_num = PackedInt32Array()
	cell_of_num.resize(n + 2)
	cell_of_num.fill(-1)
	clue_cell = PackedInt32Array()
	clue_cell.resize(n + 2)
	clue_cell.fill(-1)
	_count = 0
	_current = []
	_current_active = false
	_history = []
	_segments = []
	_segments_dirty = true

	var items: Dictionary = Items.derive(level, gg)
	keys = items["keys"]
	lock = int(items["lock"])

	clue_numbers = []
	for c in range(n):
		var k: int = int(clues[c])
		if k == 0:
			continue
		assert(k >= 1 and k <= n, "线索值越界: %d" % k)
		assert(cell_of_num[k] == -1, "线索重复: %d" % k)
		clue_at[c] = k
		num_at[c] = k
		cell_of_num[k] = c
		clue_cell[k] = c
		_count += 1
		clue_numbers.append(k)
	assert(cell_of_num[1] >= 0 and clue_at[cell_of_num[1]] == 1, "数字 1 必须是线索（否则玩家永远无法落子）")
	clue_numbers.sort()


func solved() -> bool:
	return _count == int(g["n"])


func filled() -> int:
	return _count


func is_clue(c: int) -> bool:
	return c >= 0 and c < int(g["n"]) and clue_at[c] != 0


func is_key(c: int) -> bool:
	return keys.has(c)


func is_lock(c: int) -> bool:
	return c == lock and lock >= 0


func key_taken(c: int) -> bool:
	return _taken_keys.has(c)


func collected_keys() -> int:
	return _taken_keys.size()


func unlocked() -> bool:
	return lock < 0 or collected_keys() >= keys.size()


func can_undo() -> bool:
	return _history.size() > 0


func first_missing() -> int:
	for k in range(1, int(g["n"]) + 1):
		if cell_of_num[k] < 0:
			return k
	return 0


## 玩家真正连出的数字段，按起点升序。只统计至少有一条边的连通块。
## 结果缓存到下一次棋盘变更：一次落子原先要重算 2~4 次（complete_path / 进度条各一遍）。
func segments() -> Array:
	if not _segments_dirty:
		return _segments
	var adj: Dictionary = {}
	for e in edges:
		var a: int = int(e["a"])
		var b: int = int(e["b"])
		if not adj.has(a):
			adj[a] = []
		if not adj.has(b):
			adj[b] = []
		adj[a].append(b)
		adj[b].append(a)
	var seen: Dictionary = {}
	var out: Array = []
	for start in adj.keys():
		if seen.has(start):
			continue
		var lo: int = num_at[int(start)]
		var hi: int = lo
		var stack: Array = [start]
		seen[start] = true
		while not stack.is_empty():
			var c: int = int(stack.pop_back())
			var k: int = num_at[c]
			if k < lo:
				lo = k
			if k > hi:
				hi = k
			for nb_cell in adj[c]:
				if not seen.has(nb_cell):
					seen[nb_cell] = true
					stack.append(nb_cell)
		out.append([lo, hi])
	out.sort_custom(func(a, b): return int(a[0]) < int(b[0]))
	_segments = out
	_segments_dirty = false
	return _segments


func linked_count() -> int:
	var total: int = 0
	for seg in segments():
		total += int(seg[1]) - int(seg[0]) + 1
	return total


## 真正的完成态：数字填满，且玩家画出的边把 1..n 连成唯一一条路径。
func complete_path() -> bool:
	if not solved():
		return false
	var segs: Array = segments()
	return segs.size() == 1 and int(segs[0][0]) == 1 and int(segs[0][1]) == int(g["n"])


# ---------- 手动连线 ----------

func _edge_key(a: int, b: int) -> String:
	return "%d,%d" % [mini(a, b), maxi(a, b)]


func _edge_index_of(a: int, b: int) -> int:
	var key: String = _edge_key(a, b)
	for i in range(edges.size()):
		var e: Dictionary = edges[i]
		if _edge_key(int(e["a"]), int(e["b"])) == key:
			return i
	return -1


func _add_edge(a: int, b: int) -> bool:
	if a < 0 or b < 0 or a >= int(g["n"]) or b >= int(g["n"]) or a == b:
		return false
	if _edge_index_of(a, b) >= 0:
		return false
	edges.append({"a": a, "b": b})
	_segments_dirty = true
	return true


func _remove_edge(a: int, b: int) -> bool:
	var i: int = _edge_index_of(a, b)
	if i < 0:
		return false
	edges.remove_at(i)
	_segments_dirty = true
	return true


## 玩家拖过两个相邻且数字连续的格子时手动建立连线
func link(a: int, b: int) -> bool:
	if not Grid.are_adjacent(g, a, b):
		return false
	var ka: int = num_at[a]
	var kb: int = num_at[b]
	if ka == 0 or kb == 0 or absi(ka - kb) != 1:
		return false
	if not _add_edge(a, b):
		return false
	if not _current_active:
		_current = []
		_current_active = true
	_current.append({"kind": "link", "k": 0, "c": -1, "added": {"a": a, "b": b}, "removed": []})
	return true


# ---------- 落子 ----------

## 返回空串表示可以落子，否则返回拒绝原因
func can_place(k: int, c: int) -> String:
	if k < 1 or k > int(g["n"]) or c < 0 or c >= int(g["n"]):
		return REJECT_RANGE
	if num_at[c] != 0:
		return REJECT_OCCUPIED
	if cell_of_num[k] != -1:
		return REJECT_TAKEN
	if is_lock(c) and not unlocked():
		return REJECT_LOCKED
	var prev: int = cell_of_num[k - 1]
	if prev < 0:
		return REJECT_NOT_NEAR
	if not Grid.are_adjacent(g, prev, c):
		return REJECT_NOT_NEAR
	var next_cell: int = cell_of_num[k + 1]
	if next_cell >= 0 and not Grid.are_adjacent(g, next_cell, c):
		return REJECT_MISS_NEXT
	return ""


func place(k: int, c: int) -> String:
	var why: String = can_place(k, c)
	if why != "":
		return why
	var prev: int = cell_of_num[k - 1]
	num_at[c] = k
	cell_of_num[k] = c
	_count += 1
	if is_key(c):
		_taken_keys[c] = true
	var added: Variant = null
	if _add_edge(prev, c):
		added = {"a": prev, "b": c}
	if not _current_active:
		_current = []
		_current_active = true
	_current.append({"kind": "place", "k": k, "c": c, "added": added, "removed": []})
	return ""


func erase(c: int) -> bool:
	var k: int = num_at[c]
	if k == 0:
		return false
	if clue_at[c] != 0:
		return false
	var removed: Array = []
	for i in range(edges.size() - 1, -1, -1):
		var e: Dictionary = edges[i]
		if int(e["a"]) == c or int(e["b"]) == c:
			removed.append({"a": int(e["a"]), "b": int(e["b"])})
			edges.remove_at(i)
	num_at[c] = 0
	cell_of_num[k] = -1
	_count -= 1
	_segments_dirty = true
	if not _current_active:
		_current = []
		_current_active = true
	_current.append({"kind": "erase", "k": k, "c": c, "added": null, "removed": removed})
	return true


# ---------- stroke / 撤销 ----------

func begin_stroke() -> void:
	_current = []
	_current_active = true


func commit_stroke() -> void:
	if _current_active and _current.size() > 0:
		_history.append(_current.duplicate())
	_current = []
	_current_active = false


func undo() -> bool:
	# 丢弃未提交的半截笔画：撤销必须是"整笔"语义
	_current = []
	_current_active = false
	if _history.is_empty():
		return false
	var stroke: Array = _history.pop_back()
	for i in range(stroke.size() - 1, -1, -1):
		var op: Dictionary = stroke[i]
		if op["kind"] == "erase":
			num_at[int(op["c"])] = int(op["k"])
			cell_of_num[int(op["k"])] = int(op["c"])
			_count += 1
			for e in op["removed"]:
				_add_edge(int(e["a"]), int(e["b"]))
		else:
			if op["added"] != null:
				var added: Dictionary = op["added"]
				_remove_edge(int(added["a"]), int(added["b"]))
			if op["kind"] == "place":
				num_at[int(op["c"])] = 0
				cell_of_num[int(op["k"])] = -1
				_count -= 1
	return true


# ---------- 校验 ----------

func check_invariants() -> Array:
	var bad: Array = []
	for c in range(int(g["n"])):
		var k: int = num_at[c]
		if k != 0 and cell_of_num[k] != c:
			bad.append("numAt/cellOfNum 不一致 @%d" % c)
	for k in range(1, int(g["n"])):
		var a: int = cell_of_num[k]
		var b: int = cell_of_num[k + 1]
		if a >= 0 and b >= 0 and not Grid.are_adjacent(g, a, b):
			bad.append("相邻性破坏: %d 与 %d" % [k, k + 1])
	for e in edges:
		var ka: int = num_at[int(e["a"])]
		var kb: int = num_at[int(e["b"])]
		if ka == 0 or kb == 0 or absi(ka - kb) != 1:
			bad.append("连线两端并非连续数字: %d-%d" % [int(e["a"]), int(e["b"])])
	return bad


## 冲突检测（不阻断，只标红）。返回被标记的格子数量，同时写入 out。
func conflicts(out: Array[int]) -> int:
	out.clear()
	var seen: PackedByteArray = PackedByteArray()
	seen.resize(int(g["n"]))
	for j in clue_numbers:
		var cj: int = clue_cell[j]
		# 双向校验：任意已落子 k 与线索 j 的棋盘距离都不能超过编号差 |j-k|。
		for k in range(1, int(g["n"]) + 1):
			if k == j:
				continue
			var c: int = cell_of_num[k]
			if c < 0:
				continue
			if Grid.cheb(g, c, cj) > absi(j - k):
				if seen[c] == 0:
					seen[c] = 1
					out.append(c)
				if seen[cj] == 0:
					seen[cj] = 1
					out.append(cj)
	return out.size()


## 返回空 Dictionary 表示无可用提示，否则 {"number": k, "cell": c}
static func next_hint(board, solution: Array) -> Dictionary:
	var first: int = board.first_missing()
	if first == 0:
		return {}
	var n: int = int(board.g["n"])
	for k in range(first, n + 1):
		var c: int = solution.find(k)
		if c < 0 or c >= n or board.num_at[c] != 0:
			continue
		var why: String = board.can_place(k, c)
		if why == "":
			return {"number": k, "cell": c}
		if why == REJECT_LOCKED:
			var pending: Array = []
			for kc in board.keys:
				if kc >= 0 and kc < n and board.num_at[kc] == 0:
					pending.append(kc)
			if not pending.is_empty():
				pending.sort_custom(func(a, b): return int(solution[a]) < int(solution[b]))
				return {"number": int(solution[pending[0]]), "cell": int(pending[0])}
	return {}
