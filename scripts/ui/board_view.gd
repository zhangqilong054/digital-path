## 棋盘渲染（表现层）
## 职责：把 BoardState 画出来 —— 格子底色、数字、连线、道具、高亮与临时动效。
## 不做任何规则判断，规则全在 core/board.gd。
## 坐标：Control 内部以棋盘左上角为原点，y 向下；cell_center 返回格子中心。
##
## v3 绘制顺序（越靠后越「响」）：
##   底板/软阴影 → 连接带 → 圆盘（含已连线盘环） → 数字 → 冲突/错误装饰 → 选中装饰
##   → 道具 → 提示环 → 动效层
## 连接带两端伸进圆盘内部，接缝落在盘面的实心区、并被深蓝盘环盖住，
## 所以看到的是「一条带子穿过盘环」，而不是旧版「从格子中心伸出的线段被圆盘切断」。
## 带子与盘环同色（NPTheme.LINE），交接处因此没有色阶断层。
## 选中态不再替换底色（那样当前节点会从蓝变黄、路径视觉断裂），改成外圈 + 淡黄叠层。

extends Control

const NPTheme = preload("res://scripts/ui/theme.gd")
const Grid = preload("res://scripts/core/grid.gd")
const SequenceRule = preload("res://scripts/core/sequence_rule.gd")

const TEX_KEY := "res://assets/textures/key-v2.png"
const TEX_LOCK := "res://assets/textures/lock-v2.png"

const NUM_FADE_DUR := 0.10
const SHAKE_DUR := 0.18
## 落子 pop：圆盘 + 数字一起从 1.0 放大到 1.12 再回到 1.0（§5.1）
const POP_DUR := 0.14
const POP_GAIN := 0.12
## 连线腰宽（总宽）占格子边长的比例。旧版是直线宽 0.12s，比圆盘细一个数量级，
## 读作「两颗珠子之间插了一根短柱」；0.32 才有「带子」的量感。
const LINE_NECK_RATIO := 0.32
## 连接带与圆盘相切的位置：离轴向的角度（≤0 = 等宽带子，不张开）。
## 正交 38° 保持原有量感；斜向沿用 38° 会在盘缘处比正交宽约 10%（12.63 vs 11.42px），
## 体感上「斜线更重」。30° 让斜向盘缘半宽回落到 11.45px，与正交基本齐平；中段仍严格同宽。
const EDGE_FLARE_ORTH_DEG := 38.0
const EDGE_FLARE_DIAG_DEG := 30.0
## 已连线格子的盘环宽度。深蓝圆环把「带子被盘面切断」的那一下盖住，接缝因此不可见。
const LINKED_RIM := 2.0
## 单侧贝塞尔的取样段数（每条约 2×(段数+1) 个顶点，成本可忽略）
const EDGE_SEGS := 8

var grid: Dictionary
var cell_size: int = 64
var highlight: int = -1
var hint_cell: int = -1
var error_cell: int = -1
# 特殊关显示编号映射（普通关为空字典）；逻辑层始终用内部编号 1..N
var display_rule: Dictionary = {}

var _board = null
var _conflicts: Array[int] = []
var _fxs: Array = []
var _tex_key: Texture2D = null
var _tex_lock: Texture2D = null
## 新落子的数字淡入：cell → 剩余时间；只影响 alpha，不改变任何几何
var _num_fades: Dictionary = {}
## 统一字号缓存：键 "格子边长|最长标签" → 字号，避免每帧量字
var _num_fs_cache: Dictionary = {}
var _shake_t: float = 0.0
var _shake_cell: int = -1
## 落子 pop：只记一格，新落子直接覆盖（0.14s 内连拖也不会叠）
var _pop_cell: int = -1
var _pop_t: float = 0.0


func setup(g: Dictionary, cell: int) -> void:
	grid = g
	cell_size = cell
	var bw: float = float(int(g["w"]) * cell)
	var bh: float = float(int(g["h"]) * cell)
	self.size = Vector2(bw, bh)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tex_key = load(TEX_KEY) if ResourceLoader.exists(TEX_KEY) else null
	_tex_lock = load(TEX_LOCK) if ResourceLoader.exists(TEX_LOCK) else null


func cell_center(c: int) -> Vector2:
	var x: int = Grid.x_of(grid, c)
	var y: int = Grid.y_of(grid, c)
	return Vector2((x + 0.5) * cell_size, (y + 0.5) * cell_size)


## 棋盘本地坐标 → 格子下标；棋盘外返回 -1
func cell_at_local(p: Vector2) -> int:
	var gx: int = int(floor(p.x / float(cell_size)))
	var gy: int = int(floor(p.y / float(cell_size)))
	if gx < 0 or gx >= int(grid["w"]) or gy < 0 or gy >= int(grid["h"]):
		return -1
	return gy * int(grid["w"]) + gx


func set_highlight(c: int) -> void:
	if highlight == c:
		return
	highlight = c
	queue_redraw()


func set_hint_target(cell: int) -> void:
	hint_cell = cell
	queue_redraw()


func render(board, conflicts: Array[int], err_cell: int = -1) -> void:
	_board = board
	_conflicts = conflicts.duplicate()
	error_cell = err_cell
	queue_redraw()


## 圆盘半径：相邻盘之间留 12px（旧版 8px，路径读作「圆盘+短接头」）
func disc_radius() -> float:
	return (float(cell_size) - 12.0) / 2.0


## 落子 pop 的缩放系数：1.0 → 1.12 → 1.0（sin 单峰，无回弹），非该格一律 1.0
func pop_scale(c: int) -> float:
	if _pop_cell != c or _pop_t <= 0.0:
		return 1.0
	var q: float = clampf(1.0 - _pop_t / POP_DUR, 0.0, 1.0)
	return 1.0 + POP_GAIN * sin(PI * q)


## 连线腰宽：与格子成比例，读作一条带（旧版 0.12s 太细，只剩「短柱」感）
func line_width() -> float:
	return maxf(4.0, roundf(float(cell_size) * LINE_NECK_RATIO))


## 方向判定：dx/dy 同时非零即按斜向处理（8 邻域里的 4 条斜边）。
static func edge_alpha_deg(delta: Vector2) -> float:
	if absf(delta.x) > 1.0e-3 and absf(delta.y) > 1.0e-3:
		return EDGE_FLARE_DIAG_DEG
	return EDGE_FLARE_ORTH_DEG


## 两条边在同一节点盘缘上的最小切点空隙（度）+ 起始角（弧度）。
## 每条边在盘缘占 [φ−α, φ+α] 的角度区间；取四条边界组合里最小的正向空隙。
static func seam_gap_deg(d1: Vector2, alpha1: float, d2: Vector2, alpha2: float) -> Dictionary:
	var p1: float = d1.angle()
	var p2: float = d2.angle()
	var a1: float = deg_to_rad(alpha1)
	var a2: float = deg_to_rad(alpha2)
	var s1 := [p1 + a1, p1 - a1]
	var s2 := [p2 + a2, p2 - a2]
	var best: float = TAU
	var start: float = 0.0
	for x in s1:
		for y in s2:
			var g1: float = fposmod(y - x, TAU)
			var g2: float = fposmod(x - y, TAU)
			if g1 < best:
				best = g1
				start = x
			if g2 < best:
				best = g2
				start = y
	return {"gap": rad_to_deg(best), "start": start}


## 数字字号：同一块棋盘只允许一个字号。
## 旧版按位数分档（2 位 0.46s / 3 位 0.36s），同一屏上 97 比 103 大一号，读作两套数字体系。
## 现在改为「以盘上最长标签定一档」：上限仍是 0.46s，再向下逐 1px 收缩到实测字宽 ≤ 盘径 92%。
## 用 0.55em × 位数估宽不可靠（数字实际字宽随字体变化），所以这里真去量字；
## 量粗体（线索 700 比玩家 400 宽）作为上界，一次定档后全盘复用。
static func num_font_size(s: float, widest: String) -> int:
	var top: int = maxi(8, int(round(s * 0.46)))
	if widest.is_empty():
		return top
	var limit: float = maxf(1.0, s - 12.0) * 0.92
	var f: Font = NPTheme.font(NPTheme.WEIGHT_BOLD)
	var fs: int = top
	while fs > 7 and f.get_string_size(widest, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > limit:
		fs -= 1
	return fs


## 本盘统一字号：找出盘上最长的显示标签，交给 num_font_size 定档，全盘共用。
## 缓存键是「格子边长 + 最长标签」，换关或换尺寸自动失效，不会把上一关的字号带过来。
func board_num_font() -> int:
	var widest: String = ""
	if _board != null:
		for c in range(int(grid["n"])):
			var k: int = int(_board.num_at[c])
			if k == 0:
				continue
			var t: String = str(SequenceRule.display(k, display_rule))
			if t.length() > widest.length():
				widest = t
	var key: String = "%d|%s" % [cell_size, widest]
	if _num_fs_cache.has(key):
		return int(_num_fs_cache[key])
	var fs: int = num_font_size(float(cell_size), widest)
	_num_fs_cache[key] = fs
	return fs


## 一条边的形状。两种画法共用同一套调用点：
##   EDGE_FLARE_*_DEG ≤ 0 → 等宽带子，两端伸进圆盘内部（被盘面与盘环盖住，露出部分是矩形带）；
##   EDGE_FLARE_*_DEG > 0 → 两侧与圆盘相切的贝塞尔（腰细、两端张开），交接处无折角。
## 正交/斜向的张开角分开取值，保证盘缘处一样宽（详见常量说明）。
## 无论哪种，带子都不画到格子中心：旧版从圆心拉到圆心，被盘面盖住后只剩「两头被切断」的观感。
func edge_shape(a: Vector2, b: Vector2) -> PackedVector2Array:
	var poly := PackedVector2Array()
	var d: Vector2 = b - a
	var span: float = d.length()
	if span < 1e-3 or span > float(cell_size) * 1.5:
		return poly
	var u: Vector2 = d / span
	var n: Vector2 = Vector2(-u.y, u.x)
	var half: float = line_width() * 0.5
	var r: float = disc_radius()
	var alpha_deg: float = edge_alpha_deg(d)
	# 小格子下 sin(alpha)·r 可能小于腰半宽，k_need 会被夹到 0、带子反而变细。
	# 抬到 asin(half/r)+1°，保证任何尺寸下中点都能收到设计腰宽。
	if alpha_deg > 0.0:
		var min_alpha: float = rad_to_deg(asin(clampf(half / maxf(r, 1.0e-3), 0.0, 1.0))) + 1.0
		alpha_deg = maxf(alpha_deg, min_alpha)
	if alpha_deg <= 0.0:
		var inset: float = r * 0.88
		var p0: Vector2 = a + u * inset
		var p3: Vector2 = b - u * inset
		poly.append(p0 + n * half)
		poly.append(p3 + n * half)
		poly.append(p3 - n * half)
		poly.append(p0 - n * half)
		return poly
	var side_a: Dictionary = _edge_side(a, b, u, n, r, half, alpha_deg)
	var side_b: Dictionary = _edge_side(a, b, u, -n, r, half, alpha_deg)
	for q in side_a["pts"]:
		poly.append(q)
	var pb: Array = side_b["pts"]
	for i in range(pb.size() - 1, -1, -1):
		poly.append(pb[i])
	return poly


## 单侧张开曲线：从 A 盘 rim 上的切点沿圆切向离开、收到腰宽、再沿切向进入 B 盘。
## 三次贝塞尔：控制点沿切线放置，长度 k 由「曲线中点正好落在腰半宽上」解出
##   mid = r·sinα − 0.75·k·cosα = neck_half   →   k = (r·sinα − neck_half) / (0.75·cosα)
## 再夹到「两个控制点不得互相越过」的上限，避免短边（正交相邻 12px 间隙）上曲线自交。
func _edge_side(a: Vector2, b: Vector2, u: Vector2, n: Vector2, r: float, neck_half: float, alpha_deg: float) -> Dictionary:
	var alpha: float = deg_to_rad(alpha_deg)
	var sa: float = sin(alpha)
	var ca: float = cos(alpha)
	var p0: Vector2 = a + u * (r * ca) + n * (r * sa)
	var p3: Vector2 = b - u * (r * ca) + n * (r * sa)
	var t0: Vector2 = u * sa - n * ca
	var t3: Vector2 = -u * sa - n * ca
	var span: float = (b - a).length()
	var k_need: float = (r * sa - neck_half) / maxf(1e-3, 0.75 * ca)
	var k_max: float = maxf(0.0, (span * 0.5 - r * ca) / maxf(1e-3, sa))
	var k: float = clampf(k_need, 0.0, k_max)
	var c0: Vector2 = p0 + t0 * k
	var c3: Vector2 = p3 + t3 * k
	var pts: Array = []
	for i in range(EDGE_SEGS + 1):
		pts.append(_bezier3(p0, c0, c3, p3, float(i) / float(EDGE_SEGS)))
	return {"pts": pts}


static func _bezier3(p0: Vector2, c0: Vector2, c3: Vector2, p3: Vector2, t: float) -> Vector2:
	var m: float = 1.0 - t
	return p0 * (m * m * m) + c0 * (3.0 * m * m * t) + c3 * (3.0 * m * t * t) + p3 * (t * t * t)


## 画一条边：一次填充 + 一圈 1px AA 描边（多边形本身不抗锯齿，描边用来柔化外轮廓）
func _edge_fill(a: Vector2, b: Vector2, col: Color) -> void:
	var poly: PackedVector2Array = edge_shape(a, b)
	if poly.size() < 3:
		return
	draw_colored_polygon(poly, col)
	var outline: PackedVector2Array = poly.duplicate()
	outline.append(poly[0])
	draw_polyline(outline, col, 1.0, true)


# ---------- 临时动效（全部在 _draw 中绘制，不污染常驻状态） ----------

func pulse_cell(cell: int, kind: String = "place") -> void:
	if cell < 0 or cell >= int(grid["n"]):
		return
	var hex: String = NPTheme.KEY_GOLD if kind == "key" else (NPTheme.ERROR_BG if kind == "error" else NPTheme.LINE)
	var p: Vector2 = cell_center(cell)
	if kind == "error":
		# 拒绝：抖动 + 环，一次性，不阻塞输入
		_shake_cell = cell
		_shake_t = SHAKE_DUR
		_spawn_ring(p.x, p.y, hex, float(cell_size) * 0.30, float(cell_size) * 0.62, 0.20, 0.0)
	elif kind == "key":
		_spawn_ring(p.x, p.y, hex, float(cell_size) * 0.20, float(cell_size) * 0.62, 0.28, 0.0)
	else:
		# 落子：pop 已经从盘心放大，涟漪改为「从盘边向外」，两者不同半径，不叠成一坨
		_spawn_ring(p.x, p.y, hex, (float(cell_size) - 12.0) / 2.0, float(cell_size) * 0.62, 0.18, 0.0)
	if kind == "place":
		_num_fades[cell] = NUM_FADE_DUR
		_pop_cell = cell
		_pop_t = POP_DUR
	if kind == "key":
		# 拾取：钥匙图形本体会被数据层立刻移除，这里补一个「上浮 + 淡出」的替身
		_fxs.append({
			"kind": "key", "t": 0.0, "delay": 0.0, "dur": 0.28,
			"color": NPTheme.color(NPTheme.KEY_GOLD), "center": p,
			"side": roundf(float(cell_size) * 0.44), "rise": 4.0,
		})


## 开锁：锁图标消失后留一圈淡出，避免「突然空了」
func unlock_fx(cell: int) -> void:
	if cell < 0 or cell >= int(grid["n"]):
		return
	var p: Vector2 = cell_center(cell)
	_spawn_ring(p.x, p.y, NPTheme.LOCK_GRAY, float(cell_size) * 0.34, float(cell_size) * 0.68, 0.22, 0.0)


func flash_edge(a: int, b: int) -> void:
	if a < 0 or a >= int(grid["n"]) or b < 0 or b >= int(grid["n"]) or a == b:
		return
	# 旧版是从 A 圆心拉向 B 圆心的一条直线、画在圆盘之上 → 拖动时能看到深蓝线横穿节点，
	# 正是「线段从格子中心伸出来」的来源。现在改成两盘接缝处一颗小白点闪一下：
	# 只在间隙里出现，不压任何节点，0.18s 内消失。
	var mid: Vector2 = (cell_center(a) + cell_center(b)) / 2.0
	_spawn_ring(mid.x, mid.y, NPTheme.PAPER, 2.0, line_width() * 0.62, 0.18, 0.0)


## 通关庆祝环：环数随星级（1★ 单环 / 2★ 双环 / 3★ 三环），金蓝交替。
## 只改「有几环」，时长 0.42s、0.05s 递进与缓动都不动 —— 3★ 的观感与旧版完全一致。
func celebrate(stars: int = 3) -> void:
	var max_r: float = maxf(size.x, size.y) * 0.55
	for i in range(clampi(stars, 1, 3)):
		_spawn_ring(size.x / 2.0, size.y / 2.0,
			NPTheme.KEY_GOLD if i % 2 == 0 else NPTheme.LINE,
			float(cell_size) * 0.3, max_r, 0.42, float(i) * 0.05)


func _spawn_ring(cx: float, cy: float, hex: String, r0: float, r1: float, dur: float, delay: float) -> void:
	_fxs.append({
		"kind": "ring", "t": 0.0, "delay": delay, "dur": dur,
		"color": NPTheme.color(hex), "center": Vector2(cx, cy),
		"r0": r0, "r1": r1, "width": maxf(3.0, float(cell_size) * 0.08),
	})


func _process(delta: float) -> void:
	var dirty: bool = false
	if not _num_fades.is_empty():
		for c in _num_fades.keys():
			var left: float = float(_num_fades[c]) - delta
			if left <= 0.0:
				_num_fades.erase(c)
			else:
				_num_fades[c] = left
		dirty = true
	if _shake_t > 0.0:
		_shake_t = maxf(0.0, _shake_t - delta)
		dirty = true
		if _shake_t <= 0.0:
			_shake_cell = -1
	if _pop_t > 0.0:
		_pop_t = maxf(0.0, _pop_t - delta)
		dirty = true
		if _pop_t <= 0.0:
			_pop_cell = -1
	if _fxs.is_empty():
		if dirty:
			queue_redraw()
		return
	for fx in _fxs:
		fx["t"] = float(fx["t"]) + delta
	for i in range(_fxs.size() - 1, -1, -1):
		var fx: Dictionary = _fxs[i]
		if float(fx["t"]) >= float(fx["delay"]) + float(fx["dur"]):
			_fxs.remove_at(i)
	queue_redraw()


func dispose() -> void:
	_fxs.clear()
	_num_fades.clear()
	_shake_t = 0.0
	_shake_cell = -1
	_pop_t = 0.0
	_pop_cell = -1
	_board = null
	queue_free()


# ---------- 绘制 ----------

static func _ease_out(p: float) -> float:
	var q: float = clampf(p, 0.0, 1.0)
	return 1.0 - (1.0 - q) * (1.0 - q)


func _draw() -> void:
	var board_w: float = float(int(grid["w"]) * cell_size)
	var board_h: float = float(int(grid["h"]) * cell_size)

	# 底板：三层软阴影（不再是无模糊的硬边偏移块）+ 3px 描边
	var plate := Rect2(-10, -10, board_w + 20, board_h + 20)
	NPTheme.soft_shadow(self, plate, 18.0, Vector2(0, 3), 2.0, 1.0)
	NPTheme.box(self, plate, 18, NPTheme.color(NPTheme.PAPER), NPTheme.color(NPTheme.BORDER), 3.0)

	if _board == null:
		return

	# 只有玩家实际画出的边才算「已连线」
	var linked: Dictionary = {}
	for e in _board.edges:
		linked[int(e["a"])] = true
		linked[int(e["b"])] = true

	# 1) 连线：等宽带子，两端伸进圆盘内部 → 露出部分是「桥」，不是「插在圆心的短柱」
	var line_col: Color = NPTheme.color(NPTheme.LINE)
	for e in _board.edges:
		_edge_fill(cell_center(int(e["a"])), cell_center(int(e["b"])), line_col)

	# 2) 圆盘：选中不再改底色（改在后面的装饰层），路径保持连贯的蓝
	var radius: float = disc_radius()
	for c in range(int(grid["n"])):
		var center: Vector2 = cell_center(c)
		var k: int = int(_board.num_at[c])
		var bg: String = NPTheme.CELL
		if linked.has(c):
			bg = NPTheme.LINKED_BG
		elif k != 0 and _board.is_clue(c):
			bg = NPTheme.CLUE_BG
		if _conflicts.has(c) or c == error_cell:
			bg = NPTheme.CONFLICT_BG
		if _shake_cell == c and _shake_t > 0.0:
			center += Vector2(sin(_shake_t * 90.0) * 3.0 * (_shake_t / SHAKE_DUR), 0)
		var pop_k: float = pop_scale(c)
		draw_circle(center, radius * pop_k, NPTheme.color(bg))
		if bg == NPTheme.CELL:
			draw_arc(center, radius * pop_k, 0.0, TAU, 20, NPTheme.color(NPTheme.CELL_BORDER), 1.0)
		elif bg == NPTheme.LINKED_BG and LINKED_RIM > 0.0:
			# 盘环：带子从盘面下穿过时，这一圈深蓝把「被切断」的接缝盖住，
			# 于是路径读作「一条穿过节点的线」，而不是「珠子串 + 插头」
			draw_arc(center, radius * pop_k, 0.0, TAU, 40, NPTheme.color(NPTheme.LINE), LINKED_RIM, true)

	# 3) 数字：线索 700 / 玩家 400；整盘共用一档字号（详见 board_num_font）
	var num_fs: int = board_num_font()
	for c in range(int(grid["n"])):
		var k: int = int(_board.num_at[c])
		if k == 0:
			continue
		var shown: String = str(SequenceRule.display(k, display_rule))
		var fs: int = num_fs
		var col: String = NPTheme.PLAYER_TEXT
		var weight: int = NPTheme.WEIGHT_BODY
		if _board.is_clue(c):
			col = NPTheme.CLUE_TEXT
			weight = NPTheme.WEIGHT_BOLD
		if _conflicts.has(c) or c == error_cell:
			col = NPTheme.CONFLICT_TEXT
		var alpha: float = 1.0
		if _num_fades.has(c):
			alpha = 0.5 + 0.5 * (1.0 - float(_num_fades[c]) / NUM_FADE_DUR)
		var p: Vector2 = cell_center(c)
		if _shake_cell == c and _shake_t > 0.0:
			p += Vector2(sin(_shake_t * 90.0) * 3.0 * (_shake_t / SHAKE_DUR), 0)
		var pk: float = pop_scale(c)
		if is_equal_approx(pk, 1.0):
			NPTheme.text_centered(self, p, shown, fs, NPTheme.color(col, alpha), -1.0, weight)
		else:
			NPTheme.text_centered_scaled(self, p, shown, fs, NPTheme.color(col, alpha), pk, weight)

	# 4) 冲突 / 错误装饰：3px 环，最后画，任何装饰都盖不住
	for c in _conflicts:
		draw_arc(cell_center(c), radius + 1.5, 0.0, TAU, 28, NPTheme.color(NPTheme.CONFLICT_TEXT, 0.85), 3.0)
	if error_cell >= 0:
		var ep: Vector2 = cell_center(error_cell)
		if _shake_cell == error_cell and _shake_t > 0.0:
			ep += Vector2(sin(_shake_t * 90.0) * 3.0 * (_shake_t / SHAKE_DUR), 0)
		draw_arc(ep, radius + 1.5, 0.0, TAU, 28, NPTheme.color(NPTheme.CONFLICT_TEXT), 3.0)

	# 5) 选中装饰：外圈 + 12% 淡黄叠层，蓝底保留
	if highlight >= 0 and highlight < int(grid["n"]):
		var hp: Vector2 = cell_center(highlight)
		draw_circle(hp, radius, NPTheme.color(NPTheme.HIGHLIGHT_BG, 0.12))
		draw_arc(hp, radius + 3.0, 0.0, TAU, 32, NPTheme.color(NPTheme.PRIMARY_BG), 2.5)

	_draw_items()
	_draw_hint()
	_draw_fxs()


func _draw_items() -> void:
	if _board == null:
		return
	var key_side: float = roundf(float(cell_size) * 0.44)
	var lock_side: float = roundf(float(cell_size) * 0.50)
	for i in range(_board.keys.size()):
		var c: int = int(_board.keys[i])
		if c < 0 or _board.key_taken(c) or _tex_key == null:
			continue
		var p: Vector2 = cell_center(c)
		draw_texture_rect(_tex_key, Rect2(p - Vector2(key_side, key_side) / 2.0, Vector2(key_side, key_side)),
			false, NPTheme.color(NPTheme.KEY_GOLD))
	if _board.lock >= 0 and not _board.unlocked() and _tex_lock != null:
		var lp: Vector2 = cell_center(_board.lock)
		var lr := Rect2(lp - Vector2(lock_side, lock_side) / 2.0, Vector2(lock_side, lock_side))
		# 锁闭：同格极淡暗层，读作「这格先别动」而不是一个突兀图标
		draw_circle(lp, disc_radius() * 0.92, NPTheme.color(NPTheme.OVERLAY_DIM, 0.05))
		draw_texture_rect(_tex_lock, lr, false, NPTheme.color(NPTheme.LOCK_GRAY))


func _draw_hint() -> void:
	if hint_cell < 0 or hint_cell >= int(grid["n"]):
		return
	var p: Vector2 = cell_center(hint_cell)
	# 静态环，不呼吸：避免任何持续动画（持续重绘会放大 300 draw call 的成本）
	draw_arc(p, disc_radius() + 2.0, 0.0, TAU, 32,
		NPTheme.color(NPTheme.HINT_ORANGE, 0.92), maxf(3.0, float(cell_size) * 0.09))


func _draw_fxs() -> void:
	for fx in _fxs:
		var t: float = float(fx["t"]) - float(fx["delay"])
		if t < 0.0:
			continue
		var p: float = clampf(t / float(fx["dur"]), 0.0, 1.0)
		var col: Color = Color(fx["color"])
		if fx["kind"] == "ring":
			col.a = 1.0 - p
			var e: float = _ease_out(p)
			var r: float = float(fx["r0"]) + (float(fx["r1"]) - float(fx["r0"])) * e
			draw_arc(fx["center"], r, 0.0, TAU, 32, col, float(fx["width"]))
		elif fx["kind"] == "key":
			# 钥匙上浮 4px + 淡出：drawn 用同一张白色蒙版纹理，颜色只靠 modulate
			if _tex_key == null:
				continue
			var ke: float = _ease_out(p)
			var kcol: Color = Color(fx["color"])
			kcol.a = 1.0 - p
			var kside: float = float(fx["side"])
			var kpos: Vector2 = Vector2(fx["center"]) - Vector2(kside, kside) / 2.0
			kpos.y -= float(fx["rise"]) * ke
			draw_texture_rect(_tex_key, Rect2(kpos, Vector2(kside, kside)), false, kcol)
		else:
			# 兜底分支：与常驻连线同形状地淡出，永远不会横穿节点中心
			_edge_fill(Vector2(fx["a"]), Vector2(fx["b"]), col)
