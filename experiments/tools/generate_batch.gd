## 实验批量导出器（headless SceneTree 脚本）
##
## 用法：
##   godot --headless --path . --script res://experiments/tools/generate_batch.gd \
##     -- --config experiments/config/baseline.json --out experiments/baseline/M1-before.jsonl
##
## --out 用绝对路径或以 res:// 开头；--instrumented 在 M1 改造后启用实验接口。
## 只读取配置与调用公开静态接口，不修改 data/ 下任何关卡文件。

extends SceneTree

const Generator = preload("res://scripts/core/generator.gd")
const Grid = preload("res://scripts/core/grid.gd")
const Items = preload("res://scripts/core/items.gd")

var _config: Dictionary = {}
var _config_text: String = ""
var _out_path: String = ""
var _experiment_id: String = ""
var _instrumented: bool = false


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var config_path: String = ""
	for i in range(args.size()):
		var a: String = args[i]
		if a == "--config" and i + 1 < args.size():
			config_path = args[i + 1]
		elif a == "--out" and i + 1 < args.size():
			_out_path = args[i + 1]
		elif a == "--instrumented":
			_instrumented = true
	if config_path.is_empty() or _out_path.is_empty():
		push_error("[batch] 需要 --config <path> --out <path> [--instrumented]")
		quit(2)
		return

	var cf: FileAccess = FileAccess.open(config_path, FileAccess.READ)
	if cf == null:
		push_error("[batch] 无法读取配置: %s" % config_path)
		quit(2)
		return
	_config_text = cf.get_as_text()
	cf.close()
	var parsed: Variant = JSON.parse_string(_config_text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("[batch] 配置不是 JSON 对象")
		quit(2)
		return
	_config = parsed
	_experiment_id = String(_config.get("experiment_id", "baseline_001"))

	var w: int = int(_config["grid_width"])
	var h: int = int(_config["grid_height"])
	var target: int = int(_config["clues_target"])
	if int(_config["solver_budget"]) != Generator.SOLVE_BUDGET or int(_config["path_budget"]) != Generator.PATH_BUDGET:
		push_error("[batch] 配置预算与生成器常量不一致，拒绝生成")
		quit(2)
		return
	if w * h != 100:
		push_error("[batch] 第一轮实验固定 10x10")
		quit(2)
		return

	var existing: Dictionary = {}
	var have_file: bool = FileAccess.file_exists(_out_path)
	if have_file:
		var rf: FileAccess = FileAccess.open(_out_path, FileAccess.READ)
		while not rf.eof_reached():
			var line: String = rf.get_line().strip_edges()
			if line.is_empty():
				continue
			var row: Variant = JSON.parse_string(line)
			if typeof(row) == TYPE_DICTIONARY:
				existing[int(row.get("seed", -1))] = true
		rf.close()

	var f: FileAccess
	if have_file:
		f = FileAccess.open(_out_path, FileAccess.READ_WRITE)
		if f == null:
			push_error("[batch] 无法以读写方式打开: %s" % _out_path)
			quit(2)
			return
		f.seek_end()
	else:
		f = FileAccess.open(_out_path, FileAccess.WRITE)
	if f == null:
		push_error("[batch] 无法写入: %s" % _out_path)
		quit(2)
		return

	var sample_count: int = int(_config["sample_count"])
	var seed_start: int = int(_config["seed_start"])
	var seed_step: int = int(_config["seed_step"])
	var successes: int = 0
	var failures: int = 0
	var skipped: int = 0

	for i in range(sample_count):
		var seed: int = seed_start + i * seed_step
		if existing.has(seed):
			skipped += 1
			continue
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.seed = seed
		var extra: Dictionary = {}
		var level: Dictionary
		if _instrumented:
			var result: Dictionary = Generator.generate_level_experimental(w, h, target, rng)
			level = result.get("level", {})
			extra = result.get("metrics", {})
		else:
			level = Generator.generate_level(w, h, target, rng)
		var rec: Dictionary = _make_record(seed, level, w, h, extra)
		f.store_string(JSON.stringify(rec) + "\n")
		if String(rec["status"]) == "success":
			successes += 1
		else:
			failures += 1
		if (i + 1) % 10 == 0:
			f.flush()
			print("[batch] 进度 %d/%d  成功 %d  失败 %d" % [i + 1, sample_count, successes, failures])
	f.flush()
	f.close()
	_write_manifest(w, h, target, sample_count, seed_start, seed_step)
	print("[batch] 完成: 成功 %d, 失败 %d, 续跑跳过 %d, 输出 %s" % [successes, failures, skipped, _out_path])
	quit(0)


func _make_record(seed: int, level: Dictionary, w: int, h: int, extra: Dictionary) -> Dictionary:
	var rec: Dictionary = {
		"schema_version": 1,
		"level_id": "%s_%d" % [_experiment_id, seed],
		"experiment_id": _experiment_id,
		"seed": seed,
		"status": "success" if not level.is_empty() else "failed",
		"width": w,
		"height": h,
		"clue_count": 0,
		"clues": null,
		"solution": null,
		"keys": null,
		"lock": null,
		"difficulty": null,
		"attempts": null,
		"path_failures": null,
		"carve_failures": null,
		"uniqueness_failures": null,
		"budget_failures": null,
		"solver_calls": null,
		"solver_nodes_total": null,
		"solver_nodes_final": null,
		"trial_nodes_final": null,
		"backtracks_final": null,
		"max_depth_final": null,
		"max_branching_final": null,
		"generation_time_us": null,
		"solution_count": null,
		"solver_exhausted": null,
		"valid": false,
		"failure_reason": null,
		"retry_of": null,
		"instrumented": _instrumented,
	}
	if level.is_empty():
		if rec["failure_reason"] == null:
			rec["failure_reason"] = "unknown"
		for k in extra.keys():
			rec[k] = extra[k]
		return rec

	var n: int = w * h
	var clues: Array = level["clues"]
	var solution: Array = level["solution"]
	var grid: Dictionary = Grid.build_grid(w, h)
	var items: Dictionary = Items.derive(level, grid)
	var probe: Dictionary = Generator.count_solutions(grid["nb"], n, clues, 2, int(_config["solver_budget"]))
	var clue_count: int = 0
	for v in clues:
		if int(v) != 0:
			clue_count += 1
	rec["clue_count"] = clue_count
	rec["clues"] = clues
	rec["solution"] = solution
	rec["keys"] = items["keys"]
	rec["lock"] = items["lock"]
	rec["difficulty"] = int(level["difficulty"])
	rec["solution_count"] = int(probe["count"])
	rec["solver_exhausted"] = bool(probe["exhausted"])
	rec["solver_nodes_final"] = int(probe["nodes"])
	rec["backtracks_final"] = int(probe["backtracks"])
	rec["max_depth_final"] = int(probe["max_depth"])
	rec["max_branching_final"] = int(probe["max_branching"])
	rec["valid"] = int(probe["count"]) == 1 and not bool(probe["exhausted"])
	for k in extra.keys():
		rec[k] = extra[k]
	return rec


func _write_manifest(w: int, h: int, target: int, sample_count: int, seed_start: int, seed_step: int) -> void:
	var manifest: Dictionary = {
		"experiment_id": _experiment_id,
		"created_at": Time.get_datetime_string_from_system(true),
		"git_commit": _git_commit(),
		"godot_version": String(Engine.get_version_info().get("string", "unknown")),
		"generator": "gdscript",
		"grid": [w, h],
		"target_clues": target,
		"sample_count": sample_count,
		"seed_start": seed_start,
		"seed_step": seed_step,
		"config_hash": _sha256_hex(_config_text),
		"instrumented": _instrumented,
		"schema_version": 1,
	}
	var mf_path: String = _out_path.get_basename() + ".manifest.json"
	var mf: FileAccess = FileAccess.open(mf_path, FileAccess.WRITE)
	if mf == null:
		push_error("[batch] 无法写入 Manifest: %s" % mf_path)
		return
	mf.store_string(JSON.stringify(manifest, "  ") + "\n")
	mf.close()


func _git_commit() -> String:
	var git_dir: String = ProjectSettings.globalize_path("res://.git")
	var hf: FileAccess = FileAccess.open(git_dir + "/HEAD", FileAccess.READ)
	if hf == null:
		return "unknown"
	var head: String = hf.get_as_text().strip_edges()
	hf.close()
	if head.begins_with("ref: "):
		var ref: String = head.substr(5)
		var rf: FileAccess = FileAccess.open(git_dir + "/" + ref, FileAccess.READ)
		if rf != null:
			var sha: String = rf.get_as_text().strip_edges()
			rf.close()
			return sha
	return head


func _sha256_hex(s: String) -> String:
	var ctx: HashingContext = HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(s.to_utf8_buffer())
	var digest: PackedByteArray = ctx.finish()
	var out: String = ""
	for b in digest:
		out += "%02x" % b
	return out
