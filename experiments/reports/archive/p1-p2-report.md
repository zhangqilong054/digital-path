# P1 / P2 执行报告（2026-12-05）

> **档案状态**：已完成。结论已固化进 `scripts/core/generator.gd`（洗牌 + 连通性剪枝）与
> `tools/tests/verify_generation_distribution.gd`（11 项现役断言），本文只作溯源，数字与结论未改写。
> 阅读时注意：文中 **3394** 是当时断言数（归档时记当前为 3466，现行基线 3525，见 `../README.md`）；`tools/verify_core.gd` 现位于 `tools/tests/`；
> `experiments/baseline/*.jsonl` 与 `experiments/analysis/out*/` 已移出 Git，仅本地保留。

## P1：最小类人逻辑求解器

**产出**：`experiments/logic_solver/solver.py`、`evaluate.py`、`out/logic_summary.json`、`out/logic_results.jsonl`

**实现**：四条规则，固定优先级 R0 相邻传播 → R4 双向推理 → R3 区间距离 → R2 唯一位置 → R1 唯一候选；
三态 SOLVED/STUCK/INVALID；每条推理写日志；不使用 DFS 猜测。

**实测（baseline_001，300 关）**：

| 项 | 值 |
|---|---|
| SOLVED / STUCK / INVALID | 65 / 235 / 0 |
| 纯逻辑可解率 | 21.67% |
| ρ(solved_binary, solver_nodes_final) | **0.0534**（判据要求 ≤ −0.3）→ 未达 |
| SOLVED 关搜索节点中位数 | 5705 |
| STUCK 关搜索节点中位数 | 5611 |

**正确性校验**：65 个 SOLVED 关的推理结果与原 `solution` 逐格一致（65/65，0 错误）——规则实现正确。

**判据未达的解读**：不是规则 bug，而是数据集事实。"纯逻辑可解"与"DFS 搜索节点数"在本批 60 线索关卡里
近似正交（两组节点中位数 5705 vs 5611，几乎相同）。ChatGPT 报告自己也称 gf 与线索布局指标相关性极弱
（|r|≤0.09），与此一致。**结论**：逻辑可解性是独立于搜索复杂度的维度，不能用搜索节点数校准；
ρ≤−0.3 这个判据假设不成立，后续应以玩家数据校准，而非改规则硬凑。

## P2-0：修复 carve() 空间偏置

**根因**：`carve()` 的 `order.sort_custom(_adj_penalty 降序)` 在初始全线索时 penalty 几乎全相等，
排序退化为按格子索引（行优先）顺序；配合 `count <= floor_clues` 提前返回，上方行先被挖空、
下方行保留线索。Node 版 `tools/gen-levels.mjs:carve()` 用 `shuffle(order, rng)` + 4 passes，无此问题。

**修复**：对齐 Node 版——Fisher-Yates 洗牌 + 4 passes + 显式 `count` 计数（备份：`scripts/core/generator.gd.before-p2`）。

**验收（baseline_002，300 关，0 失败）**：

| 指标 | baseline_001（改前） | baseline_002（改后） | 目标 |
|---|---:|---:|---:|
| 象限密度 TL/TR/BL/BR | 0.7963/0.8353/0.3791/0.3893 | **0.6029/0.6001/0.6027/0.5943** | 0.55–0.65 ✅ |
| 位置 Jaccard | 0.6589 | **0.4299** | ≈0.43 ✅ |
| 零模型期望 | 0.6582 | **0.4300**（Δ=−0.0001） | — |
| 行线索数范围 | 754–3000 | **1760–1848** | 均匀 ✅ |
| Top-K 预警对 | 1 | **0** | — |

**回归**：`verify_core.gd` 3394 项断言失败 0。

## P2-1：连通性剪枝与 gf 口径

**实现**：移植 Node 版 `connectedAfter`——落子 k 后从当前格 BFS，通行条件为"空格 + 数字 > k 的已占格"，
可达数须等于"当前格 + 所有空格 + 数字 > k 的线索格"。`later[k]` 按数字统计线索数（按格子索引统计是
实现中踩过的 bug，已修正）。接入 `_solve` 后回归恢复 3394/0（备份：`scripts/core/generator.gd.before-p2conn`）。

**gf 口径**：采用方案二选一中的 (a)——剪枝后 GDScript 与 Node 版同口径，重生成带
`trial_nodes_final` 的快照（baseline_003）后可直接与 README 的 6/12 阈值比较。
`metric_notes` 已按基线版本动态化（`main.py`）：baseline_001/002 保留"不可比较"旧标注，
baseline_003 输出"已接入连通性剪枝，可直接与 6/12 比较"的新标注，
三份 `summary.json` 分别位于 `out-v2/`、`out-baseline_002/`、`out-baseline_003/`（后两者同时含 diversity 产物）。

**基线策略**：baseline_001 冻结不动；baseline_002 = 仅 carve 洗牌；baseline_003 = carve 洗牌 + 连通性剪枝。
三者独立保存，不覆盖。

## baseline_003 验收（含连通性剪枝，300 关，0 失败）

| 指标 | baseline_001 | baseline_002 | baseline_003 |
|---|---:|---:|---:|
| 位置 Jaccard | 0.6589 | 0.4299 | **0.4299** |
| 象限密度 | 0.80/0.84/0.38/0.39 | 0.60/0.60/0.60/0.59 | **0.60/0.60/0.60/0.59** |
| gf(trial) 中位数 | 57.38 | 8.06 | **5.75** |
| gf < 6 / < 12 占比 | 1.3% / 9.3% | 35.7% / 66.7% | **51.0% / 79.7%** |
| 生成耗时中位数 | 3660 ms | 40 ms | **799 ms** |

**gf 口径统一验证**：baseline_003 的 gf(trial) 中位数 5.75，与 README 的 6/12 阈值分布高度吻合
（51% 关卡 <6、80% <12），证明剪枝后 GDScript 与 Node 版同口径，可直接用 6/12 分档。
采用方案 (a)：重生成快照后统一口径，**不再需要** metric_notes 里"不可与 Node 版阈值比较"的旧标注。

生成耗时从 3660ms 降至 799ms（剪枝抵消了洗牌带来的额外尝试），但离实时生成仍有距离，
继续沿用离线预生成 + 关卡池策略。

## 后续建议

- 用 baseline_003 的 gf 分布重新校准 difficulty 阈值（6/12 在新分布下过于宽松，可考虑 4/8）。
- 真机试玩验证重标后的 difficulty 三档三星目标时间。
- baseline_001/002/003 三份快照独立保留，不覆盖。
