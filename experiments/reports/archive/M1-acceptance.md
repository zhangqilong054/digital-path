# M1 验收记录：实验接口不改变生成结果

> **档案状态**：已完成。`stats` 参数与 `trial_nodes_final` 字段至今仍在 `generator.gd` / `solver.gd` 中使用，
> 本文只作溯源，数字未改写。阅读时注意：文中 **3394** 是当时断言数（归档时记当前为 3466，现行基线 3525，见 `../README.md`）；
> Git HEAD `dd581ce` 与两份 `experiments/baseline/M1-*.jsonl` 已不在仓库内（快照移出 Git，仅本地保留）。

日期：2026-12-05

## 环境与输入

| 项 | 值 |
|---|---|
| 基准快照 | `experiments/baseline/M1-before-20261205.jsonl`（300 行，全部成功） |
| 改造后快照 | `experiments/baseline/M1-after-20261205.jsonl`（300 行，全部成功） |
| 配置 | `experiments/config/baseline.json`，SHA-256 `c7b2eeddb8da8a8c7c9940f6ffa9ffdf532a717c67bd99d350a936f736d8bf4d` |
| Git HEAD | `dd581ceeca6e02c8e3aab71d620f46d1118c8e2f`（两份 Manifest 一致；M1 源码改动留在工作区，未新建提交） |
| Godot | `4.7.2-stable (official)`（两份 Manifest 一致） |
| 种子区间 | `100000..100299`（`seed_start=100000, seed_step=1`） |
| 导出命令差异 | 仅改造后追加 `--instrumented`；配置文件、种子、导出脚本的其余逻辑一致 |

## 对照结果

命令：

```bash
python experiments/tools/compare_baseline.py \
  --before experiments/baseline/M1-before-20261205.jsonl \
  --after  experiments/baseline/M1-after-20261205.jsonl \
  --report experiments/reports/M1-acceptance.json
```

输出：

```text
M1 对照：基准 300 行，改造后 300 行，缺失 0，多余 0，字段差异 0，结论 PASS
```

| 判定项 | 结果 |
|---|---|
| 种子集合（含失败行） | 300/300 对齐，缺失 0、多余 0 |
| `status` | 全部一致（300 张全部 `success`） |
| `clues` / `solution` | 300 张逐元素一致，差异 0 |
| `keys` / `lock` / `difficulty` | 一致，差异 0 |
| `solution_count` / `solver_exhausted` | 一致，差异 0 |
| `solver_nodes_final` / `backtracks_final` / `max_depth_final` / `max_branching_final` | 一致，差异 0 |
| 过程类指标 | 基准为 `null`，改造后已填充；按约定不参与对照 |
| 改造后 `verify_core.gd` | `[verify] 共 3394 项断言，失败 0 项` |

## 改造内容（仅统计，不改生成行为）

- `generator.gd`：新增 `generate_level_experimental()`；`generate_level()` / `carve()` / `count_solutions()` 增加可选 `stats` 字典参数（默认空）。
- 累计字段：`attempts`、四类失败次数、`solver_calls`、`solver_nodes_total`、最终探针统计、`generation_time_us`、`failure_reason`。
- 新增 `trial_nodes_final`：与 `tools/gen-levels.mjs` 的 `nodes` 同计数口径（只数非线索格尝试）；不参与 M1 对照，因为基准快照没有该字段。
- 未新增任何 `randf()` / `randi_range()` 调用；候选排序、挖空顺序、预算、重试次数均未改变。

## 结论

**M1 通过。** 实验接口改造未改变正式生成结果，可进入 M2/M3/M4/M5。

补充说明：两份 Manifest 的 `git_commit` 相同，是因为改造尚未提交；源码变更位于工作区。若要让基准快照与提交哈希一一对应，可在验收后提交源码与快照，并更新文档中记录的版本号。
