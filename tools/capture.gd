## 截图工具（仅开发用，不进游戏逻辑）
## 运行（必须带窗口，headless 拿不到渲染结果）：
##   Godot.console.exe --path . --resolution 720x900 \
##     --script res://tools/capture.gd -- --shot=game --level=1
## 参数（-- 之后）：
##   --shot=名字        输出 docs/screenshots/<名字>.png
##   --level=N          交给 game_controller 跳过标题页直进第 N 关
##   --scene=title|game|settings|settings-game|finish|fail|confirm
##   --viewport=WxH     离屏渲染到该尺寸的 SubViewport（窗口本身不放大）。
##                      用于超过桌面高度的尺寸（如 720x2340）：窗口会被系统钳到屏幕高度，
##                      直接 --resolution 只能拿到 720x1055。
##   --tut=N            保留首关引导并翻到第 N 步（拍引导样张用）。不带则一律关掉引导，
##                      否则模态会盖住棋盘。

extends SceneTree


## 模拟一次真实拖动。关卡自带 `solution`（每格应有的编号），按编号 1..n 反查格子即可得到完整路径；
## 走的是 controller 的输入入口，不绕过任何规则，拍出来的就是玩家实际会看到的状态。
func _trace_path(inst, n: int, hold: bool = false) -> void:
	var view = inst._view
	var board = inst._board
	var sol = inst._current_level.get("solution", null)
	if view == null or board == null or sol == null:
		print("[trace] 缺少 view / board / solution")
		return
	var xf: Transform2D = view.get_global_transform_with_canvas()
	var cell_of: Dictionary = {}
	for c in range(sol.size()):
		var k: int = int(sol[c])
		if k > 0:
			cell_of[k] = c
	var seq: Array = []
	for want in range(1, n + 1):
		if not cell_of.has(want):
			break
		seq.append(int(cell_of[want]))
	if seq.is_empty():
		print("[trace] 路径为空（solution 缺编号 1）")
		return
	inst._pointer(xf * view.cell_center(int(seq[0])), true)
	for i in range(1, seq.size()):
		inst._pointer_move(xf * view.cell_center(int(seq[i])))
	if not hold:
		inst._pointer(xf * view.cell_center(int(seq[seq.size() - 1])), false)
	print("[trace] 走完 %d 格 · edges=%d · 已填=%d/%d" % [
		seq.size(), inst._board.edges.size(), inst._board.filled(), int(inst._grid["n"])])


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var shot: String = "shot"
	var scene_kind: String = "title"
	var wait_frames: int = 10
	# --trace=N：进关后自动拖动 1..N 号格子，用于拍「已连线」状态
	var trace_to: int = 0
	# --hold=1：拖到最后一格不松手，用于拍「正在连线」的高亮态
	var hold: bool = false
	# --viewport=WxH：离屏尺寸；(0,0) 表示直接用窗口
	var vp_size: Vector2i = Vector2i.ZERO
	# --tut=N：保留引导并翻到第 N 步；0 = 关掉引导
	var tut_step: int = 0
	for a in args:
		if a.begins_with("--shot="):
			shot = a.substr(7)
		elif a.begins_with("--scene="):
			scene_kind = a.substr(8)
		elif a.begins_with("--wait="):
			wait_frames = int(a.substr(7))
		elif a.begins_with("--trace="):
			trace_to = int(a.substr(8))
		elif a.begins_with("--hold="):
			hold = a.substr(7) == "1"
		elif a.begins_with("--viewport="):
			var wh: PackedStringArray = a.substr(11).split("x")
			if wh.size() == 2:
				vp_size = Vector2i(int(wh[0]), int(wh[1]))
		elif a.begins_with("--tut="):
			tut_step = maxi(1, int(a.substr(6)))
	var pack = load("res://scenes/main.tscn")
	if pack == null:
		push_error("[capture] main.tscn 加载失败")
		quit(1)
		return
	var inst = pack.instantiate()
	# 截图默认不要首关引导：模态会盖住棋盘。必须在 add_child（触发 _ready）之前置位。
	inst._skip_tutorial = tut_step <= 0
	# 离屏通道：窗口高度受桌面限制，超长屏（720x2340）只能渲染进 SubViewport
	var sub: SubViewport = null
	if vp_size.x > 0 and vp_size.y > 0:
		sub = SubViewport.new()
		sub.size = vp_size
		sub.transparent_bg = false
		sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		get_root().add_child(sub)
		sub.add_child(inst)
	else:
		get_root().add_child(inst)
	for i in range(6):
		await process_frame
	# 标题页 / 设置 / 弹窗都靠 HUD 的公开接口切换，与真实流程同一条路径
	match scene_kind:
		"title":
			inst.show_title()
		"game":
			inst.start_level(0)
		"settings":
			inst.show_title()
			inst._hud.show_settings(true)
		"settings-game":
			inst.start_level(0)
			inst._hud.show_settings(false)
		"finish":
			inst.start_level(0)
			inst._hud.set_stars(2)
			inst._hud.pulse_stars()
			inst._hud.show_finish(46.4, 100, 100, Callable(), Callable(), 2, true)
		"fail":
			inst.start_level(0)
			inst._hud.show_fail(Callable())
		"confirm":
			inst.start_level(0)
			inst._hud.show_confirm("已填的数字会清空，线索保留", Callable())
	if tut_step > 1:
		for i in range(tut_step - 1):
			inst._hud._on_button("tut_next")
			await process_frame
	if trace_to > 0:
		_trace_path(inst, trace_to, hold)
	for i in range(maxi(wait_frames, 2)):
		await process_frame
	# 离屏渲染要等本帧真正画完再取纹理，否则拿到的是上一帧甚至空白
	if sub != null:
		await RenderingServer.frame_post_draw
	var img: Image = (sub.get_texture().get_image() if sub != null
			else get_root().get_texture().get_image())
	var path: String = "res://docs/screenshots/%s.png" % shot
	var err: int = img.save_png(path)
	if err != OK:
		push_error("[capture] 写盘失败 %s (%d)" % [path, err])
		quit(1)
		return
	print("[capture] %s  %dx%d" % [path, img.get_width(), img.get_height()])
	quit(0)
