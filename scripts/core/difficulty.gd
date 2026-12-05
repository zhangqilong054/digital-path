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

const Board = preload("res://scripts/core/board.gd")
const Solver = preload("res://scripts/core/solver.gd")
const LogicSolver = preload("res://scripts/core/logic_solver.gd")

const CONFIG_PATH := "res://data/difficulty-model.json"
const MODEL_VERSION := "difficulty-v1"
const TRANSFORMS := ["identity", "rot180", "flip_h", "flip_v"]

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


## 评价一关。grid 可传 Board.build_grid 结果；缺省按 level.width/height 或平方根推断。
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

	var feats: Dictionary = compute_features(clues, w, h, gd, cfg)
	if feats.is_empty():
		return {}
	var scored: Dictionary = score_features(feats, cfg)
	return {
		"difficulty": int(scored["tier"]),
		"difficulty_score": float(scored["score"]),
		"difficulty_model": String(cfg.get("version", MODEL_VERSION)),
		"difficulty_features": feats,
	}


## 原始特征，不含归一化/分档；离线校准与一致性回归复用。
static func compute_features(clues: Array, w: int, h: int, grid: Dictionary = {}, cfg: Dictionary = {}) -> Dictionary:
	var model: Dictionary = cfg if not cfg.is_empty() else config()
	if model.is_empty():
		push_error("[difficulty] 配置不可用，无法计算特征")
		return {}
	var gd: Dictionary = grid
	if gd.is_empty():
		gd = Board.build_grid(w, h)
	var n: int = int(gd["n"])
	var nb: Array = gd["nb"]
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
	var stuck_ratio: float = float(int(logic["stuck_remaining"])) / float(maxi(1, n))
	return {
		"gf": gf_med,
		"log_gf": log(1.0 + gf_med),
		"gf_by_transform": gf_by,
		"logic_status": String(logic["status"]),
		"logic_solved": int(logic["solved"]),
		"logic_total": int(logic["total"]),
		"logic_steps": int(logic["steps"]),
		"logic_max_chain": int(logic["max_chain"]),
		"logic_rule_counts": logic["rule_counts"].duplicate(),
		"stuck_ratio": stuck_ratio,
		"censored": censored,
		"model": String(model.get("version", MODEL_VERSION)),
	}


## 把原始特征映射成 score 与 tier。censored（预算耗尽，解数不可信）恒为 3 档。
static func score_features(feats: Dictionary, cfg: Dictionary = {}) -> Dictionary:
	var model: Dictionary = cfg if not cfg.is_empty() else config()
	if model.is_empty():
		push_error("[difficulty] 配置不可用，无法分档")
		return {"score": 0.0, "tier": 1}
	if bool(feats.get("censored", false)):
		return {"score": 999.0, "tier": 3}
	var norm: Dictionary = model.get("normalization", {})
	var weights: Dictionary = model.get("weights", {})
	var thresholds: Dictionary = model.get("thresholds", {})
	var z_gf: float = _z(float(feats.get("log_gf", 0.0)), norm.get("log_gf", {}))
	var z_stuck: float = _z(float(feats.get("stuck_ratio", 0.0)), norm.get("stuck_ratio", {}))
	var w_gf: float = float(weights.get("log_gf", 0.7))
	var w_stuck: float = float(weights.get("stuck_ratio", 0.3))
	var score: float = w_gf * z_gf + w_stuck * z_stuck
	var t1: float = float(thresholds.get("tier1_max", 0.0))
	var t3: float = float(thresholds.get("tier3_min", 0.0))
	var tier: int = 1
	if score >= t3:
		tier = 3
	elif score >= t1:
		tier = 2
	return {"score": score, "tier": tier}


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
			return Board.build_grid(w0, h0)
	var side: int = int(round(sqrt(float(clue_count))))
	if side > 0 and side * side == clue_count:
		return Board.build_grid(side, side)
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
