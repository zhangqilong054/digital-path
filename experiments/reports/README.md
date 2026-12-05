# 实验报告索引

本目录只放**仍有指导价值**的报告。已被取代的过程产物在 `archive/`（见文末索引），
其内容不改写、只标注状态，保留作溯源证据。

> **状态口径**
> - **有效**：当前仍按它做事，改动前先读。
> - **已完成**：结论已经落进代码与自动回归，报告本身只用于溯源，不需要再更新。
> - **已取代**：有更新的同类文档，读新的那份。

## 现行文档

| 文件 | 状态 | 内容 | 结论落点 |
|---|---|---|---|
| `next-step-plan-v3.html` | **部分有效** | 下一步方案 v3：S1 澄清 → S2 回归固化 → S3 阈值校准 → S4 玩家实验 | S1/S2 已完成；S3 被 `difficulty-v1` 契约取代；**S4（玩家体感实验）未做**，试玩材料见 `experiments/playtest/s4-playtest-sheet.html` |
| `execution-report.html` | 已完成 | P0 / P1 / P2 执行总报告 + 闭环检查 | `generator.gd`（洗牌 + 剪枝）、`diversity.py`、`logic_solver/` |
| `p1-p2-report.md` | 已完成 | P1 逻辑求解器实现与判据、P2-0 挖空偏置修复、P2-1 连通性剪枝与 gf 口径，含 300 关前后对比 | 同上；gf 口径已由 `solver.gd` 固化 |
| `diversity-conclusion.md` | 已完成 | P0 多样性结论：位置 Jaccard 0.6589 属边缘分布假警报，线索空间偏置属实现回归 | 结论已固化进 `verify_generation_distribution.gd` 的 11 项断言 |
| `M1-acceptance.md` | 已完成 | M1 验收：统计接口改造未改变生成结果（300 种子逐字段一致） | `generator.gd` 的 `stats` 参数与 `trial_nodes_final` 字段 |

## 阅读顺序

1. 只想知道**现在怎么生成关卡**：读 `README.md` 的「关卡从哪来」与 `docs/design.md` §3.8。
2. 想知道**难度分档怎么来**：读 `data/difficulty-model.json` + `docs/design.md` §3.8，报告里的 4/8 方案已废弃。
3. 想知道**为什么生成的关卡分布是这样**：`diversity-conclusion.md`（问题）→ `p1-p2-report.md`（修复）→ `verify_generation_distribution.gd`（现役断言）。

## 复现当前结论

```bash
GODOT="/e/Apps/Godot_v4.7.2/Godot_v4.7.2-stable_win64_console.exe"

# 分布 / 位置 Jaccard / gf 中位 / 剪枝有效性 / 耗时（11 项断言）
"$GODOT" --headless --path . --script res://tools/tests/verify_generation_distribution.gd -- --count 60

# 难度三方一致（GDScript / Node golden / Python）
"$GODOT" --headless --path . --script res://tools/tests/verify_difficulty.gd
python experiments/logic_solver/verify_parity.py
```

报告里的 300 关快照（`experiments/baseline/*.jsonl`）与中间分析产物（`experiments/analysis/out*/`）
**已移出 Git**，只在本地保留，规则见 `experiments/.gitignore`；重跑上面两条脚本不需要它们。

## `archive/` 索引（历史过程产物，不再更新）

| 文件 | 归档理由 |
|---|---|
| `experiment-report.html` | M1 阶段的自动图表报告（baseline_001，300 关热力图 / Jaccard 热图 / 直方图）。baseline_003 与 `difficulty-v1` 之后已不代表当前分布 |
| `smoke-report.html` | 同一份报告的 smoke 小样本版；仅在本地保留，不入库 |
| `next-step-plan.html` | 方案 v2，已被 v3 取代 |
| `difficulty-recalibration.md` | 单指标 gf 的 4/8 阈值方案，已被 `difficulty-v1`（`z(log_gf)` + `z(stuck_ratio)`，p33/p67）取代；文内已有取代说明 |

## 档案状态注记（2026-12-05 重构后）

- 报告中的 **3394** 是当时的回归断言数，当前为 **3466**；数字差异来自后续新增断言，不代表有回归。
- 报告中的 `tools/verify_core.gd` 已迁至 `tools/tests/verify_core.gd`，`tools/verify_generation_distribution.gd` 同理。
- 报告中的 `Board.build_grid` / `Board.cheb` / `Board.are_adjacent` 等已迁至 `scripts/core/grid.gd`（`Grid.*`），语义未变。
- 报告中的 `_solve` / `_build_conn_state` 已迁至 `scripts/core/solver.gd`（`Solver.count_solutions` / `Solver.build_conn_state`）。
