## 玩法常量单一来源（纯逻辑，无节点依赖）
##
## 控制器、UI 默认值、关卡池与评分都从这里取数，避免三处各写一个 3 或旧的 150/240/330。
## 这里只放「规则数值」，不放排版尺寸（那属于 layout.gd）与难度模型参数（difficulty-model.json）。

extends RefCounted

const MAX_ERRORS := 3          # 每局容错次数
const HINT_BUDGET := 3         # 每局提示次数
const POOL_SIZE := 5           # 关卡池常驻棋盘数
const GEN_CLUES := 60          # 运行时生成目标线索数
const BACKLOG_LIMIT := 24      # 从 165 关预生成池抽入缓冲的数量

## 三档难度对应的三星目标秒数
##
## 2026-12-05 按 S4 单人实测重标定：15 关用时 48.1–76.0s（中位 59.9），
## 原 150/240/330 只用到 15%–34%，时间维度从不触发降星，星级退化成「有没有连错」。
## 现值约为实测 p50 的 1.25 / 1.5 / 1.9 倍，留出「想久一点」与「明显卡住」的区分带。
const TIER_SECONDS := {1: 75, 2: 90, 3: 110}
const TIER_MIN := 1
const TIER_MAX := 3


static func clamp_tier(difficulty: int) -> int:
	return clampi(difficulty, TIER_MIN, TIER_MAX)
