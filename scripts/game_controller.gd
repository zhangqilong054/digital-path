## 游戏入口：装配视图 + 关卡调度 + 笔画输入 + 反馈
##
## 挂在 scenes/main.tscn 根节点上。场景里只有这一个节点，棋盘 / HUD / 背景全部代码生成。
## 本文件只做编排，具体职责已下沉：
##   core/level_session.gd   这一局玩哪张棋盘（静态包 / 预生成池 / 关卡号）
##   core/stroke_input.gd    按下-拖动-松手该做什么（不碰 UI 与音效）
##   cli_args.gd             调试命令行参数
## 输入契约：按下已填数字起笔 → 拖动到空格依次落 anchor+1... → 拖到恰等于下一个数的格子合并两条线；
## 按下后不移动就松手 = 擦除该格（线索除外）。

extends Node

const Board = preload("res://scripts/core/board.gd")
const Grid = preload("res://scripts/core/grid.gd")
const Scoring = preload("res://scripts/core/scoring.gd")
const Rules = preload("res://scripts/core/rules.gd")
const SequenceRule = preload("res://scripts/core/sequence_rule.gd")
const LevelSession = preload("res://scripts/core/level_session.gd")
const StrokeInput = preload("res://scripts/core/stroke_input.gd")
const CliArgs = preload("res://scripts/cli_args.gd")
const Layout = preload("res://scripts/core/layout.gd")
const NPTheme = preload("res://scripts/ui/theme.gd")
const BoardView = preload("res://scripts/ui/board_view.gd")
const Hud = preload("res://scripts/ui/hud.gd")
const Overlay = preload("res://scripts/ui/overlay.gd")
const Backdrop = preload("res://scripts/ui/backdrop.gd")
const Platform = preload("res://scripts/platform.gd")
const AudioManager = preload("res://scripts/audio/audio_manager.gd")

const LEVEL_FILE := "res://data/levels.json"
const POOL_FILE := "res://data/levels-pool.json"

var _session = LevelSession.new()
var _stroke = StrokeInput.new()
var _grid: Dictionary = {}
var _board = null
var _view = null
var _hud = null
var _backdrop = null
var _audio = null                # AudioManager：BGM / 音效 / 双总线 / 音量
var _audio_ducked: bool = false  # 弹窗期间音乐压低的状态缓存（每帧 diff 后推给 AudioManager）
var _layout: Dictionary = {}
var _insets: Dictionary = {"top": 0.0, "bottom": 0.0}
var _conflicts: Array[int] = []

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
var _at_title: bool = true
var _error_cell: int = -1
var _incomplete_notified: bool = false
var _error_in_stroke: bool = false
var _press_consumed: bool = false
## 本局里锁是否已经开过：只用于「开锁瞬间」那一次环状反馈
var _lock_was_open: bool = false
## 玩法说明只在一局游戏里第一次进场时用 toast 报一次（顶区不再常驻这条）
var _onboard_shown: bool = false
## 首关引导：外部（截图工具 / 回归脚本）可在 add_child 之前置 true 跳过；
## --notut 也会置位。_ready 里用「或」合并，避免外部设置被命令行默认值覆盖。
var _skip_tutorial: bool = false
var _tutorial_step: int = 1

# 只读视图：关卡相关状态归 LevelSession 所有，这里仅转发给回归脚本与 HUD
var _level_no: int:
	get:
		return _session.level_no
	set(value):
		_session.level_no = value
var _current_level: Dictionary:
	get:
		return _session.current
	set(value):
		# 归 session 所有；setter 只为回归脚本重置局面（写 {} 等于丢弃当前棋盘）。
		# 没有 setter 时这种赋值会被 GDScript 静默丢弃，测试以为清空了其实没有。
		_session.current = value
var _rule_now: Dictionary = {}
var _rule: Dictionary:
	get:
		return _rule_now
var _pack: Dictionary:
	get:
		return _session.pack
var _pool:
	get:
		return _session.pool


func _ready() -> void:
	_grid = Grid.build_grid(10, 10)
	_compute_layout()
	# 桌面窗口限制最小尺寸：低于 360×640 时格子会掉到 29px 以下，按住拖动会频繁误触。
	# 移动端窗口由系统管理、headless 冒烟没有真实窗口，两种情况都不设。
	if DisplayServer.get_name() != "headless" and not OS.has_feature("mobile"):
		var win: Window = get_window()
		if win != null:
			win.min_size = Vector2i(int(Layout.MIN_W), int(Layout.MIN_H))

	_audio = AudioManager.new()
	add_child(_audio)

	_backdrop = Backdrop.new()
	add_child(_backdrop)
	_backdrop.setup(float(_layout["w"]), float(_layout["h"]),
		get_viewport().get_visible_rect().size.x, _brand_rect(), true)

	_view = BoardView.new()
	add_child(_view)
	_view.setup(_grid, int(_layout["cell"]))
	_view.position = Vector2(float(_layout["x"]) + (float(_layout["w"]) - _view.size.x) / 2.0,
		float(_layout["board_y"]) - _view.size.y / 2.0)

	_hud = Hud.new()
	add_child(_hud)
	_hud.size = Vector2(float(_layout["w"]), float(_layout["h"]))
	_hud.position = Vector2(float(_layout["x"]), 0)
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
		"set_music_volume": Callable(self, "set_music_volume"),
		"set_sfx_volume": Callable(self, "set_sfx_volume"),
	})
	_sync_settings()

	_load_levels()
	# 调试入口：--level N 跳过标题页直进第 N 关（特殊规则按关卡号生效）；
	# --board N 指定静态包第 N 关的棋盘内容；--debug 生命与提示不消耗。
	var dbg: Dictionary = _parse_debug_args(OS.get_cmdline_user_args())
	_debug = bool(dbg["debug"])
	_skip_tutorial = _skip_tutorial or bool(dbg["no_tutorial"])
	_board_index = int(dbg["board"])
	if int(dbg["level"]) > 0:
		_session.level_no = int(dbg["level"])
	if int(dbg["level"]) > 0 or _board_index > 0:
		start_level(_board_index - 1)


## 兼容回归脚本：解析逻辑在 cli_args.gd
func _parse_debug_args(args: PackedStringArray) -> Dictionary:
	return CliArgs.parse(args)


func _exit_tree() -> void:
	# 退出时切断播放器引用，避免音频服务端持有 playback 到进程结束。
	# 注意：headless 冒烟里若退出时 BGM 仍在播放，Godot 会打印 Ogg playback 的
	# ObjectDB 泄漏警告——这是混音线程要过若干帧才释放 playback 的引擎行为，
	# 游戏代码无法同步清掉（见 docs/design.md §3.4 已知问题）。
	if _audio != null:
		_audio.shutdown()
	_session.stop()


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


## 标题页品牌图形的位置由布局给出，避免窄屏与大标题/按钮打架
func _brand_rect() -> Rect2:
	if _layout.is_empty():
		return Rect2()
	return Rect2(
		float(_layout["x"]) + (float(_layout["w"]) - float(_layout["brand_w"])) / 2.0,
		float(_layout["brand_y"]), float(_layout["brand_w"]), float(_layout["brand_h"])
	)


func _rebuild_view() -> void:
	_compute_layout()
	_backdrop.setup(float(_layout["w"]), float(_layout["h"]),
		get_viewport().get_visible_rect().size.x, _brand_rect(), _at_title)
	if _view != null:
		_view.dispose()
	_view = BoardView.new()
	add_child(_view)
	_view.setup(_grid, int(_layout["cell"]))
	_view.position = Vector2(float(_layout["x"]) + (float(_layout["w"]) - _view.size.x) / 2.0,
		float(_layout["board_y"]) - _view.size.y / 2.0)
	_hud.size = Vector2(float(_layout["w"]), float(_layout["h"]))
	_hud.position = Vector2(float(_layout["x"]), 0)
	# 子节点顺序即绘制顺序：背景 → 棋盘 → HUD
	move_child(_view, _hud.get_index())
	# 棋盘尺寸变化时只重排几何，回调与当前状态原样保留
	_hud.relayout(_layout)
	_sync_settings()


func _load_levels() -> void:
	if not _session.load_pack(LEVEL_FILE, POOL_FILE):
		_hud.set_title("关卡加载失败" if String(_session.error_kind) == "missing" else "关卡数据非法")
		return
	if int(_session.grid["w"]) != int(_grid["w"]) or int(_session.grid["h"]) != int(_grid["h"]):
		_grid = _session.grid
		_rebuild_view()
	show_title()


## 回到标题页：不保存棋盘，下一次开始必然是原始线索布局。关卡号保持不变。
func show_title() -> void:
	_at_title = true
	_stroke.reset()
	_timer_started = false
	if _view != null:
		_view.visible = false
	if _backdrop != null:
		_backdrop.set_title_mode(true)
	if _hud != null:
		_hud.show_title(_session.level_no)


func exit_level() -> void:
	# 通关后这张棋盘已被用掉：销毁，下次开始向池子取新的一张；
	# 中途退出 / 失败退出则保留，下次开始重玩同一关。
	if _won:
		_session.discard_current()
	show_title()


## 标题页开始：退出后再进仍玩当前关；没有当前关才向池子取一张。
func start_random_level() -> void:
	_open_level(_session.begin_level())


## 按静态关卡索引开局（回归测试 / 兜底用）
func start_level(index: int) -> void:
	_open_level(_session.start_index(index))


func next_level() -> void:
	# 关卡号顺序 +1；取走一张新棋盘，旧棋盘随之被销毁
	_open_level(_session.next_level())


## 用给定关卡数据开局；棋盘每局都从原始线索重建，不恢复上次落子。
func _open_level(lv: Dictionary) -> void:
	if lv.is_empty():
		return
	_rule_now = _session.rule()
	_board = Board.new(lv, _grid)
	_at_title = false
	if _view != null:
		_view.visible = true
	if _backdrop != null:
		_backdrop.set_title_mode(false)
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
	_stroke.reset()
	_error_cell = -1
	_lock_was_open = _board.unlocked()

	_hud.hide_all()
	_hud.set_lives(Rules.MAX_ERRORS, Rules.MAX_ERRORS)
	_hud.set_title("第 %d 关" % _session.level_no)
	_hud.show_next(false)
	_hud.set_timer(0.0)
	_hud.set_hint_count(Rules.HINT_BUDGET)
	_hud.set_stars(0)
	# 特殊关（第 5 的倍数关）：等差 / 倍数编号映射，逻辑层不变
	if _view != null:
		_view.display_rule = _rule
	_hud.set_rule_tag(SequenceRule.short_label(_rule))
	_view.set_highlight(-1)
	_view.set_hint_target(-1)
	_redraw()
	# 首关第一次进入：先给 3 步引导（可跳过、只出现一次）。
	# 引导本身已经把玩法讲完，所以这条分支不再叠 toast，直接收尾。
	if _should_show_tutorial():
		_tutorial_step = 1
		_onboard_shown = true
		_hud.show_tutorial(1, Callable(self, "_tutorial_next"), Callable(self, "_tutorial_skip"))
		return
	# 顶区不再常驻玩法说明：第一次进普通关时用 toast 报一次（特殊关报规则本身）
	if not SequenceRule.label(_rule).is_empty():
		_hud.show_toast(SequenceRule.label(_rule))
	elif not _onboard_shown:
		_onboard_shown = true
		_hud.show_toast(_hud.gameplay_line())


## 引导只在「首关 + 没看过 + 没被显式关掉」时出现
func _should_show_tutorial() -> bool:
	if _skip_tutorial or _session.level_no != 1:
		return false
	return not Platform.get_instance().is_tutorial_seen()


func _tutorial_next() -> void:
	_tutorial_step += 1
	if _tutorial_step > Overlay.TUTORIAL_STEPS.size():
		_finish_tutorial()
		return
	_hud.show_tutorial(_tutorial_step, Callable(self, "_tutorial_next"), Callable(self, "_tutorial_skip"))


func _tutorial_skip() -> void:
	_finish_tutorial()


## 看完和跳过都算「看过」：引导的价值是一次性的，反复弹只会烦人
func _finish_tutorial() -> void:
	_tutorial_step = 1
	Platform.get_instance().set_tutorial_seen(true)


func request_restart() -> void:
	if _board == null:
		return
	if int(_board.filled()) <= int(_board.clue_numbers.size()):
		_open_level(_current_level)
		return
	_hud.show_confirm("已填的数字会清空，线索保留", Callable(self, "_do_restart"))


func _do_restart() -> void:
	_open_level(_current_level)


func do_undo() -> void:
	if _board == null or _won or _failed:
		return
	if _board.undo():
		_stroke.reset()
		_redraw()


func do_hint() -> void:
	if _at_title or _board == null or _session.pack.is_empty() or _won or _failed:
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
		_audio.play_sfx("hint")
		return
	_hints_used += 1
	_hud.set_hint_count(Rules.HINT_BUDGET - _hints_used)
	_view.set_hint_target(int(hint["cell"]))
	_hud.show_toast("提示：%d 在这里" % SequenceRule.display(int(hint["number"]), _rule))
	Platform.get_instance().vibrate("light")
	_audio.play_sfx("hint")


## 设置只有一条通路：Platform 保存 → AudioManager 执行 → HUD 显示。
## HUD 是「记录用户选择」的视图，不自己持有权威状态，因此每次都整体回灌。
func _sync_settings() -> void:
	if _hud == null:
		return
	var p = Platform.get_instance()
	var music_vol: float = p.is_music_volume()
	var sfx_vol: float = p.is_sfx_volume()
	if _audio != null:
		_audio.apply_settings(p.is_music_on(), p.is_sound_on(), music_vol, sfx_vol)
	_hud.set_settings(p.is_music_on(), p.is_sound_on(), p.is_vibration_on(), music_vol, sfx_vol)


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


## 拖动滑块：立即写盘并只更新对应总线，避免整包 apply_settings 干扰另一路音量。
func set_music_volume(value: float) -> void:
	var p = Platform.get_instance()
	p.set_music_volume(value)
	if _audio != null:
		_audio.set_music_volume(p.is_music_volume())
	_hud.set_settings(p.is_music_on(), p.is_sound_on(), p.is_vibration_on(),
		p.is_music_volume(), p.is_sfx_volume())


func set_sfx_volume(value: float) -> void:
	var p = Platform.get_instance()
	p.set_sfx_volume(value)
	if _audio != null:
		_audio.set_sfx_volume(p.is_sfx_volume())
	_hud.set_settings(p.is_music_on(), p.is_sound_on(), p.is_vibration_on(),
		p.is_music_volume(), p.is_sfx_volume())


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
		# 松手要先交给 HUD：滑块拖动结束时不落到棋盘松手逻辑
		var was_dragging: bool = _hud.handle_pointer_release()
		if _press_consumed:
			_press_consumed = false
			return
		if was_dragging:
			return
		_on_touch_end()


func _pointer_move(pos: Vector2) -> void:
	# 滑块拖动优先：设置面板打开时 blocks_board() 恒为真，必须在它之前处理
	if _hud.handle_pointer_move(pos):
		return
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
	if _stroke.press(cell, _board.num_at):
		_board.begin_stroke()
		_view.set_highlight(cell)
		_redraw()


func _on_touch_move(pos: Vector2) -> void:
	if _board == null or _won or _failed or not _stroke.active:
		return
	var cell: int = _cell_at(pos)
	if cell < 0:
		return
	var ev: Dictionary = _stroke.move(cell, _board)
	match String(ev["kind"]):
		"link":
			_timer_started = true
			_view.flash_edge(int(ev["from"]), int(ev["cell"]))
			if bool(ev["changed"]):
				Platform.get_instance().vibrate("light")
				_audio.play_sfx("link")
			_view.set_highlight(cell)
			_after_change()
		"place":
			_timer_started = true
			if bool(ev["key"]):
				_hud.show_toast("拿到钥匙 %d/%d" % [int(_board.collected_keys()), int(_board.keys.size())])
				Platform.get_instance().vibrate("medium")
				_view.pulse_cell(cell, "key")
				_audio.play_sfx("key")
			else:
				Platform.get_instance().vibrate("light")
				_view.pulse_cell(cell, "place")
				_audio.play_sfx("place")
			_view.set_highlight(cell)
			_after_change()
		"reject":
			var why: String = String(ev["why"])
			var want: int = int(ev["number"])
			if why == Board.REJECT_LOCKED:
				_hud.show_toast("锁还没开，还差 %d 把钥匙" % (int(_board.keys.size()) - int(_board.collected_keys())))
				Platform.get_instance().vibrate("light")
			else:
				_reject(why, want, cell)


func _on_touch_end() -> void:
	if _board == null or _failed:
		return
	var ev: Dictionary = _stroke.release(_board)
	if bool(ev["erased"]):
		_timer_started = true
		_view.set_highlight(-1)
		_after_change()
		return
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
		_audio.play_sfx("error")
		_redraw()
		return
	_lives = maxi(0, _lives - 1)
	_hud.set_lives(_lives, Rules.MAX_ERRORS)
	_hud.pulse_lives(_lives)
	_view.pulse_cell(cell, "error")
	_audio.play_sfx("error")
	if _stroke.active:
		_stroke.abort(_board)
		_view.set_highlight(-1)
	_redraw()
	if _lives > 0:
		return
	_failed = true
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
	# 开锁瞬间给一次环状反馈（锁图标是直接消失的，否则看起来像「突然空了」）
	if _board.lock >= 0 and _board.unlocked() and not _lock_was_open:
		_lock_was_open = true
		_view.unlock_fx(_board.lock)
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
		_stroke.reset()
		_view.set_highlight(-1)
		var difficulty: int = int(_current_level.get("difficulty", 1))
		_hud.set_title("第 %d 关 · 完成" % _session.level_no)
		_hud.show_next(true)
		var earn: int = Scoring.stars_for(_seconds, _hints_used, Rules.MAX_ERRORS - _lives, difficulty)
		_hud.set_stars(earn)
		_view.celebrate(earn)
		_hud.pulse_stars()
		_audio.play_sfx("win")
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
	# 状态栏拆三段交给 HUD：窄屏由 HUD 按优先级整段丢弃（锁状态 → 时间 → 钥匙数），
	# 而不是把整串截成「★ 1:50 · 钥匙 …」—— 钥匙数是本作唯一的门禁资源，最后才丢。
	var time_text: String = "★ %s" % NPTheme.fmt_time(target)
	var keys_text: String = "钥匙 %d/%d" % [
		int(_board.collected_keys()), int(_board.keys.size()),
	]
	var lock_text: String = "锁已开" if _board.unlocked() else "锁未开"
	var lower: String = "按住数字拖动连线 · 轻点已填数字擦除 · 八方向相邻"
	if not _rule.is_empty():
		lower = "特殊规则：%s · %s" % [SequenceRule.short_label(_rule), lower]
	_hud.set_status_parts(time_text, keys_text, lock_text, lower)


func _process(delta: float) -> void:
	# 每帧把后台生成好的棋盘搬进池；池不满时续开线程补充
	_session.poll()
	# 结算降音量要覆盖所有弹窗关闭路径（点按钮 / 取消 / 回标题），
	# 这些关闭都在 HUD 内部完成，控制器收不到回调，所以用每帧 diff。
	_sync_audio_duck()
	if _at_title or _won or _failed or _board == null or not _timer_started:
		return
	_seconds += delta
	_hud_tick += delta
	if _hud_tick >= 0.1:
		_hud_tick = 0.0
		_hud.set_timer(_seconds)


## 弹窗（通关 / 失败 / 重开确认）出现时压低音乐，关闭后恢复。
## 只在状态翻转时下发，避免每帧重起 tween；设置面板与标题页不算结算，不触发。
func _sync_audio_duck() -> void:
	if _audio == null or _hud == null:
		return
	var ducked: bool = _hud.has_modal()
	if ducked == _audio_ducked:
		return
	_audio_ducked = ducked
	_audio.set_music_ducked(ducked)
