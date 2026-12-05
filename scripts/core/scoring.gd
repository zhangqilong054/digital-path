## 星级与目标时间（纯函数，无节点依赖）
##
## 从 board.gd 抽出：这是「成绩口径」而不是棋盘状态，控制器与回归脚本直接用。
## 目标秒数来自 rules.gd，避免数值散落在逻辑文件里。

extends RefCounted

const Rules = preload("res://scripts/core/rules.gd")


static func target_seconds(difficulty: int) -> int:
	return int(Rules.TIER_SECONDS[int(Rules.clamp_tier(difficulty))])


static func stars_for(seconds: float, hints: int, errors: int, difficulty: int) -> int:
	var s: float = maxf(seconds, 0.0)
	var h: int = maxi(hints, 0)
	var e: int = maxi(errors, 0)
	var target: int = target_seconds(difficulty)
	if s <= target and h == 0 and e == 0:
		return 3
	if s <= target * 1.6 and h <= 1 and e <= 1:
		return 2
	return 1
