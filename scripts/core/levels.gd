## 关卡包解析与校验（纯逻辑，不依赖引擎节点）
## 数据由 number-path 的 tools/gen-levels-cpsat.py 生成，格式化后复制到 data/levels.json。
## 这里做结构校验 + 解路径连续性校验，不做求解 —— 运行时不含求解器。
##
## 校验失败：push_error 记录原因并返回空字典。
## 不使用 assert —— release 导出会剥除断言，正式包也必须能拦住坏数据；
## 调用方应检查返回值是否为空并读取 last_error() 提示玩家。

extends RefCounted

const Board = preload("res://scripts/core/board.gd")

static var _error: String = ""


static func last_error() -> String:
	return _error


static func _fail(msg: String) -> void:
	_error = msg
	push_error("[levels] 关卡包非法: %s" % msg)


static func _is_int(v: Variant) -> bool:
	return Board._is_integer(v)


## 逐元素严格整数检查后追加到 out；任何非整数（如 2.5、"3"）都拒绝，不做静默强转
static func _collect_ints(out: Array[int], raw: Array, what: String) -> bool:
	for v in raw:
		if not _is_int(v):
			_fail("%s 包含非整数: %s" % [what, str(v)])
			return false
		out.append(int(v))
	return true


static func _check_level(raw: Variant, grid: Dictionary, n: int, idx: int) -> Dictionary:
	var where: String = "levels[%d]" % idx
	if typeof(raw) != TYPE_DICTIONARY:
		_fail("%s 不是对象" % where)
		return {}
	var lv: Dictionary = raw
	var id: Variant = lv.get("id", null)
	if typeof(id) != TYPE_STRING or String(id).is_empty():
		_fail("%s.id 缺失" % where)
		return {}
	if not _is_int(lv.get("difficulty", null)):
		_fail("%s.difficulty 缺失" % where)
		return {}
	var difficulty: int = int(lv["difficulty"])
	if difficulty < 1 or difficulty > 3:
		_fail("%s.difficulty 必须在 1-3，实际 %d" % [where, difficulty])
		return {}

	var raw_clues: Variant = lv.get("clues", null)
	var raw_solution: Variant = lv.get("solution", null)
	if typeof(raw_clues) != TYPE_ARRAY or raw_clues.size() != n:
		_fail("%s.clues 长度应为 %d" % [where, n])
		return {}
	if typeof(raw_solution) != TYPE_ARRAY or raw_solution.size() != n:
		_fail("%s.solution 长度应为 %d" % [where, n])
		return {}

	var clues: Array[int] = []
	var solution: Array[int] = []
	if not _collect_ints(clues, raw_clues, "%s.clues" % where):
		return {}
	if not _collect_ints(solution, raw_solution, "%s.solution" % where):
		return {}

	# solution 必须是 1..n 的一个排列，且相邻数字八方向相邻（解路径连续性）
	var pos: Array[int] = []
	pos.resize(n + 1)
	pos.fill(-1)
	for c in range(n):
		var v: int = solution[c]
		if v < 1 or v > n:
			_fail("%s.solution[%d] 越界: %d" % [where, c, v])
			return {}
		if pos[v] != -1:
			_fail("%s.solution 中数字 %d 重复" % [where, v])
			return {}
		pos[v] = c
	for k in range(1, n):
		if not Board.are_adjacent(grid, pos[k], pos[k + 1]):
			_fail("%s.solution 路径不连续: %d 与 %d 不相邻" % [where, k, k + 1])
			return {}

	# clues 必须是 solution 的子集，且不重复
	var used: Dictionary = {}
	for c in range(n):
		var k: int = clues[c]
		if k < 0 or k > n:
			_fail("%s.clues[%d] 越界: %d" % [where, c, k])
			return {}
		if k == 0:
			continue
		if k != solution[c]:
			_fail("%s.clues[%d]=%d 与解 %d 不符" % [where, c, k, solution[c]])
			return {}
		if used.has(k):
			_fail("%s 线索 %d 重复" % [where, k])
			return {}
		used[k] = true

	# 数字 1 必须是线索，否则单调递增输入下永远无法落子
	var one_at: int = pos[1]
	if clues[one_at] != 1:
		_fail("%s 违反「1 必须是线索」" % where)
		return {}

	var out: Dictionary = {
		"id": id,
		"difficulty": difficulty,
		"clues": clues,
		"solution": solution,
	}

	# 难度溯源字段可选：运行时生成关卡会带上，离线旧数据没有。
	if lv.has("difficulty_score"):
		var score_raw: Variant = lv["difficulty_score"]
		if typeof(score_raw) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(score_raw)):
			_fail("%s.difficulty_score 非法" % where)
			return {}
		out["difficulty_score"] = float(score_raw)
	if lv.has("difficulty_model"):
		var model_raw: Variant = lv["difficulty_model"]
		if typeof(model_raw) != TYPE_STRING or String(model_raw).is_empty():
			_fail("%s.difficulty_model 非法" % where)
			return {}
		out["difficulty_model"] = String(model_raw)
	if lv.has("difficulty_features"):
		var feats_raw: Variant = lv["difficulty_features"]
		if typeof(feats_raw) != TYPE_DICTIONARY:
			_fail("%s.difficulty_features 非法" % where)
			return {}
		out["difficulty_features"] = (feats_raw as Dictionary).duplicate(true)

	# 道具位置可选：必须是 3 个互不相同的空格，锁也是空格且不重复
	if lv.has("keys") or lv.has("lock"):
		var raw_keys: Variant = lv.get("keys", null)
		var raw_lock: Variant = lv.get("lock", null)
		if typeof(raw_keys) != TYPE_ARRAY or raw_keys.size() != 3:
			_fail("%s.keys 必须是 3 个格子下标" % where)
			return {}
		var keys: Array[int] = []
		if not _collect_ints(keys, raw_keys, "%s.keys" % where):
			return {}
		var seen_keys: Dictionary = {}
		for c in keys:
			if c < 0 or c >= n:
				_fail("%s.keys 越界: %d" % [where, c])
				return {}
			if clues[c] != 0:
				_fail("%s.keys[%d] 不是空格" % [where, c])
				return {}
			if seen_keys.has(c):
				_fail("%s.keys 重复: %d" % [where, c])
				return {}
			seen_keys[c] = true
		if not _is_int(raw_lock):
			_fail("%s.lock 缺失或非法" % where)
			return {}
		var lock: int = int(raw_lock)
		if lock < 0 or lock >= n:
			_fail("%s.lock 越界: %d" % [where, lock])
			return {}
		if clues[lock] != 0:
			_fail("%s.lock 不是空格" % where)
			return {}
		if seen_keys.has(lock):
			_fail("%s.lock 与钥匙格重复" % where)
			return {}
		for c in keys:
			if solution[c] >= solution[lock]:
				_fail("%s 钥匙 %d 的解序不早于锁，关卡不可解" % [where, c])
				return {}
		out["keys"] = keys
		out["lock"] = lock

	return out


## 校验并归一化关卡包；任何不一致都 push_error 并返回空字典，不做静默修补。
static func parse_level_pack(raw: Variant) -> Dictionary:
	_error = ""
	if typeof(raw) != TYPE_DICTIONARY:
		_fail("根节点不是对象")
		return {}
	var pack: Dictionary = raw
	if not _is_int(pack.get("version", null)) or int(pack["version"]) != 1:
		_fail("不支持的 version: %s" % str(pack.get("version", "null")))
		return {}
	var grid: Variant = pack.get("grid", null)
	if typeof(grid) != TYPE_DICTIONARY:
		_fail("grid.w / grid.h 非法")
		return {}
	var gd: Dictionary = grid
	var w: Variant = gd.get("w", null)
	var h: Variant = gd.get("h", null)
	if not _is_int(w) or not _is_int(h) or int(w) < 2 or int(h) < 2:
		_fail("grid.w / grid.h 非法")
		return {}
	var raw_levels: Variant = pack.get("levels", null)
	if typeof(raw_levels) != TYPE_ARRAY or raw_levels.size() == 0:
		_fail("levels 为空")
		return {}

	var n: int = int(w) * int(h)
	var board_grid: Dictionary = Board.build_grid(int(w), int(h))
	var levels: Array = []
	for i in range(raw_levels.size()):
		var lv: Dictionary = _check_level(raw_levels[i], board_grid, n, i)
		if lv.is_empty():
			return {}
		levels.append(lv)
	return {"version": 1, "w": int(w), "h": int(h), "levels": levels}
