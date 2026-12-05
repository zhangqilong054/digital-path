# 实验归档

本目录存放**已完成历史使命、但保留作回滚/溯源证据**的文件。归档日期 2026-12-05。
所有文件通过 `git mv` 移入，仓库历史完整保留；如需恢复，从本目录取回原路径即可。

| 文件 | 原路径 | 归档理由 |
|---|---|---|
| `generator.gd.before-p2` | `scripts/core/generator.gd.before-p2` | P2-0 修改 `carve()` 前的生成器快照（修复上密下疏偏置前） |
| `generator.gd.before-p2conn` | `scripts/core/generator.gd.before-p2conn` | P2-1 接入连通性剪枝前的生成器快照（含 P2-0 修复） |
| `baseline.json.before-p2` | `experiments/config/baseline.json.before-p2` | P2 修改前的基线配置 |
| `summary.before-diversity.json` | `experiments/analysis/out/summary.before-diversity.json` | P0 直方图补丁前的分析汇总，用于验证"仅直方图字段漂移" |
| `p2-probe.jsonl` / `p2-probe.manifest.json` | `experiments/baseline/` | P2-0 的 20 关小样本探针，验证洗牌修复象限密度，使命完成 |
| `p2-probe.json` | `experiments/config/p2-probe.json` | 上述探针的配置 |

**注意**：`baseline_001`（`M1-after-20261205.jsonl`）是冻结基准，不属于归档，仍留在 `experiments/baseline/`。
`M1-before-20261205.jsonl` 是改造前快照，保留作 M1 对照。

历史决策链条：`scripts/core/generator.gd` 当前版本 = P2-0 洗牌 + P2-1 剪枝；
完整执行过程见 `experiments/reports/p1-p2-report.md` 与 `docs/experiment-supplement.md`。
