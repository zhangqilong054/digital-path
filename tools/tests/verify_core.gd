## Headless 端到端验证：核心逻辑回归 + 关卡数据校验 + 主场景冒烟。
## 运行：
##   Godot.console.exe --headless --path <项目> --script res://tools/tests/verify_core.gd

extends SceneTree

const Board = preload("res://scripts/core/board.gd")
const Grid = preload("res://scripts/core/grid.gd")
const Scoring = preload("res://scripts/core/scoring.gd")
const Save = preload("res://scripts/core/save.gd")
const Levels = preload("res://scripts/core/levels.gd")
const Layout = preload("res://scripts/core/layout.gd")
const Platform = preload("res://scripts/platform.gd")
const AudioManager = preload("res://scripts/audio/audio_manager.gd")
const NPTheme = preload("res://scripts/ui/theme.gd")
const LevelPool = preload("res://scripts/core/level_pool.gd")
const LevelSession = preload("res://scripts/core/level_session.gd")
const Generator = preload("res://scripts/core/generator.gd")
const SequenceRule = preload("res://scripts/core/sequence_rule.gd")
const Solver = preload("res://scripts/core/solver.gd")
const Difficulty = preload("res://scripts/core/difficulty.gd")

var _failures: int = 0
var _checks: int = 0


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		push_error("[verify] 失败: %s" % msg)


func _initialize() -> void:
	print("[verify] digital-path 核心逻辑回归开始")
	_verify_layout()
	_verify_sequence_rule()
	_verify_levels()
	_verify_named_types()
	_verify_levels_validation()
	_verify_pool_levels()
	_verify_pool_stress()
	_verify_reject_and_items()
	_verify_segments_and_undo()
	_verify_hint_stars_save()
	await _verify_main_scene()
	print("[verify] 共 %d 项断言，失败 %d 项" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func _verify_layout() -> void:
	var l: Dictionary = Layout.compute_hud_layout(720.0, 1280.0, 10, 10)
	_check(int(l["cell"]) == 64, "基准屏格子应为 64，实际 %d" % int(l["cell"]))
	_check(int(l["top_y"]) == 46, "顶栏 y=%d" % int(l["top_y"]))
	# 顶区 3 条带：标题 44 + 状态 40 + 进度 16/说明 24 → 下界 180（旧版 256）
	_check(int(l["header_bottom"]) == 180, "头部下界=%d" % int(l["header_bottom"]))
	_check(int(l["footer_top"]) == 1168, "底栏上界=%d" % int(l["footer_top"]))
	_check(int(l["board_y"]) == 674, "棋盘中心=%d" % int(l["board_y"]))
	_check(int(l["board_top"]) == 354 and int(l["board_bottom"]) == 994, "棋盘上下界")
	_check(int(l["x"]) == 0, "720 宽内容左偏移为 0，实际 %d" % int(l["x"]))
	var long_screen: Dictionary = Layout.compute_hud_layout(1080.0, 2340.0, 10, 10)
	_check(int(long_screen["w"]) == 720, "横屏内容宽夹到 720")
	_check(int(long_screen["x"]) == 180, "宽屏内容居中，左偏移 %d" % int(long_screen["x"]))
	_check(int(long_screen["cell"]) == 64, "长屏格子仍为 64")
	_check(int(long_screen["board_y"]) == 1204, "长屏棋盘中心=%d" % int(long_screen["board_y"]))
	var desktop: Dictionary = Layout.compute_hud_layout(720.0, 900.0, 10, 10)
	_check(int(desktop["cell"]) == 55, "桌面预览 720x900 格子放大到 55，实际 %d" % int(desktop["cell"]))
	_check(int(desktop["board_y"]) == 484 and int(desktop["footer_top"]) == 788,
		"桌面预览棋盘中心/底栏上界=%d/%d" % [int(desktop["board_y"]), int(desktop["footer_top"])])
	_check(int(desktop["board_top"]) - int(desktop["header_bottom"]) >= 20
		and int(desktop["footer_top"]) - int(desktop["board_bottom"]) >= 20,
		"棋盘上下净空各 >=20px，实际 %d/%d" % [
			int(desktop["board_top"]) - int(desktop["header_bottom"]),
			int(desktop["footer_top"]) - int(desktop["board_bottom"])])
	# 性质断言：头/底栏不动，顶区高度与屏高无关；棋盘始终夹在两条栏之间
	for h in [800.0, 900.0, 1280.0, 1600.0, 2340.0]:
		var s: Dictionary = Layout.compute_hud_layout(720.0, h, 10, 10)
		_check(int(s["header_bottom"]) == 180, "顶区下界与屏高无关（h=%.0f）" % h)
		_check(int(s["board_top"]) >= int(s["header_bottom"]) + 20, "棋盘不压顶区（h=%.0f）" % h)
		_check(int(s["footer_top"]) >= int(s["board_bottom"]) + 20, "棋盘不压底栏（h=%.0f）" % h)
		_check(int(s["header_bottom"]) + int(s["cell"]) * 10 <= int(s["footer_top"]),
			"顶区 + 棋盘高 <= 底栏上界（h=%.0f）" % h)
	_check(int(Layout.compute_hud_layout(1600.0, 900.0, 10, 10)["x"]) == 440,
		"1600x900 下内容区居中偏移 440")
	# toast 是浮层：它必须落在棋盘底板之上方，不许进棋盘区
	_check(int(desktop["toast_y"]) + int(desktop["toast_h"]) / 2 <= int(desktop["board_top"]) - 12,
		"toast 浮层不进棋盘：%d vs %d" % [
			int(desktop["toast_y"]) + int(desktop["toast_h"]) / 2, int(desktop["board_top"])])


func _verify_sequence_rule() -> void:
	# 节奏：5 的倍数关启用特殊规则，等差 / 倍数交替，参数按档轮换
	_check(SequenceRule.for_level_no(1).is_empty(), "第 1 关为普通关")
	_check(SequenceRule.for_level_no(7).is_empty(), "第 7 关为普通关")
	_check(SequenceRule.for_level_no(0).is_empty() and SequenceRule.for_level_no(-5).is_empty(),
		"非法关卡号为普通关")
	var r5: Dictionary = SequenceRule.for_level_no(5)
	_check(String(r5.get("type", "")) == "ap" and int(r5.get("start", 0)) == 1 and int(r5.get("step", 0)) == 2,
		"第 5 关等差 +2，实际 %s" % str(r5))
	_check(int(SequenceRule.display(1, r5)) == 1 and int(SequenceRule.display(2, r5)) == 3
		and int(SequenceRule.display(100, r5)) == 199, "等差映射 1,3,…,199")
	var r10: Dictionary = SequenceRule.for_level_no(10)
	_check(String(r10.get("type", "")) == "mult" and int(r10.get("start", 0)) == 2 and int(r10.get("step", 0)) == 2,
		"第 10 关 2 的倍数，实际 %s" % str(r10))
	_check(int(SequenceRule.display(1, r10)) == 2 and int(SequenceRule.display(50, r10)) == 100
		and int(SequenceRule.display(100, r10)) == 200, "倍数映射 2,4,…,200")
	var r15: Dictionary = SequenceRule.for_level_no(15)
	_check(String(r15.get("type", "")) == "ap" and int(r15.get("step", 0)) == 3, "第 15 关等差 +3")
	var r20: Dictionary = SequenceRule.for_level_no(20)
	_check(String(r20.get("type", "")) == "mult" and int(r20.get("start", 0)) == 3, "第 20 关 3 的倍数")
	var r25: Dictionary = SequenceRule.for_level_no(25)
	_check(String(r25.get("type", "")) == "ap" and int(r25.get("step", 0)) == 5, "第 25 关等差 +5")
	var r30: Dictionary = SequenceRule.for_level_no(30)
	_check(String(r30.get("type", "")) == "mult" and int(r30.get("start", 0)) == 2, "第 30 关倍数轮换回 2")
	var r35: Dictionary = SequenceRule.for_level_no(35)
	_check(String(r35.get("type", "")) == "ap" and int(r35.get("step", 0)) == 2, "第 35 关等差轮换回 +2")
	_check(not String(SequenceRule.label(r5)).is_empty()
		and not String(SequenceRule.short_label(r10)).is_empty(), "特殊关有规则说明文案")
	_check(SequenceRule.label({}).is_empty() and int(SequenceRule.display(7, {})) == 7,
		"普通关映射为恒等且无文案")


## 合成 6x6 蛇形解（行内往返），路径天然连续
func _make_snake_solution() -> Array:
	var sol: Array = []
	sol.resize(36)
	var num: int = 1
	for y in range(6):
		for i in range(6):
			var x: int = i if y % 2 == 0 else 5 - i
			sol[y * 6 + x] = num
			num += 1
	return sol


## 坏数据必须被解析器拒绝：严格整数、解路径连续性、钥匙锁序、release 安全失败
## P3 具名类型：网格邻接表（Dictionary[int→PackedInt32Array]）、求解统计、难度特征/分档。
## 重点锁住「结构改变但口径不变」：键集、边界行为、派生关系必须与旧版一致。
func _verify_named_types() -> void:
	var g: Dictionary = Grid.build_grid(10, 10)
	var nb: Dictionary = g["nb"]
	_check(nb.size() == 100, "邻接表按格子建键，实际 %d" % nb.size())
	_check(typeof(nb[0]) == TYPE_PACKED_INT32_ARRAY, "邻接表值为 PackedInt32Array")
	_check(int(nb[0].size()) == 3, "角格 3 个邻居，实际 %d" % int(nb[0].size()))
	_check(int(nb[11].size()) == 8, "中心格 8 个邻居，实际 %d" % int(nb[11].size()))
	_check(Grid.neighbors(g, 0).size() == int(nb[0].size()), "Grid.neighbors 与直接索引一致")
	_check(Grid.neighbors(g, 999).is_empty(), "越界邻居查询返回空表而非报错")
	_check(Grid.neighbors(g, -1).is_empty(), "负下标邻居查询返回空表")
	_check(Grid.has_edge(g, 0, 11) and not Grid.has_edge(g, 0, 12), "has_edge 与八方向一致")
	_check(Grid.has_edge(g, 0, 11) == Grid.has_edge(g, 11, 0), "邻接关系对称")
	_check(not Grid.has_edge(g, 5, 5), "无自环")
	_check(not Grid.has_edge(g, 0, 999), "越界 has_edge 为 false")
	var edges_ok: bool = true
	for c in range(100):
		for t in nb[c]:
			edges_ok = edges_ok and Grid.cheb(g, c, int(t)) == 1
	_check(edges_ok, "邻接表内每条边切比雪夫距离都为 1")

	# 求解统计：to_dict 的键集与旧 7 元组完全一致，类型不变
	var probe_src: Dictionary = Solver.count_solutions(nb, 100, _first_clues(), 2, 400000, {}, 10)
	var want: Array = ["count", "nodes", "exhausted", "backtracks", "max_depth", "max_branching", "trial_nodes"]
	_check(probe_src.size() == want.size(), "求解结果 %d 个字段，实际 %d" % [want.size(), probe_src.size()])
	for k in want:
		_check(probe_src.has(k), "求解结果含字段 %s" % k)
	_check(typeof(probe_src["count"]) == TYPE_INT and typeof(probe_src["exhausted"]) == TYPE_BOOL
		and typeof(probe_src["trial_nodes"]) == TYPE_INT, "求解结果字段类型正确")
	var st := Solver.SolveStats.new()
	var zero: Dictionary = st.to_dict()
	var same_keys: bool = zero.size() == probe_src.size()
	for k in zero.keys():
		same_keys = same_keys and probe_src.has(k)
	_check(same_keys, "SolveStats.to_dict 键集与求解结果一致")
	st.count = 7
	st.trial_nodes = 42
	st.exhausted = true
	var mutated: Dictionary = st.to_dict()
	_check(int(mutated["count"]) == 7 and int(mutated["trial_nodes"]) == 42 and bool(mutated["exhausted"]),
		"SolveStats 字段写入后 to_dict 同步")

	# 难度特征 / 分档：具名类型转回字典后键集与 golden 的 expected 完全一致
	var feats = Difficulty.compute_features(_first_clues(), 10, 10)
	_check(feats != null, "compute_features 返回具名特征")
	if feats == null:
		return
	var fd: Dictionary = feats.to_dict()
	var want_f: Array = ["gf", "log_gf", "gf_by_transform", "logic_status", "logic_solved",
		"logic_total", "logic_steps", "logic_max_chain", "logic_rule_counts",
		"stuck_ratio", "censored", "model"]
	_check(fd.size() == want_f.size(), "特征 %d 个字段，实际 %d" % [want_f.size(), fd.size()])
	for k in want_f:
		_check(fd.has(k), "特征含字段 %s" % k)
	_check(absf(feats.log_gf - log(1.0 + feats.gf)) <= 1e-9, "log_gf 恒等于 log(1+gf)")
	_check(feats.gf_by_transform.size() == Difficulty.TRANSFORMS.size(), "四变换各自一份 gf")
	_check(feats.stuck_ratio >= 0.0 and feats.stuck_ratio <= 1.0, "stuck_ratio 在 0-1")
	var verdict = Difficulty.score_features(feats)
	_check(verdict.tier >= 1 and verdict.tier <= 3, "Verdict 档位在 1-3，实际 %d" % verdict.tier)
	var ev: Dictionary = Difficulty.evaluate({"clues": _first_clues(), "width": 10, "height": 10})
	_check(int(ev["difficulty"]) == verdict.tier, "Verdict 与 evaluate 字典结果档位一致")
	_check(absf(float(ev["difficulty_score"]) - verdict.score) <= 1e-9, "Verdict 与 evaluate 分数一致")
	_check(typeof(ev["difficulty_features"]) == TYPE_DICTIONARY, "对外仍输出字典特征（JSON 友好）")


## 静态首关线索，供具名类型断言复用
func _first_clues() -> Array:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/levels.json"))
	if typeof(raw) != TYPE_DICTIONARY:
		return []
	var levels: Array = (raw as Dictionary).get("levels", [])
	if levels.is_empty():
		return []
	return (levels[0] as Dictionary).get("clues", [])


func _verify_levels_validation() -> void:
	var sol: Array = _make_snake_solution()
	var clues: Array = []
	clues.resize(36)
	clues.fill(0)
	for v in [1, 9, 36]:
		clues[sol.find(v)] = v

	var pack: Dictionary = {"version": 1, "grid": {"w": 6, "h": 6},
		"levels": [{"id": "syn", "difficulty": 1, "clues": clues, "solution": sol}]}
	_check(not Levels.parse_level_pack(pack).is_empty(), "合法合成包可解析")

	var bad: Dictionary = pack.duplicate(true)
	bad["levels"][0]["clues"] = clues.duplicate()
	bad["levels"][0]["clues"][3] = 2.5
	_check(Levels.parse_level_pack(bad).is_empty() and String(Levels.last_error()).contains("非整数"),
		"clues 非整数被拒绝: %s" % Levels.last_error())

	var bad2: Dictionary = pack.duplicate(true)
	var dup: Array = sol.duplicate()
	dup[10] = sol[20]
	bad2["levels"][0]["solution"] = dup
	_check(Levels.parse_level_pack(bad2).is_empty() and String(Levels.last_error()).contains("重复"),
		"solution 重复数字被拒绝: %s" % Levels.last_error())

	var bad3: Dictionary = pack.duplicate(true)
	var broken: Array = sol.duplicate()
	var a10: int = broken.find(10)
	var a20: int = broken.find(20)
	broken[a10] = 20
	broken[a20] = 10
	bad3["levels"][0]["solution"] = broken
	_check(Levels.parse_level_pack(bad3).is_empty() and String(Levels.last_error()).contains("不连续"),
		"解路径断裂被拒绝: %s" % Levels.last_error())

	var bad4: Dictionary = pack.duplicate(true)
	var cl: Array = clues.duplicate()
	cl[clues.find(1)] = 0
	bad4["levels"][0]["clues"] = cl
	_check(Levels.parse_level_pack(bad4).is_empty() and String(Levels.last_error()).contains("线索"),
		"「1 必须是线索」被拒绝")

	var pack5: Dictionary = {"version": 1, "grid": {"w": 6, "h": 6},
		"levels": [{"id": "syn", "difficulty": 1, "clues": clues, "solution": sol,
			"keys": [sol.find(5), sol.find(10), sol.find(35)], "lock": sol.find(30)}]}
	_check(Levels.parse_level_pack(pack5).is_empty() and String(Levels.last_error()).contains("解序"),
		"钥匙解序晚于锁被拒绝: %s" % Levels.last_error())

	var pack6: Dictionary = {"version": 1, "grid": {"w": 6, "h": 6},
		"levels": [{"id": "syn", "difficulty": 1, "clues": clues, "solution": sol,
			"keys": [sol.find(5), sol.find(10), sol.find(15)], "lock": sol.find(30)}]}
	_check(not Levels.parse_level_pack(pack6).is_empty(), "合法钥匙锁配置可解析")

	var bad7: Dictionary = pack.duplicate(true)
	bad7["levels"][0]["keys"] = [0, 1, 2.5]
	bad7["levels"][0]["lock"] = 3
	_check(Levels.parse_level_pack(bad7).is_empty() and String(Levels.last_error()).contains("非整数"),
		"keys 非整数被拒绝: %s" % Levels.last_error())


## 预生成池 165 关：运行时解析 + 逐关按标准解完整重放
func _verify_pool_levels() -> void:
	var f := FileAccess.open("res://data/levels-pool.json", FileAccess.READ)
	_check(f != null, "levels-pool.json 可打开")
	if f == null:
		return
	var raw: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	var pack: Dictionary = Levels.parse_level_pack(raw)
	_check(not pack.is_empty(), "关卡池通过解析与路径连续性校验")
	if pack.is_empty():
		return
	var levels: Array = pack["levels"]
	_check(levels.size() == 165, "关卡池 165 关，实际 %d" % levels.size())
	var grid: Dictionary = Grid.build_grid(int(pack["w"]), int(pack["h"]))
	for i in range(levels.size()):
		var lv: Dictionary = levels[i]
		var b = Board.new(lv, grid)
		var sol: Array = lv["solution"]
		b.begin_stroke()
		var prev_cell: int = int(sol.find(1))
		var ok := true
		for k in range(2, 101):
			var c: int = int(sol.find(k))
			if b.num_at[c] == 0:
				if b.place(k, c) != "":
					_check(false, "池关 %d 落子 %d 失败: %s" % [i + 1, k, b.place(k, c)])
					ok = false
					break
			else:
				b.link(prev_cell, c)
			prev_cell = c
		b.commit_stroke()
		if ok:
			_check(b.solved() and b.complete_path() and b.edges.size() == 99,
				"池关 %d 完整解重放通过" % (i + 1))


func _verify_levels() -> void:
	var f := FileAccess.open("res://data/levels.json", FileAccess.READ)
	_check(f != null, "levels.json 可打开")
	if f == null:
		return
	var raw: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	_check(raw != null, "levels.json 是合法 JSON")
	if raw == null:
		return
	var pack: Dictionary = Levels.parse_level_pack(raw)
	_check(int(pack["w"]) == 10 and int(pack["h"]) == 10, "棋盘 10x10")
	var levels: Array = pack["levels"]
	_check(levels.size() == 24, "关卡数 24，实际 %d" % levels.size())
	var grid: Dictionary = Grid.build_grid(10, 10)

	for i in range(levels.size()):
		var lv: Dictionary = levels[i]
		var b = Board.new(lv, grid)
		_check(b.clue_numbers.size() >= 44, "关卡 %d 线索数合理" % (i + 1))
		var sol: Array = lv["solution"]
		_check(sol.find(1) >= 0 and int(lv["clues"][sol.find(1)]) == 1, "关卡 %d 数字 1 是线索" % (i + 1))

		# 道具派生
		_check(b.keys.size() == 3, "关卡 %d 有 3 把钥匙" % (i + 1))
		_check(b.lock >= 0, "关卡 %d 有锁" % (i + 1))
		for kc in b.keys:
			_check(int(lv["clues"][kc]) == 0, "关卡 %d 钥匙在空格" % (i + 1))
			_check(Grid.cheb(grid, kc, b.lock) > 1, "关卡 %d 锁不贴钥匙" % (i + 1))
		for a in range(3):
			for c in range(a + 1, 3):
				_check(Grid.cheb(grid, b.keys[a], b.keys[c]) > 1, "关卡 %d 钥匙彼此不相邻" % (i + 1))
		for kc in b.keys:
			_check(int(sol[kc]) < int(sol[b.lock]), "关卡 %d 钥匙解序早于锁" % (i + 1))

		# 按标准解完整重放一次拖拽
		b.begin_stroke()
		var prev_cell: int = int(sol.find(1))
		for k in range(2, 101):
			var c: int = int(sol.find(k))
			if b.num_at[c] == 0:
				_check(b.place(k, c) == "", "关卡 %d 落子 %d 合法" % [i + 1, k])
			else:
				_check(b.link(prev_cell, c), "关卡 %d 合并边 %d-%d" % [i + 1, k - 1, k])
			prev_cell = c
		b.commit_stroke()

		_check(b.solved(), "关卡 %d 填满" % (i + 1))
		_check(b.complete_path(), "关卡 %d 连成唯一一条 1-100" % (i + 1))
		_check(b.check_invariants().is_empty(), "关卡 %d 不变量成立" % (i + 1))
		_check(b.edges.size() == 99, "关卡 %d 恰好 99 条边，实际 %d" % [i + 1, b.edges.size()])
		var segs: Array = b.segments()
		_check(segs.size() == 1 and int(segs[0][0]) == 1 and int(segs[0][1]) == 100,
			"关卡 %d 单一线段 1-100" % (i + 1))
		_check(int(b.linked_count()) == 100, "关卡 %d linkedCount=100" % (i + 1))
		var out: Array[int] = []
		_check(b.conflicts(out) == 0, "关卡 %d 完整解无冲突" % (i + 1))

		# 撤销整笔
		_check(b.undo(), "关卡 %d 可撤销整笔" % (i + 1))
		_check(int(b.filled()) == b.clue_numbers.size(), "关卡 %d 撤销后只剩线索" % (i + 1))
		_check(b.edges.is_empty(), "关卡 %d 撤销后边清空" % (i + 1))
		_check(not b.complete_path(), "关卡 %d 撤销后非完成态" % (i + 1))


func _verify_reject_and_items() -> void:
	var f := FileAccess.open("res://data/levels.json", FileAccess.READ)
	var raw: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	var lv: Dictionary = Levels.parse_level_pack(raw)["levels"][0]
	var grid: Dictionary = Grid.build_grid(10, 10)
	var b = Board.new(lv, grid)
	var sol: Array = lv["solution"]
	var missing: int = b.first_missing()
	_check(missing == 2, "首关首个缺失数字为 2")
	_check(b.can_place(missing, int(sol.find(missing))) == "", "正确位置可落子")
	_check(b.can_place(missing, 0) != "", "占用格拒绝")
	_check(b.can_place(1, int(sol.find(2))) == Board.REJECT_TAKEN, "重复数字拒绝")
	_check(b.can_place(101, 50) == Board.REJECT_RANGE, "越界拒绝")
	var far: int = 99 if int(sol.find(missing)) != 99 else 98
	if int(lv["clues"][far]) == 0 and not Grid.are_adjacent(grid, far, int(sol.find(missing))):
		_check(b.can_place(missing, far) == Board.REJECT_NOT_NEAR, "不相邻拒绝")

	# 锁：未收齐钥匙时拒绝，拿齐后放行
	var lock_cell: int = b.lock
	var lock_num: int = int(sol[lock_cell])
	var last_key_num: int = 0
	for kc in b.keys:
		last_key_num = maxi(last_key_num, int(sol[kc]))
	# 先按解序推进到最靠后的钥匙，保证每把钥匙的前驱都已落子
	for k in range(2, last_key_num + 1):
		var c: int = int(sol.find(k))
		if b.num_at[c] == 0:
			_check(b.place(k, c) == "", "按顺序落子 %d" % k)
	_check(b.collected_keys() == 3, "已拿 3 把钥匙，实际 %d" % int(b.collected_keys()))
	_check(b.unlocked(), "钥匙集齐后解锁")
	_check(b.can_place(lock_num, lock_cell) != Board.REJECT_LOCKED, "解锁后锁格不再拒绝")


func _verify_segments_and_undo() -> void:
	# 6x6 蛇形合成关，便于精确控制多段线
	var sol: Array = []
	sol.resize(36)
	var num: int = 1
	for y in range(6):
		for i in range(6):
			var x: int = i if y % 2 == 0 else 5 - i
			sol[y * 6 + x] = num
			num += 1
	var clues: Array = []
	clues.resize(36)
	clues.fill(0)
	for v in [1, 9, 36]:
		clues[sol.find(v)] = v
	var lv: Dictionary = {"id": "synthetic", "difficulty": 1, "clues": clues, "solution": sol}
	var grid: Dictionary = Grid.build_grid(6, 6)
	var b = Board.new(lv, grid)
	b.begin_stroke()
	for k in range(2, 6):
		_check(b.place(k, int(sol.find(k))) == "", "蛇形关落子 %d" % k)
	for k in range(10, 13):
		var why: String = b.place(k, int(sol.find(k)))
		_check(why == "", "蛇形关落子 %d: %s (cell=%d, lock=%d, keys=%s)" % [k, why, int(sol.find(k)), b.lock, str(b.keys)])
	b.commit_stroke()
	var segs: Array = b.segments()
	_check(segs.size() == 2, "两段线，实际 %d 段" % segs.size())
	_check(segs.size() == 2 and int(segs[0][0]) == 1 and int(segs[0][1]) == 5, "第一段 1-5")
	_check(segs.size() == 2 and int(segs[1][0]) == 9 and int(segs[1][1]) == 12, "第二段 9-12")
	_check(int(b.linked_count()) == 9, "linkedCount=5+4=9")
	b.begin_stroke()
	_check(b.erase(int(sol.find(3))), "擦除中间格 3")
	b.commit_stroke()
	segs = b.segments()
	_check(segs.size() == 3, "擦除后三段线")
	_check(b.undo(), "撤销擦除")
	segs = b.segments()
	_check(segs.size() == 2 and int(segs[0][1]) == 5, "撤销恢复 1-5 段")

	# 手动连线：只有真的拖过才建立，重复连线去重
	var lv2: Dictionary = {
		"id": "link", "difficulty": 1,
		"clues": [1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
			0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
		"solution": sol,
	}
	var b2 = Board.new(lv2, grid)
	_check(b2.link(0, 1), "手动连接相邻线索 1-2")
	_check(not b2.link(0, 1), "重复连线被去重")
	var s2: Array = b2.segments()
	_check(s2.size() == 1 and int(s2[0][0]) == 1 and int(s2[0][1]) == 2, "手动边生成 1-2 段")


func _verify_hint_stars_save() -> void:
	var f := FileAccess.open("res://data/levels.json", FileAccess.READ)
	var raw: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	var pack: Dictionary = Levels.parse_level_pack(raw)
	var lv: Dictionary = pack["levels"][0]
	var b = Board.new(lv, Grid.build_grid(10, 10))
	var hint: Dictionary = Board.next_hint(b, lv["solution"])
	_check(not hint.is_empty() and int(hint["number"]) == 2, "首步提示为 2")

	_check(Scoring.target_seconds(1) == 75 and Scoring.target_seconds(2) == 90 and Scoring.target_seconds(3) == 110,
		"星级目标秒数")
	_check(Scoring.target_seconds(0) == 75 and Scoring.target_seconds(9) == 110,
		"超范围档位夹取到 1..3")
	_check(Scoring.target_seconds(1) < Scoring.target_seconds(2) and Scoring.target_seconds(2) < Scoring.target_seconds(3),
		"目标秒数随档位单调递增")
	_check(Scoring.stars_for(75.0, 0, 0, 1) == 3, "3★ 边界")
	_check(Scoring.stars_for(120.0, 1, 1, 1) == 2, "2★ 边界（1.6 × 目标）")
	_check(Scoring.stars_for(121.0, 2, 0, 1) == 1, "超出 2★ 边界为 1★")
	_check(Scoring.stars_for(-5.0, -1, -1, 1) == 3, "负数输入按 0 处理")
	# S4 实测区间：60s 拿 3★、76s 在档位 3 仍算「没超时」
	_check(Scoring.stars_for(60.0, 0, 0, 1) == 3, "实测中位用时在 1 档仍是 3★")
	_check(Scoring.stars_for(76.0, 0, 0, 3) == 3, "实测最慢一关在 3 档仍是 3★")
	_check(Scoring.stars_for(76.0, 1, 1, 1) == 2, "1 档 76s 且各错一次降为 2★")

	var fresh: Dictionary = Save.parse(null, 24)
	_check(int(fresh["unlocked"]) == 0 and fresh["records"].is_empty(), "空存档")
	_check(Save.parse("not json", 24)["unlocked"] == 0, "非法 JSON 回退新档")
	_check(Save.parse("{\"version\":2}", 24)["unlocked"] == 0, "版本不符回退新档")
	var good: Dictionary = Save.parse("{\"version\":1,\"unlocked\":99,\"records\":[{\"stars\":9,\"bestSeconds\":-3}]}", 24)
	_check(int(good["unlocked"]) == 23 and good["records"].size() == 1, "unlocked 夹取 / records 截断")
	_check(int(good["records"][0]["stars"]) == 3 and float(good["records"][0]["bestSeconds"]) == 0.0,
		"星级与用时夹取")
	var updated: Dictionary = Save.record_result(good, 0, 1, 88.0, 24)
	_check(int(updated["records"][0]["stars"]) == 3, "星级只升不降")
	_check(float(updated["records"][0]["bestSeconds"]) == 0.0, "最佳用时只降不升")
	_check(int(good["records"][0]["stars"]) == 3 and int(good["unlocked"]) == 23, "recordResult 不改入参")
	var roundtrip: Dictionary = Save.parse(Save.serialize(updated), 24)
	_check(int(roundtrip["unlocked"]) == 23, "存档序列化往返")


func _verify_main_scene() -> void:
	var scene = load("res://scenes/main.tscn")
	_check(scene != null, "主场景可加载")
	if scene == null:
		return
	var p = Platform.get_instance()
	var orig_music: bool = p.is_music_on()
	var orig_sound: bool = p.is_sound_on()
	var orig_vibration: bool = p.is_vibration_on()
	# 回归进程不播放音乐：先关掉再 detach，避免 headless 退出时残留 AudioStream 引用
	p.set_music_on(false)
	var inst = scene.instantiate()
	# 本组测的是输入链路 / 设置 / 结算，首关引导的模态会吞掉点击并顶掉底栏按钮。
	# 引导的触发与一次性由 verify_visual._verify_tutorial 专门覆盖，这里必须在 _ready 前关掉。
	inst._skip_tutorial = true
	get_root().add_child(inst)
	await process_frame
	# _ready 已执行完；音乐已按设置关闭，BGM 流不会加载，headless 退出时不会残留
	_check(inst._audio != null and not inst._audio.is_music_playing(), "关闭音乐时不启动 BGM")
	# 启动进入标题页：随机抽一关，等玩家点击「第 xxx 关」
	_check(inst._at_title, "启动后处于标题页")
	_check(inst._hud.title_visible and inst._hud.blocks_board(), "标题页显示且挡住棋盘")
	_check(not inst._view.visible, "标题页隐藏棋盘")
	_check(inst._hud._btns.has("title_start"), "标题页有开始按钮")
	_check(String(inst._hud._btns["title_start"]["text"]).begins_with("开始第 "),
		"开始按钮显示关卡号: %s" % str(inst._hud._btns["title_start"]["text"]))
	_check(inst._level_no == 1, "启动标题页显示第 1 关，实际 %d" % inst._level_no)
	_check(inst._parse_debug_args(PackedStringArray(["--level=5"]))["level"] == 5, "调试参数 --level=5")
	_check(inst._parse_debug_args(PackedStringArray(["--level", "10"]))["level"] == 10, "调试参数 --level 10")
	_check(inst._parse_debug_args(PackedStringArray(["--level=abc"]))["level"] == 0, "非法调试参数回退标题页")
	_check(inst._parse_debug_args(PackedStringArray([]))["level"] == 0, "无调试参数正常启动")
	_check(inst._parse_debug_args(PackedStringArray(["--board=3"]))["board"] == 3, "调试参数 --board=3")
	_check(inst._parse_debug_args(PackedStringArray(["--debug"]))["debug"] == true, "调试参数 --debug")
	var dbg_mix: Dictionary = inst._parse_debug_args(PackedStringArray(["--level", "5", "--board", "2", "--debug"]))
	_check(int(dbg_mix["level"]) == 5 and int(dbg_mix["board"]) == 2 and bool(dbg_mix["debug"]),
		"调试参数组合 --level 5 --board 2 --debug")
	_check(int(inst._parse_debug_args(PackedStringArray(["--debug", "--level=7"]))["level"]) == 7,
		"--debug 不吞掉后续参数的值")
	# --debug 行为：报错不扣生命、提示不消耗
	inst._debug = true
	inst.start_level(0)
	var lives_dbg: int = inst._lives
	inst._error_in_stroke = false
	inst._register_error(0)
	_check(inst._lives == lives_dbg, "调试模式报错不扣生命")
	inst._error_in_stroke = false
	inst.do_hint()
	_check(inst._hints_used == 0, "调试模式提示不消耗")
	inst._debug = false
	inst._error_in_stroke = false
	inst.exit_level()
	_check(inst._at_title, "调试测试后回到标题页")
	_check(String(inst._hud._btns["title_start"]["text"]) == "开始第 1 关",
		"开始按钮文字为第 1 关")
	_check(not inst._hud._btns.has("levels") and not inst._hud._btns.has("menu"),
		"已移除选关按钮与旧菜单")
	# 标题页设置：三开关可见，游戏功能键隐藏
	var title_settings_btn: Dictionary = inst._hud._btns["title_settings"]
	var title_settings_pos: Vector2 = title_settings_btn["rect"].position + title_settings_btn["rect"].size / 2.0
	_check(inst._hud.handle_pointer(title_settings_pos, true), "设置入口吞掉点击")
	_check(inst._hud.settings_visible and inst._hud.settings_from_title, "标题页打开设置")
	for i in range(3):
		_check(inst._hud._btns.has("set_row_%d" % i), "设置含第 %d 个开关" % (i + 1))
	_check(not inst._hud._btns.has("set_restart") and not inst._hud._btns.has("set_exit"),
		"标题页设置不显示重开/退出")
	var before: Array = [p.is_music_on(), p.is_sound_on(), p.is_vibration_on()]
	for i in range(3):
		var r: Rect2 = inst._hud._btns["set_row_%d" % i]["rect"]
		_check(inst._hud.handle_pointer(r.position + r.size / 2.0, true), "开关 %d 吞掉点击" % i)
	var after: Array = [p.is_music_on(), p.is_sound_on(), p.is_vibration_on()]
	for i in range(3):
		_check(bool(after[i]) != bool(before[i]), "开关 %d 状态已翻转" % i)
	_check([inst._hud.music_on, inst._hud.sound_on, inst._hud.vibration_on] == after,
		"HUD 三个开关与平台状态一致")
	# 再点一次恢复原值，避免测试改动用户设置
	for i in range(3):
		var r: Rect2 = inst._hud._btns["set_row_%d" % i]["rect"]
		inst._hud.handle_pointer(r.position + r.size / 2.0, true)
	# 音量滑块：按下取位 → 拖动 → 松手，链条须贯通 设置 → 总线 → HUD
	_check(inst._hud._btns.has("set_vol_0") and inst._hud._btns.has("set_vol_1"),
		"设置面板含音乐 / 音效两条音量滑块")
	var orig_mvol: float = p.is_music_volume()
	var orig_svol: float = p.is_sfx_volume()
	var vol_row: Rect2 = inst._hud._btns["set_vol_0"]["rect"]
	var vol_bar: Rect2 = inst._hud._vol_bar_rect(vol_row)
	var bar_y: float = vol_bar.position.y + vol_bar.size.y / 2.0
	_check(inst._hud.handle_pointer(Vector2(vol_bar.position.x + vol_bar.size.x * 0.25, bar_y), true),
		"音量滑块吞掉按下")
	_check(is_equal_approx(p.is_music_volume(), 0.25),
		"按下 25%% 位置写入 0.25，实际 %.2f" % p.is_music_volume())
	_check(inst._hud.handle_pointer_move(Vector2(vol_bar.position.x + vol_bar.size.x * 0.9, bar_y)),
		"拖动音量滑块被 UI 消费")
	_check(is_equal_approx(p.is_music_volume(), 0.9), "拖到 90%%，实际 %.2f" % p.is_music_volume())
	_check(is_equal_approx(inst._hud.music_volume, 0.9), "HUD 音乐音量与设置一致")
	var music_bus: int = AudioServer.get_bus_index("Music")
	_check(music_bus >= 0, "存在 Music 总线")
	_check(is_equal_approx(AudioServer.get_bus_volume_db(music_bus), AudioManager.music_db(0.9)),
		"音乐音量已作用到 Music 总线")
	_check(inst._hud.handle_pointer_release(), "松手结束拖动")
	_check(not inst._hud.handle_pointer_move(Vector2(vol_bar.position.x + vol_bar.size.x * 0.1, bar_y)),
		"松手后再移动不再改音量")
	# 音效滑块独立生效，且不影响音乐音量
	var sfx_row: Rect2 = inst._hud._btns["set_vol_1"]["rect"]
	var sfx_bar: Rect2 = inst._hud._vol_bar_rect(sfx_row)
	var sfx_y: float = sfx_bar.position.y + sfx_bar.size.y / 2.0
	inst._hud.handle_pointer(Vector2(sfx_bar.position.x + sfx_bar.size.x * 0.5, sfx_y), true)
	inst._hud.handle_pointer_release()
	_check(is_equal_approx(p.is_sfx_volume(), 0.5), "音效滑块写入 0.5，实际 %.2f" % p.is_sfx_volume())
	_check(is_equal_approx(p.is_music_volume(), 0.9), "调音效不影响音乐音量")
	_check(AudioServer.get_bus_index("SFX") >= 0, "存在 SFX 总线")
	# 还原用户音量，避免回归把设置改成测试值
	inst.set_music_volume(orig_mvol)
	inst.set_sfx_volume(orig_svol)
	_check(is_equal_approx(p.is_music_volume(), orig_mvol) and is_equal_approx(p.is_sfx_volume(), orig_svol),
		"音量设置已还原")
	# 排版：面板必须整块落在视口内，且滑块命中矩形不能与开关行重叠（否则点开关会误触滑块）
	var tm: Dictionary = inst._hud._settings_metrics()
	var tpanel: Rect2 = tm["panel"]
	_check(tpanel.position.y >= 0.0 and tpanel.end.y <= 900.0
		and tpanel.position.x >= 0.0 and tpanel.end.x <= 720.0,
		"标题页设置面板整块落在 720x900 内，实际 %s" % str(tpanel))
	for i in range(3):
		var row_r: Rect2 = inst._hud._btns["set_row_%d" % i]["rect"]
		for j in range(2):
			_check(not row_r.intersects(inst._hud._btns["set_vol_%d" % j]["rect"]),
				"开关行 %d 与滑块 %d 的命中区不重叠" % [i, j])
	inst._hud.handle_pointer(Vector2(700, 700), true)
	_check(not inst._hud.settings_visible, "点设置外区域关闭面板")
	# 点「第 xxx 关」开始，再固定到第 1 关做确定性输入回归
	var start_btn: Dictionary = inst._hud._btns["title_start"]
	var start_title_pos: Vector2 = start_btn["rect"].position + start_btn["rect"].size / 2.0
	_check(inst._hud.handle_pointer(start_title_pos, true), "开始按钮吞掉点击")
	_check(not inst._at_title and not inst._hud.title_visible, "点击开始进入游戏")
	_check(inst._view.visible and inst._board != null, "游戏显示棋盘并建立棋盘数据")
	inst.start_level(0)
	_check(int(inst._layout["w"]) == 720 and int(inst._layout["h"]) == 900,
		"控制器按 720x900 计算布局，实际 %s" % str(inst._layout))
	# 游戏内设置多两个功能键，面板更高：仍需整块可见，且不与滑块重叠
	inst._hud.show_settings(false)
	var gm: Dictionary = inst._hud._settings_metrics()
	var gpanel: Rect2 = gm["panel"]
	_check(gpanel.position.y >= 0.0 and gpanel.end.y <= 900.0,
		"游戏内设置面板整块落在视口内，实际 %s" % str(gpanel))
	for i in range(2):
		_check(not inst._hud._btns["set_vol_%d" % i]["rect"].intersects(inst._hud._btns["set_restart"]["rect"]),
			"滑块 %d 不与「重新开始」重叠" % i)
	inst._hud.hide_settings()
	_check(not inst._hud.settings_visible, "几何检查后关闭设置面板")
	_check(inst._board != null, "控制器已建立棋盘")
	_check(inst._view != null and inst._hud != null, "控制器已建立 BoardView 与 HUD")
	_check(int(inst._board.filled()) >= 44, "主场景自动进入已解锁关卡")
	_check(inst._hud.blocks_board() == false, "开局无弹窗遮挡")
	_check(not inst._timer_started, "开局计时器未启动")
	# 指针坐标映射：Control 没有 to_local()，必须从画布坐标反解到棋盘本地坐标
	var sample_cell: int = 55
	var view_pos: Vector2 = inst._view.cell_center(sample_cell)
	var canvas_pos: Vector2 = inst._view.get_global_transform_with_canvas() * view_pos
	var got_cell: int = inst._cell_at(canvas_pos)
	_check(got_cell == sample_cell, "指针坐标反解到格子 %d，实际 %d" % [sample_cell, got_cell])
	_check(inst._cell_at(inst._view.get_global_transform_with_canvas() * Vector2(-40, -40)) == -1,
		"棋盘外坐标返回 -1")
	# 端到端输入链路：按下线索 1 → 拖到解中 2 的格子 → 松手，数字 2 应落子
	inst._audio.set_sfx_enabled(false)  # 本进程后续不再产生音效对象
	var sol0: Array = inst._pack["levels"][0]["solution"]
	var start_cell: int = int(sol0.find(1))
	var next_cell: int = int(sol0.find(2))
	var start_pos: Vector2 = inst._view.get_global_transform_with_canvas() * inst._view.cell_center(start_cell)
	var next_pos: Vector2 = inst._view.get_global_transform_with_canvas() * inst._view.cell_center(next_cell)
	inst._pointer(start_pos, true)
	inst._pointer_move(next_pos)
	inst._pointer(next_pos, false)
	_check(int(inst._board.num_at[next_cell]) == 2, "拖拽落子 2 成功（输入链路端到端）")
	_check(inst._timer_started, "填充空格后计时器启动")
	# 只连接两个已有的线索数字也应启动计时（此前只有落子才会启动）
	inst.start_level(0)
	_check(not inst._timer_started, "重开关卡后计时器复位")
	var link_a: int = int(sol0.find(10))
	var link_b: int = int(sol0.find(11))
	var link_a_pos: Vector2 = inst._view.get_global_transform_with_canvas() * inst._view.cell_center(link_a)
	var link_b_pos: Vector2 = inst._view.get_global_transform_with_canvas() * inst._view.cell_center(link_b)
	inst._pointer(link_a_pos, true)
	inst._pointer_move(link_b_pos)
	inst._pointer(link_b_pos, false)
	_check(inst._timer_started, "线索间连线后计时器启动")
	_check(int(inst._board.linked_count()) == 2, "线索 10-11 连线成功")
	# 擦除玩家落子同样应启动计时
	inst._pointer(start_pos, true)
	inst._pointer_move(next_pos)
	inst._pointer(next_pos, false)
	inst._timer_started = false
	inst._pointer(next_pos, true)
	inst._pointer(next_pos, false)
	_check(inst._timer_started, "擦除后计时器启动")
	_check(int(inst._board.num_at[next_cell]) == 0, "擦除落子成功")
	# 游戏内设置：含重新开始与退出关卡
	var game_settings_btn: Dictionary = inst._hud._btns["settings"]
	var game_settings_pos: Vector2 = game_settings_btn["rect"].position + game_settings_btn["rect"].size / 2.0
	_check(inst._hud.handle_pointer(game_settings_pos, true), "游戏内设置按钮吞掉点击")
	_check(inst._hud.settings_visible and not inst._hud.settings_from_title, "游戏内打开设置")
	_check(inst._hud._btns.has("set_restart") and inst._hud._btns.has("set_exit"),
		"游戏内设置含重开与退出")
	_check(inst._hud.blocks_board(), "设置面板挡住棋盘")
	# 面板排版：整体在屏幕内、上下留白均衡、行与功能键都落在面板内
	var panel: Rect2 = inst._hud._settings_metrics()["panel"]
	_check(panel.position.y >= 0.0 and panel.end.y <= 900.0,
		"设置面板不出屏：%.0f~%.0f" % [panel.position.y, panel.end.y])
	_check(absf(panel.position.y - (900.0 - panel.end.y)) <= 24.0,
		"设置面板上下留白均衡：%.0f / %.0f" % [panel.position.y, 900.0 - panel.end.y])
	var row0: Rect2 = inst._hud._btns["set_row_0"]["rect"]
	var row2: Rect2 = inst._hud._btns["set_row_2"]["rect"]
	var act: Rect2 = inst._hud._btns["set_exit"]["rect"]
	_check(panel.encloses(row0) and panel.encloses(row2) and panel.encloses(act),
		"设置行与功能键都在面板内")
	# 长文本截断：进度行的连续段列表在 720 宽下必须收进可用宽度
	var long_text: String = "已填 73/100 · 已连线 32/100 · 1-2  3-4  5-7  8-9  11-12  13-14  15-16  18-19  21-22  23-24"
	var fitted: String = NPTheme.fit_text(long_text, 18, 300.0)
	_check(NPTheme.font().get_string_size(fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x <= 300.0,
		"长文本按宽度截断，实际宽度 %.0f" % NPTheme.font().get_string_size(fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x)
	_check(fitted.ends_with("…") and fitted.length() < long_text.length(), "截断后带省略号")
	# 退出前落一子，验证退出再开始时棋盘回到原始布局
	inst._hud.handle_pointer(Vector2(700, 700), true)
	inst._pointer(start_pos, true)
	inst._pointer_move(next_pos)
	inst._pointer(next_pos, false)
	_check(int(inst._board.num_at[next_cell]) == 2, "退出前已落子")
	inst._hud.handle_pointer(game_settings_pos, true)
	var exit_btn: Dictionary = inst._hud._btns["set_exit"]
	var exit_pos: Vector2 = exit_btn["rect"].position + exit_btn["rect"].size / 2.0
	var no_before_exit: int = inst._level_no
	inst._hud.handle_pointer(exit_pos, true)
	_check(inst._at_title and inst._hud.title_visible, "退出关卡回到标题页")
	_check(not inst._view.visible, "回标题隐藏棋盘")
	_check(inst._level_no == no_before_exit,
		"退出后标题关卡号保持第 %d 关不变，实际第 %d 关" % [no_before_exit, inst._level_no])
	_check(String(inst._hud._btns["title_start"]["text"]) == "开始第 %d 关" % no_before_exit,
		"退出后标题按钮文字保持第 %d 关" % no_before_exit)
	# 标题页按钮点击：关卡号不变，内容随机抽取
	var start_title_pos2: Vector2 = inst._hud._btns["title_start"]["rect"].position + inst._hud._btns["title_start"]["rect"].size / 2.0
	inst._hud.handle_pointer(start_title_pos2, true)
	_check(inst._level_no == no_before_exit, "标题页随机开始后关卡号仍为第 %d 关" % no_before_exit)
	_check(inst._hud.title == "第 %d 关" % no_before_exit,
		"标题页随机开始后游戏标题保持第 %d 关，实际 %s" % [no_before_exit, inst._hud.title])
	inst.start_level(0)
	_check(int(inst._board.num_at[next_cell]) == 0, "再次开始棋盘恢复原始布局")
	_check(not inst._timer_started, "再次开始计时器复位")
	# 特殊关端到端：第 5 关等差 / 第 10 关倍数，逻辑层仍按内部编号落子与连线
	inst._level_no = 5
	inst.start_level(0)
	var rule5: Dictionary = inst._rule
	_check(String(rule5.get("type", "")) == "ap" and int(rule5.get("step", 0)) == 2,
		"第 5 关启用等差规则，实际 %s" % str(rule5))
	_check(inst._view.display_rule == rule5, "棋盘视图已应用第 5 关映射")
	_check(String(inst._hud.rule_tag) == "相邻数差 2", "HUD 玩法提示为等差标签")
	inst._pointer(start_pos, true)
	inst._pointer_move(next_pos)
	inst._pointer(next_pos, false)
	_check(int(inst._board.num_at[next_cell]) == 2, "等差关拖拽落子仍按内部编号 2")
	_check(inst._hud._segments.size() == 1 and int(inst._hud._segments[0][0]) == 1
		and int(inst._hud._segments[0][1]) == 3, "等差关进度条线段按显示编号 1-3")
	inst._level_no = 10
	inst.start_level(0)
	var rule10: Dictionary = inst._rule
	_check(String(rule10.get("type", "")) == "mult" and int(rule10.get("start", 0)) == 2,
		"第 10 关启用倍数规则，实际 %s" % str(rule10))
	_check(String(inst._hud.rule_tag) == "2 的倍数", "HUD 玩法提示为倍数标签")
	inst._pointer(start_pos, true)
	inst._pointer_move(next_pos)
	inst._pointer(next_pos, false)
	_check(int(inst._board.num_at[next_cell]) == 2, "倍数关拖拽落子仍按内部编号 2")
	# 特殊关 × 钥匙锁 × 撤销 × 提示组合：第 5 关等差规则下全流程
	inst._level_no = 5
	inst.start_level(0)
	var cell_pos := func(c: int) -> Vector2:
		return inst._view.get_global_transform_with_canvas() * inst._view.cell_center(c)
	var solc: Array = inst._pack["levels"][0]["solution"]
	var lock_cell2: int = inst._board.lock
	var lock_num2: int = int(solc[lock_cell2])
	inst._pointer(cell_pos.call(solc.find(1)), true)
	for k in range(2, lock_num2 + 1):
		inst._pointer_move(cell_pos.call(solc.find(k)))
	inst._pointer(cell_pos.call(solc.find(lock_num2)), false)
	_check(int(inst._board.collected_keys()) == 3, "等差关拖拽收齐 3 把钥匙，实际 %d" % int(inst._board.collected_keys()))
	_check(inst._board.unlocked(), "等差关集齐钥匙后解锁")
	_check(int(inst._board.num_at[lock_cell2]) == lock_num2, "等差关锁格已按解填入")
	inst.do_undo()
	_check(int(inst._board.num_at[lock_cell2]) == 0, "撤销整笔后锁格清空")
	_check(int(inst._board.collected_keys()) == 3, "撤销后钥匙保持已收集（宽容语义）")
	_check(inst._board.unlocked() and inst._board.can_place(lock_num2, lock_cell2) != Board.REJECT_LOCKED,
		"撤销后锁不重新锁死")
	inst.do_hint()
	_check(String(inst._hud.toast_text).begins_with("提示：3 "),
		"等差关提示按显示编号报数（内部 2 → 显示 3），实际 %s" % inst._hud.toast_text)
	inst._level_no = 1
	inst.start_level(0)
	_check(inst._rule.is_empty() and inst._view.display_rule.is_empty()
		and String(inst._hud.rule_tag).is_empty(), "普通关不应用任何映射")
	# 5 张棋盘池：取一张立即补一张，关卡号仍按下一关顺序 +1
	_check(inst._pool != null, "控制器建立了关卡池")
	_check(inst._pool.count() >= 4, "关卡池启动即有棋盘，实际 %d" % inst._pool.count())
	var no_before_next: int = inst._level_no
	var pool_before: int = inst._pool.count()
	var pool_head: String = String(inst._pool._ready[0].get("id", ""))
	# 清空「当前关」必须走 discard_current：_current_level 曾经只有 getter，
	# 直接写 {} 会被静默丢弃，于是 start_random_level() 复用了上一关、根本没取牌，
	# 等到 next_level() 抽回同一张静态关时断言就偶发失败（已复现 4/80）。
	inst._session.discard_current()
	inst.start_random_level()
	_check(inst._level_no == no_before_next, "标题页开始不改变关卡号")
	_check(inst._pool.count() == pool_before, "取走一张后池子立即补满")
	_check(String(inst._current_level.get("id", "")) == pool_head,
		"开局确实从池头取牌（期望 %s，实际 %s）" % [pool_head, inst._current_level.get("id", "")])
	# 池空兜底：从静态包随机补，但不许抽回刚玩过的那张（否则「下一关」原地重复）
	var fb_sess = LevelSession.new()
	fb_sess.levels = [{"id": "a"}, {"id": "b"}, {"id": "c"}]
	fb_sess.current = {"id": "a"}
	fb_sess.pool = null
	var fb_prev: String = "a"
	var fb_repeat: int = 0
	for _i in range(60):
		var fb_lv: Dictionary = fb_sess.next_level()
		if String(fb_lv.get("id", "")) == fb_prev:
			fb_repeat += 1
		fb_prev = String(fb_lv.get("id", ""))
	_check(fb_repeat == 0, "池空兜底连抽 60 次不与上一关重复，实际重复 %d 次" % fb_repeat)
	_check(inst._current_level.has("clues") and inst._current_level.has("solution"),
		"从池中取到完整关卡数据")
	_check(int(inst._current_level["clues"].size()) == int(inst._grid["n"]),
		"关卡线索长度与棋盘一致")
	_check(int(inst._current_level["solution"].size()) == int(inst._grid["n"]),
		"关卡解长度与棋盘一致")
	var prev_id: String = String(inst._current_level.get("id", ""))
	inst.next_level()
	_check(inst._level_no == no_before_next + 1,
		"下一关卡号顺序 +1：第 %d 关 → 第 %d 关" % [no_before_next, inst._level_no])
	_check(String(inst._current_level.get("id", "")) != prev_id,
		"下一关换成池中另一张棋盘")
	_check(inst._hud.title == "第 %d 关" % inst._level_no,
		"下一关后游戏标题与顺序关卡号一致，实际 %s" % inst._hud.title)
	inst.exit_level()
	_check(inst._level_no == no_before_next + 1, "下一关后退出，关卡号保持第 %d 关" % inst._level_no)
	# 通关后退出：这张棋盘已用掉，销毁并在下次开始时取新牌
	inst._won = true
	inst.exit_level()
	_check(inst._current_level.is_empty(), "通关后退出销毁当前棋盘")
	inst._won = false
	# 后台生成器：10x10 单关必须唯一解且结构合法
	var rng_gen := RandomNumberGenerator.new()
	rng_gen.seed = 20261204
	var gen_lv: Dictionary = Generator.generate_level(10, 10, 60, rng_gen)
	_check(not gen_lv.is_empty(), "GDScript 生成器产出关卡")
	if not gen_lv.is_empty():
		_check(int(gen_lv["clues"].size()) == 100 and int(gen_lv["solution"].size()) == 100,
			"生成关卡字段长度正确")
		var clue_count: int = 0
		var one_is_clue: bool = false
		for c in range(100):
			if int(gen_lv["clues"][c]) != 0:
				clue_count += 1
				if int(gen_lv["clues"][c]) == 1:
					one_is_clue = true
		_check(clue_count == 60, "生成关卡线索数为 60，实际 %d" % clue_count)
		_check(one_is_clue, "生成关卡把 1 设为线索")
		var probe: Dictionary = Generator.count_solutions(
			Grid.build_grid(10, 10)["nb"], 100, gen_lv["clues"], 2, 400000)
		_check(int(probe["count"]) == 1, "生成关卡唯一解，实际解数 %d" % int(probe["count"]))
		_check(int(probe["backtracks"]) >= 0 and int(probe["max_branching"]) >= 1,
			"求解统计就位：backtracks=%d max_branching=%d" % [int(probe["backtracks"]), int(probe["max_branching"])])
		_check(int(probe["max_depth"]) == 100,
			"唯一解全搜索必达最深数字 100，实际 %d" % int(probe["max_depth"]))
	# 空预生成池：后台线程也能自行产出并校验
	var empty_pool = LevelPool.new()
	empty_pool.setup(10, 10, 60, [])
	var waited: float = 0.0
	while empty_pool.count() == 0 and waited < 15.0:
		await create_timer(0.2).timeout
		empty_pool.poll()
		waited += 0.2
	_check(empty_pool.count() > 0, "空预生成池也由后台线程补出棋盘（等待 %.1fs）" % waited)
	empty_pool.stop()
	# ---------- 弹窗流程：状态收成一份，外观交给 overlay ----------
	var dialog_log: Array = []
	# 弹窗只出现在对局中（标题页有自己的按钮分支）
	inst._hud.show_game()
	inst._hud.show_finish(12.5, 100, 100,
		func() -> void: dialog_log.append("next"),
		func() -> void: dialog_log.append("replay"), 3, true)
	_check(inst._hud._modal == "finish", "通关弹窗进入 finish 状态")
	_check(inst._hud.blocks_board(), "通关弹窗挡住棋盘")
	var fspec: Dictionary = inst._hud._modal_spec()
	_check(int(fspec["buttons"].size()) == 3, "通关弹窗三个按钮，实际 %d" % int(fspec["buttons"].size()))
	for mk in ["f_replay", "f_next", "f_home"]:
		_check(inst._hud._btns.has(mk), "通关弹窗注册按钮 %s" % mk)
	var fpanel: Rect2 = fspec["panel"]
	_check(fpanel.position.y >= 0.0 and fpanel.end.y <= 900.0,
		"通关面板不出屏：%.0f~%.0f" % [fpanel.position.y, fpanel.end.y])
	var f_inside: bool = true
	for fb in fspec["buttons"]:
		f_inside = f_inside and fpanel.encloses(inst._hud._btns[String(fb["key"])]["rect"])
	_check(f_inside, "通关按钮都落在面板内")
	_check(String(inst._hud._btns["f_next"]["text"]) == "下一关",
		"下一关按钮不带倒计时，实际 %s" % inst._hud._btns["f_next"]["text"])
	# 取消自动跳关：停留多久都必须等玩家自己点按钮
	inst._hud._process(10.0)
	_check(inst._hud._modal == "finish" and dialog_log.is_empty(),
		"结算弹窗停留 10 秒也不自动跳关")
	# P2 结算降音量的接线：控制器每帧 diff 弹窗状态后推给 AudioManager
	# HUD 与 controller 的 _process 顺序不保证，等两帧让 diff 必定跑过一轮
	await process_frame
	await process_frame
	_check(inst._audio.music_ducked, "结算弹窗出现后音乐进入 duck 状态")
	var replay_pos: Vector2 = inst._hud._btns["f_replay"]["rect"].position \
		+ inst._hud._btns["f_replay"]["rect"].size / 2.0
	_check(inst._hud.handle_pointer(replay_pos, true), "通关弹窗按钮吞掉点击")
	_check(inst._hud._modal.is_empty(), "点击后弹窗关闭")
	await process_frame
	await process_frame
	_check(not inst._audio.music_ducked, "弹窗关闭后音乐恢复原音量")
	_check(dialog_log == ["replay"], "重玩回调触发一次，实际 %s" % str(dialog_log))
	# 弹窗互斥：后开的顶掉先开的，按钮不残留
	dialog_log.clear()
	inst._hud.show_confirm("已填的数字会清空，线索保留", func() -> void: dialog_log.append("ok"))
	_check(inst._hud._modal == "confirm", "重开确认进入 confirm 状态")
	_check(not inst._hud._btns.has("f_next"), "确认弹窗不残留通关按钮")
	_check(String(inst._hud._modal_spec()["lines"][0]["text"]) == "已填的数字会清空，线索保留",
		"确认弹窗带提示文本")
	inst._hud.show_finish(1.0, 10, 100, Callable(), Callable(), 2, false)
	_check(inst._hud._modal == "finish" and not inst._hud._btns.has("confirm_ok"),
		"后开的通关弹窗顶掉确认弹窗")
	_check(String(inst._hud._btns["f_next"]["text"]) == "再来一关",
		"has_next=false 时按钮为再来一关，实际 %s" % inst._hud._btns["f_next"]["text"])
	inst._hud._process(3.5)
	_check(inst._hud._modal == "finish" and dialog_log.is_empty(),
		"has_next=false 停留也不自动跳关")
	# 取消不回调、确定回调一次
	dialog_log.clear()
	inst._hud.show_confirm("再来一次", func() -> void: dialog_log.append("ok"))
	var cancel_pos: Vector2 = inst._hud._btns["confirm_cancel"]["rect"].position \
		+ inst._hud._btns["confirm_cancel"]["rect"].size / 2.0
	inst._hud.handle_pointer(cancel_pos, true)
	_check(inst._hud._modal.is_empty() and dialog_log.is_empty(), "取消重开不触发回调")
	inst._hud.show_confirm("再来一次", func() -> void: dialog_log.append("ok"))
	var ok_pos: Vector2 = inst._hud._btns["confirm_ok"]["rect"].position \
		+ inst._hud._btns["confirm_ok"]["rect"].size / 2.0
	inst._hud.handle_pointer(ok_pos, true)
	_check(dialog_log == ["ok"], "确定重开触发一次回调，实际 %s" % str(dialog_log))
	# 失败弹窗：文案、按钮、遮罩吞点击
	dialog_log.clear()
	inst._hud.show_fail(func() -> void: dialog_log.append("retry"))
	_check(inst._hud._modal == "fail", "失败弹窗进入 fail 状态")
	_check(String(inst._hud._modal_spec()["title"]) == "挑战失败", "失败弹窗标题正确")
	_check(inst._hud._btns.has("fail_retry") and inst._hud._btns.has("fail_home"), "失败弹窗两个按钮")
	_check(inst._hud.handle_pointer(Vector2(4.0, 4.0), true), "弹窗外空白点击被遮罩吞掉")
	_check(inst._hud._modal == "fail", "遮罩点击不关闭弹窗")
	var retry_pos: Vector2 = inst._hud._btns["fail_retry"]["rect"].position \
		+ inst._hud._btns["fail_retry"]["rect"].size / 2.0
	inst._hud.handle_pointer(retry_pos, true)
	_check(dialog_log == ["retry"] and inst._hud._modal.is_empty(), "重试回调触发且弹窗关闭")
	# 收尾：不留弹窗，避免影响后续等待帧的断言
	inst._hud.hide_all()
	_check(not inst._hud.blocks_board(), "hide_all 清空弹窗")
	# 恢复用户设置；音乐播放器已 detach，整个回归未创建音频流
	p.set_music_on(orig_music)
	p.set_sound_on(orig_sound)
	p.set_vibration_on(orig_vibration)
	inst.queue_free()


## 池压测：165 关预生成池连续取 100 张，应全部命中 backlog、无需后台线程。
func _verify_pool_stress() -> void:
	var f := FileAccess.open("res://data/levels-pool.json", FileAccess.READ)
	_check(f != null, "压测：levels-pool.json 可打开")
	if f == null:
		return
	var raw: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	var pack: Dictionary = Levels.parse_level_pack(raw)
	_check(not pack.is_empty(), "压测：池数据解析通过")
	if pack.is_empty():
		return
	var pool = LevelPool.new()
	pool.setup(int(pack["w"]), int(pack["h"]), 60, pack["levels"])
	_check(pool.count() == 5, "压测：开局池满 5 张")
	var ok: bool = true
	for i in range(100):
		var lv: Dictionary = pool.take()
		if lv.is_empty():
			ok = false
			break
	_check(ok, "压测：连续取 100 张全部命中")
	_check(int(pool.generated_count()) == 0, "压测：100 张全来自预生成池，未启动后台线程")
	_check(pool.count() == 5, "压测：取牌过程池始终保持 5 张")
	pool.stop()
