## 项目唯一难度评价入口（纯逻辑，不依赖引擎节点）
##
## 契约与配置见 data/difficulty-model.json：
##   gf        四个对称变换下 trial_nodes / 空格数 的中位数，再做 log(1+gf)
##   logic     logic_solver 的 stuck_ratio = stuck_remaining / n
##   score     w_gf * z(log_gf) + w_logic * z(stuck_ratio)
##   tier      按配置阈值切 1/2/3；预算耗尽（censored）一律 3
##
## 运行时生成器、离线 Node/Python 工具与回归脚本共用同一份配置和同一套口径。
##
## 失败语义：配置缺失 / 解析失败 / 版本不符时 config() 返回空、evaluate() 返回空字典，
## 由调用方按「无难度标签」兜底；不会用假归一化硬算出一个人人相同的档位。

extends RefCounted

const Grid = preload("res://scripts/core/grid.gd")
const Solver = preload("res://scripts/core/solver.gd")
const LogicSolver = preload("res://scripts/core/logic_solver.gd")

const CONFIG_PATH := "res://data/difficulty-model.json"
const MODEL_VERSION := "difficulty-v1"
const TRANSFORMS := ["identity", "rot180", "flip_h", "flip_v"]

## 一关的原始特征。字段与 golden / Node / Python 的键一一对应；
## 用具名类型而非字典，是为了让 `feats.get("log_gf", 0.0)` 这类字符串键访问在编译期就能查错。
class Features:
	var gf: float = 0.0
	var log_gf: float = 0.0
	var gf_by_transform: Dictionary = {}
	var logic_status: String = ""
	var logic_solved: int = 0
	var logic_total: int = 0
	var logic_steps: int = 0
	var logic_max_chain: int = 0
	var logic_rule_counts: Dictionary = {}
	var stuck_ratio: float = 0.0
	var censored: bool = false
	var model: String = ""

	func to_dict() -> Dictionary:
		return {
			"gf": gf, "log_gf": log_gf, "gf_by_transform": gf_by_transform,
			"logic_status": logic_status, "logic_solved": logic_solved,
			"logic_total": logic_total, "logic_steps": logic_steps,
			"logic_max_chain": logic_max_chain, "logic_rule_counts": logic_rule_counts,
			"stuck_ratio": stuck_ratio, "censored": censored, "model": model,
		}


## 分档结果：score 与 tier 恒成对出现，省掉调用方再按字符串键拆一次字典。
class Verdict:
	var score: float = 0.0
	var tier: int = 1


static var _config: Dictionary = {}
static var _loaded: bool = false
static var _error: String = ""


## 配置可用时返回整份契约；缺失 / 解析失败 / 版本不符时返回空字典。
## 不再提供「兜底归一化」：std=0 会让所有关卡拿到同一个 score，
## 反而被阈值判成同一档，比明确失败更难排查。
static func config() -> Dictionary:
	if not _loaded:
		reload_config()
	return _config


## 最近一次加载失败的原因（成功时为空字符串）。
static func last_error() -> String:
	return _error


static func is_ready() -> bool:
	return not config().is_empty()


## 重新加载配置。path 可覆盖路径（回归脚本用来模拟缺失/坏配置）。
static func reload_config(path: String = CONFIG_PATH) -> void:
	_loaded = true
	_config = {}
	_error = ""
	if not FileAccess.file_exists(path):
		_error = "缺少配置 %s" % path
		push_error("[difficulty] %s，本次不产出难度标签" % _error)
		return
	var text: String = FileAccess.get_file_as_string(path)
	var raw: Variant = JSON.parse_string(text)
	if typeof(raw) != TYPE_DICTIONARY:
		_error = "配置解析失败 %s" % path
		push_error("[difficulty] %s，本次不产出难度标签" % _error)
		return
	var cfg: Dictionary = raw
	if String(cfg.get("version", "")) != MODEL_VERSION:
		_error = "配置版本不匹配: %s（期望 %s）" % [String(cfg.get("version", "")), MODEL_VERSION]
		push_error("[difficulty] %s，本次不产出难度标签" % _error)
		return
	_config = cfg


## 评价一关。grid 可传 Grid.build_grid 结果；缺省按 level.width/height 或平方根推断。
## 配置不可用或输入非法时返回空字典（调用方按「无难度标签」兜底，而不是拿一个假档位）。
static func evaluate(level: Dictionary, grid: Dictionary = {}) -> Dictionary:
	var cfg: Dictionary = config()
	if cfg.is_empty():
		push_error("[difficulty] 配置不可用（%s），跳过评价" % _error)
		return {}
	var clues: Array = level.get("clues", [])
	var gd: Dictionary = grid
	if gd.is_empty():
		gd = _grid_of(level, clues.size())
	if gd.is_empty():
		push_error("[difficulty] 无法确定棋盘尺寸")
		return {}
	var w: int = int(gd["w"])
	var h: int = int(gd["h"])
	var n: int = int(gd["n"])
	if clues.size() != n:
		push_error("[difficulty] clues 长度 %d 与棋盘 %d 不符" % [clues.size(), n])
		return {}

	var feats: Features = compute_features(clues, w, h, gd, cfg)
	if feats == null:
		return {}
	var v: Verdict = score_features(feats, cfg)
	return {
		"difficulty": v.tier,
		"difficulty_score": v.score,
		"difficulty_model": String(cfg.get("version", MODEL_VERSION)),
		"difficulty_features": feats.to_dict(),
	}


## 原始特征，不含归一化/分档；离线校准与一致性回归复用。失败返回 null（无特征可算）。
static func compute_features(clues: Array, w: int, h: int, grid: Dictionary = {}, cfg: Dictionary = {}) -> Features:
	var model: Dictionary = cfg if not cfg.is_empty() else config()
	if model.is_empty():
		push_error("[difficulty] 配置不可用，无法计算特征")
		return null
	var gd: Dictionary = grid
	if gd.is_empty():
		gd = Grid.build_grid(w, h)
	var n: int = int(gd["n"])
	var nb: Dictionary = gd["nb"]
	var solver_cfg: Dictionary = model.get("solver", {})
	var limit: int = int(solver_cfg.get("limit", 1))
	var budget: int = int(solver_cfg.get("budget", 200000))
	var logic_passes: int = int(solver_cfg.get("logic_max_passes", 60))

	var blanks: int = 0
	for v in clues:
		if int(v) == 0:
			blanks += 1

	var gf_by: Dictionary = {}
	var gf_values: Array = []
	var censored: bool = false
	for kind in TRANSFORMS:
		var t: Array = transform_clues(clues, w, h, String(kind))
		var res: Dictionary = Solver.count_solutions(nb, n, t, limit, budget, {}, w)
		if bool(res["exhausted"]) or int(res["count"]) < 1:
			censored = true
			gf_by[String(kind)] = null
			continue
		var gf: float = float(int(res["trial_nodes"])) / float(maxi(1, blanks))
		gf_by[String(kind)] = gf
		gf_values.append(gf)

	var gf_med: float = _median(gf_values) if not gf_values.is_empty() else float(maxi(1, blanks))
	var logic: Dictionary = LogicSolver.solve(clues, w, h, logic_passes)
	var feats := Features.new()
	feats.gf = gf_med
	feats.log_gf = log(1.0 + gf_med)
	feats.gf_by_transform = gf_by
	feats.logic_status = String(logic["status"])
	feats.logic_solved = int(logic["solved"])
	feats.logic_total = int(logic["total"])
	feats.logic_steps = int(logic["steps"])
	feats.logic_max_chain = int(logic["max_chain"])
	feats.logic_rule_counts = logic["rule_counts"].duplicate()
	feats.stuck_ratio = float(int(logic["stuck_remaining"])) / float(maxi(1, n))
	feats.censored = censored
	feats.model = String(model.get("version", MODEL_VERSION))
	return feats


## 把原始特征映射成 score 与 tier。censored（预算耗尽，解数不可信）恒为 3 档。
static func score_features(feats: Features, cfg: Dictionary = {}) -> Verdict:
	var model: Dictionary = cfg if not cfg.is_empty() else config()
	if model.is_empty():
		push_error("[difficulty] 配置不可用，无法分档")
		return Verdict.new()
	var v := Verdict.new()
	if feats.censored:
		v.score = 999.0
		v.tier = 3
		return v
	var norm: Dictionary = model.get("normalization", {})
	var weights: Dictionary = model.get("weights", {})
	var thresholds: Dictionary = model.get("thresholds", {})
	var z_gf: float = _z(feats.log_gf, norm.get("log_gf", {}))
	var z_stuck: float = _z(feats.stuck_ratio, norm.get("stuck_ratio", {}))
	var w_gf: float = float(weights.get("log_gf", 0.7))
	var w_stuck: float = float(weights.get("stuck_ratio", 0.3))
	v.score = w_gf * z_gf + w_stuck * z_stuck
	var t1: float = float(thresholds.get("tier1_max", 0.0))
	var t3: float = float(thresholds.get("tier3_min", 0.0))
	v.tier = 1
	if v.score >= t3:
		v.tier = 3
	elif v.score >= t1:
		v.tier = 2
	return v


## 单格索引的四种对称变换（identity / rot180 / flip_h / flip_v）。
static func transform_clues(clues: Array, w: int, h: int, kind: String) -> Array:
	var n: int = w * h
	var out: Array = []
	out.resize(n)
	for y in range(h):
		for x in range(w):
			var src: int = y * w + x
			if kind == "rot180":
				src = (h - 1 - y) * w + (w - 1 - x)
			elif kind == "flip_h":
				src = y * w + (w - 1 - x)
			elif kind == "flip_v":
				src = (h - 1 - y) * w + x
			out[y * w + x] = int(clues[src])
	return out


static func _grid_of(level: Dictionary, clue_count: int) -> Dictionary:
	if level.has("width") and level.has("height"):
		var w0: int = int(level["width"])
		var h0: int = int(level["height"])
		if w0 > 0 and h0 > 0 and w0 * h0 == clue_count:
			return Grid.build_grid(w0, h0)
	var side: int = int(round(sqrt(float(clue_count))))
	if side > 0 and side * side == clue_count:
		return Grid.build_grid(side, side)
	return {}


static func _median(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var s: Array = values.duplicate()
	s.sort()
	var m: int = s.size() / 2
	if s.size() % 2 == 1:
		return float(s[m])
	return (float(s[m - 1]) + float(s[m])) / 2.0


static func _z(value: float, norm: Dictionary) -> float:
	var mean: float = float(norm.get("mean", 0.0))
	var std: float = float(norm.get("std", 0.0))
	if std <= 0.0:
		return 0.0
	return (value - mean) / std
