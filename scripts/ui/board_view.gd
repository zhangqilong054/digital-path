## 棋盘渲染（表现层）
## 职责：把 BoardState 画出来 —— 格子底色、数字、连线、道具、高亮与临时动效。
## 不做任何规则判断，规则全在 core/board.gd。
## 坐标：Control 内部以棋盘左上角为原点，y 向下；cell_center 返回格子中心。

extends Control

const NPTheme = preload("res://scripts/ui/theme.gd")
const Board = preload("res://scripts/core/board.gd")
const SequenceRule = preload("res://scripts/core/sequence_rule.gd")

const TEX_KEY := "res://assets/textures/key-v2.png"
const TEX_LOCK := "res://assets/textures/lock-v2.png"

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
	var x: int = Board.x_of(grid, c)
	var y: int = Board.y_of(grid, c)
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


# ---------- 临时动效（全部在 _draw 中绘制，不污染常驻状态） ----------

func pulse_cell(cell: int, kind: String = "place") -> void:
	if cell < 0 or cell >= int(grid["n"]):
		return
	var hex: String = NPTheme.KEY_GOLD if kind == "key" else (NPTheme.ERROR_BG if kind == "error" else NPTheme.LINE)
	var p: Vector2 = cell_center(cell)
	_spawn_ring(p.x, p.y, hex, float(cell_size) * 0.2, float(cell_size) * 0.62, 0.36, 0.0)


func flash_edge(a: int, b: int) -> void:
	if a < 0 or a >= int(grid["n"]) or b < 0 or b >= int(grid["n"]) or a == b:
		return
	_fxs.append({
		"kind": "edge", "t": 0.0, "delay": 0.0, "dur": 0.3,
		"color": NPTheme.color(NPTheme.LINE), "a": cell_center(a), "b": cell_center(b),
		"width": maxf(4.0, float(cell_size) * 0.12),
	})


func celebrate() -> void:
	var max_r: float = maxf(size.x, size.y) * 0.55
	_spawn_ring(size.x / 2.0, size.y / 2.0, NPTheme.KEY_GOLD, float(cell_size) * 0.3, max_r, 0.28, 0.0)
	_spawn_ring(size.x / 2.0, size.y / 2.0, NPTheme.LINE, float(cell_size) * 0.3, max_r, 0.28, 0.05)
	_spawn_ring(size.x / 2.0, size.y / 2.0, NPTheme.KEY_GOLD, float(cell_size) * 0.3, max_r, 0.28, 0.1)


func _spawn_ring(cx: float, cy: float, hex: String, r0: float, r1: float, dur: float, delay: float) -> void:
	_fxs.append({
		"kind": "ring", "t": 0.0, "delay": delay, "dur": dur,
		"color": NPTheme.color(hex), "center": Vector2(cx, cy),
		"r0": r0, "r1": r1, "width": maxf(3.0, float(cell_size) * 0.08),
	})


func _process(delta: float) -> void:
	if _fxs.is_empty():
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
	_board = null
	queue_free()


# ---------- 绘制 ----------

func _draw() -> void:
	var board_w: float = float(int(grid["w"]) * cell_size)
	var board_h: float = float(int(grid["h"]) * cell_size)
	var s: float = float(cell_size)

	# 轻微投影：让棋盘从纸色背景里浮出来，同时不与统计条/提示打架
	NPTheme.box(
		self, Rect2(-6, -2, board_w + 20, board_h + 20), 18,
		NPTheme.color(NPTheme.OVERLAY_DIM, 0.07), Color(1.0, 1.0, 1.0, 0.0), 0.0
	)
	# 棋盘底板
	NPTheme.box(
		self, Rect2(-10, -10, board_w + 20, board_h + 20), 18,
		NPTheme.color(NPTheme.PAPER), NPTheme.color(NPTheme.BORDER), 3.0
	)

	if _board == null:
		return

	# 只有玩家实际画出的边才算“已连线”
	var linked: Dictionary = {}
	for e in _board.edges:
		linked[int(e["a"])] = true
		linked[int(e["b"])] = true

	var radius: float = (s - 8.0) / 2.0
	for c in range(int(grid["n"])):
		var center: Vector2 = cell_center(c)
		var k: int = int(_board.num_at[c])
		var bg: String = NPTheme.CELL
		if c == highlight:
			bg = NPTheme.HIGHLIGHT_BG
		elif linked.has(c):
			bg = NPTheme.LINKED_BG
		elif k != 0 and _board.is_clue(c):
			bg = NPTheme.CLUE_BG
		if _conflicts.has(c):
			bg = NPTheme.CONFLICT_BG
		if c == error_cell:
			bg = NPTheme.ERROR_BG

		draw_circle(center, radius, NPTheme.color(bg))
		if bg == NPTheme.CELL:
			draw_arc(center, radius, 0.0, TAU, 20, NPTheme.color(NPTheme.CELL_BORDER), 1.0)

	# 连线：从圆边缘到圆边缘，不穿过数字（节点顺序 Cells → Lines → Numbers）
	var line_w: float = maxf(4.0, roundf(s * 0.1))
	for e in _board.edges:
		var pa: Vector2 = cell_center(int(e["a"]))
		var pb: Vector2 = cell_center(int(e["b"]))
		var d: Vector2 = pb - pa
		var dist: float = d.length()
		if dist <= radius * 2.0:
			continue
		var u: Vector2 = d / dist
		draw_line(pa + u * radius, pb - u * radius, NPTheme.color(NPTheme.LINE), line_w, true)

	# 数字（特殊关按映射显示：等差 / 倍数）
	var font_size: int = int(round(s * 0.46))
	for c in range(int(grid["n"])):
		var k: int = int(_board.num_at[c])
		if k == 0:
			continue
		var col: String = NPTheme.PLAYER_TEXT
		if c == error_cell:
			col = "#FFFFFF"
		elif _conflicts.has(c):
			col = NPTheme.CONFLICT_TEXT
		elif _board.is_clue(c):
			col = NPTheme.CLUE_TEXT
		NPTheme.text_centered(self, cell_center(c), str(SequenceRule.display(k, display_rule)), font_size, NPTheme.color(col))

	_draw_items()
	_draw_hint()
	_draw_fxs()


func _draw_items() -> void:
	if _board == null:
		return
	var side: float = roundf(float(cell_size) * 0.62)
	var rect_size := Vector2(side, side)
	for i in range(_board.keys.size()):
		var c: int = int(_board.keys[i])
		if c < 0 or _board.key_taken(c) or _tex_key == null:
			continue
		var p: Vector2 = cell_center(c)
		draw_texture_rect(_tex_key, Rect2(p - rect_size / 2.0, rect_size), false, NPTheme.color(NPTheme.KEY_GOLD))
	if _board.lock >= 0 and not _board.unlocked() and _tex_lock != null:
		var p: Vector2 = cell_center(_board.lock)
		draw_texture_rect(_tex_lock, Rect2(p - rect_size / 2.0, rect_size), false, NPTheme.color(NPTheme.LOCK_GRAY))


func _draw_hint() -> void:
	if hint_cell < 0 or hint_cell >= int(grid["n"]):
		return
	var p: Vector2 = cell_center(hint_cell)
	draw_arc(
		p, float(cell_size) * 0.56, 0.0, TAU, 32,
		NPTheme.color(NPTheme.HINT_ORANGE, 0.92), maxf(4.0, float(cell_size) * 0.1)
	)


func _draw_fxs() -> void:
	for fx in _fxs:
		var t: float = float(fx["t"]) - float(fx["delay"])
		if t < 0.0:
			continue
		var p: float = clampf(t / float(fx["dur"]), 0.0, 1.0)
		var col: Color = Color(fx["color"])
		col.a = 1.0 - p
		if fx["kind"] == "ring":
			var r: float = float(fx["r0"]) + (float(fx["r1"]) - float(fx["r0"])) * p
			draw_arc(fx["center"], r, 0.0, TAU, 32, col, float(fx["width"]))
		else:
			draw_line(fx["a"], fx["b"], col, float(fx["width"]), true)
