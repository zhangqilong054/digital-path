## Headless 回归：把 P2 实验结论固化为可自动执行的断言。
## 与 verify_core.gd 分离，避免核心回归被生成耗时拖慢。
##
## 运行：
##   Godot_v4.7.2-stable_win64_console.exe --headless --path <项目> \
##     --script res://tools/verify_generation_distribution.gd -- [--count 60]
##
## 断言组（阈值来自 experiments/reports/next-step-plan-v3.html）：
##   1. 空间分布：四象限线索密度各在 0.50-0.70
##   2. 位置多样性：位置 Jaccard 均值 <= 0.50（当前 0.4299）
##   3. gf 口径：trial_nodes_final / 空格数 中位数在 3.0-9.0（当前 5.75）
##   4. 剪枝有效性：同批关卡开/关剪枝解数都=1，剪枝版节点数 <= 非剪枝版
##   5. 生成效率：单关耗时中位数 < 3000ms（当前 799ms）
##
## 非破坏性：不改 generator.gd、不改 baseline、不重生成 300 关、不写 data/。

extends SceneTree

const Generator = preload("res://scripts/core/generator.gd")
const Grid = preload("res://scripts/core/grid.gd")
const Solver = preload("res://scripts/core/solver.gd")

var _failures: int = 0
var _checks: int = 0
var _count: int = 60
var _seed_start: int = 300000  # 避开 baseline 的 100000-100299


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		push_error("[dist-verify] 失败: %s" % msg)


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for i in range(args.size()):
		if args[i] == "--count" and i + 1 < args.size():
			_count = maxi(2, int(args[i + 1]))
	print("[dist-verify] 分布回归开始，样本 %d 关" % _count)

	var nb: Array = Grid.build_grid(10, 10)["nb"]
	var clue_sets: Array = []
	var gf_values: Array = []
	var time_ms: Array = []
	var solved: int = 0
	var prune_nodes_on: Array = []
	var prune_nodes_off: Array = []
	var prune_bad: int = 0
	var prune_grew: int = 0
	var started: int = Time.get_ticks_msec()

	for i in range(_count):
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.seed = _seed_start + i
		var res: Dictionary = Generator.generate_level_experimental(10, 10, 60, rng)
		var level: Dictionary = res.get("level", {})
		var metrics: Dictionary = res.get("metrics", {})
		if level.is_empty():
			_check(false, "样本 %d 生成失败: %s" % [_seed_start + i, String(metrics.get("failure_reason", "unknown"))])
			continue
		solved += 1

		var clues: Array = level["clues"]
		var cells: Dictionary = {}
		for c in range(100):
			if int(clues[c]) != 0:
				cells[c] = true
		clue_sets.append(cells)

		var empty: int = 100 - int(cells.size())
		gf_values.append(float(int(metrics["trial_nodes_final"])) / float(empty))
		time_ms.append(float(int(metrics["generation_time_us"])) / 1000.0)

		# 剪枝开/关对照：count_solutions 强制启用剪枝，直接调 _solve 并传空 conn 绕过。
		var pair_on: Array = _init_solver(100, clues)
		var state_on: Array = [0, 0, false, 0, 0, 0, 0]
		var conn: Dictionary = Solver.build_conn_state(100, clues, pair_on[0])
		Solver.solve_dfs(2, 100, nb, pair_on[0], pair_on[1], 2, state_on, Generator.SOLVE_BUDGET, conn)
		var pair_off: Array = _init_solver(100, clues)
		var state_off: Array = [0, 0, false, 0, 0, 0, 0]
		Solver.solve_dfs(2, 100, nb, pair_off[0], pair_off[1], 2, state_off, Generator.SOLVE_BUDGET, {})
		prune_nodes_on.append(int(state_on[1]))
		prune_nodes_off.append(int(state_off[1]))
		if int(state_on[0]) != 1 or int(state_off[0]) != 1:
			prune_bad += 1
		if int(state_on[1]) > int(state_off[1]):
			prune_grew += 1

		if solved % 10 == 0:
			print("[dist-verify] 进度 %d/%d" % [solved, _count])

	var elapsed: float = float(Time.get_ticks_msec() - started) / 1000.0
	_check(solved == _count, "全部关卡生成成功，实际 %d/%d" % [solved, _count])
	if clue_sets.size() < 2:
		print("[dist-verify] %d 项断言，失败 %d 项" % [_checks, _failures])
		quit(1)
		return

	# 断言组 1：四象限密度
	var heat: Array = []
	heat.resize(100)
	heat.fill(0)
	for cells in clue_sets:
		for c in cells.keys():
			heat[c] = int(heat[c]) + 1
	var quad: Array = [0, 0, 0, 0]
	for y in range(10):
		for x in range(10):
			var q: int = (0 if y < 5 else 2) + (0 if x < 5 else 1)
			quad[q] = int(quad[q]) + int(heat[y * 10 + x])
	var per_quad: float = float(clue_sets.size() * 25)
	var qd: Array = []
	for q in range(4):
		var d: float = float(quad[q]) / per_quad
		qd.append(d)
		_check(d >= 0.50 and d <= 0.70, "象限 %d 线索密度在 0.50-0.70，实际 %.4f" % [q, d])

	# 断言组 2：位置 Jaccard 均值（与零模型对照由 Python 分析层负责，这里卡上限）
	var jsum: float = 0.0
	var jpairs: int = 0
	for i in range(clue_sets.size()):
		for j in range(i + 1, clue_sets.size()):
			var a: Dictionary = clue_sets[i]
			var b: Dictionary = clue_sets[j]
			var inter: int = 0
			for c in a.keys():
				if b.has(c):
					inter += 1
			jsum += float(inter) / float(a.size() + b.size() - inter)
			jpairs += 1
	var jmean: float = jsum / float(jpairs)
	_check(jmean <= 0.50, "位置 Jaccard 均值 <= 0.50，实际 %.4f（%d 对）" % [jmean, jpairs])

	# 断言组 3：gf 中位数
	var gf_med: float = _median(gf_values)
	_check(gf_med >= 3.0 and gf_med <= 9.0, "gf 中位数在 3.0-9.0，实际 %.2f" % gf_med)

	# 断言组 4：剪枝有效性
	_check(prune_bad == 0, "剪枝开/关解数都=1，异常样本 %d 个" % prune_bad)
	_check(prune_grew == 0, "剪枝版节点数不高于非剪枝版，反例 %d 个" % prune_grew)
	var on_med: float = _median(prune_nodes_on)
	var off_med: float = _median(prune_nodes_off)
	_check(on_med <= off_med, "剪枝版节点中位数 %.0f <= 非剪枝版 %.0f" % [on_med, off_med])

	# 断言组 5：生成效率
	var t_med: float = _median(time_ms)
	_check(t_med < 3000.0, "单关耗时中位数 < 3000ms，实际 %.0fms" % t_med)

	print("[dist-verify] 象限密度 = %.4f / %.4f / %.4f / %.4f" % [qd[0], qd[1], qd[2], qd[3]])
	print("[dist-verify] 位置J均值 = %.4f  gf中位 = %.2f  耗时中位 = %.0fms" % [jmean, gf_med, t_med])
	print("[dist-verify] 剪枝节点中位：开 %.0f / 关 %.0f（减少 %.0f%%）" % [
		on_med, off_med, 100.0 * (off_med - on_med) / maxf(off_med, 1.0)])
	print("[dist-verify] 总耗时 %.1fs" % elapsed)
	print("[dist-verify] %d 项断言，失败 %d 项" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func _init_solver(n: int, clues: Array) -> Array:
	var num_of: Array = []
	num_of.resize(n)
	num_of.fill(0)
	var cell_of: Array = []
	cell_of.resize(n + 1)
	cell_of.fill(-1)
	for c in range(n):
		var v: int = int(clues[c])
		if v > 0:
			num_of[c] = v
			cell_of[v] = c
	return [num_of, cell_of]


func _median(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var s: Array = values.duplicate()
	s.sort()
	var m: int = s.size() / 2
	if s.size() % 2 == 1:
		return float(s[m])
	return (float(s[m - 1]) + float(s[m])) / 2.0
