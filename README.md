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
- **钥匙与锁**：棋盘上散落 3 把钥匙和 1 个锁格，集齐钥匙才能填入锁格。
- **星级**：按用时、提示次数、错误次数评 3★ / 2★ / 1★，目标时间随难度为 150s / 240s / 330s。
- **计时**：空盘不计时，第一次落子、连线或擦除后才开始。

## 运行

需要 **Godot 4.7.x**（工程按 `gl_compatibility` + `canvas_items` + `expand` 配置，竖屏 720×900 预览）。

```bash
# 编辑器：导入 project.godot 后按 F5
# 或命令行直接运行
godot --path .
```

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
```

当前输出：

```
[verify] digital-path 核心逻辑回归开始
[verify] 共 3169 项断言，失败 0 项
```

回归覆盖：棋盘规则、唯一解/可完成性、布局纯函数、拖拽落子端到端、错误扣血与计时启动条件、标题页与设置面板命中、5 张池的取补平衡、生成器产出合法性、长文本截断与面板排版。

## 离线关卡生成器

`tools/gen-levels.mjs` 是零依赖 Node 生成器：Warnsdorff 随机哈密顿路径 → 按解路相邻度挖空 → 解数计数到 2 判定唯一 → 补齐线索。

```bash
# 校验现有关卡（唯一解 + 可完成性）
node tools/gen-levels.mjs --validate data/levels.json

# 生成预生成池
node tools/gen-levels.mjs --w 10 --h 10 --per 55 --easy 60 --medium 60 --hard 60 \
  --seed 20261204 --out data/levels-pool.json
```

`tools/gen-levels-cpsat.py` 是 OR-Tools CP-SAT 版，低线索密度下比手写 DFS 更稳（超时一律保守保留线索），需要额外装 `ortools`；产出格式与 `levels.json` 一致，可用上面的 `--validate` 交叉校验。

## 目录结构

| 路径 | 说明 |
|---|---|
| `scripts/game_controller.gd` | 主控：关卡池取牌、输入分发、计时与结算 |
| `scripts/core/board.gd` | 棋盘状态机：落子/擦除/连线/撤销/冲突/星级 |
| `scripts/core/generator.gd` | GDScript 关卡生成器（mjs 算法移植） |
| `scripts/core/level_pool.gd` | 5 张棋盘池 + 后台线程生成 |
| `scripts/core/levels.gd` | 关卡包结构校验 |
| `scripts/core/layout.gd` | 纯函数布局计算，供 HUD 与回归共用 |
| `scripts/ui/hud.gd` | 全自绘 HUD：标题页 / 设置 / 结算 / 命中测试 |
| `scripts/ui/board_view.gd` | 棋盘绘制：格子、数字、连线、动效 |
| `scripts/ui/theme.gd` | 色板、圆角矩形、文字绘制与截断 |
| `scripts/platform.gd` | 平台适配层：存储 / 音效 / 背景音乐 / 震动 |
| `data/levels.json` | 静态 24 关（48~56 线索） |
| `data/levels-pool.json` | 预生成 165 关（60 线索） |
| `tools/verify_core.gd` | headless 回归脚本 |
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
- 后台生成单关约 1.5 秒（i7-13620H 实测），低端设备首次补池可能略有延迟，池内有预生成兜底。
