## 关卡包解析与校验（纯逻辑，不依赖引擎节点）
## 数据由 number-path 的 tools/gen-levels-cpsat.py 生成，格式化后复制到 data/levels.json。
## 这里只做结构校验，不做求解 —— 运行时不含求解器。

extends RefCounted

const Board = preload("res://scripts/core/board.gd")


static func _fail(msg: String) -> void:
	assert(false, "关卡包非法: %s" % msg)


static func _is_int(v: Variant) -> bool:
	return Board._is_integer(v)


static func _check_level(raw: Variant, _w: int, _h: int, n: int, idx: int) -> Dictionary:
	var where: String = "levels[%d]" % idx
	if typeof(raw) != TYPE_DICTIONARY:
		_fail("%s 不是对象" % where)
	var lv: Dictionary = raw
	var id: Variant = lv.get("id", null)
	if typeof(id) != TYPE_STRING or String(id).is_empty():
		_fail("%s.id 缺失" % where)
	if not _is_int(lv.get("difficulty", null)):
		_fail("%s.difficulty 缺失" % where)

	var raw_clues: Variant = lv.get("clues", null)
	var raw_solution: Variant = lv.get("solution", null)
	if typeof(raw_clues) != TYPE_ARRAY or raw_clues.size() != n:
		_fail("%s.clues 长度应为 %d" % [where, n])
	if typeof(raw_solution) != TYPE_ARRAY or raw_solution.size() != n:
		_fail("%s.solution 长度应为 %d" % [where, n])

	var clues: Array[int] = []
	var solution: Array[int] = []
	for v in raw_clues:
		clues.append(int(v))
	for v in raw_solution:
		solution.append(int(v))

	# solution 必须是 1..n 的一个排列
	var seen: Array[bool] = []
	seen.resize(n + 1)
	seen.fill(false)
	for c in range(n):
		var v: int = solution[c]
		if v < 1 or v > n:
			_fail("%s.solution[%d] 越界: %d" % [where, c, v])
		if seen[v]:
			_fail("%s.solution 中数字 %d 重复" % [where, v])
		seen[v] = true

	# clues 必须是 solution 的子集，且不重复
	var used: Dictionary = {}
	for c in range(n):
		var k: int = clues[c]
		if k < 0 or k > n:
			_fail("%s.clues[%d] 越界: %d" % [where, c, k])
		if k == 0:
			continue
		if k != solution[c]:
			_fail("%s.clues[%d]=%d 与解 %d 不符" % [where, c, k, solution[c]])
		if used.has(k):
			_fail("%s 线索 %d 重复" % [where, k])
		used[k] = true

	# 数字 1 必须是线索，否则单调递增输入下永远无法落子
	var one_at: int = solution.find(1)
	if clues[one_at] != 1:
		_fail("%s 违反「1 必须是线索」" % where)

	var out: Dictionary = {
		"id": id,
		"difficulty": int(lv["difficulty"]),
		"clues": clues,
		"solution": solution,
	}

	# 道具位置可选：必须是 3 个互不相同的空格，锁也是空格且不重复
	if lv.has("keys") or lv.has("lock"):
		var raw_keys: Variant = lv.get("keys", null)
		var raw_lock: Variant = lv.get("lock", null)
		if typeof(raw_keys) != TYPE_ARRAY or raw_keys.size() != 3:
			_fail("%s.keys 必须是 3 个格子下标" % where)
		var keys: Array[int] = []
		var seen_keys: Dictionary = {}
		for v in raw_keys:
			var c: int = int(v)
			if c < 0 or c >= n:
				_fail("%s.keys 越界: %d" % [where, c])
			if clues[c] != 0:
				_fail("%s.keys[%d] 不是空格" % [where, c])
			if seen_keys.has(c):
				_fail("%s.keys 重复: %d" % [where, c])
			seen_keys[c] = true
			keys.append(c)
		if not _is_int(raw_lock):
			_fail("%s.lock 越界" % where)
		var lock: int = int(raw_lock)
		if lock < 0 or lock >= n:
			_fail("%s.lock 越界" % where)
		if clues[lock] != 0:
			_fail("%s.lock 不是空格" % where)
		if seen_keys.has(lock):
			_fail("%s.lock 与钥匙格重复" % where)
		for c in keys:
			if solution[c] >= solution[lock]:
				_fail("%s 钥匙 %d 的解序不早于锁，关卡不可解" % [where, c])
		out["keys"] = keys
		out["lock"] = lock

	return out


## 校验并归一化关卡包；任何不一致都 assert 失败，不做静默修补。
static func parse_level_pack(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_DICTIONARY:
		_fail("根节点不是对象")
	var pack: Dictionary = raw
	if not _is_int(pack.get("version", null)) or int(pack["version"]) != 1:
		_fail("不支持的 version: %s" % str(pack.get("version", "null")))
	var grid: Variant = pack.get("grid", null)
	if typeof(grid) != TYPE_DICTIONARY:
		_fail("grid.w / grid.h 非法")
	var gd: Dictionary = grid
	var w: Variant = gd.get("w", null)
	var h: Variant = gd.get("h", null)
	if not _is_int(w) or not _is_int(h) or int(w) < 2 or int(h) < 2:
		_fail("grid.w / grid.h 非法")
	var raw_levels: Variant = pack.get("levels", null)
	if typeof(raw_levels) != TYPE_ARRAY or raw_levels.size() == 0:
		_fail("levels 为空")

	var n: int = int(w) * int(h)
	var levels: Array = []
	for i in range(raw_levels.size()):
		levels.append(_check_level(raw_levels[i], int(w), int(h), n, i))
	return {"version": 1, "w": int(w), "h": int(h), "levels": levels}
