## 笔画输入状态机（纯逻辑，不依赖引擎节点）
##
## 契约：press → move* → release（或 abort）。
## 本模块只判断「该做什么」，不直接改棋盘、不播音效、不动 HUD：
##   - move() 负责调用 Board 的 link / place，并把结果包装成事件
##   - release() 负责「按下未移动且没落子 = 轻点擦除」的判定
## 调用方拿到事件后决定播什么反馈，输入逻辑因此可以 headless 单测。
##
## 按下已填数字起笔 → 拖到空格依次落 anchor+1… → 拖到恰好等于下一个数的格子合并两条线。

extends RefCounted

var active: bool = false
var anchor: int = 0
var step: int = 0
var last_cell: int = -1
var pressed_cell: int = -1
var moved: bool = false
var placed: int = 0


func reset() -> void:
	active = false
	anchor = 0
	step = 0
	last_cell = -1
	pressed_cell = -1
	moved = false
	placed = 0


## 按下某格：只有按在已填数字上才起笔，返回是否进入笔画。
func press(cell: int, num_at: PackedInt32Array) -> bool:
	reset()
	if cell < 0 or cell >= num_at.size():
		return false
	pressed_cell = cell
	var k: int = int(num_at[cell])
	if k <= 0:
		return false
	active = true
	anchor = k
	last_cell = cell
	return true


## 拖到某格，返回事件：
##   {"kind": "link",   "from", "cell", "changed"}   本次是否真的新增了边
##   {"kind": "place",  "number", "cell", "key"}     是否吃到钥匙
##   {"kind": "reject", "why", "number", "cell"}     棋盘规则拒绝（含锁未开）
##   {"kind": "ignore"}                              无操作（同格 / 越界 / 已占用 / 超出范围）
func move(cell: int, board) -> Dictionary:
	if not active or board == null or cell < 0:
		return {"kind": "ignore"}
	if cell != pressed_cell:
		moved = true
	if cell == last_cell:
		return {"kind": "ignore"}
	var want: int = anchor + step + 1
	if want > int(board.g["n"]):
		return {"kind": "ignore"}
	var cur: int = int(board.num_at[cell])
	if cur == want:
		var from: int = last_cell
		var linked: bool = board.link(from, cell)
		step += 1
		last_cell = cell
		return {"kind": "link", "from": from, "cell": cell, "changed": linked}
	if cur != 0:
		return {"kind": "ignore"}
	var keys_before: int = int(board.collected_keys())
	var why: String = board.place(want, cell)
	if why != "":
		return {"kind": "reject", "why": why, "number": want, "cell": cell}
	step += 1
	last_cell = cell
	placed += 1
	return {
		"kind": "place", "number": want, "cell": cell,
		"key": int(board.collected_keys()) > keys_before,
	}


## 松手：提交本笔；若整笔只是轻点，则擦除按下的格子。
## 返回 {"kind": "end", "tap_cell": int, "erased": bool}
func release(board) -> Dictionary:
	var out: Dictionary = {"kind": "end", "tap_cell": -1, "erased": false}
	if board == null:
		reset()
		return out
	if active:
		if not moved and placed == 0 and pressed_cell >= 0:
			if board.erase(pressed_cell):
				out["tap_cell"] = pressed_cell
				out["erased"] = true
		board.commit_stroke()
	reset()
	return out


## 被错误打断：本笔已合法落子照常提交，但必须重新按下才能继续连。
func abort(board) -> void:
	if active and board != null:
		board.commit_stroke()
	reset()
