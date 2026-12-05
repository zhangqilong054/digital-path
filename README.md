# 数字路径 · Digital Path

10×10 数字连线解谜。从 1 连到 100，相邻数字必须落在八方向相邻的格子上，一格只能填一个数。

Godot 4 实现，界面全部代码自绘，关卡由程序生成并校验唯一解。

<p align="center">
  <img src="docs/screenshots/title.png" width="240" alt="标题页">
  <img src="docs/screenshots/game.png" width="240" alt="对局中">
  <img src="docs/screenshots/settings.png" width="240" alt="设置面板">
</p>

## 玩法

- **目标**：把 1~100 依次填入棋盘，每两个相邻数字必须八方向相邻，最终填满全部格子。
- **操作**：按住已填数字拖动连线；轻点已填的非线索数字可擦除；底部按钮提供撤销、重开、提示。
- **错误**：落错一个数字扣 1 颗心，扣完 3 颗本局失败。
- **提示**：每局 3 次，自动补上当前位置的正确数字。
- **钥匙与锁**：棋盘上散落 3 把钥匙和 1 个锁格，集齐钥匙才能填入锁格。钥匙收集后即使撤销落子也保持已收集（宽容设计，不会重新锁死）。
- **特殊关**：第 5 的倍数关启用特殊编号规则，玩法逻辑不变（内部仍按 1~100 连线），只有显示编号做映射：
  - 第 5/15/25… 关：**等差数列**，相邻显示数字差固定（步长按 2→3→5 轮换），如第 5 关显示 1→3→5→…→199；
  - 第 10/20/30… 关：**倍数关**，显示编号为底数的倍数（底数按 2→3 轮换），如第 10 关连 2 的倍数 2→4→…→200。
- **星级**：按用时、提示次数、错误次数评 3★ / 2★ / 1★，目标时间随难度为 150s / 240s / 330s。
- **计时**：空盘不计时，第一次落子、连线或擦除后才开始。

## 运行

需要 **Godot 4.7.x**（工程按 `gl_compatibility` + `canvas_items` + `expand` 配置，竖屏 720×900 预览）。

```bash
# 编辑器：导入 project.godot 后按 F5
# 或命令行直接运行
godot --path .

# 调试：跳过标题页直接进第 N 关（特殊规则按关卡号生效，棋盘内容用静态首关）
godot --path . -- --level=5
godot --path . -- --level=10

# 调试：指定静态包第 N 关的棋盘内容；--debug 生命与提示不消耗
godot --path . -- --board=3
godot --path . -- --level=10 --board=2 --debug
```

`--` 之后的参数才传给游戏本体。`--level` 只控制显示关卡号与特殊规则，`--board`（1 起）选择静态包第 N 关的棋盘内容；两者可自由组合，不带参数则正常进标题页。

## 关卡从哪来

关卡不写死，运行时始终维护 **5 张待玩棋盘**：

1. 启动时用缓冲填满 5 张，不阻塞进游戏。缓冲 = `data/levels.json` 的 24 关 + 从 `data/levels-pool.json` 的 165 关中随机抽的 24 关，共 48 关；
2. 玩家开一局取走一张，立即从缓冲补一张；
3. 通关后该棋盘销毁，下一局取新的；中途退出或失败不销毁，再进仍是同一局；
4. 缓冲见底（约玩 48 局）后，由后台 `Thread` 实时生成并校验唯一解，结果经 `Mutex` 回主线程入池。

因此离线数据只决定开局手感，之后关卡完全由运行时生成器续上。

界面上显示的「第 N 关」是顺序计数（通关后 +1），与随机抽到的关卡内容解耦。

## 回归验证

```bash
GODOT="/e/Apps/Godot_v4.7.2/Godot_v4.7.2-stable_win64_console.exe"

# 核心逻辑 + 关卡数据 + 输入链路 + 棋盘池 + 排版断言（headless）
"$GODOT" --headless --path . --script res://tools/verify_core.gd

# 主场景冒烟，跑 120 帧后退出
"$GODOT" --headless --path . --quit-after 120

# 生成分布回归（60 关约 85 秒；--count 10 可快速自测）
"$GODOT" --headless --path . --script res://tools/verify_generation_distribution.gd -- --count 60
```

当前输出：

```
[verify] digital-path 核心逻辑回归开始
[verify] 共 3394 项断言，失败 0 项

[dist-verify] 分布回归开始，样本 60 关
[dist-verify] 象限密度 = 0.5933 / 0.5987 / 0.6193 / 0.5887
[dist-verify] 位置J均值 = 0.4300  gf中位 = 4.97  耗时中位 = 964ms
[dist-verify] 剪枝节点中位：开 504 / 关 665（减少 24%）
[dist-verify] 11 项断言，失败 0 项
```

回归覆盖：棋盘规则、唯一解/可完成性、布局纯函数、拖拽落子端到端、错误扣血与计时启动条件、标题页与设置面板命中、5 张池的取补平衡、生成器产出合法性（含求解统计字段）、长文本截断与面板排版、特殊关编号映射与规则轮换、坏数据校验拦截（非整数/路径断裂/钥匙锁序）、165 关预生成池逐关完整解重放、预生成池连续 100 张取牌压测、特殊关×钥匙锁×撤销×提示组合、调试参数解析与 --debug 行为。

生成分布回归（`verify_generation_distribution.gd`，独立于核心回归）另断言：四象限线索密度 0.50–0.70、位置 Jaccard ≤ 0.50、gf 中位 3.0–9.0、连通性剪枝开/关解数一致且节点数递减、单关耗时中位 < 3000ms。该脚本只生成 60 关到内存，不写文件、不改 baseline。

## 离线关卡生成器

`tools/gen-levels.mjs` 是零依赖 Node 生成器：Warnsdorff 随机哈密顿路径 → 按解路相邻度挖空 → 解数计数到 2 判定唯一 → 补齐线索。

```bash
# 校验现有关卡（唯一解 + 可完成性）
node tools/gen-levels.mjs --validate data/levels.json

# 生成预生成池
node tools/gen-levels.mjs --w 10 --h 10 --per 55 --easy 60 --medium 60 --hard 60 \
  --seed 20261204 --out data/levels-pool.json

# 对已有关卡文件按试错系数重算 difficulty（不改题面；重算前逐关重证唯一性）
node tools/gen-levels.mjs --relabel data/levels-pool.json
```

**难度模型**：`difficulty` 按试错系数（求解节点数 / 空格数）划分，gf < 6 → 1，< 12 → 2，其余 → 3（阈值来自 Node 版 189 关实测分位校准）。实测显示旧「按线索数分档」的标签与试错系数几乎零相关；两份数据已于 2026-12-04 用 `--relabel` 切换到试错系数标签（static 3/15/6，pool 68/47/50）。`4/8` 目前仅是离线分析给出的建议，尚未落地。

> **2026-12-05 更新**：GDScript `generator.gd` 已补齐与 Node 版一致的连通性剪枝（`connectedAfter`），
> 并改用随机顺序挖空消除上密下疏偏置。新生成的 `baseline_003` 快照中 gf 中位数 5.75（<6 占 51%、<12 占 80%），
> 与 Node 版同口径、可直接用 6/12 阈值；但该分布下 6/12 分档过宽松（八成关卡落前两档），
> 若要恢复三档区分度需重校准（可考虑 4/8），尚待真人体感确认后再定；当前数据仍为 6/12 口径（static 3/15/6、pool 68/47/50），4/8 未落地。
> 详见 `experiments/reports/p1-p2-report.md`。

`tools/stats-levels.mjs` 做多种子批量生成统计（成功率、失败原因、difficulty 分布、试错系数中位），用于观察生成器表现：

```bash
node tools/stats-levels.mjs --seeds 10 --per 8            # 6×6 默认参数
node tools/stats-levels.mjs --w 10 --h 10 --per 8 --easy 65 --medium 60 --hard 55
```

`tools/gen-levels-cpsat.py` 是 OR-Tools CP-SAT 版，低线索密度下比手写 DFS 更稳（超时一律保守保留线索），需要额外装 `ortools`；产出格式与 `levels.json` 一致，可用上面的 `--validate` 交叉校验。

## 目录结构

| 路径 | 说明 |
|---|---|
| `scripts/game_controller.gd` | 主控：关卡池取牌、输入分发、计时与结算 |
| `scripts/core/board.gd` | 棋盘状态机：落子/擦除/连线/撤销/冲突/星级 |
| `scripts/core/generator.gd` | GDScript 关卡生成器（mjs 算法移植） |
| `scripts/core/level_pool.gd` | 5 张棋盘池 + 后台线程生成 |
| `scripts/core/levels.gd` | 关卡包校验：结构、严格整数类型、解路径连续性、钥匙锁序 |
| `scripts/core/sequence_rule.gd` | 特殊关编号映射层（等差 / 倍数，纯显示层） |
| `scripts/core/layout.gd` | 纯函数布局计算，供 HUD 与回归共用 |
| `scripts/ui/hud.gd` | 全自绘 HUD：标题页 / 设置 / 结算 / 命中测试 |
| `scripts/ui/board_view.gd` | 棋盘绘制：格子、数字、连线、动效 |
| `scripts/ui/theme.gd` | 色板、圆角矩形、文字绘制与截断 |
| `scripts/platform.gd` | 平台适配层：存储 / 音效 / 背景音乐 / 震动 |
| `data/levels.json` | 静态 24 关（48~56 线索） |
| `data/levels-pool.json` | 预生成 165 关（60 线索） |
| `tools/verify_core.gd` | headless 回归脚本 |
| `tools/stats-levels.mjs` | 多种子批量生成统计报告 |
| `docs/design.md` | 设计文档：坐标换算、布局参数、实现差异 |

## 设计要点

- **界面零资源**：HUD 与棋盘全部 `_draw` 自绘，没有 UI 场景与图片拼接，改样式只改代码。
- **布局是纯函数**：`layout.gd` 只吃可用宽高与网格尺寸，返回所有坐标，因此能在 headless 里断言「按钮不压棋盘」「面板不出屏」。
- **平台能力收口**：文件存储、音频播放、`Input.vibrate_handheld` 只出现在 `platform.gd`，换平台只改这一个文件。
- **音频运行时合成**：6 种短音与 7.4 秒循环背景音乐都用 PCM 现场生成，仓库里没有任何音频资源。
- **生成即校验**：后台生成的关卡必须通过唯一解计数才会入池，测试里也直接断言生成结果的解数。

## 已知限制

- `gen-levels.mjs` 对 10×10 有 60 线索的硬下限（更低密度求解会爆炸），因此程序生成关卡的难度上限受此约束；更稀疏的关卡由 CP-SAT 版离线产出。
- 桌面端不支持震动，震动开关只在移动端生效。
- 后台生成单关耗时：修复前约 3.66 秒，补连通性剪枝后中位数约 0.80 秒（i7-13620H headless 实测，baseline_003，300 关）；低端设备首次补池可能略有延迟，池内有预生成兜底。
