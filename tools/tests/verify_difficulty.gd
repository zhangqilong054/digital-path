## Headless 回归：统一难度模型（GDScript）与 Node golden 的一致性。
##
## 运行：
##   Godot_v4.7.2-stable_win64_console.exe --headless --path <项目> \
##     --script res://tools/verify_difficulty.gd
##
## 断言：
##   1. golden 中每关的 gf / log_gf / stuck_ratio / score / tier / censored 与 Node 一致
##   2. 两条边界样本（预算恰好等于最大 trial_nodes、抹掉线索 1）也与 Node 一致
##   3. 四种对称变换的 gf 与 golden 一致，且对旋转输入保持不变
##   4. levels.gd 拒绝 difficulty 0/4，接受 1-3
##   5. 运行时生成的关卡带真实难度标签（不再恒为 1），且与评价器复算一致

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
	var doc: Dictionary = _read_golden()
	_verify_fail_fast(doc)
	var checked := _verify_golden(doc)
	_verify_boundary(doc)
	_verify_range()
	_verify_runtime_labels()
	_verify_symmetry(checked)
	print("[difficulty-verify] %d 项断言，失败 %d 项" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


## 配置不可用时必须「不产出标签」，不能退回一套假归一化把所有人判成同一档。
func _verify_fail_fast(doc: Dictionary) -> void:
	var case: Dictionary = {}
	var cases: Array = doc.get("cases", [])
	if not cases.is_empty():
		case = cases[0]
	Difficulty.reload_config("res://data/__missing-difficulty-model.json")
	_check(not Difficulty.is_ready(), "配置缺失时 is_ready() 为 false")
	_check(Difficulty.config().is_empty(), "配置缺失时 config() 返回空字典")
	_check(not Difficulty.last_error().is_empty(), "配置缺失时 last_error() 有原因")
	var got: Dictionary = {}
	if not case.is_empty():
		got = Difficulty.evaluate({"clues": case["clues"], "width": int(case["width"]), "height": int(case["height"])})
	_check(got.is_empty(), "配置缺失时 evaluate() 返回空，而不是假档位")
	Difficulty.reload_config()
	_check(Difficulty.is_ready(), "reload_config() 后恢复正常")


func _verify_config() -> void:
	var cfg: Dictionary = Difficulty.config()
	_check(Difficulty.is_ready(), "配置已加载（失败原因：%s）" % Difficulty.last_error())
	_check(String(cfg.get("version", "")) == "difficulty-v1", "配置版本为 difficulty-v1")
	var norm: Dictionary = cfg.get("normalization", {})
	var gf_norm: Dictionary = norm.get("log_gf", {})
	var stuck_norm: Dictionary = norm.get("stuck_ratio", {})
	_check(float(gf_norm.get("std", 0.0)) > 0.0 and float(stuck_norm.get("std", 0.0)) > 0.0,
		"归一化标准差为正")
	var th: Dictionary = cfg.get("thresholds", {})
	_check(float(th.get("tier1_max", 0.0)) < float(th.get("tier3_min", 0.0)),
		"tier1_max 小于 tier3_min")


## 用（可选的）solver 覆盖重算一关；与 tools/difficulty.mjs 的 evaluateLevel 同口径。
func _evaluate_case(case: Dictionary, solver: Dictionary) -> Dictionary:
	var w: int = int(case["width"])
	var h: int = int(case["height"])
	var clues: Array = case["clues"]
	if solver.is_empty():
		return Difficulty.evaluate({"clues": clues, "width": w, "height": h})
	var cfg: Dictionary = Difficulty.config()
	if cfg.is_empty():
		return {}
	var cfg2: Dictionary = cfg.duplicate(true)
	var merged: Dictionary = (cfg2.get("solver", {}) as Dictionary).duplicate(true)
	for key in solver.keys():
		merged[key] = solver[key]
	cfg2["solver"] = merged
	var feats: Dictionary = Difficulty.compute_features(clues, w, h, {}, cfg2)
	if feats.is_empty():
		return {}
	var scored: Dictionary = Difficulty.score_features(feats, cfg2)
	return {
		"difficulty": int(scored["tier"]),
		"difficulty_score": float(scored["score"]),
		"difficulty_model": String(cfg2.get("version", "")),
		"difficulty_features": feats,
	}


func _compare_case(case_id: String, got: Dictionary, exp: Dictionary) -> void:
	if got.is_empty():
		_check(false, "%s 评价返回空" % case_id)
		return
	_check(int(got.get("difficulty", 0)) == int(exp["difficulty"]), "%s tier" % case_id)
	_close(float(got["difficulty_score"]), float(exp["difficulty_score"]), "%s score" % case_id)
	var gf: Dictionary = got["difficulty_features"]
	var ef: Dictionary = exp["difficulty_features"]
	_close(float(gf["gf"]), float(ef["gf"]), "%s gf" % case_id)
	_close(float(gf["log_gf"]), float(ef["log_gf"]), "%s log_gf" % case_id)
	_close(float(gf["stuck_ratio"]), float(ef["stuck_ratio"]), "%s stuck_ratio" % case_id)
	_check(String(gf["logic_status"]) == String(ef["logic_status"]), "%s logic_status" % case_id)
	_check(int(gf["logic_solved"]) == int(ef["logic_solved"]), "%s logic_solved" % case_id)
	_check(int(gf["logic_steps"]) == int(ef["logic_steps"]), "%s logic_steps" % case_id)
	_check(bool(gf["censored"]) == bool(ef["censored"]), "%s censored" % case_id)
	var by: Dictionary = gf["gf_by_transform"]
	var eby: Dictionary = ef["gf_by_transform"]
	for kind in Difficulty.TRANSFORMS:
		if by.get(kind, null) == null or eby.get(kind, null) == null:
			_check(by.get(kind, null) == null and eby.get(kind, null) == null,
				"%s gf[%s] 同步为空" % [case_id, kind])
		else:
			_close(float(by[kind]), float(eby[kind]), "%s gf[%s]" % [case_id, kind])


func _verify_golden(doc: Dictionary) -> Array:
	if doc.is_empty():
		return []
	var cases: Array = doc.get("cases", [])
	_check(cases.size() > 0, "golden 至少 1 关")
	var covered: Array = []
	for case in cases:
		var got: Dictionary = _evaluate_case(case, {})
		_compare_case(String(case["id"]), got, case["expected"])
		covered.append(int(got.get("difficulty", 0)))
	var distinct: Dictionary = {}
	for t in covered:
		distinct[t] = true
	_check(distinct.size() >= 2, "golden 覆盖至少两个难度档，实际 %s" % str(distinct.keys()))
	return cases


func _read_golden() -> Dictionary:
	var text: String = FileAccess.get_file_as_string("res://tools/difficulty_golden.json")
	if text.is_empty():
		_check(false, "difficulty_golden.json 可读")
		return {}
	var doc: Variant = JSON.parse_string(text)
	_check(typeof(doc) == TYPE_DICTIONARY, "golden 是对象")
	if typeof(doc) != TYPE_DICTIONARY:
		return {}
	return doc


## 两条边界样本：预算口径（含不含线索层）与「线索 1 缺失」的起点口径。
## 两者都只在违反关卡包不变式的输入上才会暴露，用常驻断言锁住。
func _verify_boundary(doc: Dictionary) -> void:
	if doc.is_empty():
		return
	var cases: Array = doc.get("boundary_cases", [])
	_check(cases.size() >= 2, "golden 含 2 条边界样本，实际 %d" % cases.size())
	for case in cases:
		var solver: Dictionary = case.get("solver", {})
		var got: Dictionary = _evaluate_case(case, solver)
		_compare_case(String(case["id"]), got, case["expected"])
		# 边界样本本身要「有区分度」：预算样本必须 censored=false，否则锁不住口径
		if solver.has("budget"):
			_check(got.get("difficulty_features", {}).get("censored", true) == false,
				"%s 在紧预算下不应判 censored" % case["id"])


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
