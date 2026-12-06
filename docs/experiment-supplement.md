# 实验规范与 M1–M5 执行记录

> 原名「实验方案补充文档（M1 前置）」。M1–M5 已于 2026-12-05 全部执行完毕，
> 本文现在的定位是：**§2 数据编码约定仍为现行规范**，其余章节作为执行记录与验收模板保留。
>
> 适用范围：对《ChatGPT 审查项目-恒一》（2026-12-04）中「方案 B：Godot + Python 分析工具」的补充约定。
> 原方案中的字段命名、里程碑（M1~M5）、目录约定继续有效。
>
> **阅读指南**
> - 要写 / 读关卡数据（Godot ↔ JSONL ↔ Python）：只读 **§2**，这是唯一权威约定。
> - 要再做一次「接口改造不影响生成结果」的验收：抄 **§3** 的流程与清单。
> - 想看当时做了什么、数字多少：§1、§4 是 2026-12-05 的快照，**数字不要当现值**。
> - 想知道当前口径：`README.md` 与 `experiments/reports/README.md`。

## 0. 结论速览

| 项 | 补充内容 | 状态 |
|---|---|---|
| ① 回归基线 | 本地跑通 `verify_core.gd`：**3394 项断言，失败 0 项**（当时值；当前 3525，脚本已迁至 `tools/tests/`） | 已完成 |
| ② 数据编码约定 | 明确 `clues`/`solution` 的行优先数组语义、钥匙/锁字段、字段来源与 Python 端校验清单 | **现行规范**（§2） |
| ③ M1 基准快照 | 定义种子/失败/ID 语义，给出改造前快照的导出与对照验收流程 | 已完成（记录见 `experiments/reports/archive/M1-acceptance.md`） |

---

## 1. 回归基线（已实测）

### 1.1 实测环境与结果

| 项目 | 实测值 |
|---|---|
| 日期 | 2026-12-05 |
| Godot | 4.7.2 stable（`Godot_v4.7.2-stable_win64_console.exe`） |
| Git HEAD | `dd581ceeca6e02c8e3aab71d620f46d1118c8e2f` |
| 工作区 | 代码干净；仅有 `.workbuddy/memory/2026-12-04.md` 为本地记录改动，与源码无关 |
| 命令 | `"/e/Apps/Godot_v4.7.2/Godot_v4.7.2-stable_win64_console.exe" --headless --path "E:/app/games/digital-path" --script res://tools/verify_core.gd` |
| 输出 | `[verify] 共 3394 项断言，失败 0 项` |
| 退出码 | 0 |

> **同日重构后注记**：为分层，`res://tools/verify_core.gd` 已迁至 `res://tools/tests/verify_core.gd`；
> `board.gd` 的网格几何 / 钥匙派生 / 星级 / 存档分别抽到 `grid.gd`、`items.gd`、`scoring.gd`、`save.gd`。
> 因此上表命令照抄时需把 `res://tools/verify_core.gd` 换成 `res://tools/tests/verify_core.gd`，
> exe 名也要从当时的 `Godot_v4.7.2-stable_win64_console.exe` 换成 `Godot.console.exe`；
> §1.2 的 `board.gd` 哈希也不再适用。重构后基线为 **3466 项断言，失败 0 项**
> （新增 28 项弹窗流程 + 44 项具名类型契约断言）。§2 的 API 名称已随重构更新为 `Grid.*` / `Items.*`，语义未变。

### 1.2 解读要点

1. **输出中会有 `ERROR: [levels] 关卡包非法: ...` 日志**，来自 `_verify_levels_validation()` 故意构造的坏数据（非整数、路径断裂、钥匙锁序错误等）负向测试。这些不是回归失败；唯一判定依据是最后一行的失败计数与退出码。
2. 当时的基线是 3394（当前 3525，后续新增音频 / 滑块 / duck / 视觉等断言）；ChatGPT 审查文档中的 3169 更早，已废弃。后续任何改动若断言数变化（例如新增断言），需在报告中说明原因，不能只看「失败 0 项」。
3. 当时的基线文件哈希（仅作历史溯源；这些文件后续已重构 / 重标，不能用来校验当前工作区）：

| 文件 | SHA-256 |
|---|---|
| `scripts/core/board.gd` | `dae77acdfb7cf7f921b4af1ff6b656f8ac33aedc651c7f17cff6de0eeb78e928` |
| `scripts/core/generator.gd` | `c8f20876f3500304f57400ebb233b898b6676b7da1ad6455e1834b87a8629bcb` |
| `scripts/core/levels.gd` | `c7237f67e6d19922b4ea6d126922d9a59b6da84bf2db1eec96faa8668e6bea4e` |
| `tools/verify_core.gd` | `3c671b53f0559f4df76e77c35fbe8b9a0eec5a919d9b7b0cff6dcc44174c6208` |
| `data/levels.json` | `6fbfc60f84f4808755d663fd932abcc49fd0a3f959746360bc3caf7898bbe3ee` |
| `data/levels-pool.json` | `ef8fef11c7b52c5d8ab1371158d74d87f4aacd388f945117344ed78faa9227bf` |

4. 复测时机：每次修改生成器 / 棋盘 / 关卡数据之后都跑一遍 `tools/tests/verify_core.gd`；断言数只增不减，新增断言按新总数记录（当前 3525/0，另需同时跑 `verify_visual.gd` 627/0 与 `verify_audio.gd` 24/0）。

---

## 2. 数据编码约定（Godot → JSONL → Python）

原方案 §5.4 的 `[1, 0, 3]` 只是缩略示意。以下定义是唯一权威约定，Godot 导出端与 Python 读取端必须一致；实现依据是 `grid.gd:build_grid()`、`levels.gd:_check_level()` 和 `generator.gd:generate_level()` 的现行语义。

### 2.1 坐标与数组编码

- 棋盘为 `width × height`，下标 `c = y * width + x`（**行优先**），`x` 为列、`y` 为行，均从 0 开始。例如 10×10 中 `c=23` 表示第 3 行第 4 列（`y=2, x=3`）。
- 邻接为八方向（切比雪夫距离 = 1），由 `Grid.build_grid()` 生成邻接表；边界不环绕。
- `clues`：长度 `n = width * height` 的整数数组。
  - `clues[c] = 0` 表示该格为空（玩家需填）。
  - `clues[c] = k (1 ≤ k ≤ n)` 表示该格预填数字 `k`。
  - 非零值不重复；`solution[clues[c] 所在格] == clues[c]`；数字 **1 必须是线索**（否则玩家无法起手）。
  - 实验目标密度 `clue_count = 60` 指非零元素个数。
- `solution`：长度 `n` 的整数数组，`solution[c] = k` 表示格 `c` 应填数字 `k`。
  - 是 `1..n` 的一个排列；对 `k = 1..n-1`，`pos[k]` 与 `pos[k+1]` 必须八方向相邻。
  - 它是**按格子索引**存储，不是按步骤顺序存储；Python 端求位置需反查 `pos[solution[c]] = c`。
- `keys` / `lock`：长度 3 的整数数组 + 一个整数，均为**格子下标**。
  - 三把钥匙互不相同，锁与钥匙不重复；四格都必须是空格（`clues[c] == 0`）。
  - 必须满足 `solution[key] < solution[lock]` 对所有钥匙成立，否则关卡不可解。
  - 现行 `generate_level()` **不返回**这两个字段；`Items.derive(level, grid)` 会从 `clues/solution` 确定性派生（空格按解序取前 60% 做钥匙池、取最远点；锁取后半段离钥匙最远者）。导出端必须显式调用并写入 JSONL，避免 Python 端重复实现派生逻辑。
- `difficulty`：整数 1/2/3，保留原字段用于对照，实验分析以原始搜索统计为准，不依赖该标签。

### 2.2 字段增补与来源（在原方案 §5.2 基础上）

| 新增/明确字段 | 类型 | 来源与定义 |
|---|---|---|
| `keys` | `int[3]` | `Items.derive(level, grid)` 的 `keys`；见 §2.1 |
| `lock` | `int` | 同上；无空格时为 `-1`（10×10/60 线索下不会出现） |
| `clue_count` | `int` | `clues` 中非零元素个数；必须与配置 `target_clues` 一致（成功记录） |
| `solution_count` | `int` | 最终探针 `count_solutions(..., limit=2, budget=300000)` 的 `count`；只有 `=1` 且 `solver_exhausted=false` 才算唯一解 |
| `solver_nodes_final` | `int` | 同一次最终探针的 `nodes` |
| `backtracks_final` | `int` | 同一次最终探针的 `backtracks` |
| `max_depth_final` | `int` | 同上；保留求解器原义（最深搜索数字），不要解释成路径长度 |
| `max_branching_final` | `int` | 同上；保留求解器原义（某节点**已尝试**候选数最大值），不要称为实际最大分支因子 |
| `solver_exhausted` | `bool` | 探针预算耗尽标志；为 `true` 时 `solution_count` 不可信，按失败处理 |
| `failure_reason` | `string` | 24 次尝试的最后原因，取值为 `path_budget` / `carve_too_dead` / `uniqueness_budget` / `uniqueness_multi` / `unknown` |
| `schema_version` | `int` | 固定为 1；新增字段时递增，旧数据继续可读 |
| `godot_version` | `string` | 程序采集，如 `4.7.2`；写入 Manifest，不手填 |
| `git_commit` | `string` | 程序采集（如 `git rev-parse HEAD`），写入 Manifest |
| `config_hash` | `string` | 实验配置的 SHA-256，写入 Manifest |

说明：`generate_level_experimental()` 只负责在既有流程中累计计数并返回统计，**不得额外调用随机数**；`derive_items` 和 `count_solutions` 都不消耗 RNG，可在导出端安全调用。建议直接复用 `generate_level()` 内部已有的最终探针结果，避免重复求解造成统计口径不一致。

**gf 口径的重要更正（实施中发现）**：旧 README 的难度阈值 6/12（现已被 `difficulty-v1` 取代）来自 `tools/gen-levels.mjs`，其 `nodes` 只统计非线索格尝试；GDScript `count_solutions` 的 `nodes` 统计每一次递归调用，两者不可直接相除比较。M1 额外导出 `trial_nodes_final`（与 Node 版计数规则一致），实验中的 `gf = trial_nodes_final / 空格数`。但 GDScript 求解器没有 Node 版的连通性剪枝（`connectedAfter`），因此该 gf 仍是**探索性指标**，不能与 README 阈值直接对号入座；基准快照没有该字段，回退用 `solver_nodes_final`，报告中已明确标注。

> **2026-12-05 后续更新（P2-1 已解决）**：上述"不可直接比较"的限制仅对 baseline_001/002 有效。
> `generator.gd:_solve()` 已补齐 `connectedAfter` 连通性剪枝，baseline_003 重生成后 gf(trial) 中位 5.75、
> <6 占 51%、<12 占 80%，与 Node 版同口径。`main.py` 的 `metric_notes.gf` 现按 `experiment_id` 动态标注：
> baseline_001/002 保留原文，baseline_003 输出"可直接与 6/12 比较"。三份 `summary.json` 分别在
> `out-v2/`、`out-baseline_002/`、`out-baseline_003/`。详见 `experiments/reports/archive/p1-p2-report.md`。

### 2.3 格式示例

以下为 3×3 的**格式示意**（不是 10×10 合法样本，也不保证唯一解），用于确认数组方向：

```json
{
  "schema_version": 1,
  "level_id": "baseline_001_0001",
  "experiment_id": "baseline_001",
  "seed": 100000,
  "status": "success",
  "width": 3,
  "height": 3,
  "clue_count": 5,
  "clues":     [1, 0, 3, 0, 5, 0, 7, 0, 9],
  "solution":  [1, 2, 3, 6, 5, 4, 7, 8, 9],
  "keys": [1, 5, 3],
  "lock": 7,
  "difficulty": 1,
  "attempts": 3,
  "solver_calls": 80,
  "solver_nodes_total": 120000,
  "solver_nodes_final": 12500,
  "backtracks_final": 3200,
  "max_depth_final": 9,
  "max_branching_final": 3,
  "generation_time_us": 1520000,
  "solution_count": 1,
  "solver_exhausted": false,
  "valid": true,
  "retry_of": null
}
```

契约要点：`clues[0] = 1` 且 `solution[0] = 1`（1 为线索）；`solution` 路径 `0→1→2→5→4→3→6→7→8` 每步八方向相邻；钥匙格 1/5/3 的解序为 2/4/6，均小于锁格 7 的解序 8。

### 2.4 Python 读取端必须 fail-fast 的校验

1. `schema_version` 为 1；`level_id` 唯一且与 `seed` 派生规则一致。
2. `clues`、`solution` 长度为 `width * height`；元素为严格整数（拒绝 `2.5`、`"3"`、`true`），与 `levels.gd:_collect_ints()` 同口径。
3. `solution` 是 `1..n` 排列；相邻数字位置八方向相邻；`clues[c] != 0` 时 `clues[c] == solution[c]`；1 必须是线索。
4. `keys` 三格互异、`lock` 不重复、四格均为空格、钥匙解序早于锁。
5. `status = "success"` 时要求 `solution_count == 1`、`solver_exhausted == false`、`valid == true`、`clue_count == target_clues`。
6. `status = "failed"` 时允许 `clues`/`solution` 为 `null`，但 `failure_reason` 必填，且不得计入难度统计。
7. Manifest 与每行记录的 `experiment_id` 一致；`generator`、`seed_start`、`seed_step` 一致。

---

## 3. M1 验收：基准快照与种子语义

> **已完成（2026-12-05）**，验收结果见 `experiments/reports/archive/M1-acceptance.md`：
> 300 个种子逐字段一致、差异 0、PASS。本节保留作**可复用模板**——下次做同类「统计接口改造」时照此流程走，
> 并把 `verify_core.gd` 的断言数换成当时的实际值。
> 注意：当时的基准快照 `experiments/baseline/M1-*.jsonl` 已移出 Git，只在本机保留。

M1 的验收标准是「实验接口改造不改变正式生成结果」。这需要**在改动 `generator.gd` 之前**先导出一份固定种子快照并冻结。

### 3.1 种子语义（无歧义定义）

| 规则 | 定义 |
|---|---|
| 种子公式 | `seed_i = seed_start + i * seed_step`，`i = 0 .. sample_count-1`。按原方案配置即 `100000 .. 100299`（300 张） |
| RNG 初始化 | 每张关卡生成前新建 `RandomNumberGenerator`，`rng.seed = seed_i`，之后立即调用 `generate_level(w, h, clues_target, rng)` |
| 尝试共享 | `generate_level()` 内部最多 24 次尝试**共享同一个 rng 流**，这是现有设计，不得改为每次尝试重置种子 |
| 跨关卡隔离 | 不复用 RNG 实例；前一张的失败或耗时不影响后一张 |
| 版本固定 | 锁定 Godot 4.7.2 stable。不同 Godot 版本的 RNG 实现若变化，必须重新生成基准快照 |
| 种子区间 | 正式样本 `100000..100299`；补样预留 `200000..200299`；不得与正式区间混用 |

**失败重跑的准确含义**：同一 `seed_i` 重跑必然复现同一结果（包括失败），「失败样本可单独重跑」指的是这种确定性复现，**不是**换 `seed_i + 1` 重试。若需要补充样本，使用预留区间的新种子，并在记录中写 `retry_of = <原 seed>`，分析时按补样单独标注。

**level_id 规则**：实验记录一律使用 `"{experiment_id}_{seed}"`（如 `baseline_001_100000`），由导出端覆盖 `generate_level()` 返回的时间戳 ID；`data/levels*.json` 不被实验工具改写。对照时以 `seed` 作为行主键，`level_id` 仅作稳定索引。

### 3.2 基准快照导出流程（改造前执行）

建议目录（原方案已有 `experiments/` 规划，此为其子集）：

```
experiments/
  config/baseline.json              # 原方案 §4.1 配置
  baseline/M1-before-20261205.jsonl # 冻结快照，生成后提交 git，不再改动
  baseline/manifest.json            # git_commit / godot_version / config_hash 等
  tools/generate_batch.gd           # 原方案 §4.2 批量导出器
  tools/compare_baseline.py         # 本次新增：对照脚本
  reports/M1-acceptance.md          # 验收记录
```

> 注：上面是当时的执行计划路径。实际验收报告落在 `experiments/reports/archive/M1-acceptance.md`；
> `experiments/baseline/*.jsonl` 快照已移出 Git，仅本地保留（见 §3 开头与 `experiments/reports/README.md`），
> 不要按树中路径在仓库里找快照。

步骤：

1. 确认 Git HEAD 为 `dd581ce...`，代码文件哈希与 §1.2 一致；跑一遍 §1.1 的回归命令，确认 3394/0。
2. 实现 `experiments/tools/generate_batch.gd`（headless `SceneTree` 脚本），只调用**现有公开静态接口**：
   - `OS.get_cmdline_user_args()` 解析 `--` 后的 `--config`、`--out`、`--run-label` 参数（不要从 `OS.get_cmdline_arguments()` 取全部参数）。
   - `Generator.generate_level(w, h, clues_target, rng)` 生成关卡。
   - `Items.derive(level, grid)` 补 `keys`/`lock`（重构前名为 `Board.derive_items`）。
   - `Generator.count_solutions(nb, n, clues, 2, 300000)` 采集最终探针统计（不消耗 RNG）。
   - 覆写 `level.id` 为 `"{experiment_id}_{seed}"`。
   - 写入 JSONL，字段按 §2.2/§2.3；**改造前无法取得的过程指标填 `null`**（如 `attempts`、`solver_calls`、`solver_nodes_total`、`generation_time_us`），并在 Manifest 注明 `instrumented: false`。
3. 生成快照并提交（配置沿用原方案 §4.1：10×10、60 线索、300 张）：

```bash
"/e/Apps/Godot_v4.7.2/Godot.console.exe" --headless --path . \
  --script res://experiments/tools/generate_batch.gd \
  -- --config experiments/config/baseline.json \
     --out experiments/baseline/M1-before-20261205.jsonl

git add experiments/baseline experiments/config/baseline.json
git commit -m "chore(experiment): freeze M1 baseline snapshot"
```

4. 落盘与续跑：每 10 行 `FileAccess.flush()`；中断后重跑时读取已有 JSONL 的 `seed` 集合并跳过已存在的种子，保证幂等。单张超时防护建议由外层 Python 驱动按「一种子一进程 + `subprocess.run(timeout=...)`」实现；批量模式用于正常速度生成。
5. 快照冻结后，才开始 M1 的 `generate_level_experimental()` 改造。

### 3.3 M1 改造的约束

- 不改 `random_path()` 的候选排序与随机数消费；不改 `carve()` 的挖空顺序；不改 `densify()`；不改 `SOLVE_BUDGET` / `PATH_BUDGET` / `MAX_LEVEL_ATTEMPTS`。
- 统计计数只允许「加计数器」，不允许新增 `randf()` / `randi_range()` 调用，不允许改变探针调用次数与参数。
- 用时统计用 `Time.get_ticks_usec()`，不参与随机流。
- 若必须改生成逻辑，M1 判定失败，需另立实验，不能用新基准覆盖旧基准。

### 3.4 对照验收

改造完成后，用**完全相同的配置、种子和导出脚本**生成 `experiments/baseline/M1-after-20261205.jsonl`，然后按 `seed` 对齐逐行比较。

| 字段组 | 判定 | 说明 |
|---|---|---|
| `status` | 必须完全一致 | 成功/失败集合都必须一致 |
| `clues` | 必须逐元素一致 | M1 核心断言 |
| `solution` | 必须逐元素一致 | M1 核心断言 |
| `keys`、`lock`、`difficulty` | 必须一致 | 派生自前两者，用于发现派生逻辑被改动 |
| `solution_count`、`solver_exhausted`、`solver_nodes_final`、`backtracks_final`、`max_depth_final`、`max_branching_final` | 必须一致 | 求解器未改时必须逐项相等 |
| `attempts`、各类失败次数、`solver_calls`、`solver_nodes_total`、`generation_time_us` | 基准为 `null`，不比较 | 改造后应被正确填充；耗时允许的波动不属于正确性问题 |
| `level_id` | 不作为可比字段 | 仅以 `seed` 对齐；原方案提醒的「时间戳 ID 不可比」已由 §3.1 的规则消除 |

对照脚本建议（`experiments/tools/compare_baseline.py`）的核心逻辑：

```python
import json

def load(path):
    with open(path, encoding="utf-8") as f:
        return {r["seed"]: r for r in map(json.loads, f)}

before, after = load("experiments/baseline/M1-before-20261205.jsonl"), \
                load("experiments/baseline/M1-after-20261205.jsonl")
fields = ["status", "clues", "solution", "keys", "lock", "difficulty",
          "solution_count", "solver_exhausted", "solver_nodes_final",
          "backtracks_final", "max_depth_final", "max_branching_final"]
assert set(before) == set(after), "种子集合不一致"
bad = [(s, k) for s in before for k in fields if before[s].get(k) != after[s].get(k)]
print(f"M1 对照：{len(before)} 个种子，{len(bad)} 处差异")
assert not bad, bad[:10]
```

验收清单（全部满足才算 M1 通过）：

- [ ] 基准快照在改造前生成并提交，Manifest 记录 `instrumented: false`
- [ ] 改造后 300 个种子的行集合与基准完全一致（含失败行）
- [ ] 上表「必须一致」字段全部逐项相等，差异数为 0
- [ ] 改造后 `verify_core.gd` 回归仍为 3394 项、失败 0 项
- [ ] 改造后新指标均有非空值，且 `status=failed` 行有明确 `failure_reason`
- [ ] 结果写入 `experiments/reports/archive/M1-acceptance.md`，记录 Git HEAD、Godot 版本、种子区间与差异数

通过后进入原方案 M2（先跑 20 张样本）；M2 的批量导出器可直接复用 M1 的对照脚本做数据完整性检查。

---

## 4. 执行结果（2026-12-05）

| 里程碑 | 产出 | 结果 |
|---|---|---|
| M1 | `experiments/baseline/M1-before-20261205.jsonl`、`M1-after-20261205.jsonl`、`experiments/reports/archive/M1-acceptance.md` | 300/300 种子逐字段一致，差异 0；改造后回归 3394/0；**PASS** |
| M2 | `experiments/config/baseline.json`、`experiments/tools/generate_batch.gd` | 支持固定种子、成功/失败记录、每 10 行落盘、按 seed 断点续跑；两批各 300 张、0 失败 |
| M3 | `experiments/analysis/loader.py`、`main.py` | 300 张数据校验问题 0；产出 `derived.jsonl`、`summary.json`、`heatmap.json`、`jaccard_sample.json` |
| M4 | 改造后 300 张固定种子实验 | 与 M1 改造后快照为同一批数据，未重复生成，代码版本固定 |
| M5 | `experiments/reports/archive/experiment-report.html`（归档） | 自包含 HTML，含概览、M1 验收、5 张分布图、线索热力图、Jaccard 热图、相关性表与散点图 |

分析中还发现两点，已在报告里标注：

1. `clue_gap_mean` 是退化常量（60 个线索且必含 1 和 100 时恒为 `(100-1)/59 = 1.678`），改用 `clue_gap_std` / `clue_gap_max` 参与相关性分析。
2. 线索位置有强结构性偏置：第 0、3、4 行在 300 张中几乎全部有线索，而第 1、2、5、6、7、9 行稀疏。因此「重复布局组 = 0」不代表布局多样——Jaccard 均值达 0.6589（44850 对）。这与 `carve()` 的挖空顺序和解路局部结构有关，如需提高多样性应另立实验。

---

## 5. 这两点发现后来怎么处理的

1. `clue_gap_std` / `clue_gap_max` 已进入 `experiments/analysis/main.py` 的相关性表；
2. 第 2 点的偏置已被 **P2-0（`carve()` 洗牌）** 修正：四象限密度从 0.80/0.84/0.38/0.39 回到 0.60 附近，
   位置 Jaccard 0.6589 → 0.4299。过程见 `experiments/reports/archive/p1-p2-report.md`，
   现役断言见 `tools/tests/verify_generation_distribution.gd`。

**文档去向**：`experiments/reports/README.md` 是全部实验报告的状态索引；
`experiments/archive/` 存放已完成使命的快照文件（生成器快照、探针数据）。
