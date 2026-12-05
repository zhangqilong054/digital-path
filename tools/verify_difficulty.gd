## Headless 回归：统一难度模型（GDScript）与 Node golden 的一致性。
##
## 运行：
##   Godot_v4.7.2-stable_win64_console.exe --headless --path <项目> \
##     --script res://tools/verify_difficulty.gd
##
## 断言：
##   1. golden 中每关的 gf / log_gf / stuck_ratio / score / tier 与 Node 一致
##   2. 四种对称变换的 gf 与 golden 一致，且对旋转输入保持不变
##   3. levels.gd 拒绝 difficulty 0/4，接受 1-3
##   4. 运行时生成的关卡带真实难度标签（不再恒为 1），且与评价器复算一致

extends SceneTree

const Difficulty = preload("res://scripts/core/difficulty.gd")
const Levels = preload("res://scripts/core/levels.gd")
const Generator = preload("res://scripts/core/generator.gd")

const TOL := 1e-6

var _failures: int = 0
var _checks: int = 0


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		push_error("[difficulty-verify] 失败: %s" % msg)


func _close(a: float, b: float, msg: String) -> void:
	_check(absf(a - b) <= TOL, "%s（实际 %.9f / 期望 %.9f）" % [msg, a, b])


func _initialize() -> void:
	_verify_config()
	var checked := _verify_golden()
	_verify_range()
	_verify_runtime_labels()
	_verify_symmetry(checked)
	print("[difficulty-verify] %d 项断言，失败 %d 项" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func _verify_config() -> void:
	var cfg: Dictionary = Difficulty.config()
	_check(String(cfg.get("version", "")) == "difficulty-v1", "配置版本为 difficulty-v1")
	var norm: Dictionary = cfg.get("normalization", {})
	var gf_norm: Dictionary = norm.get("log_gf", {})
	var stuck_norm: Dictionary = norm.get("stuck_ratio", {})
	_check(float(gf_norm.get("std", 0.0)) > 0.0 and float(stuck_norm.get("std", 0.0)) > 0.0,
		"归一化标准差为正")
	var th: Dictionary = cfg.get("thresholds", {})
	_check(float(th.get("tier1_max", 0.0)) < float(th.get("tier3_min", 0.0)),
		"tier1_max 小于 tier3_min")


func _verify_golden() -> Array:
	var text: String = FileAccess.get_file_as_string("res://tools/difficulty_golden.json")
	if text.is_empty():
		_check(false, "difficulty_golden.json 可读")
		return []
	var doc: Variant = JSON.parse_string(text)
	_check(typeof(doc) == TYPE_DICTIONARY, "golden 是对象")
	if typeof(doc) != TYPE_DICTIONARY:
		return []
	var cases: Array = doc.get("cases", [])
	_check(cases.size() > 0, "golden 至少 1 关")
	var covered: Array = []
	for case in cases:
		var lv: Dictionary = {
			"clues": case["clues"],
			"width": int(case["width"]),
			"height": int(case["height"]),
		}
		var got: Dictionary = Difficulty.evaluate(lv)
		var exp: Dictionary = case["expected"]
		var ef: Dictionary = exp["difficulty_features"]
		_check(int(got.get("difficulty", 0)) == int(exp["difficulty"]),
			"%s tier" % case["id"])
		_close(float(got["difficulty_score"]), float(exp["difficulty_score"]), "%s score" % case["id"])
		var gf: Dictionary = got["difficulty_features"]
		_close(float(gf["gf"]), float(ef["gf"]), "%s gf" % case["id"])
		_close(float(gf["log_gf"]), float(ef["log_gf"]), "%s log_gf" % case["id"])
		_close(float(gf["stuck_ratio"]), float(ef["stuck_ratio"]), "%s stuck_ratio" % case["id"])
		_check(String(gf["logic_status"]) == String(ef["logic_status"]), "%s logic_status" % case["id"])
		_check(int(gf["logic_solved"]) == int(ef["logic_solved"]), "%s logic_solved" % case["id"])
		_check(int(gf["logic_steps"]) == int(ef["logic_steps"]), "%s logic_steps" % case["id"])
		var by: Dictionary = gf["gf_by_transform"]
		var eby: Dictionary = ef["gf_by_transform"]
		for kind in Difficulty.TRANSFORMS:
			if by.get(kind, null) == null or eby.get(kind, null) == null:
				_check(by.get(kind, null) == null and eby.get(kind, null) == null,
					"%s gf[%s] 同步为空" % [case["id"], kind])
			else:
				_close(float(by[kind]), float(eby[kind]), "%s gf[%s]" % [case["id"], kind])
		covered.append(int(got["difficulty"]))
	var distinct: Dictionary = {}
	for t in covered:
		distinct[t] = true
	_check(distinct.size() >= 2, "golden 覆盖至少两个难度档，实际 %s" % str(distinct.keys()))
	return cases


func _verify_range() -> void:
	var text: String = FileAccess.get_file_as_string("res://data/levels.json")
	var raw: Variant = JSON.parse_string(text)
	if typeof(raw) != TYPE_DICTIONARY:
		_check(false, "levels.json 可读")
		return
	for bad in [0, 4, -1]:
		var copy: Dictionary = (raw as Dictionary).duplicate(true)
		copy["levels"][0]["difficulty"] = bad
		_check(Levels.parse_level_pack(copy).is_empty(), "拒绝 difficulty=%d" % bad)
	var ok_copy: Dictionary = (raw as Dictionary).duplicate(true)
	ok_copy["levels"][0]["difficulty"] = 3
	ok_copy["levels"][0]["difficulty_score"] = 1.25
	ok_copy["levels"][0]["difficulty_model"] = "difficulty-v1"
	ok_copy["levels"][0]["difficulty_features"] = {"gf": 2.0, "stuck_ratio": 0.0}
	var parsed: Dictionary = Levels.parse_level_pack(ok_copy)
	_check(not parsed.is_empty(), "接受 difficulty=3")
	if not parsed.is_empty():
		var first: Dictionary = parsed["levels"][0]
		_check(absf(float(first.get("difficulty_score", 0.0)) - 1.25) <= 1e-6,
			"保留 difficulty_score")
		_check(String(first.get("difficulty_model", "")) == "difficulty-v1",
			"保留 difficulty_model")
		_check(typeof(first.get("difficulty_features", null)) == TYPE_DICTIONARY,
			"保留 difficulty_features")


func _verify_runtime_labels() -> void:
	var tiers: Dictionary = {}
	for seed_value in [20261204, 20261205, 20261206]:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value
		var lv: Dictionary = Generator.generate_level(10, 10, 60, rng)
		_check(not lv.is_empty(), "种子 %d 生成成功" % seed_value)
		if lv.is_empty():
			continue
		var tier: int = int(lv.get("difficulty", 0))
		_check(tier >= 1 and tier <= 3, "种子 %d difficulty 在 1-3，实际 %d" % [seed_value, tier])
		_check(String(lv.get("difficulty_model", "")) == "difficulty-v1",
			"种子 %d 带难度模型版本" % seed_value)
		_check(lv.get("difficulty_score", null) != null, "种子 %d 带 difficulty_score" % seed_value)
		_check(lv.get("difficulty_features", null) != null, "种子 %d 带特征" % seed_value)
		# 复算一致性：运行时标签必须来自同一个评价器
		var again: Dictionary = Difficulty.evaluate({"clues": lv["clues"], "width": 10, "height": 10})
		_check(int(again["difficulty"]) == tier, "种子 %d 运行时标签可复现" % seed_value)
		_close(float(again["difficulty_score"]), float(lv["difficulty_score"]),
			"种子 %d 运行时 score 可复现" % seed_value)
		tiers[tier] = true
	_check(tiers.size() >= 2, "运行时标签不再恒为 1，实际档位 %s" % str(tiers.keys()))


func _verify_symmetry(cases: Array) -> void:
	if cases.is_empty():
		return
	var case: Dictionary = cases[0]
	var w: int = int(case["width"])
	var h: int = int(case["height"])
	var clues: Array = case["clues"]
	var base: Dictionary = Difficulty.evaluate({"clues": clues, "width": w, "height": h})
	var rot: Array = Difficulty.transform_clues(clues, w, h, "rot180")
	var rot_eval: Dictionary = Difficulty.evaluate({"clues": rot, "width": w, "height": h})
	_check(int(base["difficulty_features"]["gf_by_transform"].size()) == 4,
		"对称特征包含 4 个变换")
	_close(float(base["difficulty_features"]["gf"]), float(rot_eval["difficulty_features"]["gf"]),
		"旋转输入后对称平均 gf 不变")
