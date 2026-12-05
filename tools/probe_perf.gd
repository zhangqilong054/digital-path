## 性能探针（仅开发用）：验证蓝图 §5.2/§6.6 的 draw call 与帧时间预算
## 运行（必须带窗口，headless 下渲染监视器为 0）：
##   /e/Apps/Godot_v4.7.2/Godot.console.exe --path . --resolution 720x900 \
##     --script res://tools/probe_perf.gd -- --level=1
##
## 输出两组样本：静止（不动）与动效（每帧注入落子/连线生长）。
## 用途：决定「是否真的需要把动效拆到独立 fx_layer.gd」——蓝图里这是有触发条件的备选，
## 条件是动效帧时间 > 16.6ms；低于阈值就保持现状（单 Control 全量重绘）。

extends SceneTree

const IDLE_FRAMES := 120
const ANIM_FRAMES := 90


func _initialize() -> void:
	var level: int = 1
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			level = int(a.substr(8))
	# 关垂直同步 + 关低功耗模式：否则帧时间被 1/60 或引擎睡眠钉住，量不到真实成本
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	OS.low_processor_usage_mode = false
	var pack = load("res://scenes/main.tscn")
	if pack == null:
		push_error("[perf] main.tscn 加载失败")
		quit(1)
		return
	var inst = pack.instantiate()
	get_root().add_child(inst)
	for i in range(10):
		await process_frame
	inst.start_level(maxi(level - 1, 0))
	for i in range(30):
		await process_frame

	_last_us = Time.get_ticks_usec()
	var idle: Array = []
	for i in range(IDLE_FRAMES):
		await process_frame
		idle.append(_sample())
	var view = inst._view
	var anim: Array = []
	for i in range(ANIM_FRAMES):
		# 每帧都有新动效：落子 pop + 涟漪 + 连线生长，模拟最快连拖
		view.pulse_cell((i * 7) % 100, "place")
		view.flash_edge(i % 100, (i + 1) % 100)
		await process_frame
		anim.append(_sample())

	_print_stats("静止", idle)
	_print_stats("动效", anim)
	var budget_ms: float = 16.6
	var worst: float = _max_ms(anim)
	print("[perf] 结论：动效最差帧 %.2f ms %s 16.6 ms → %s" % [
		worst, "<" if worst < budget_ms else ">=",
		"保持单 Control 重绘（无需拆 fx_layer.gd）" if worst < budget_ms else "应把 fx 拆到独立图层"])
	quit(0)


var _last_us: int = 0


## 帧时间用「相邻两帧的实际间隔」量（Performance.TIME_PROCESS 在低功耗/垂直同步下会被睡眠污染）。
## draw call 取引擎本帧统计，用于对照蓝图 §6.6 的 420 上限。
func _sample() -> Dictionary:
	var now: int = Time.get_ticks_usec()
	var dt_ms: float = float(now - _last_us) / 1000.0
	_last_us = now
	return {
		"calls": float(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"ms": dt_ms,
	}


func _max_ms(rows: Array) -> float:
	var out: float = 0.0
	for r in rows:
		out = maxf(out, float(r["ms"]))
	return out


func _print_stats(label: String, rows: Array) -> void:
	var calls_sum: float = 0.0
	var calls_max: float = 0.0
	var ms_sum: float = 0.0
	var ms_max: float = 0.0
	for r in rows:
		calls_sum += float(r["calls"])
		calls_max = maxf(calls_max, float(r["calls"]))
		ms_sum += float(r["ms"])
		ms_max = maxf(ms_max, float(r["ms"]))
	var n: float = float(maxi(rows.size(), 1))
	print("[perf] %s：draw call 均值 %.0f / 峰值 %.0f · 帧时间均值 %.2f ms / 峰值 %.2f ms（%d 帧）" % [
		label, calls_sum / n, calls_max, ms_sum / n, ms_max, rows.size()])
