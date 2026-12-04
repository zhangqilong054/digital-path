## 暖纸桌游背景：满屏底色 + 主面板，纯绘制，不依赖图片资源。
## 作为第一个子节点加入，保证棋盘与 HUD 都压在暖色底板之上。

extends Control

const NPTheme = preload("res://scripts/ui/theme.gd")

var canvas_w: float = 720.0
var canvas_h: float = 1280.0


func setup(w: float, h: float) -> void:
	canvas_w = w
	canvas_h = h
	size = Vector2(w, h)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	queue_redraw()


func _draw() -> void:
	var w: float = canvas_w
	var h: float = canvas_h
	draw_rect(Rect2(0, 0, w, h), NPTheme.color(NPTheme.CANVAS))
	NPTheme.box(self, Rect2(16, 16, w - 32, h - 32), 24,
		NPTheme.color(NPTheme.PANEL), NPTheme.color(NPTheme.BORDER), 3.0)
