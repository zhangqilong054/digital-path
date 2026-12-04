## 特殊关编号映射层（纯逻辑，无节点依赖，可在线程外随意调用）
##
## 关卡内部逻辑（生成器 / 求解 / 钥匙锁 / 胜负判定）始终使用内部编号 1..N，
## 特殊关只把「显示编号」映射成等差数列 / 倍数数列：
##   显示值 = start + (内部编号 - 1) * step
## 数学上「m 的倍数」= 首项 m、公差 m 的等差数列，两种特殊关共用同一映射。
##
## 节奏：显示关卡号是 5 的倍数时启用特殊规则，等差 / 倍数交替：
##   第 5/15/25… 关 → 等差关（步长按 2→3→5 轮换，首项 1）
##   第 10/20/30… 关 → 倍数关（底数按 2→3 轮换）
## 其余关卡返回空字典（普通玩法，显示值 = 内部值）。

extends RefCounted

const AP_STEPS: Array[int] = [2, 3, 5]
const MULT_BASES: Array[int] = [2, 3]


## level_no：显示关卡号（1 起）。非 5 的倍数返回空字典。
static func for_level_no(level_no: int) -> Dictionary:
	if level_no <= 0 or level_no % 5 != 0:
		return {}
	var slot: int = floori(float(level_no) / 5.0)  # 第几个特殊关：1, 2, 3, ...
	@warning_ignore("integer_division")
	var group: int = (slot - 1) / 2  # 每档特殊关连续出现两次，换档时轮换参数
	if slot % 2 == 1:
		var d: int = int(AP_STEPS[group % AP_STEPS.size()])
		return {"type": "ap", "start": 1, "step": d}
	var m: int = int(MULT_BASES[group % MULT_BASES.size()])
	return {"type": "mult", "start": m, "step": m}


## 内部编号 k（1..N）→ 显示编号；普通关（空规则）原样返回。
static func display(k: int, rule: Dictionary) -> int:
	if rule.is_empty():
		return k
	return int(rule["start"]) + (k - 1) * int(rule["step"])


## 信息条用短标签；普通关返回空串。
static func short_label(rule: Dictionary) -> String:
	if rule.is_empty():
		return ""
	if String(rule["type"]) == "ap":
		return "相邻数差 %d" % int(rule["step"])
	return "%d 的倍数" % int(rule["start"])


## 开局 toast 用的完整说明；普通关返回空串。
static func label(rule: Dictionary) -> String:
	if rule.is_empty():
		return ""
	var sample: String = "%d→%d→%d→…" % [display(1, rule), display(2, rule), display(3, rule)]
	if String(rule["type"]) == "ap":
		return "等差数列关：相邻编号差 %d，按 %s 的顺序连线" % [int(rule["step"]), sample]
	return "%d 的倍数关：按顺序连出 %s" % [int(rule["start"]), sample]
