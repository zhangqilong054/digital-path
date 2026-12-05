## 游戏入口：输入状态机 + 关卡调度（number-path → digital-path 移植）
##
## 挂在 scenes/main.tscn 根节点上。场景里只有这一个节点，棋盘 / HUD / 背景全部代码生成。
## 输入契约：按下已填数字起笔 → 拖动到空格依次落 anchor+1... → 拖到恰等于下一个数的格子合并两条线；
## 按下后不移动就松手 = 擦除该格（线索除外）。

extends Node

const Board = preload("res://scripts/core/board.gd")
const Grid = preload("res://scripts/core/grid.gd")
const Scoring = preload("res://scripts/core/scoring.gd")
const Rules = preload("res://scripts/core/rules.gd")
const Levels = preload("res://scripts/core/levels.gd")
const Layout = preload("res://scripts/core/layout.gd")
const NPTheme = preload("res://scripts/ui/theme.gd")
const BoardView = preload("res://scripts/ui/board_view.gd")
const Hud = preload("res://scripts/ui/hud.gd")
const Backdrop = preload("res://scripts/ui/backdrop.gd")
const Platform = preload("res://scripts/platform.gd")

const LEVEL_FILE := "res://data/levels.json"
const POOL_FILE := "res://data/levels-pool.json"
const Generator = preload("res://scripts/core/generator.gd")
const LevelPool = preload("res://scripts/core/level_pool.gd")
const SequenceRule = preload("res://scripts/core/sequence_rule.gd")

var _pack: Dictionary = {}
var _grid: Dictionary = {}
var _board = null
var _view = null
var _hud = null
var _backdrop = null
var _audio: AudioStreamPlayer = null
var _music_audio: AudioStreamPlayer = null
var _layout: Dictionary = {}
var _insets: Dictionary = {"top": 0.0, "bottom": 0.0}
var _conflicts: Array[int] = []

# 笔画状态
var _stroking: bool = false
var _anchor: int = 0
var _step: int = 0
var _last_cell: int = -1
var _pressed_cell: int = -1
var _moved: bool = false
var _placed_in_stroke: int = 0
var _press_consumed: bool = false

# 计时 / 容错 / 提示
var _seconds: float = 0.0
var _timer_started: bool = false
var _hud_tick: float = 0.0
var _won: bool = false
var _failed: bool = false
var _lives: int = Rules.MAX_ERRORS
var _hints_used: int = 0
var _debug: bool = false       # --debug：生命与提示不消耗（调试用）
var _board_index: int = 0      # --board N：静态包第 N 关的棋盘内容（1 起）
var _rng := RandomNumberGenerator.new()
# 显示用的关卡号：从 1 起顺序递增，与随机抽取的内容索引解耦
var _level_no: int = 1
# 5 张棋盘池 + 当前关卡数据（退出/重开复用，不重新取牌）
var _pool = null
var _current_level: Dictionary = {}
# 特殊关显示编号映射（等差 / 倍数）；普通关为空字典。逻辑层始终用内部编号。
var _rule: Dictionary = {}
var _at_title: bool = true
var _error_cell: int = -1
var _incomplete_notified: bool = false
var _error_in_stroke: bool = false


func _ready() -> void:
	_grid = Grid.build_grid(10, 10)
	_compute_layout()
	_rng.randomize()

	_audio = AudioStreamPlayer.new()
	add_child(_audio)
	Platform.get_instance().attach_player(_audio)
	_music_audio = AudioStreamPlayer.new()
	_music_audio.volume_db = -6.0
	add_child(_music_audio)
	Platform.get_instance().attach_music_player(_music_audio)

	_backdrop = Backdrop.new()
	add_child(_backdrop)
	_backdrop.setup(float(_layout["w"]), float(_layout["h"]))

	_view = BoardView.new()
	add_child(_view)
	_view.setup(_grid, int(_layout["cell"]))
	_view.position = Vector2((float(_layout["w"]) - _view.size.x) / 2.0,
		float(_layout["board_y"]) - _view.size.y / 2.0)

	_hud = Hud.new()
	add_child(_hud)
	_hud.size = Vector2(float(_layout["w"]), float(_layout["h"]))
	_hud.position = Vector2(0, 0)
	_hud.setup(_layout, {
		"undo": Callable(self, "do_undo"),
		"restart": Callable(self, "request_restart"),
		"next": Callable(self, "next_level"),
		"hint": Callable(self, "do_hint"),
		"start_title_level": Callable(self, "start_random_level"),
		"exit_level": Callable(self, "exit_level"),
		"toggle_music": Callable(self, "toggle_music"),
		"toggle_sound": Callable(self, "toggle_sound"),
		"toggle_vibration": Callable(self, "toggle_vibration"),
	}, true)
	_sync_settings()

	_load_levels()
	# 调试入口：--level N 跳过标题页直进第 N 关（特殊规则按关卡号生效）；
	# --board N 指定静态包第 N 关的棋盘内容；--debug 生命与提示不消耗。
	var dbg: Dictionary = _parse_debug_args(OS.get_cmdline_user_args())
	_debug = bool(dbg["debug"])
	_board_index = int(dbg["board"])
	if int(dbg["level"]) > 0:
		_level_no = int(dbg["level"])
	if int(dbg["level"]) > 0 or _board_index > 0:
		start_level(_board_index - 1)


## 解析调试参数；支持 "--x V" 与 "--x=V" 两种写法。
##   --level N  关卡号（影响特殊规则），0 = 不指定
##   --board N  静态包第 N 关棋盘内容（1 起），0 = 首关
##   --debug    生命与提示不消耗
## 无参数返回全默认值（正常进标题页）。
func _parse_debug_args(args: PackedStringArray) -> Dictionary:
	var out: Dictionary = {"level": 0, "board": 0, "debug": false}
	var i: int = 0
	while i < args.size():
		var a: String = String(args[i])
		var val: String = ""
		var has_val: bool = false
		var eq: int = a.find("=")
		if eq > 0:
			val = a.substr(eq + 1)
			a = a.substr(0, eq)
			has_val = true
		elif i + 1 < args.size() and not String(args[i + 1]).begins_with("--"):
			val = String(args[i + 1])
			has_val = true
		if a == "--level" and has_val:
			out["level"] = maxi(0, val.to_int())
		elif a == "--board" and has_val:
			out["board"] = maxi(0, val.to_int())
		elif a == "--debug":
			out["debug"] = true
		i += 1
	return out


func _exit_tree() -> void:
	# 退出时断开音频播放器，避免音频服务端持有 playback 到进程结束
	if _music_audio != null:
		_music_audio.stop()
		_music_audio.stream = null
	var p = Platform.get_instance()
	p.attach_player(null)
	p.attach_music_player(null)
	if _pool != null:
		_pool.stop()


## 安全区：刘海 / Home 条只挤压信息区，棋盘仍居中。异常值按无安全区处理。
func _compute_layout() -> void:
	var visible: Vector2 = get_viewport().get_visible_rect().size
	var h: float = visible.y
	var top: float = 0.0
	var bottom: float = 0.0
	if OS.has_feature("mobile"):
		var screen: Vector2i = DisplayServer.screen_get_size()
		var safe: Rect2i = DisplayServer.get_display_safe_area()
		if screen.y > 0:
			top = float(safe.position.y) / float(screen.y) * h
			bottom = float(screen.y - safe.position.y - safe.size.y) / float(screen.y) * h
			if top > h * 0.25 or bottom > h * 0.25:
				top = 0.0
				bottom = 0.0
	_insets = {"top": top, "bottom": bottom}
	_layout = Layout.compute_hud_layout(
		visible.x, h, int(_grid["w"]), int(_grid["h"]), _insets, Layout.DESIGN_W
	)


func _rebuild_view() -> void:
	_compute_layout()
	_backdrop.setup(float(_layout["w"]), float(_layout["h"]))
	if _view != null:
		_view.dispose()
	_view = BoardView.new()
	add_child(_view)
	_view.setup(_grid, int(_layout["cell"]))
	_view.position = Vector2((float(_layout["w"]) - _view.size.x) / 2.0,
		float(_layout["board_y"]) - _view.size.y / 2.0)
	# 子节点顺序即绘制顺序：背景 → 棋盘 → HUD
	move_child(_view, _hud.get_index())
	_hud.setup(_layout, _hud._cb, true)
	var p = Platform.get_instance()
	_hud.restore({
		"title": "第 %d 关" % _level_no, "seconds": _seconds,
		"lives": _lives, "totalLives": Rules.MAX_ERRORS,
		"hintRemaining": maxi(Rules.HINT_BUDGET - _hints_used, 0),
		"musicOn": p.is_music_on(), "soundOn": p.is_sound_on(), "vibrationOn": p.is_vibration_on(),
		"stars": _hud.stars,
		"nextVisible": _won and not _failed, "undoEnabled": _board != null and _board.can_undo(),
	})


func _load_levels() -> void:
	if not FileAccess.file_exists(LEVEL_FILE):
		_hud.set_title("关卡加载失败")
		push_error("[digital-path] 关卡文件不存在: %s" % LEVEL_FILE)
		return
	var f := FileAccess.open(LEVEL_FILE, FileAccess.READ)
	if f == null:
		_hud.set_title("关卡加载失败")
		return
	var raw: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if raw == null:
		_hud.set_title("关卡数据非法")
		return
	_pack = Levels.parse_level_pack(raw)
	if _pack.is_empty():
		_hud.set_title("关卡数据非法")
		push_error("[digital-path] %s" % Levels.last_error())
		return
	if int(_pack["w"]) != int(_grid["w"]) or int(_pack["h"]) != int(_grid["h"]):
		_grid = Grid.build_grid(int(_pack["w"]), int(_pack["h"]))
		_rebuild_view()

	# 预生成池：静态 24 关 + data/levels-pool.json 的一部分。
	# 只取一部分作缓冲（约玩 40 关后见底），之后交给后台线程实时生成，避免全程只吃预生成。
	var backlog: Array = _pack["levels"].duplicate()
	var pool_raw: Variant = _read_json(POOL_FILE)
	if pool_raw != null:
		var pool_pack: Dictionary = Levels.parse_level_pack(pool_raw)
		if pool_pack.is_empty():
			push_warning("[digital-path] 关卡池数据非法，仅用静态关卡: %s" % Levels.last_error())
		elif int(pool_pack["w"]) == int(_pack["w"]) and int(pool_pack["h"]) == int(_pack["h"]):
			var pool_levels: Array = pool_pack["levels"].duplicate()
			pool_levels.shuffle()
			backlog.append_array(pool_levels.slice(0, Rules.BACKLOG_LIMIT))
		backlog.shuffle()
	_pool = LevelPool.new()
	_pool.setup(int(_pack["w"]), int(_pack["h"]), Rules.GEN_CLUES, backlog)
	show_title()


func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed


## 回到标题页：不保存棋盘，下一次开始必然是原始线索布局。关卡号保持不变。
func show_title() -> void:
	_at_title = true
	_stroking = false
	_press_consumed = false
	_timer_started = false
	if _view != null:
		_view.visible = false
	if _hud != null:
		_hud.show_title(_level_no)


func exit_level() -> void:
	# 通关后这张棋盘已被用掉：销毁，下次开始向池子取新的一张；
	# 中途退出 / 失败退出则保留，下次开始重玩同一关。
	if _won:
		_current_level = {}
	show_title()


## 标题页开始：退出后再进仍玩当前关；没有当前关才向池子取一张。
func start_random_level() -> void:
	if not _current_level.is_empty():
		start_level_data(_current_level)
		return
	_take_next_level(false)


## 从 5 张池里取一张新棋盘；池空时退回静态关卡随机抽，保证永远有得玩。
## advance_no = true 表示这是「下一关」，显示关卡号 +1。
func _take_next_level(advance_no: bool) -> void:
	if advance_no:
		_level_no += 1
	var lv: Dictionary = {}
	if _pool != null:
		lv = _pool.take()
	if lv.is_empty():
		var levels: Array = _pack.get("levels", [])
		if levels.is_empty():
			return
		lv = levels[_rng.randi_range(0, levels.size() - 1)]
	start_level_data(lv)


## 按静态关卡索引开局（回归测试 / 兜底用）
func start_level(index: int) -> void:
	var levels: Array = _pack.get("levels", [])
	if levels.is_empty():
		return
	start_level_data(levels[clampi(index, 0, levels.size() - 1)])


## 用给定关卡数据开局；棋盘每局都从原始线索重建，不恢复上次落子。
func start_level_data(lv: Dictionary) -> void:
	if lv.is_empty():
		return
	_current_level = lv
	_board = Board.new(lv, _grid)
	_at_title = false
	if _view != null:
		_view.visible = true
	_hud.show_game()
	_won = false
	_failed = false
	_lives = Rules.MAX_ERRORS
	_hints_used = 0
	_error_cell = -1
	_error_in_stroke = false
	_incomplete_notified = false
	_seconds = 0.0
	_timer_started = false
	_hud_tick = 0.0
	_stroking = false
	_last_cell = -1
	_pressed_cell = -1
	_press_consumed = false

	_hud.hide_all()
	_hud.set_lives(Rules.MAX_ERRORS, Rules.MAX_ERRORS)
	_hud.set_title("第 %d 关" % _level_no)
	_hud.show_next(false)
	_hud.set_timer(0.0)
	_hud.set_hint_count(Rules.HINT_BUDGET)
	_hud.set_stars(0)
	# 特殊关（第 5 的倍数关）：等差 / 倍数编号映射，逻辑层不变
	_rule = SequenceRule.for_level_no(_level_no)
	if _view != null:
		_view.display_rule = _rule
	_hud.set_rule_tag(SequenceRule.short_label(_rule))
	_view.set_highlight(-1)
	_view.set_hint_target(-1)
	_redraw()
	if not SequenceRule.label(_rule).is_empty():
		_hud.show_toast(SequenceRule.label(_rule))


func next_level() -> void:
	# 关卡号顺序 +1；取走一张新棋盘，旧棋盘随之被销毁
	_take_next_level(true)


func request_restart() -> void:
	if _board == null:
		return
	if int(_board.filled()) <= int(_board.clue_numbers.size()):
		start_level_data(_current_level)
		return
	_hud.show_confirm("已填的数字会清空，线索保留", Callable(self, "_do_restart"))


func _do_restart() -> void:
	start_level_data(_current_level)


func do_undo() -> void:
	if _board == null or _won or _failed:
		return
	if _board.undo():
		_stroking = false
		_redraw()


func do_hint() -> void:
	if _at_title or _board == null or _pack.is_empty() or _won or _failed:
		return
	if _hints_used >= Rules.HINT_BUDGET:
		_hud.show_toast("提示次数已用完")
		return
	var hint: Dictionary = Board.next_hint(_board, _current_level["solution"])
	if hint.is_empty():
		_hud.show_toast("暂时没有可用提示")
		return
	if _debug:
		_hints_used = 0
		_hud.set_hint_count(Rules.HINT_BUDGET)
		_view.set_hint_target(int(hint["cell"]))
		_hud.show_toast("提示：%d 在这里（调试模式不消耗）" % SequenceRule.display(int(hint["number"]), _rule))
		Platform.get_instance().vibrate("light")
		Platform.get_instance().play_sound("hint")
		return
	_hints_used += 1
	_hud.set_hint_count(Rules.HINT_BUDGET - _hints_used)
	_view.set_hint_target(int(hint["cell"]))
	_hud.show_toast("提示：%d 在这里" % SequenceRule.display(int(hint["number"]), _rule))
	Platform.get_instance().vibrate("light")
	Platform.get_instance().play_sound("hint")


func _sync_settings() -> void:
	if _hud == null:
		return
	var p = Platform.get_instance()
	_hud.set_settings(p.is_music_on(), p.is_sound_on(), p.is_vibration_on())


func toggle_music() -> void:
	var p = Platform.get_instance()
	p.set_music_on(not p.is_music_on())
	_sync_settings()


func toggle_sound() -> void:
	var p = Platform.get_instance()
	p.set_sound_on(not p.is_sound_on())
	_sync_settings()


func toggle_vibration() -> void:
	var p = Platform.get_instance()
	p.set_vibration_on(not p.is_vibration_on())
	_sync_settings()


# ---------- 输入 ----------

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var e: InputEventScreenTouch = event
		if e.index != 0:
			return
		_pointer(e.position, e.pressed)
	elif event is InputEventMouseButton:
		var e: InputEventMouseButton = event
		if e.button_index != MOUSE_BUTTON_LEFT:
			return
		_pointer(e.position, e.pressed)
	elif event is InputEventScreenDrag:
		var e: InputEventScreenDrag = event
		if e.index == 0:
			_pointer_move(e.position)
	elif event is InputEventMouseMotion:
		var e: InputEventMouseMotion = event
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_pointer_move(e.position)


func _pointer(pos: Vector2, pressed: bool) -> void:
	if pressed:
		_press_consumed = _hud.handle_pointer(pos, true)
		if _press_consumed:
			return
		if _board == null or _won or _failed:
			return
		_on_touch_start(pos)
	else:
		if _press_consumed:
			_press_consumed = false
			return
		_on_touch_end()


func _pointer_move(pos: Vector2) -> void:
	if _press_consumed or _hud.blocks_board():
		return
	_on_touch_move(pos)


func _cell_at(pos: Vector2) -> int:
	if _view == null:
		return -1
	# Control 没有 Node2D.to_local()；用画布逆变换把输入坐标换算到棋盘本地坐标。
	return _view.cell_at_local(_view.get_global_transform_with_canvas().affine_inverse() * pos)


func _on_touch_start(pos: Vector2) -> void:
	var cell: int = _cell_at(pos)
	if cell < 0:
		return
	_view.set_hint_target(-1)
	_error_in_stroke = false
	if _error_cell >= 0:
		_error_cell = -1
		_redraw()
	_pressed_cell = cell
	_moved = false
	_placed_in_stroke = 0
	var k: int = int(_board.num_at[cell])
	if k > 0:
		_stroking = true
		_anchor = k
		_step = 0
		_last_cell = cell
		_board.begin_stroke()
		_view.set_highlight(cell)
		_redraw()
	else:
		_stroking = false


func _on_touch_move(pos: Vector2) -> void:
	if _board == null or _won or _failed or not _stroking:
		return
	var cell: int = _cell_at(pos)
	if cell < 0:
		return
	if cell != _pressed_cell:
		_moved = true
	if cell == _last_cell:
		return
	var want: int = _anchor + _step + 1
	if want > int(_grid["n"]):
		return
	var cur: int = int(_board.num_at[cell])
	if cur == want:
		var from: int = _last_cell
		if _board.link(from, cell):
			_timer_started = true
			_view.flash_edge(from, cell)
			Platform.get_instance().vibrate("light")
			Platform.get_instance().play_sound("link")
		_step += 1
		_last_cell = cell
		_view.set_highlight(cell)
		_after_change()
		return
	if cur != 0:
		return

	var keys_before: int = int(_board.collected_keys())
	var why: String = _board.place(want, cell)
	if why != "":
		if why == Board.REJECT_LOCKED:
			_hud.show_toast("锁还没开，还差 %d 把钥匙" % (int(_board.keys.size()) - int(_board.collected_keys())))
			Platform.get_instance().vibrate("light")
		else:
			_reject(why, want, cell)
		return
	_step += 1
	_last_cell = cell
	_placed_in_stroke += 1
	_timer_started = true
	if int(_board.collected_keys()) > keys_before:
		_hud.show_toast("拿到钥匙 %d/%d" % [int(_board.collected_keys()), int(_board.keys.size())])
		Platform.get_instance().vibrate("medium")
		_view.pulse_cell(cell, "key")
		Platform.get_instance().play_sound("key")
	else:
		Platform.get_instance().vibrate("light")
		_view.pulse_cell(cell, "place")
		Platform.get_instance().play_sound("place")
	_view.set_highlight(cell)
	_after_change()


func _on_touch_end() -> void:
	if _board == null or _failed:
		return
	if _stroking:
		if not _moved and _placed_in_stroke == 0 and _pressed_cell >= 0:
			if _board.erase(_pressed_cell):
				_timer_started = true
				_board.commit_stroke()
				_stroking = false
				_view.set_highlight(-1)
				_after_change()
				return
		_board.commit_stroke()
		_stroking = false
	_view.set_highlight(-1)
	_redraw()


# ---------- 反馈 ----------

func _reject(why: String, want: int, cell: int) -> void:
	var msg: String = ""
	var shown: int = SequenceRule.display(want, _rule)
	if why == Board.REJECT_TAKEN:
		msg = "%d 已经存在" % shown
	elif why == Board.REJECT_MISS_NEXT:
		msg = "%d 还必须挨着 %d" % [shown, SequenceRule.display(want + 1, _rule)]
	elif why == Board.REJECT_NOT_NEAR:
		msg = "%d 必须挨着 %d" % [shown, SequenceRule.display(want - 1, _rule)]
	elif why == Board.REJECT_OCCUPIED:
		msg = "这格已经有数了"
	if msg.is_empty():
		return
	_hud.show_toast(msg)
	Platform.get_instance().vibrate("medium")
	_register_error(cell)


## 一次错误 = 一次笔画内首次非法落子 / 首次新出现的无解冲突。
## 错误会立即断开当前笔画：本笔已合法落子照常提交，但必须重新按下格子才能继续连。
func _register_error(cell: int) -> void:
	if _won or _failed or _error_in_stroke:
		return
	_error_in_stroke = true
	_error_cell = cell
	if _debug:
		# 调试模式：只保留报错表现，不扣生命、不会失败
		_view.pulse_cell(cell, "error")
		Platform.get_instance().play_sound("error")
		_redraw()
		return
	_lives = maxi(0, _lives - 1)
	_hud.set_lives(_lives, Rules.MAX_ERRORS)
	_hud.pulse_lives(_lives)
	_view.pulse_cell(cell, "error")
	Platform.get_instance().play_sound("error")
	if _stroking:
		_board.commit_stroke()
		_stroking = false
		_last_cell = -1
		_pressed_cell = -1
		_view.set_highlight(-1)
	_redraw()
	if _lives > 0:
		return
	_failed = true
	_stroking = false
	_view.set_highlight(-1)
	_hud.show_next(false)
	_hud.show_fail(Callable(self, "_do_restart"))
	Platform.get_instance().vibrate("heavy")


func _after_change() -> void:
	var before: Dictionary = {}
	for c in _conflicts:
		before[c] = true
	_redraw()
	if _board == null:
		return
	for c in _conflicts:
		if not before.has(c):
			_register_error(c)
			return
	if _board.solved() and not _board.complete_path():
		if not _incomplete_notified:
			_incomplete_notified = true
			var segs: Array = _board.segments()
			_hud.show_toast("还有 %d 段线没连起来" % segs.size() if segs.size() > 1 else "线还没连成一条")
		return
	if _board.complete_path():
		_won = true
		_stroking = false
		_view.set_highlight(-1)
		var difficulty: int = int(_current_level.get("difficulty", 1))
		_hud.set_title("第 %d 关 · 完成" % _level_no)
		_hud.show_next(true)
		var earn: int = Scoring.stars_for(_seconds, _hints_used, Rules.MAX_ERRORS - _lives, difficulty)
		_hud.set_stars(earn)
		_view.celebrate()
		_hud.pulse_stars()
		Platform.get_instance().play_sound("win")
		_hud.show_finish(
			_seconds, int(_board.linked_count()), int(_grid["n"]),
			Callable(self, "next_level"), Callable(self, "_do_restart"),
			earn, true
		)
		Platform.get_instance().vibrate("heavy")


func _redraw() -> void:
	if _board == null or _view == null or _hud == null:
		return
	_board.conflicts(_conflicts)
	_view.render(_board, _conflicts, _error_cell)
	# 特殊关：进度条里的线段区间也按显示编号展示
	var shown_segs: Array = []
	if not _rule.is_empty():
		for seg in _board.segments():
			shown_segs.append([SequenceRule.display(int(seg[0]), _rule), SequenceRule.display(int(seg[1]), _rule)])
	else:
		shown_segs = _board.segments()
	_hud.set_progress(int(_board.filled()), shown_segs, int(_board.linked_count()), int(_grid["n"]))
	_hud.set_undo_enabled(_board.can_undo())
	_sync_meta()


func _sync_meta() -> void:
	if _board == null:
		return
	var difficulty: int = int(_current_level.get("difficulty", 1))
	var target: int = Scoring.target_seconds(difficulty)
	# 随机关卡、不保存成绩，只显示当前局目标与道具状态
	var upper: String = "3★ %s 内 · 钥匙 %d/%d · 锁%s" % [
		NPTheme.fmt_time(target), int(_board.collected_keys()), int(_board.keys.size()),
		"已开" if _board.unlocked() else "未开",
	]
	var lower: String = "按住数字拖动连线 · 轻点已填数字擦除 · 八方向相邻"
	if not _rule.is_empty():
		lower = "特殊规则：%s · %s" % [SequenceRule.short_label(_rule), lower]
	_hud.set_info_lines(upper, lower)


func _process(delta: float) -> void:
	# 每帧把后台生成好的棋盘搬进池；池不满时续开线程补充
	if _pool != null:
		_pool.poll()
	if _at_title or _won or _failed or _board == null or not _timer_started:
		return
	_seconds += delta
	_hud_tick += delta
	if _hud_tick >= 0.1:
		_hud_tick = 0.0
		_hud.set_timer(_seconds)
