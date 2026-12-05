## 进度存档格式（纯逻辑，无节点依赖）
##
## 当前版本不参与游戏流程：不解锁、不选关、不保存棋盘与成绩。
## 保留本模块是为了不把「存档格式校验」塞进棋盘状态机，同时维持既有回归覆盖。
## 任何字段非法都整体回退到新档，不做静默修补。

extends RefCounted

const Grid = preload("res://scripts/core/grid.gd")


static func fresh() -> Dictionary:
	return {"version": 1, "unlocked": 0, "records": []}


## 解析存档字符串；非法输入一律返回新档。
static func parse(raw: Variant, level_count: int) -> Dictionary:
	if typeof(raw) != TYPE_STRING:
		return fresh()
	if not String(raw).begins_with("{"):
		return fresh()
	var parsed: Variant = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		return fresh()
	var obj: Dictionary = parsed
	if not Grid.is_integer(obj.get("version", null)) or int(obj["version"]) != 1:
		return fresh()
	var u: Variant = obj.get("unlocked", null)
	if not Grid.is_integer(u):
		return fresh()
	var raw_records: Variant = obj.get("records", null)
	if typeof(raw_records) != TYPE_ARRAY:
		return fresh()

	var records: Array = []
	for item in raw_records:
		if typeof(item) != TYPE_DICTIONARY:
			return fresh()
		var r: Dictionary = item
		var st: Variant = r.get("stars", null)
		var bt: Variant = r.get("bestSeconds", null)
		if not Grid.is_integer(st) and typeof(st) != TYPE_FLOAT:
			return fresh()
		if not Grid.is_integer(bt) and typeof(bt) != TYPE_FLOAT:
			return fresh()
		if not is_finite(float(st)) or not is_finite(float(bt)):
			return fresh()
		records.append({
			"stars": clampi(int(st), 0, 3),
			"bestSeconds": maxf(float(bt), 0.0),
		})

	var n: int = maxi(level_count, 0)
	var upper: int = n - 1 if n > 0 else 0
	var new_unlocked: int = clampi(int(u), 0, upper)
	return {"version": 1, "unlocked": new_unlocked, "records": records.slice(0, n)}


static func serialize(data: Dictionary) -> String:
	return JSON.stringify(data)


## 记录一次通关：解锁进度只前进，星级只升不降，最佳用时只降不升，不修改入参。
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
