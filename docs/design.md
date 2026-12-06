# digital-path 设计文档

> `games/digital-path` 是原 `games/number-path`（Cocos Creator 3.8 + TypeScript）的 **Godot 4.7.2 + GDScript** 移植版。
> 玩法、关卡数据、判定规则与原作一致：Hidato 变体，10×10 棋盘，八方向相邻，从 1 连到 100。
> 原 Cocos 工程已于 2026-12-04 清理删除，本文是自足的现行设计文档；下方文件映射表仅作历史溯源。

---

## 1. 环境

| 项 | 值 |
|---|---|
| 引擎 | Godot **4.7.2.stable.official.ed1daf0bf** |
| 安装目录 | `E:\Apps\Godot_v4.7.2`（命令行用 `Godot.console.exe`；旧名 `Godot_v4.7.2-stable_win64_console.exe` 已不存在） |
| 工程目录 | `E:\app\games\digital-path` |
| 主场景 | `res://scenes/main.tscn`（根节点挂 `scripts/game_controller.gd`） |
| 设计分辨率 | 默认 720×900（桌面编辑器可完整显示底部操作栏），`canvas_items` + `expand`，GL Compatibility；长屏手机仍会按 `expand` 扩展高度 |

打开工程后直接按 F5 即可运行；场景里只有 `Main` 一个节点，背景 / 棋盘 / HUD / 音频播放器全部代码生成。

---

## 2. 文件映射

| number-path（Cocos） | digital-path（Godot） | 说明 |
|---|---|---|
| `assets/scripts/core/board.ts` | `scripts/core/board.gd` | 落子状态机、边、连线段、提示、冲突检测（其余职责已拆分，见下） |
| — | `scripts/core/grid.gd` | 网格几何与八方向邻接，供求解 / 生成 / 校验 / 渲染共用；邻接表为 `Dictionary[int → PackedInt32Array]`，越界查询返回空表 |
| — | `scripts/core/items.gd` | 钥匙 / 锁派生（原 board 内静态方法） |
| — | `scripts/core/scoring.gd` | 星级与三档目标秒数 |
| — | `scripts/core/save.gd` | 进度存档格式校验（原 board 内四个静态方法） |
| — | `scripts/core/rules.gd` | 玩法常量单一来源：生命 / 提示 / 池容量 / 线索目标 / 档位秒数 |
| `assets/scripts/core/levels.ts` | `scripts/core/levels.gd` | 关卡包结构校验（严格整数、解路径连续性、钥匙锁序，release 安全失败） |
| `tools/gen-levels.mjs` | `tools/gen-levels.mjs` | 离线关卡生成器（从回收站恢复），扩池用；难度打标统一委托 `tools/difficulty.mjs` |
| — | `tools/difficulty.mjs` | 难度评价 CLI：evaluate / relabel / golden；实现在 `tools/lib/` |
| — | `tools/lib/*.mjs` | grid（网格变换）/ solver（DFS 计数）/ logic（逻辑求解）/ model（特征与分档） |
| — | `scripts/core/difficulty.gd` | 运行时唯一难度评价入口（与 Node/Python 同口径） |
| `tools/gen-levels-cpsat.py` | `tools/gen-levels-cpsat.py` | CP-SAT 生成器（需 ortools），生成低线索难关 |
| — | `scripts/core/generator.gd` | 运行时生成器（移植 mjs 算法），后台线程用 |
| — | `scripts/core/level_pool.gd` | 5 张棋盘池：取一张补一张，后台生成兜底 |
| — | `scripts/core/sequence_rule.gd` | 特殊关编号映射层（等差 / 倍数，纯显示层） |
| — | `data/levels-pool.json` | 离线预生成 165 关兜底池 |
| — | `tools/stats-levels.mjs` | 多种子批量生成统计（成功率 / 失败原因 / difficulty 分布） |
| `assets/scripts/core/layout.ts` | `scripts/core/layout.gd` | 竖屏布局纯函数（改为 Godot 坐标系） |
| `assets/scripts/ui/BoardView.ts` | `scripts/ui/board_view.gd` | `Control._draw()` 绘制棋盘 / 连线 / 数字 / 图标 / 动效 |
| `assets/scripts/ui/Hud.ts` | `scripts/ui/hud.gd` | 全绘制标题页 / HUD + 指针命中测试 + 设置面板；弹窗状态只留 `_modal` + `_modal_data` |
| — | `scripts/ui/overlay.gd` | 通用模态描述（面板 / 标题 / 文字行 / 按钮几何），三类弹窗共用一份 spec |
| `assets/scripts/ui/EmbeddedIcons.ts` | 已移除 | Godot 直接导入 PNG，不再需要 base64 内嵌与矢量兜底 |
| `assets/scripts/game/GameController.ts` | `scripts/game_controller.gd` | 装配 + 输入分发 + 计时与结算 |
| — | `scripts/core/level_session.gd` | 关卡来源与关卡号（静态包 / 预生成池 / 特殊规则） |
| — | `scripts/core/stroke_input.gd` | 笔画状态机：press→move→release 事件化 |
| — | `scripts/cli_args.gd` | 调试命令行参数解析 |
| `assets/scripts/platform/*` | `scripts/platform.gd` | 设置持久化（三开关 + 两路音量）+ 震动；不碰音频播放器 |
| — | `scripts/audio/audio_manager.gd` | BGM 资源播放 + 音效合成 + Music/SFX 双总线 + 线性音量→dB + 淡入淡出 |
| `assets/resources/data/levels.json` | `data/levels.json` | 原样复制，24 关；difficulty 已于 2026-12-05 用 `difficulty-v1` 原地重标（新分布 1/8/15） |
| `assets/resources/textures/*.png` | `assets/textures/*.png` | 原样复制，Godot 自动导入 |

新增 `scripts/ui/theme.gd`（暖纸色板 / 中文字体 / 圆角与居中文字辅助）、`scripts/ui/backdrop.gd`（背景 + 标题页品牌图形）、
`tools/tests/verify_core.gd`（headless 回归）、`tools/tests/verify_visual.gd`（视觉回归）、
`tools/capture.gd`（开发用截图工具，需带窗口运行：`--script res://tools/capture.gd -- --shot=名字 --scene=game`）。

---

## 3. 关键移植决策

### 3.1 坐标系翻转
Cocos 以画布中心为原点、y 向上；Godot `Control` 以左上角为原点、y 向下。
`layout.gd` 按 `godot_y = visible_h / 2 - cocos_y` 重算，其余数学完全一致：
视觉升级 v2 后顶区从 7 条带压到 3 条带（256 → 180），上表 y 值已失效；现行口径：
720×1280 下 `top_y=46`、`header_bottom=180`、`footer_top=1168`、`cell=64`、`board_y=674`；
项目默认 720×900 预览下 `header_bottom=180`、`footer_top=788`、`cell=55`、`board_y=484`，棋盘上下各留 29px 净空，
不再压住首末行。具体以 `scripts/core/layout.gd` 的 `compute_hud_layout()` 为准（§3.11）。

### 3.2 渲染与输入
- 棋盘、连线、数字、道具、提示圆环、临时动效全部在 `BoardView._draw()` 中按顺序绘制，层级即调用顺序。
- HUD 同样自绘，并把按钮 / 设置开关行矩形登记在 `_btns`，由控制器统一转发指针事件：
  `Hud.handle_pointer()` 返回 `true` 表示 UI 已消费，棋盘不再处理；弹窗打开时遮罩吞掉全部点击。
- 启动进入标题页，只有一个「第 xxx 关」开始按钮和「设置」入口；关卡号从 1 起顺序递增（通关「下一关」+1），关卡内容仍随机抽取且与号无关；点击开始/退出/重开都不改关卡号，每次都是原始线索棋盘。
- 游戏内左上角「设置」打开面板：音乐 / 音效 / 震动三个开关 + 音乐、音效两条音量滑块 + 重新开始 / 退出关卡；
  音量滑块按下即取位、可左右拖动（`Hud.handle_pointer_move()` 在棋盘之前消费事件），松手结束；
  退出关卡回标题页，关卡号保持不变，不会重新随机抽取。
  标题页的设置只显示三个开关与两条滑块，不显示游戏功能键。已移除选关、关卡解锁与固定进度。
- 所有 `Control` 都是 `MOUSE_FILTER_IGNORE`，输入统一走 `GameController._unhandled_input()`，
  同时支持鼠标与触摸屏事件（含拖拽）。

### 3.3 中文文字
`theme.gd` 用 `SystemFont` 按名称回退（微软雅黑 → Noto Sans CJK SC → 苹方 → sans-serif），
避免 Godot 内置字体缺中文字形导致方块。

### 3.4 音频
音效仍是运行时合成的 `AudioStreamWAV`（22.05 kHz / 16 bit / 单声道），包络与 Web 版振荡器一致，六种音色不变。
背景音乐改为导入的 OGG 资源 `assets/audio/music/bgm_main.ogg`：170.5 s、Vorbis q5、44.1 kHz 立体声、
-16 LUFS / TP -2.2 dBTP；导入参数已开 `loop`、`loop_offset = 0`——接缝在素材里烘焙，不再靠尾部静音凑。

播放侧由 `scripts/audio/audio_manager.gd` 统一管理，双总线 `Music` / `SFX` 各送 `Master`
（布局在 `res://default_bus_layout.tres`）：
- 滑块是线性 0–1，作用在总线上：`music_db(v) = -4 + linear_to_db(v)`、`sfx_db(v) = linear_to_db(v)`；
  `v = 0` 直接落到 -80 dB，避免 `log(0)` 得到 -inf。
- `-4 dB` 是给已归一化到 -16 LUFS 的曲目留的余量。默认 65% / 80% 下音乐与音效相差约 5.8 dB，
  与改造前「音乐播放器固定 -6 dB」的比例基本一致，不重新调六种音效的合成参数。
- 播放器自身的 `volume_db` 只负责淡入淡出（进入 0.8 s / 退出 0.5 s），与总线音量互不干扰。
- 结算降音量（P2）：通关 / 失败 / 重开确认弹窗期间，播放器再压低 8 dB（0.25 s 降、0.4 s 恢复），
  关掉弹窗即复原。作用在播放器而不是总线，滑块读数与总线值不被污染。
  控制器每帧对 `HUD.has_modal()` 做一次 diff 后下发，因此点按钮 / 取消 / 回标题等
  所有关闭路径都能恢复到原音量，不依赖某个回调被正确调用。
  结算弹窗不再倒计时自动跳关——既让玩家自己决定停留多久，也让降音量与结算音效有听的时间。
- `play_music()` 幂等：已在播放时不重启，所以切关 / 重开 / 回标题页音乐连续。

设置持久化仍在 `platform.gd`，沿用单文件纯文本，新增两份音量文件
`user://number-path-music-volume.txt`、`user://number-path-sfx-volume.txt`（缺失 / 非法内容回落 0.65 / 0.8）。
不改 JSON 是为了零迁移：老玩家的三份开关文件原样可读，不存在「迁移一次、失败就丢设置」。

**已知问题（引擎行为，非本仓库逻辑）**：headless 冒烟退出时若 BGM 正在播放，Godot 会打印
`4 ObjectDB instances were leaked at exit` 与 `2 resources still in use`（对象均为 Ogg playback 与 `bgm_main.ogg`）。
实测：停止音乐后等 30 帧再退出无警告，等 2 帧仍会报；提前 `stop()` / `stream = null` / `free()` 播放器都无法同步释放，
说明混音线程需要若干个混音周期才归还 playback。音乐关闭时不出现。进程退出即销毁，无运行时影响；
`--quit-after` 冒烟只以 SCRIPT ERROR 为门槛，不把该警告判为失败。

### 3.5 存档
关卡进度存档已不再参与游戏流程：不解锁、不选关、不保存棋盘与成绩，退出后再次开始必然是原始布局。
`core/save.gd` 的 `parse / serialize / record_result` 作为核心逻辑保留并有回归覆盖，但控制器不再调用。
存档格式不属于棋盘状态机，拆分后 `board.gd` 只关心落子与连线。

### 3.6 平台适配
`scripts/platform.gd` 只剩两件事：设置持久化（三开关 + 两路音量，`user://` 纯文本）与 `Input.vibrate_handheld`，
不再持有任何 `AudioStreamPlayer`——播放全部在 `scripts/audio/audio_manager.gd`。
震动开关关闭时不调用系统 API；桌面端本身不震动。后续导出微信小游戏时只需替换该文件的实现，业务层不用改。

### 3.7 关卡池与后台生成
运行时常驻 **5 张已校验棋盘**，玩一张补一张：

- `scripts/core/level_pool.gd`：池管理。开局从预生成池快速填满 5 张，玩家取走一张立即补一张；
  池子只在**预生成池见底**时才启动后台线程实时生成，生成结果经 `Mutex` 回传主线程入池。
- `scripts/core/generator.gd`：运行时生成器，移植自原 `tools/gen-levels.mjs`：
  随机 Warnsdorff 哈密顿路径 → 按解路相邻度优先挖空 → 每挖一格用「解数计数到 2」验唯一 → 按切比雪夫距离补线索。
  最终唯一性用 `limit=2 + SOLVE_BUDGET` 严格探针完整重证：`count != 1` 或预算耗尽（`exhausted`）一律丢弃，
  失败原因（路径失败 / 挖空过死 / 唯一性未证 / 超预算）逐次记录，全部尝试失败时 `push_warning`。
  挖空顺序为 Fisher-Yates 洗牌 + 4 passes（对齐 Node 版；早期按 `_adj_penalty` 降序退化为行优先，造成上密下疏偏置，2026-12-05 已修复）。
  解数计数含连通性剪枝 `connectedAfter`（同 Node 版口径）。10×10 实测：修复前约 3.66 秒/关，
  补剪枝后中位数约 0.80 秒/关（baseline_003，300 关 0 失败，严格唯一性探针 `limit=2`）。
- `data/levels-pool.json`：离线预生成 165 关（10×10、60 线索），作为开局与短期兜底；
  与 `data/levels.json` 的 24 关合并成 backlog。
- 兜底链：池 → 预生成池 → 静态 24 关随机，任何一层空了都不会卡住玩家。
  「下一关」走静态兜底时会避开刚玩过的那张，避免池被抽空后原地重复（同 id）。

离线工具 `tools/gen-levels.mjs`（零依赖 Node）与 `tools/gen-levels-cpsat.py`（OR-Tools CP-SAT，需 `ortools`）
用于扩池或难关生成；`node tools/gen-levels.mjs --validate data/levels.json` 可校验任意关卡包，
`node tools/difficulty.mjs --relabel <file>` 按统一模型重算 difficulty，默认写 `<file>.difficulty.json` sidecar，
只有显式加 `--apply` 才原地修改（建议先 `--validate` 确认唯一解）。

### 3.8 难度模型
`difficulty`（1-3）只影响三星目标时间（75 / 90 / 110 s，见 `core/rules.gd` 的 `TIER_SECONDS`；
2026-12-05 按 S4 单人实测从 150/240/330 下调）。唯一契约是 `data/difficulty-model.json`：

- `gf`：identity / rot180 / flip_h / flip_v 四个对称变换下 DFS 的 `trial_nodes / 空格数` 中位数，取 `log1p`；
  预算耗尽 marks `censored`，直接落 3 档。
- `logic`：逻辑求解器的 `stuck_ratio = stuck_remaining / n`。
- `score = 0.7 * z(log_gf) + 0.3 * z(stuck_ratio)`；均值/标准差、权重、`tier1_max`/`tier3_min` 全在配置里。
- 阈值由 `tools/calibrate-difficulty.mjs` 用 `baseline_003`（300 关）的 score p33/p67 校准；当前分布 99/102/99。
- 配置里只放**被读取**的字段：`solver` / `normalization` / `weights` / `thresholds`（其余为元数据）。
  配置缺失 / 版本不符时 `evaluate()` 返回空、由调用方兜底，不再用兜底归一化硬算出「人人同档」的假标签。

实现入口：运行时 `scripts/core/difficulty.gd`（内部 `Features` / `Verdict` 具名类型，对外仍输出字典，
便于直接写进关卡 JSON）、离线 `tools/difficulty.mjs`（实现拆在 `tools/lib/{grid,solver,logic,model}.mjs`）、
Python `experiments/logic_solver/difficulty_model.py`、CP-SAT 生成器；`tools/difficulty_golden.json`
固定 Node 特征（含 2 条口径边界样本：紧预算 censored 判定、缺线索 1 时的搜索起点），
`tools/tests/verify_difficulty.gd` 与 `verify_parity.py` 做三方一致性断言。

运行时生成的关卡现在会真实打标（不再是恒为 1），并通过可选 `target_difficulty` 做多候选选择。
`data/levels.json`（1/8/15）与 `data/levels-pool.json`（29/36/100）已于 2026-12-05 按 `difficulty-v1` 原地重标。

**状态：冻结（2026-12-05）**。S4 单人 15 关复核（见 `experiments/playtest/s4-result.md`）显示档位对真人手感无区分度
（ρ = +0.06，p = 0.79），但样本量为 1，既不足以证伪也不能据以调参，故**维持 `difficulty-v1` 原样**，
等多人样本（≥5 人 × 同一批 15 关）再评估是否加「局部歧义」特征或重校准。

冻结范围：`data/difficulty-model.json` 的 `normalization` / `weights` / `thresholds`、
`difficulty.gd` 与 `tools/lib/` 的特征集合与算法、`tools/difficulty_golden.json`、
以及 `data/*.json` 里已落盘的 `difficulty` / `difficulty_score` 标签。这几处要动必须三端同步、
重跑 `verify_difficulty` + `verify_parity`，因此都不属于「顺手优化」的范围。

不冻结：明显实现缺陷（越界、精度、平台差异）、不改变数值的等价重构、性能优化、以及契约测试本身。
判断标准是「同一批关卡重算出的 `difficulty_score` 是否逐位不变」——变了就是模型改动，需走上面的评估流程。

### 3.9 特殊关编号映射
第 5 的倍数关启用特殊规则，**玩法逻辑不变**（内部仍按 1~N 连线，生成器 / 求解器 / 钥匙锁零改动），
只有显示编号做映射 disp = start + (k−1)×step：

- 第 5/15/25… 关：等差数列，相邻显示数字差按 2→3→5 轮换（第 5 关显示 1→3→5→…→199）；
- 第 10/20/30… 关：倍数关，显示编号为 2/3 的倍数（轮换）。

实现集中在 `scripts/core/sequence_rule.gd`（纯函数）；`board_view.gd` 渲染映射值，
报错 / 提示 / 进度条线段 / 信息条文案同步用显示值。调试参数见 §5。

### 3.10 调试参数
`--` 之后传给游戏本体（解析在 `scripts/cli_args.gd`）：`--level N` 指定关卡号（特殊规则按号生效）、`--board N` 指定静态包第 N 关棋盘内容（1 起）、
`--debug` 生命与提示不消耗（报错表现保留）。支持 `--x V` 与 `--x=V` 两种写法，可自由组合，不带参数正常进标题页。

### 3.11 视觉系统 v2（2026-12-05 落地）
完整论证与逐条度量见 `docs/visual-upgrade-plan.md`；这里是实施后的口径，改视觉前先读这七条。

1. **顶区 3 条带、固定 180px**（旧版 7 条带 256px）：标题栏 44（设置 64×44 + 关卡名 34/700 中 + 计时 24 右对齐）
   / 状态栏 40（♥ + `★ 1:50 · 钥匙 0/3 · 锁未开` 短标签）/ 进度 16 + 说明 24。`layout.gd` 的
   `header_bottom = label_y + 26`，与屏高无关。720×900 下 `cell` 由 46 → 55（面积 1.43×），720×1280 仍触上限 64。
   **状态栏窄屏降级**（2026-12-06）：三段分开传给 HUD，放不下时按 `锁状态 → ★ 时间 → 钥匙数` 整段丢弃
   （钥匙数是门禁资源，最后才丢），360/390 宽显示「钥匙 1/3」。禁止整体截成「★ 1:50 · 钥…」。
2. **toast 是浮层，不占位**：不再留 `label_y → header_bottom` 的 82px 槽位。气泡画在 `toast_y = label_y + 16`、
   高 40，出现时进度说明淡出 0.12s；断言「气泡下沿 ≤ `board_top` − 12」。玩法说明不再常驻，第一次进普通关用 toast 报一次。
3. **棋盘绘制顺序**：底板/软阴影 → 连接带 → 圆盘（含已连线盘环）→ 数字 → 冲突/错误装饰 → 选中装饰 → 道具 → 提示环 → 动效。
   圆盘半径 `(s−12)/2`；**连接带**腰宽 `max(4, s×0.32)`；张开角按方向分档：正交 38°、斜向 30°，
   让盘缘半宽对齐（s=64 时正交 11.42px / 斜向 11.45px），避免斜线因盘缘多出 10% 而显得更重。
   两端仍用与圆盘相切的贝塞尔，收口落在盘内 `0.88r` 处、被 2px 深蓝盘环（`LINKED_RIM`）盖住。
   看到的是「一条带子穿过盘环」，而不是旧版「从格子中心拉出的线段被圆盘切断」；带子与盘环同色（`LINE`），接缝没有色阶断层。
   转角不做额外描边：盘体本身就是连接器，两端切点落在同一圆盘上即可读作连续路径。
   曾试过按切点空隙补同色盘缘弧，但实测会被读成「额外连线」（1/4/5 等 45° 转角尤甚），且压在盘上会遮数字（10/12/15），故已撤回。
   六条断言固定这条契约：原四条（不逼近格心 ≥0.85r、中段半宽 == `line_width/2`、最宽 ≤ 0.75r、
   收口角点 ≤ `r + 半个环宽`）+ 盘缘半宽正交/斜向差 ≤0.5px + 可见墨量比 ≤3.5（盘间隙物理差 3.2×）。
4. **选中不再换底色**：`highlight` 只加「外圈 2.5px `PRIMARY_BG` + 12% 淡黄叠层」，蓝盘保留——旧版会把当前节点从蓝变黄，路径视觉断裂。
   错误格也不再满填充硬红（`ERROR_BG` 收窄为只用于「-1」飘字与爱心打叉），改 `CONFLICT_BG` 底 + 3px 硬红环 + 0.18s 抖动。
5. **色彩只动 6 个 + 拆 1 个**：`TEXT_MUTED #8A7B60`、`CELL_BORDER #CDBE9F`、`PLAYER_TEXT`/`LINE #1758C8`、
   `CONFLICT_TEXT #9C3226`、`BAR_FILL` 拆 `BAR_FILLED #C6B084` / `BAR_LINKED #1758C8`。蓝 = 玩家路径（数字/连线/进度条已连线层），
   金 = 线索与主操作，红 = 刚发生的问题。字重两档（`font(weight)`）：线索 700 / 玩家 400，灰度下也能分开。
6. **宽屏居中 + 零新增位图**：`layout.gd` 新增 `x = (visible_w − w)/2`，`backdrop` 铺满全宽、面板与 HUD 按 `x` 偏移；
   标题页品牌图形（5 节点折线 + 10×10 点阵）全部代码绘制，遵守既有「白色蒙版 + modulate」的资源契约。
7. **设置面板几何全由行宽推导**（2026-12-06）：`_panel_w = min(620, w−40)`、`_row_w = panel_w−100`；
   滑块先给百分比占位（`VOL_PCT_W=44` + `VOL_PCT_GAP=24`），轨道拿剩下的（`VOL_TRACK_GAP=12`、下限 40）。
   旧版 `maxf(80, row_w−180)` 在 `w<400` 时会把轨道推进百分比区（360 宽重叠 36px），
   且百分比宽度写死 56 放不进窄屏。断言：轨道右沿 +4 ≤ 百分比左沿、两条轨道等宽、百分比不越行右边界。

危险操作统一降权重：设置面板的「退出关卡」是灰底红字次级按钮，重开确认里「取消」才是金按钮；
底栏收成 撤销 / 提示 两枚 220×68（重开只留在设置面板）。回归入口 `tools/tests/verify_visual.gd`（627 项）。

### 3.12 响应式边界（2026-12-06 定档）

**支持范围：最小 360×640，内容区宽度封顶 720。** 桌面端在 `_ready()` 里设
`window.min_size = (Layout.MIN_W, Layout.MIN_H)`（仅非 mobile、非 headless）；移动端由系统窗口管理。

布局是**单列竖屏**：内容区 `w = min(visible_w, 720)`，宽屏两侧由 backdrop 补底色、UI 居中；
`cell` 由 `min(宽度档, 高度档, 64)` 决定，所以同一个宽度在不同高度下可能给出不同格子。

| 分辨率 | 内容宽 | `cell` | 上下留白（各） | 侧留白（各） | 说明 |
|---|---|---|---|---|---|
| 360×640 | 360 | **29** | 29 | 0 | 高度档是瓶颈，最小支持尺寸 |
| 360×800 | 360 | 31 | 99 | 0 | 宽度档成为瓶颈 |
| 390×844 | 390 | 34 | 106 | 0 | |
| 414×896 | 414 | 36 | 122 | 0 | |
| 720×900 | 720 | 55 | 29 | 0 | 设计基准分辨率 |
| 720×1280 | 720 | 64 | 174 | 0 | 触 `cell` 上限 |
| 720×2340 | 720 | 64 | 704 | 0 | 超长屏，留白最大 |
| 900×1600 | 720 | 64 | 334 | 90 | 内容区封顶 |
| 1280×720 | 720 | **37** | 29 | 280 | 横屏，高度档是瓶颈 |
| 1600×900 | 720 | 55 | 29 | 440 | |

**已知限制（不是缺陷，是有意取舍）**

1. **大屏留白**：`DESIGN_W=720` + `cell≤64` 是 v2 硬约束。900×1600 上下各空 334px、720×2340 各空 704px、
   1280×720 两侧各空 280px。要填满需把内容区放宽到 840+，会连带改字号阶梯、顶区几何与全部布局断言，
   收益（少一点留白）与风险不成比例，故不做。
2. **不承诺 44px 触控**：10 列 × 44px = 440 内容宽 → 窗口至少 488。360 宽只能给 29–31px。
   本作核心操作是**按住拖动**而非离散点击，29px 在 360 宽真机上约 8.1mm，误触代价由「错误扣心」承担。
   与其加一条永远不可能通过的断言，不如把边界写清楚。
3. **不做横屏专用布局**：1280×720 实测不裁切、不重叠，只是两侧留白（见上表）。

**窄屏降级规则**（都由真实可用宽度推导，不用写死的下限）

| 元素 | 规则 | 断言 |
|---|---|---|
| 状态栏三段 | 放不下时按 `锁状态 → ★ 时间 → 钥匙数` 整段丢弃，禁止整体截成 `钥匙 …` | 4 档宽度无省略号、必含「钥匙」 |
| 设置面板滑块 | 百分比先占位（44 宽 + 24 右距），轨道拿剩余（12 净空、下限 40） | 轨道与百分比不重叠、两轨等宽 |

窄屏组断言在 `verify_visual.gd` 的 `_verify_narrow()`（`NARROW_WIDTHS = [360, 390, 720, 900]`），
另含最小支持尺寸自证：360×640 下 `cell ≥ Layout.MIN_CELL(29)`、棋盘不越界、360×800 回到 31。

### 3.13 首关引导与产品化资产（2026-12-06，v2.1 P2）

**引导**：第 1 关第一次进入弹 3 步（按住拖动 → 轻点擦除 → 钥匙与锁），每步只说一件事，文案对照
`board.gd` 的真实行为写（顺序连线 / 轻点擦除 / 集齐钥匙开锁）。「开始」与「跳过」都收尾，
看完或跳过都在 `Platform` 落 `user://number-path-tutorial-seen.txt`，之后不再出现。
触发条件是 `level_no == 1 && !tutorial_seen && !_skip_tutorial`；`--notut`（截图与回归）与
`capture.gd --tut=N`（拍样张）可绕过。模态复用 `overlay.gd` 的第四种 kind，
HUD 的 `handle_pointer` 末尾 `return blocks_board()` 天然吞掉引导期间的棋盘点击。

**品牌资产**：`icon.svg` 是 512×512 矢量母版，`tools/gen_icon.gd` 生成 `icon.ico`
（16/32/48/64/128/256，手工拼 ICO 容器后回读逐条解码自校验）、`assets/brand/splash.png`
与小尺寸预览；改图形只改 SVG，不手改产物。`project.godot` 的 `boot_splash/bg_color` 必须等于
`NPTheme.CANVAS`，否则进第一帧前会闪一下别的颜色；引擎不接受 SVG 作启动画面，所以产物是 PNG。

**导出**：`export_presets.cfg` 有 Windows Desktop / Android 两套，均排除
`docs/ experiments/ tools/ .workbuddy/`，产物落 `build/`（已忽略）。`--export-pack` 已实测可用
（Windows pck 2.75 MB，只含运行时资源）；完整 exe/apk 需装导出模板，Android 还需 SDK/JDK
与 debug/release 密钥库。命令见 README「构建与导出」。

---

## 4. 已实现功能（与原作对齐）

| 功能 | 状态 |
|---|---|
| 八方向单调递增落子、手动连线、多段线中间态 | 已实现 |
| 终局必须是唯一一条 `1-100` 路径（两段各满不算通关） | 已实现 |
| 3 颗爱心容错、错误格标红、错误立即断笔 | 已实现 |
| 3 钥匙 + 1 锁，钥匙永久持有，撞锁只提示不扣心 | 已实现 |
| 每关 3 次提示、锁挡路先引导拿钥匙 | 已实现 |
| 计时、星级评定（本局有效，不跨局保存最佳成绩） | 已实现 |
| 撤销（整笔语义）、擦除、重开二次确认 | 已实现 |
| 标题页「第 xxx 关」开始按钮、内容随机关卡、退出回标题 | 已实现 |
| 关卡号顺序递增（下一关 +1），与随机内容解耦 | 已实现 |
| 5 张棋盘池：玩一张销毁一张，后台生成并校验补位 | 已实现（预生成 165 关兜底） |
| 通关结算（停留在弹窗等玩家选择，不自动跳关，内容随机） | 已实现 |
| 双指标进度条（已填浅金 / 已连线满金 + 分隔线） | 已实现 |
| 暖纸桌游色板、长屏上下信息条、提示气泡 | 已实现 |
| 落子 / 连线 / 钥匙 / 错误 / 通关粒子动效 | 已实现 |
| 首关三步引导（可跳过，只出现一次） | 已实现 |
| 应用图标 / 启动画面 / Windows + Android 导出预设 | 已实现（完整出包待装模板，见 §3.13） |
| 音乐 / 音效 / 震动三个开关 + 音乐、音效两条音量滑块 + 重新开始 / 退出关卡 | 已实现 |
| 特殊关：第 5 的倍数关等差 / 倍数显示映射，逻辑层零改动 | 已实现 |
| `--level` / `--board` / `--debug` 调试参数 | 已实现 |
| 统一难度模型（对称平均 gf + 逻辑特征 + 配置阈值） | 已实现（运行时真实打标；Node/Python 一致性回归） |

**与原作的差异**：
- 取消固定关卡与选关：每次开始随机抽一关内容，不保存进度、不保存棋盘；关卡号只是局数计数，顺序递增。
- 不再用 `EmbeddedIcons.ts` 的 base64 内嵌图片；Godot 原生导入 PNG，更可靠。
- 微信小游戏导出尚未配置；`platform.gd` 目前是桌面实现 + 移动端震动分支。
  Windows Desktop / Android 预设已在 `export_presets.cfg`（见 §3.13），完整出包仍需本机模板与密钥库。
- 原作的 Web 9:16 letterbox 构建模板、CI 关卡校验 workflow 未移植（关卡数据已在 headless 回归中全量校验）。

---

## 5. 验证

```bash
# 核心逻辑回归 + 关卡数据校验 + 主场景加载冒烟（3525 项断言；另有独立的 --quit-after 120）
"E:/Apps/Godot_v4.7.2/Godot.console.exe" \
  --headless --path "E:/app/games/digital-path" \
  --script res://tools/tests/verify_core.gd

# 视觉回归：色板 / WCAG 对比度 / 绘制矩形==命中矩形 / 布局不互压 / 弹窗边界 / 动效不泄漏 / 字号整盘统一且不越盘 / 连接带接缝 / 窄屏降级 / 最小尺寸 / 引导与品牌资产（627 项）
"E:/Apps/Godot_v4.7.2/Godot.console.exe" \
  --headless --path "E:/app/games/digital-path" \
  --script res://tools/tests/verify_visual.gd

# 音频资源 / 双总线 / 音量映射 / duck（24 项断言，无需音频设备）
"E:/Apps/Godot_v4.7.2/Godot.console.exe" \
  --headless --path "E:/app/games/digital-path" \
  --script res://tools/tests/verify_audio.gd

# 主场景运行 120 帧后退出；-- 后可带调试参数（如 -- --level=10 --board=2 --debug）
"E:/Apps/Godot_v4.7.2/Godot.console.exe" \
  --headless --path "E:/app/games/digital-path" --quit-after 120

# 生成分布 / 位置 Jaccard / gf / 剪枝有效性（11 项断言，60 关约 40–90 秒，随机器波动）
"E:/Apps/Godot_v4.7.2/Godot.console.exe" \
  --headless --path "E:/app/games/digital-path" \
  --script res://tools/tests/verify_generation_distribution.gd -- --count 60

# 难度三方一致：GDScript 对 golden，Python 再复算一遍
"E:/Apps/Godot_v4.7.2/Godot.console.exe" \
  --headless --path "E:/app/games/digital-path" \
  --script res://tools/tests/verify_difficulty.gd
python experiments/logic_solver/verify_parity.py
```

回归覆盖：24 关按标准解完整重放（落子 / 合并边）、整笔撤销、不变量、99 条边与唯一 `1-100` 段、
道具派生约束、四种拒绝原因、多段线 / 擦除 / 手动连线去重、提示规则、星级边界、存档非法输入、
竖屏与长屏布局、特殊关编号映射与参数轮换、坏数据校验拦截（非整数 / 路径断裂 / 钥匙锁序）、
165 关预生成池逐关完整解重放、池连续 100 张取牌压测、生成器产出合法性（含求解统计字段）、
特殊关×钥匙锁×撤销×提示组合、调试参数解析与 `--debug` 行为、
弹窗互斥与按钮回调（含停留不自动跳关、弹窗期间音乐压低）、
具名类型契约（邻接表边界、统计字段键集、特征与分档派生）。

离线关卡包校验：

```bash
node tools/gen-levels.mjs --validate data/levels.json        # 唯一解 + 可完成性 + 严格整数
node tools/stats-levels.mjs --seeds 10 --per 8               # 多种子生成统计报告
```

---

## 6. 待办

- [ ] 微信小游戏 / 抖音小游戏导出适配（`platform.gd` 替换实现 + 平台 UI 差异）。
- [ ] 小游戏首包体积测量（等小游戏导出可用后执行；Windows `--export-pack` 已测得 pck 2.75 MB，见 §3.13）。
- [ ] 真机试玩：确认特殊关数字显示与规则文案的实机观感；用多人样本复核三档目标时间（当前 75/90/110s 只基于单人 15 关，且该样本最慢 76s、仍未触发降星）。
- [ ] 更换基线或棋盘尺寸后，重跑 `node tools/calibrate-difficulty.mjs` 并重新生成 `tools/difficulty_golden.json`；
      当前归一化只覆盖 10×10、60 线索分布。
- [ ] `levels.json` / `levels-pool.json` 已于 2026-12-05 用 `difficulty-v1` 原地重标（static 1/8/15、pool 29/36/100）；
      但模型阈值取自 GDScript 新基线，这两份 data 出自 Node 旧生成器，档3 占比偏高属跨生成器分布偏移，
      待玩家体感数据验证后再决定是否重新校准或改用新生成器产出的关卡池。
- [ ] P1 逻辑求解器判据 ρ ≤ −0.3 未达（实测 0.0534）：逻辑可解与 DFS 搜索节点在本数据集近似正交，
      因此 `stuck_ratio` 只作为 0.3 权重的次要特征，不再单独承担难度判据；最终仍应以玩家数据校准。
      详见 `experiments/reports/archive/p1-p2-report.md`。
