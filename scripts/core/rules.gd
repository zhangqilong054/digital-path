## 玩法常量单一来源（纯逻辑，无节点依赖）
##
## 控制器、UI 默认值、关卡池与评分都从这里取数，避免三处各写一个 3 或 150/240/330。
## 这里只放「规则数值」，不放排版尺寸（那属于 layout.gd）与难度模型参数（difficulty-model.json）。

extends RefCounted

const MAX_ERRORS := 3          # 每局容错次数
const HINT_BUDGET := 3         # 每局提示次数
const POOL_SIZE := 5           # 关卡池常驻棋盘数
const GEN_CLUES := 60          # 运行时生成目标线索数
const BACKLOG_LIMIT := 24      # 从 165 关预生成池抽入缓冲的数量

## 三档难度对应的三星目标秒数
const TIER_SECONDS := {1: 150, 2: 240, 3: 330}
const TIER_MIN := 1
const TIER_MAX := 3


static func clamp_tier(difficulty: int) -> int:
	return clampi(difficulty, TIER_MIN, TIER_MAX)
