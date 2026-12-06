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
- **星级**：按用时、提示次数、错误次数评 3★ / 2★ / 1★，目标时间随难度为 75s / 90s / 110s（2★ 上限为目标的 1.6 倍）。
- **计时**：空盘不计时，第一次落子、连线或擦除后才开始。
- **首关引导**：第 1 关第一次进入时弹 3 步（按住拖动 → 轻点擦除 → 钥匙与锁），可跳过；看完或跳过都记为「已看过」，之后不再出现（标记存在 `user://number-path-tutorial-seen.txt`）。

## 运行

需要 **Godot 4.7.x**（工程按 `gl_compatibility` + `canvas_items` + `expand` 配置，竖屏 720×900 预览）。

```bash
# 编辑器：导入 project.godot 后按 F5
# 或命令行直接运行
godot --path .   # 本机 godot 不在 PATH，可换成 "/e/Apps/Godot_v4.7.2/Godot.console.exe" --path .

# 调试：跳过标题页直接进第 N 关（特殊规则按关卡号生效，棋盘内容用静态首关）
godot --path . -- --level=5
godot --path . -- --level=10

# 调试：指定静态包第 N 关的棋盘内容；--debug 生命与提示不消耗
godot --path . -- --board=3
godot --path . -- --level=10 --board=2 --debug
```

`--` 之后的参数才传给游戏本体。`--level` 只控制显示关卡号与特殊规则，`--board`（1 起）选择静态包第 N 关的棋盘内容；两者可自由组合，不带参数则正常进标题页。`--notut` 关掉首关的三步引导（截图与自动化用，否则模态会挡住棋盘）。

## 构建与导出

`export_presets.cfg` 里有 **Windows Desktop** 与 **Android** 两套预设，产物写进 `build/`（已在 `.gitignore`）。两套都排除 `docs/ tools/ experiments/ .workbuddy/`，截图与回归脚本不会进包（2.75 MB 的 pck 里只有运行时资源）。

```bash
# 需要先装对应版本的导出模板（编辑器 → 管理导出模板），本机路径：
#   ~/AppData/Roaming/Godot/export_templates/4.7.2.stable/
godot --headless --path . --export-release "Windows Desktop" build/windows/digital-path.exe
godot --headless --path . --export-release "Android" build/android/digital-path.apk

# 只打包资源、不生成可执行文件：不需要导出模板，可用来验证预设本身是否可用
godot --headless --path . --export-pack "Windows Desktop" build/windows/game.pck
```

Android 预设固定 `arm64-v8a`、`package/unique_name=com.zhangqilong.digitalpath`，`keystore/*` 相关字段留空 —— 出正式包前需要补 debug/release 密钥库，否则只能用默认调试签名。Android 还需要 Android SDK 与 JDK，未安装时导出会在配置检查阶段直接报错。

图标与启动画面都是**生成物**，源文件是矢量图：

```bash
# icon.svg（512×512 母版）+ assets/brand/splash.svg
#   → icon.ico（16/32/48/64/128/256）+ assets/brand/splash.png + docs/screenshots/icon-sizes.png
godot --headless --path . --script res://tools/gen_icon.gd
```

改图形只改 SVG，不要手改 `icon.ico` / `splash.png`。脚本会把写出的 ICO 回读一遍、逐条解码 PNG 并核对尺寸（Godot 没有 ICO 写入 API，容器是手工拼的，必须自校验）。
启动画面只接受 **PNG**（引擎明确拒绝 SVG），底色在 `project.godot` 的 `boot_splash/bg_color`，必须等于主题 `CANVAS` —— 不一致会在第一帧前闪一下别的颜色，`verify_visual` 有断言守着。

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
GODOT="/e/Apps/Godot_v4.7.2/Godot.console.exe"

# 核心逻辑 + 关卡数据 + 输入链路 + 棋盘池 + 排版断言 + 音量滑块（headless）
"$GODOT" --headless --path . --script res://tools/tests/verify_core.gd

# 视觉回归：色板 / WCAG 对比度 / 绘制矩形==命中矩形 / 布局不互压 / 弹窗边界 / 动效不泄漏 / 字号不越盘
"$GODOT" --headless --path . --script res://tools/tests/verify_visual.gd

# 音频资源与双总线：OGG 时长/循环开关、Music/SFX 总线、线性音量→dB 映射
"$GODOT" --headless --path . --script res://tools/tests/verify_audio.gd

# 主场景冒烟，跑 120 帧后退出
# 注意：退出时若 BGM 仍在播放，引擎会打印 Ogg playback 的 ObjectDB 泄漏警告，
# 属混音线程延迟归还 playback 的引擎行为（见 docs/design.md §3.4 已知问题），只以 SCRIPT ERROR 为门槛
"$GODOT" --headless --path . --quit-after 120

# 生成分布回归（60 关约 40–90 秒，随机器波动；--count 10 可快速自测）
"$GODOT" --headless --path . --script res://tools/tests/verify_generation_distribution.gd -- --count 60

# 统一难度模型：GDScript 与 Node golden 一致性（Python 侧再跑 parity）
"$GODOT" --headless --path . --script res://tools/tests/verify_difficulty.gd
python experiments/logic_solver/verify_parity.py
```

示例输出（耗时与总耗时随机器波动，其余为确定性指标）：

```
[verify] digital-path 核心逻辑回归开始
[verify] 共 3525 项断言，失败 0 项

[visual] 共 627 项断言，失败 0 项

=== verify_audio ===
--- 24 断言通过 / 0 失败 ---

[dist-verify] 分布回归开始，样本 60 关
[dist-verify] 象限密度 = 0.5933 / 0.5987 / 0.6193 / 0.5887
[dist-verify] 位置J均值 = 0.4300  gf中位 = 4.53  耗时中位 = 572ms（示例；本机另一次实测 1054ms）
[dist-verify] 剪枝节点中位：开 394 / 关 486（减少 19%）
[dist-verify] 11 项断言，失败 0 项

[difficulty-verify] 149 项断言，失败 0 项
[parity] 6 关 + 2 条边界样本，失败 0 项（容差 1e-06）
```

回归覆盖：棋盘规则、唯一解/可完成性、布局纯函数、拖拽落子端到端、错误扣血与计时启动条件、标题页与设置面板命中、音量滑块按下/拖动/松手链路（设置 → Music/SFX 总线 → HUD 回显）、弹窗互斥与按钮回调（结算弹窗停留不自动跳关、弹窗期间音乐压低）、具名类型契约（邻接表边界、统计字段键集、特征与分档派生）、5 张池的取补平衡、生成器产出合法性（含求解统计字段）、长文本截断与面板排版、特殊关编号映射与规则轮换、坏数据校验拦截（非整数/路径断裂/钥匙锁序）、165 关预生成池逐关完整解重放、预生成池连续 100 张取牌压测、特殊关×钥匙锁×撤销×提示组合、调试参数解析与 --debug 行为。

生成分布回归（`verify_generation_distribution.gd`，独立于核心回归）另断言：四象限线索密度 0.50–0.70、位置 Jaccard ≤ 0.50、gf 中位 3.0–9.0、连通性剪枝开/关解数一致且节点数递减、单关耗时中位 < 3000ms。该脚本只生成 60 关到内存，不写文件、不改 baseline。

视觉回归（`verify_visual.gd`，627 项）断言：37 个语义色常量齐全且是合法 hex、WCAG 对比度（玩家数字 ≥4.5、线索 ≥7、辅助文字 ≥4.5、空格圆环落在 1.4–2.2、两层进度条 ≥2.5）、
每个按钮的绘制矩形与命中矩形同源且不越出内容区、按下态不改 `_btns` 的 rect、顶区 9 组元素两两不互压、toast 浮层不进棋盘、三类结算/确认弹窗在 560/720/1080 × 900/1280/2340 下整块不越界、
动效 2 秒内清空且动效期间按钮矩形不变、**同一块棋盘只有一个字号**（按盘上最长标签定档，2/3 位混排不出现大小两档），且 s∈{28,46,55,64} × 最长标签∈{9,97,199} 实测字宽都不越盘；
**连接带几何**（4 尺寸 × 正交/斜向）：带子不逼近格心（≥0.85r）、中段半宽 == `line_width/2`、最宽处 ≤ 0.75r、
收口角点 ≤ `r + 半个环宽`（保证「带子被盘面切断」的接缝永远藏在盘环下）；张开角按方向分档（正交 38° / 斜向 30°），
盘缘半宽差 ≤0.5px、可见墨量比 ≤3.5，避免斜线视觉重量多出 10%。转角不补额外描边（试过的盘缘弧会被读成多余连线，
压进盘面还会遮数字），盘体本身就是连接器。截图样张用 `tools/capture.gd` 重拍（`docs/screenshots/`；`--trace=N` 自动拖出 1..N 号路径，`--hold=1` 停在拖动态，
`--viewport=WxH` 走离屏视口——窗口高度会被桌面钳住，720×2340 只能这样拍）；`compare-before-after.png` 是同一关同一状态（已填 73/100）的改造前后并排图。
性能用 `tools/probe_perf.gd` 实测（带窗口跑、关垂直同步，720×900 第 5 关）：静止 **277** draw call / 2.6–3.1 ms，动效峰值 **323–330** / 8.7–11.4 ms，
均在 420 / 16.6 ms 预算内。draw call 的静止值恒定，动效均值与帧时间随采样帧命中的动效组合、后台负载浮动（±10%），只看峰值是否越预算，不比单点数值。
品牌资产组守「启动底色 == CANVAS」「启动画面必须 PNG」「图标资源存在」；首关引导组在 360/390/720/900 四档宽度逐一步量 3 步文案字宽与面板/按钮边界，并用真场景验「弹出 → 翻页 → 收尾 → 不再弹 → 跳过也落标记」及「引导期间点棋盘不启动笔画」。

难度一致性回归（`verify_difficulty.gd`）逐关对比 `tools/difficulty_golden.json` 的 gf、log_gf、stuck_ratio、score、tier、censored、逻辑状态与推理步数，并断言 `levels.gd` 拒绝 difficulty 0/4、运行时生成关卡带真实且可复现的标签、旋转输入后对称平均 gf 不变、配置缺失时 `evaluate()` 返回空而不产出假档位；`verify_parity.py` 用 Python 重新计算同一份 golden（含边界样本），三方实现必须一致。

golden 里另有 2 条**边界样本**（`boundary_cases`，由 `--boundary` 生成），专门锁住两个容易漂移的口径：预算恰好等于四变换中最大 `trial_nodes`（若把线索层算进预算，就会在此误判 censored）、以及抹掉唯一线索 1（搜索必须全盘枚举 1，而不是直接判无解）。这两条故意使用关卡包不变式之外的输入，只用于跨实现回归，不参与数据打标。

```bash
# 生成 golden（含边界样本）：先跑这条，再跑两个回归
node tools/difficulty.mjs --golden data/levels.json --limit 6 --boundary
```

## 离线关卡生成器

`tools/gen-levels.mjs` 是零依赖 Node 生成器：Warnsdorff 随机哈密顿路径 → 按解路相邻度挖空 → 解数计数到 2 判定唯一 → 补齐线索。

```bash
# 校验现有关卡（唯一解 + 可完成性）
node tools/gen-levels.mjs --validate data/levels.json

# 生成预生成池
node tools/gen-levels.mjs --w 10 --h 10 --per 55 --easy 60 --medium 60 --hard 60 \
  --seed 20261204 --out data/levels-pool.json

# 按统一难度模型重标：默认写 <file>.difficulty.json sidecar，不改原文件
node tools/difficulty.mjs --relabel data/levels-pool.json

# 显式授权后才原地修改关卡文件（建议先 --validate 确认唯一解）
node tools/difficulty.mjs --relabel data/levels-pool.json --apply
```

**统一难度模型**（`data/difficulty-model.json`，版本 `difficulty-v1`）：

- `gf`：对 identity / rot180 / flip_h / flip_v 四个对称变换分别运行 DFS 求解，取 `trial_nodes / 空格数` 的中位数，再取 `log1p`；预算耗尽记为 censored，直接落 3 档。
- `logic`：`logic_solver` 的 `stuck_ratio = stuck_remaining / n`，衡量规则推理能推进到多深。
- `score = 0.7 * z(log_gf) + 0.3 * z(stuck_ratio)`，`z` 的均值/标准差与 `tier1_max` / `tier3_min` 阈值都写在配置里。
- 配置由 `node tools/calibrate-difficulty.mjs --input experiments/baseline/baseline_003.jsonl` 用 300 关基线校准（当前 score p33/p67，分布 99/102/99）。
- 配置文件只保留**真正被读取**的四个段：`solver` / `normalization` / `weights` / `thresholds`（外加说明性 `version`、`description`、`calibration` 元数据）。字段一旦写进去就会被三份实现消费，不存在「改了不生效」的装饰字段。
- 失败语义：配置缺失 / 解析失败 / 版本不符时，`difficulty.gd` 的 `config()` 返回空、`evaluate()` 返回空字典，由调用方按「无难度标签」兜底，而不是用假归一化硬算出一个人人相同的档位；Node / Python 侧直接抛错退出。

同一份配置被四个入口共用：运行时 `scripts/core/difficulty.gd`、离线 `tools/difficulty.mjs`、Python `experiments/logic_solver/difficulty_model.py`、CP-SAT 生成器。`tools/difficulty_golden.json` 固定了 Node 的逐关特征，GDScript 与 Python 回归都对齐它。

> **数据状态**：`data/levels.json`（24 关）与 `data/levels-pool.json`（165 关）已于 2026-12-05 用 `difficulty-v1` 原地重标（`--apply`），并写入 `difficulty_score` / `difficulty_model` 字段。
> 新分布为 static 1/8/15、pool 29/36/100（旧标签 3/15/6、68/47/50）。注意模型阈值取自 GDScript 新基线，
> 这两份 data 出自 Node 旧生成器，档3 占比偏高属跨生成器分布偏移；三星目标时间已于 2026-12-05 按 S4 单人实测从 150/240/330s
> 下调到 **75/90/110s**（见 `core/rules.gd` 的 `TIER_SECONDS`），但样本里最慢 76s 仍未触发降星，时间维度的区分力待多人样本复核。
> 同一份 S4 数据也导致难度评价器冻结（`difficulty-v1` 不动，见 `docs/design.md` §3.8）。
>
> **标定范围**：模型归一化来自 10×10、60 线索的基线（游戏实际棋盘）。6×6 等其它尺寸属于分布外，`tools/stats-levels.mjs` 的 6×6 默认参数只用于观察生成成功率，不应拿来解读难度档位。

`tools/stats-levels.mjs` 做多种子批量生成统计（成功率、失败原因、difficulty 分布、试错系数中位），用于观察生成器表现：

```bash
node tools/stats-levels.mjs --seeds 10 --per 8            # 6×6 默认参数
node tools/stats-levels.mjs --w 10 --h 10 --per 8 --easy 65 --medium 60 --hard 55
```

`tools/gen-levels-cpsat.py` 是 OR-Tools CP-SAT 版，低线索密度下比手写 DFS 更稳（超时一律保守保留线索），需要额外装 `ortools`；产出格式与 `levels.json` 一致，可用上面的 `--validate` 交叉校验。

## 目录结构

| 路径 | 说明 |
|---|---|
| `scripts/game_controller.gd` | 主控：装配视图、输入分发、计时与结算 |
| `scripts/core/level_session.gd` | 关卡来源：静态包 + 预生成池 + 关卡号 + 特殊规则 |
| `scripts/core/stroke_input.gd` | 笔画状态机（press→move→release 事件化，不碰 UI） |
| `scripts/cli_args.gd` | 调试参数解析（--level / --board / --debug / --notut） |
| `scripts/core/board.gd` | 棋盘状态机：落子/擦除/连线/撤销/冲突/线段 |
| `scripts/core/grid.gd` | 网格几何；邻接表为 `Dictionary[int, PackedInt32Array]`，越界查询返回空表 |
| `scripts/core/items.gd` | 钥匙 / 锁派生 |
| `scripts/core/scoring.gd` | 星级与目标秒数 |
| `scripts/core/save.gd` | 进度存档格式校验（当前不参与游戏流程） |
| `scripts/core/rules.gd` | 玩法常量单一来源（生命/提示/池容量/档位秒数） |
| `scripts/core/generator.gd` | GDScript 关卡生成器（mjs 算法移植） |
| `scripts/core/solver.gd` | DFS 唯一解 / `SolveStats` 统计内核（生成器与评价器共用） |
| `scripts/core/logic_solver.gd` | 类人逻辑求解器（Python 版移植） |
| `scripts/core/difficulty.gd` | 项目唯一难度评价入口：`Features` 特征 + `Verdict` 分档，对外仍输出字典 |
| `scripts/core/level_pool.gd` | 5 张棋盘池 + 后台线程生成 |
| `scripts/core/levels.gd` | 关卡包校验：结构、严格整数类型、difficulty 1-3、解路径连续性、钥匙锁序 |
| `scripts/core/sequence_rule.gd` | 特殊关编号映射层（等差 / 倍数，纯显示层） |
| `scripts/core/layout.gd` | 纯函数布局计算，供 HUD 与回归共用 |
| `scripts/ui/hud.gd` | 全自绘 HUD：标题页 / 设置 / 结算 / 命中测试（弹窗外观见 `overlay.gd`） |
| `scripts/ui/overlay.gd` | 通用模态描述：面板、标题、文字行、按钮几何与文案（含首关三步引导文案） |
| `scripts/ui/board_view.gd` | 棋盘绘制：格子、数字、连线、动效 |
| `scripts/ui/theme.gd` | 色板、圆角矩形、文字绘制与截断 |
| `scripts/audio/audio_manager.gd` | 音频播放层：BGM 资源 + 音效合成 + Music/SFX 双总线 + 音量与淡入淡出 |
| `scripts/platform.gd` | 平台适配层：设置持久化（三开关 + 两路音量 + 引导已读）/ 震动 |
| `assets/audio/music/bgm_main.ogg` | 背景音乐：170.5 s 无缝循环（Vorbis q5，导入已开 loop） |
| `icon.svg` / `icon.ico` | 应用图标：512×512 矢量母版 + 6 尺寸 ICO（`tools/gen_icon.gd` 生成） |
| `assets/brand/splash.svg` / `.png` | 启动画面：矢量源 + 引擎要求的 PNG 产物 |
| `export_presets.cfg` | 导出预设：Windows Desktop + Android（排除 docs/tools/experiments） |
| `default_bus_layout.tres` | 音频总线布局：Master ← Music / SFX |
| `data/levels.json` | 静态 24 关（48~56 线索） |
| `data/levels-pool.json` | 预生成 165 关（60 线索） |
| `data/difficulty-model.json` | 统一难度契约：归一化、权重、阈值、校准元数据 |
| `tools/difficulty.mjs` | 难度评价 CLI（evaluate / relabel / golden），实现在 `tools/lib/` |
| `tools/lib/{grid,solver,logic,model}.mjs` | 网格变换 / DFS 计数 / 逻辑求解 / 特征与分档 |
| `tools/calibrate-difficulty.mjs` | 用基线快照校准难度配置 |
| `tools/difficulty_golden.json` | Node 生成的逐关特征 golden，供 GDScript/Python 对齐 |
| `tools/tests/verify_core.gd` | headless 核心回归脚本 |
| `tools/tests/verify_visual.gd` | 视觉回归：色板 / 对比度 / 命中矩形 / 布局 / 连接带几何 |
| `tools/tests/verify_difficulty.gd` | 难度模型一致性回归 |
| `tools/tests/verify_audio.gd` | 音频资源 / 双总线 / 音量映射静态回归 |
| `tools/tests/verify_generation_distribution.gd` | 生成分布 / 位置 Jaccard / 剪枝有效性回归 |
| `tools/capture.gd` / `tools/probe_perf.gd` | 带窗口运行的截图工具（`--trace=N` / `--viewport=WxH` / `--tut=N`）与性能探针 |
| `tools/gen_icon.gd` | 图标生成：SVG → ICO（自校验）+ 启动画面 PNG + 小尺寸预览 |
| `tools/stats-levels.mjs` | 多种子批量生成统计报告 |
| `docs/design.md` | 设计文档：现行口径（含难度模型冻结范围、视觉系统 v2） |
| `docs/visual-upgrade-plan.md` | 视觉升级蓝图与实施记录：色板 / 字号 / 间距的唯一来源 |
| `docs/visual-v2-1-plan.md` | 视觉 v2.1 方案与施工记录：窄屏修复（P0）/ 响应式边界（P1）/ 产品化（P2） |
| `docs/experiment-supplement.md` | 数据编码约定（现行规范）+ M1–M5 执行记录与验收模板 |
| `experiments/reports/README.md` | **实验报告索引**：每份报告的状态、结论落点、复现命令、归档清单 |
| `experiments/reports/` | 实验报告（运行产物与基线快照只在本地保留，见 `experiments/.gitignore`） |
| `experiments/playtest/s4-playtest-sheet.html` | **S4 体感难度试玩单**：15 关分层抽样 + 记录表，自动算 Spearman ρ，可导出 CSV |
| `experiments/playtest/s4-result.md` | **S4 实验结果**：单人 15 关，档位与体感 ρ≈0.06，时间门槛高 3–6 倍 |
| `experiments/archive/` | 代码/数据快照归档（改前生成器、探针数据），用于回滚与溯源 |

## 设计要点

- **界面零资源**：HUD 与棋盘全部 `_draw` 自绘，没有 UI 场景与图片拼接，改样式只改代码。
- **布局是纯函数**：`layout.gd` 只吃可用宽高与网格尺寸，返回所有坐标，因此能在 headless 里断言「按钮不压棋盘」「面板不出屏」。
- **平台能力收口**：文件存储与 `Input.vibrate_handheld` 只在 `platform.gd`；音频播放全部在 `scripts/audio/audio_manager.gd`，
  两者互不依赖，由 `game_controller` 推入设置。换平台只需替换 `platform.gd`。
- **音频两层**：6 种短音仍是运行时合成的 `AudioStreamWAV`（22.05 kHz / 16 bit / 单声道）；
  背景音乐是仓库内唯一的音频资源 `assets/audio/music/bgm_main.ogg`（170.5 s 无缝循环，接缝在素材里烘焙）。
- **生成即校验**：后台生成的关卡必须通过唯一解计数才会入池，测试里也直接断言生成结果的解数。

## 已知限制

- `gen-levels.mjs` 对 10×10 有 60 线索的硬下限（更低密度求解会爆炸），因此程序生成关卡的难度上限受此约束；更稀疏的关卡由 CP-SAT 版离线产出。
- 难度配置的归一化/阈值只由 10×10 基线校准；其它棋盘尺寸可用同一模型计算，但档位属于分布外，不应直接用于玩家难度判断。
- 桌面端不支持震动，震动开关只在移动端生效。
- 后台生成单关耗时：修复前约 3.66 秒，补连通性剪枝后中位数约 0.80 秒（i7-13620H headless 实测，baseline_003，300 关）；低端设备首次补池可能略有延迟，池内有预生成兜底。
