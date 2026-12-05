## 关卡来源与会话（纯逻辑，无节点依赖）
##
## 只回答一个问题：**这一局玩哪张棋盘**。
##   - 静态包 data/levels.json（24 关，精挑）
##   - 预生成池 data/levels-pool.json（165 关，随机抽 24 关进缓冲）
##   - 缓冲见底后由 level_pool 的后台线程续上
## 不碰棋盘状态、不碰 UI、不碰计时；线程的生命周期也由这里统一收口。
##
## 显示用的关卡号从 1 起顺序递增，与随机抽到的棋盘内容解耦；
## 特殊关规则同样按显示关卡号推导。

extends RefCounted

const Grid = preload("res://scripts/core/grid.gd")
const Levels = preload("res://scripts/core/levels.gd")
const LevelPool = preload("res://scripts/core/level_pool.gd")
const SequenceRule = preload("res://scripts/core/sequence_rule.gd")
const Rules = preload("res://scripts/core/rules.gd")

var pack: Dictionary = {}
var grid: Dictionary = {}
var levels: Array = []
var level_no: int = 1
var current: Dictionary = {}
var error: String = ""
var error_kind: String = ""     # "missing" | "invalid"
var pool = null

var _rng := RandomNumberGenerator.new()


## 读包 + 组缓冲 + 起池。返回 false 时读 error / error_kind。
func load_pack(level_path: String, pool_path: String, backlog_limit: int = Rules.BACKLOG_LIMIT) -> bool:
	_reset()
	if not FileAccess.file_exists(level_path):
		error = "关卡文件不存在: %s" % level_path
		error_kind = "missing"
		push_error("[digital-path] %s" % error)
		return false
	var raw: Variant = _read_json(level_path)
	if raw == null:
		error = "关卡文件不是合法 JSON: %s" % level_path
		error_kind = "invalid"
		return false
	pack = Levels.parse_level_pack(raw)
	if pack.is_empty():
		error = Levels.last_error()
		error_kind = "invalid"
		push_error("[digital-path] 关卡数据非法: %s" % error)
		return false

	grid = Grid.build_grid(int(pack["w"]), int(pack["h"]))
	levels = pack["levels"].duplicate()
	_rng.randomize()

	# 缓冲 = 静态 24 关 + 从预生成池抽 24 关；池缺失时沿用静态顺序（不打乱）
	var backlog: Array = levels.duplicate()
	var pool_raw: Variant = _read_json(pool_path)
	if pool_raw != null:
		var pool_pack: Dictionary = Levels.parse_level_pack(pool_raw)
		if pool_pack.is_empty():
			push_warning("[digital-path] 关卡池数据非法，仅用静态关卡: %s" % Levels.last_error())
		elif int(pool_pack["w"]) == int(pack["w"]) and int(pool_pack["h"]) == int(pack["h"]):
			var pool_levels: Array = pool_pack["levels"].duplicate()
			pool_levels.shuffle()
			backlog.append_array(pool_levels.slice(0, maxi(0, backlog_limit)))
		backlog.shuffle()

	pool = LevelPool.new()
	pool.setup(int(pack["w"]), int(pack["h"]), Rules.GEN_CLUES, backlog)
	return true


## 开局：有当前关就复用（退出后再进仍玩同一关），否则取一张。
func begin_level() -> Dictionary:
	if not current.is_empty():
		return current
	return _take_next(false)


## 下一关：显示关卡号 +1 并取一张新棋盘。
func next_level() -> Dictionary:
	return _take_next(true)


## 按静态包索引开局（回归 / 兜底），不改显示关卡号。
func start_index(index: int) -> Dictionary:
	if levels.is_empty():
		return {}
	current = levels[clampi(index, 0, levels.size() - 1)]
	return current


## 通关后丢弃这张棋盘；中途退出/失败保留，下次开始重玩同一关。
func discard_current() -> void:
	current = {}


func rule() -> Dictionary:
	return SequenceRule.for_level_no(level_no)


func level_count() -> int:
	return levels.size()


## 每帧轮询后台产出（开销很小）
func poll() -> void:
	if pool != null:
		pool.poll()


func stop() -> void:
	if pool != null:
		pool.stop()


func _take_next(advance: bool) -> Dictionary:
	if advance:
		level_no += 1
	var lv: Dictionary = {}
	if pool != null:
		lv = pool.take()
	if lv.is_empty() and not levels.is_empty():
		lv = _fallback_level(advance)
	current = lv
	return lv


## 池空的兜底：从静态包随机取一张。advance 时避开刚玩过的那张——
## 池被取空（连玩 40+ 关且后台生成跟不上）再随机撞上同一张，会让「下一关」
## 原地重复；回归探针在 80 轮里复现过（1/levels.size() 量级，不是小概率到可忽略）。
func _fallback_level(advance: bool) -> Dictionary:
	var lv: Dictionary = levels[_rng.randi_range(0, levels.size() - 1)]
	if not advance or current.is_empty() or levels.size() < 2:
		return lv
	var prev_id: String = String(current.get("id", ""))
	for _i in range(8):
		if String(lv.get("id", "")) != prev_id:
			break
		lv = levels[_rng.randi_range(0, levels.size() - 1)]
	return lv


func _reset() -> void:
	if pool != null:
		pool.stop()
	pool = null
	pack = {}
	grid = {}
	levels = []
	current = {}
	level_no = 1
	error = ""
	error_kind = ""


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed
