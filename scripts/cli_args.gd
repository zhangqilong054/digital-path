## 调试命令行参数（纯函数，无节点依赖）
##
## 支持 "--x V" 与 "--x=V" 两种写法；"--" 之后的用户参数由调用方传入。
##   --level N  显示关卡号（影响特殊规则），0 = 不指定
##   --board N  静态包第 N 关的棋盘内容（1 起），0 = 首关
##   --debug    生命与提示不消耗
##   --notut    不弹首关引导（截图工具与回归脚本用，避免模态挡住棋盘）

extends RefCounted


static func parse(args: PackedStringArray) -> Dictionary:
	var out: Dictionary = {"level": 0, "board": 0, "debug": false, "no_tutorial": false}
	var i: int = 0
	while i < args.size():
		var a: String = String(args[i])
		var val: String = ""
		var has_val: bool = false
		var eq: int = a.find("=")
		if eq > 0:
			val = a.substr(eq + 1)
			a = a.substr(0, eq)
			has_val = true
		elif i + 1 < args.size() and not String(args[i + 1]).begins_with("--"):
			val = String(args[i + 1])
			has_val = true
		if a == "--level" and has_val:
			out["level"] = maxi(0, val.to_int())
		elif a == "--board" and has_val:
			out["board"] = maxi(0, val.to_int())
		elif a == "--debug":
			out["debug"] = true
		elif a == "--notut":
			out["no_tutorial"] = true
		i += 1
	return out
