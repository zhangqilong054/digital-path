## number-path 纯逻辑核（GDScript 移植版）
##
## 铁律：本文件不依赖任何引擎节点，只使用 RefCounted / 基础类型。
## 可在 headless Godot 下由 tools/verify_core.gd 直接加载测试。
## 语义与 Cocos 版 assets/scripts/core/board.ts 保持一致，坐标体系与八方向邻接不变。

extends RefCounted

const REJECT_RANGE := "range"
const REJECT_OCCUPIED := "occupied"
const REJECT_TAKEN := "taken"
const REJECT_NOT_NEAR := "not-near"
const REJECT_MISS_NEXT := "miss-next"
const REJECT_LOCKED := "locked"

# ---------- 网格 ----------

static func build_grid(w: int, h: int) -> Dictionary:
	var nb: Array = []
	for y in range(h):
		for x in range(w):
			var list: Array[int] = []
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if dx == 0 and dy == 0:
						continue
					var nx: int = x + dx
					var ny: int = y + dy
					if nx < 0 or nx >= w or ny < 0 or ny >= h:
						continue
					list.append(ny * w + nx)
			nb.append(list)
	return {"w": w, "h": h, "n": w * h, "nb": nb}


static func x_of(grid_dict: Dictionary, c: int) -> int:
	return c % int(grid_dict["w"])


static func y_of(grid_dict: Dictionary, c: int) -> int:
	return floori(float(c) / float(int(grid_dict["w"])))


static func cell_of(grid_dict: Dictionary, x: int, y: int) -> int:
	return y * int(grid_dict["w"]) + x


static func cheb(grid_dict: Dictionary, a: int, b: int) -> int:
	var dx: int = absi(x_of(grid_dict, a) - x_of(grid_dict, b))
	var dy: int = absi(y_of(grid_dict, a) - y_of(grid_dict, b))
	return maxi(dx, dy)


static func are_adjacent(grid_dict: Dictionary, a: int, b: int) -> bool:
	return cheb(grid_dict, a, b) == 1


# ---------- 道具派生 ----------

## 钥匙/锁都落在开局空格上：钥匙解序早于锁，且用最远点采样保证分散。
## 关卡数据显式给出 keys/lock 时以数据为准。
static func derive_items(level: Dictionary, grid: Dictionary = {}) -> Dictionary:
	if level.has("keys") and level.has("lock"):
		var given: Array = level["keys"]
		if given.size() == 3 and typeof(level["lock"]) in [TYPE_INT, TYPE_FLOAT]:
			return {"keys": [int(given[0]), int(given[1]), int(given[2])], "lock": int(level["lock"])}

	var clues: Array = level["clues"]
	var solution: Array = level["solution"]
	var n: int = clues.size()
	var gg: Dictionary = grid
	if gg.is_empty():
		gg = build_grid(int(round(sqrt(n))), int(round(sqrt(n))))
	var empties: Array[int] = []
	for c in range(n):
		if int(clues[c]) == 0:
			empties.append(c)
	if empties.is_empty():
		return {"keys": [], "lock": -1}

	# 按该格应填的数字排序
	empties.sort_custom(func(a, b): return int(solution[a]) < int(solution[b]))
	if empties.size() <= 3:
		return {"keys": empties.duplicate(), "lock": empties[empties.size() - 1]}

	var min_dist := func(c: int, arr: Array) -> int:
		var m: int = 1000000
		for x in arr:
			var d: int = cheb(gg, c, int(x))
			if d < m:
				m = d
		return m

	var cut: int = maxi(3, int(floor(empties.size() * 0.6)))
	var key_pool: Array = empties.slice(0, cut)
	var lock_pool: Array = empties.slice(cut)
	var key_cells: Array[int] = [key_pool[0]]
	while key_cells.size() < 3:
		var best: int = -1
		var best_d: int = -1
		for c in key_pool:
			if key_cells.has(c):
				continue
			var d: int = min_dist.call(int(c), key_cells)
			if d > best_d:
				best_d = d
				best = int(c)
		if best < 0:
			break
		key_cells.append(best)

	var lock_cell: int = int(lock_pool[0]) if lock_pool.size() > 0 else int(empties[empties.size() - 1])
	var lock_d: int = -1
	for c in lock_pool:
		var d: int = min_dist.call(int(c), key_cells)
		if d > lock_d:
			lock_d = d
			lock_cell = int(c)
	return {"keys": key_cells, "lock": lock_cell}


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


func _init(level: Dictionary, grid: Dictionary = {}) -> void:
	var clues: Array = level["clues"]
	var gg: Dictionary = grid
	if gg.is_empty():
		gg = build_grid(int(round(sqrt(clues.size()))), int(round(sqrt(clues.size()))))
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

	var items: Dictionary = derive_items(level, gg)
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
func segments() -> Array:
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
	return out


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
	return true


func _remove_edge(a: int, b: int) -> bool:
	var i: int = _edge_index_of(a, b)
	if i < 0:
		return false
	edges.remove_at(i)
	return true


## 玩家拖过两个相邻且数字连续的格子时手动建立连线
func link(a: int, b: int) -> bool:
	if not are_adjacent(g, a, b):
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
	if not are_adjacent(g, prev, c):
		return REJECT_NOT_NEAR
	var next_cell: int = cell_of_num[k + 1]
	if next_cell >= 0 and not are_adjacent(g, next_cell, c):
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
		if a >= 0 and b >= 0 and not are_adjacent(g, a, b):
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
			if cheb(g, c, cj) > absi(j - k):
				if seen[c] == 0:
					seen[c] = 1
					out.append(c)
				if seen[cj] == 0:
					seen[cj] = 1
					out.append(cj)
	return out.size()


# ---------- P1：提示 ----------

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


# ---------- P1：星级 ----------

static func target_seconds(difficulty: int) -> int:
	if difficulty == 1:
		return 150
	if difficulty == 2:
		return 240
	if difficulty == 3:
		return 330
	return 150


static func stars_for(seconds: float, hints: int, errors: int, difficulty: int) -> int:
	var s: float = maxf(seconds, 0.0)
	var h: int = maxi(hints, 0)
	var e: int = maxi(errors, 0)
	var target: int = target_seconds(difficulty)
	if s <= target and h == 0 and e == 0:
		return 3
	if s <= target * 1.6 and h <= 1 and e <= 1:
		return 2
	return 1


# ---------- P1：存档 ----------

static func fresh_save() -> Dictionary:
	return {"version": 1, "unlocked": 0, "records": []}


static func _is_integer(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	if typeof(v) == TYPE_FLOAT:
		return is_finite(v) and floorf(v) == v
	return false


static func parse_save(raw: Variant, level_count: int) -> Dictionary:
	if typeof(raw) != TYPE_STRING:
		return fresh_save()
	if not String(raw).begins_with("{"):
		return fresh_save()
	var parsed: Variant = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		return fresh_save()
	var obj: Dictionary = parsed
	if not _is_integer(obj.get("version", null)) or int(obj["version"]) != 1:
		return fresh_save()
	var u: Variant = obj.get("unlocked", null)
	if not _is_integer(u):
		return fresh_save()
	var raw_records: Variant = obj.get("records", null)
	if typeof(raw_records) != TYPE_ARRAY:
		return fresh_save()

	var records: Array = []
	for item in raw_records:
		if typeof(item) != TYPE_DICTIONARY:
			return fresh_save()
		var r: Dictionary = item
		var st: Variant = r.get("stars", null)
		var bt: Variant = r.get("bestSeconds", null)
		if not _is_integer(st) and typeof(st) != TYPE_FLOAT:
			return fresh_save()
		if not _is_integer(bt) and typeof(bt) != TYPE_FLOAT:
			return fresh_save()
		if not is_finite(float(st)) or not is_finite(float(bt)):
			return fresh_save()
		records.append({
			"stars": clampi(int(st), 0, 3),
			"bestSeconds": maxf(float(bt), 0.0),
		})

	var n: int = maxi(level_count, 0)
	var upper: int = n - 1 if n > 0 else 0
	var new_unlocked: int = clampi(int(u), 0, upper)
	return {"version": 1, "unlocked": new_unlocked, "records": records.slice(0, n)}


static func serialize_save(data: Dictionary) -> String:
	return JSON.stringify(data)


static func record_result(data: Dictionary, index: int, stars: int, seconds: float, level_count: int) -> Dictionary:
	var out: Dictionary = {
		"version": int(data.get("version", 1)),
		"unlocked": int(data.get("unlocked", 0)),
		"records": [],
	}
	var src: Array = data.get("records", [])
	for r in src:
		out["records"].append({"stars": int(r["stars"]), "bestSeconds": float(r["bestSeconds"])})
	if index < 0 or index >= level_count:
		return out
	var candidate: int = index + 1 if index + 1 < level_count - 1 else level_count - 1
	if candidate > int(out["unlocked"]):
		out["unlocked"] = candidate
	var prev: Variant = null
	if index < out["records"].size():
		prev = out["records"][index]
	if prev == null:
		while out["records"].size() < index:
			out["records"].append({"stars": 0, "bestSeconds": 0.0})
		out["records"].append({"stars": stars, "bestSeconds": seconds})
	else:
		out["records"][index] = {
			"stars": maxi(int(prev["stars"]), stars),
			"bestSeconds": minf(float(prev["bestSeconds"]), seconds),
		}
	return out
