# digital-path 设计文档

> `games/digital-path` 是原 `games/number-path`（Cocos Creator 3.8 + TypeScript）的 **Godot 4.7.2 + GDScript** 移植版。
> 玩法、关卡数据、判定规则与原作一致：Hidato 变体，10×10 棋盘，八方向相邻，从 1 连到 100。
> 原 Cocos 工程已于 2026-12-04 清理删除，本文是自足的现行设计文档；下方文件映射表仅作历史溯源。

---

## 1. 环境

| 项 | 值 |
|---|---|
| 引擎 | Godot **4.7.2.stable.official.ed1daf0bf** |
| 安装目录 | `E:\Apps\Godot_v4.7.2`（`Godot_v4.7.2-stable_win64_console.exe` 用于命令行验证） |
| 工程目录 | `E:\app\games\digital-path` |
| 主场景 | `res://scenes/main.tscn`（根节点挂 `scripts/game_controller.gd`） |
| 设计分辨率 | 默认 720×900（桌面编辑器可完整显示底部操作栏），`canvas_items` + `expand`，GL Compatibility；长屏手机仍会按 `expand` 扩展高度 |

打开工程后直接按 F5 即可运行；场景里只有 `Main` 一个节点，背景 / 棋盘 / HUD / 音频播放器全部代码生成。

---

## 2. 文件映射

| number-path（Cocos） | digital-path（Godot） | 说明 |
|---|---|---|
| `assets/scripts/core/board.ts` | `scripts/core/board.gd` | 落子状态机、边、连线段、钥匙锁、提示、星级、存档、冲突检测 |
| `assets/scripts/core/levels.ts` | `scripts/core/levels.gd` | 关卡包结构校验 |
| `tools/gen-levels.mjs` | `tools/gen-levels.mjs` | 离线关卡生成器（从回收站恢复），扩池用 |
| `tools/gen-levels-cpsat.py` | `tools/gen-levels-cpsat.py` | CP-SAT 生成器（需 ortools），生成低线索难关 |
| — | `scripts/core/generator.gd` | 运行时生成器（移植 mjs 算法），后台线程用 |
| — | `scripts/core/level_pool.gd` | 5 张棋盘池：取一张补一张，后台生成兜底 |
| — | `data/levels-pool.json` | 离线预生成 165 关兜底池 |
| `assets/scripts/core/layout.ts` | `scripts/core/layout.gd` | 竖屏布局纯函数（改为 Godot 坐标系） |
| `assets/scripts/ui/BoardView.ts` | `scripts/ui/board_view.gd` | `Control._draw()` 绘制棋盘 / 连线 / 数字 / 图标 / 动效 |
| `assets/scripts/ui/Hud.ts` | `scripts/ui/hud.gd` | 全绘制标题页 / HUD + 指针命中测试 + 设置面板与三类弹窗 |
| `assets/scripts/ui/EmbeddedIcons.ts` | 已移除 | Godot 直接导入 PNG，不再需要 base64 内嵌与矢量兜底 |
| `assets/scripts/game/GameController.ts` | `scripts/game_controller.gd` | 输入状态机 + 关卡调度 |
| `assets/scripts/platform/*` | `scripts/platform.gd` | 单文件适配层：存档 / 音乐 / 音效 / 震动 + 三项设置持久化 |
| `assets/resources/data/levels.json` | `data/levels.json` | 原样复制，24 关，未改数据 |
| `assets/resources/textures/*.png` | `assets/textures/*.png` | 原样复制，Godot 自动导入 |

新增 `scripts/ui/theme.gd`（暖纸色板 / 中文字体 / 圆角与居中文字辅助）、`scripts/ui/backdrop.gd`（背景）、
`tools/verify_core.gd`（headless 回归）。

---

## 3. 关键移植决策

### 3.1 坐标系翻转
Cocos 以画布中心为原点、y 向上；Godot `Control` 以左上角为原点、y 向下。
`layout.gd` 按 `godot_y = visible_h / 2 - cocos_y` 重算，其余数学完全一致：
基准屏 720×1280 下 `top_y=50`、`header_bottom=256`、`footer_top=1168`、`cell=64`、`board_y=712`；
项目默认 720×900 预览下 `footer_top=788`、`cell=46`、`board_y=522`，棋盘上下各留 36px 给统计条 / 操作提示，两者不再压住首末行。

### 3.2 渲染与输入
- 棋盘、连线、数字、道具、提示圆环、临时动效全部在 `BoardView._draw()` 中按顺序绘制，层级即调用顺序。
- HUD 同样自绘，并把按钮 / 设置开关行矩形登记在 `_btns`，由控制器统一转发指针事件：
  `Hud.handle_pointer()` 返回 `true` 表示 UI 已消费，棋盘不再处理；弹窗打开时遮罩吞掉全部点击。
- 启动进入标题页，只有一个「第 xxx 关」开始按钮和「设置」入口；关卡号从 1 起顺序递增（通关「下一关」+1），关卡内容仍随机抽取且与号无关；点击开始/退出/重开都不改关卡号，每次都是原始线索棋盘。
- 游戏内左上角「设置」打开面板：音乐 / 音效 / 震动三个开关 + 重新开始 / 退出关卡；退出关卡回标题页，关卡号保持不变，不会重新随机抽取。
  标题页的设置只显示三个开关，不显示游戏功能键。已移除选关、关卡解锁与固定进度。
- 所有 `Control` 都是 `MOUSE_FILTER_IGNORE`，输入统一走 `GameController._unhandled_input()`，
  同时支持鼠标与触摸屏事件（含拖拽）。

### 3.3 中文文字
`theme.gd` 用 `SystemFont` 按名称回退（微软雅黑 → Noto Sans CJK SC → 苹方 → sans-serif），
避免 Godot 内置字体缺中文字形导致方块。

### 3.4 音频
Web 版用 WebAudio 振荡器合成 6 种短音；Godot 版改为运行时生成 `AudioStreamWAV` PCM（22.05 kHz / 16 bit / 单声道），
包络与频率包一致，仍不引入任何音频资源。背景音乐是 7.4 秒 C 大调分解和弦循环，同样在运行时合成。
三个开关分别持久化到 `user://number-path-music-on.txt`、`user://number-path-sound-muted.txt`、
`user://number-path-vibration-on.txt`，由 `platform.gd` 统一读写。

### 3.5 存档
关卡进度存档已不再参与游戏流程：不解锁、不选关、不保存棋盘与成绩，退出后再次开始必然是原始布局。
`board.gd` 的 `parseSave / recordResult / serializeSave` 作为核心逻辑保留并有回归覆盖，但控制器不再调用。

### 3.6 平台适配
`scripts/platform.gd` 是唯一接触文件存储、音频播放器与 `Input.vibrate_handheld` 的地方。
震动开关关闭时不调用系统 API；桌面端本身不震动。后续导出微信小游戏时只需替换该文件的实现，业务层不用改。

### 3.7 关卡池与后台生成
运行时常驻 **5 张已校验棋盘**，玩一张补一张：

- `scripts/core/level_pool.gd`：池管理。开局从预生成池快速填满 5 张，玩家取走一张立即补一张；
  池子只在**预生成池见底**时才启动后台线程实时生成，生成结果经 `Mutex` 回传主线程入池。
- `scripts/core/generator.gd`：运行时时生成器，移植自原 `tools/gen-levels.mjs`：
  随机 Warnsdorff 哈密顿路径 → 按解路相邻度优先挖空 → 每挖一格用「解数计数到 2」验唯一 → 按切比雪夫距离补线索。
  10×10 实测平均 1.5 秒/关，3/3 成功，全部唯一解。
- `data/levels-pool.json`：离线预生成 165 关（10×10、60 线索），作为开局与短期兜底；
  与 `data/levels.json` 的 24 关合并成 backlog。
- 兜底链：池 → 预生成池 → 静态 24 关随机，任何一层空了都不会卡住玩家。

离线工具 `tools/gen-levels.mjs`（零依赖 Node）与 `tools/gen-levels-cpsat.py`（OR-Tools CP-SAT，需 `ortools`）
从原 number-path 工程恢复，用于扩池或难关生成；`node tools/gen-levels.mjs --validate data/levels.json` 可校验任意关卡包。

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
| 通关结算（3 秒后自动进入下一关，内容随机） | 已实现 |
| 双指标进度条（已填浅金 / 已连线满金 + 分隔线） | 已实现 |
| 暖纸桌游色板、长屏上下信息条、提示气泡 | 已实现 |
| 落子 / 连线 / 钥匙 / 错误 / 通关粒子动效 | 已实现 |
| 音乐 / 音效 / 震动三个开关 + 重新开始 / 退出关卡 | 已实现（桌面 PCM） |

**与原作的差异**：
- 取消固定关卡与选关：每次开始随机抽一关内容，不保存进度、不保存棋盘；关卡号只是局数计数，顺序递增。
- 不再用 `EmbeddedIcons.ts` 的 base64 内嵌图片；Godot 原生导入 PNG，更可靠。
- 微信小游戏导出尚未配置；`platform.gd` 目前是桌面实现 + 移动端震动分支。
- 原作的 Web 9:16 letterbox 构建模板、CI 关卡校验 workflow 未移植（关卡数据已在 headless 回归中全量校验）。

---

## 5. 验证

```bash
# 核心逻辑回归 + 关卡数据校验 + 主场景冒烟（3094 项断言）
"E:/Apps/Godot_v4.7.2/Godot_v4.7.2-stable_win64_console.exe" \
  --headless --path "E:/app/games/digital-path" \
  --script res://tools/verify_core.gd

# 主场景运行 90 帧，确认无运行时报错
"E:/Apps/Godot_v4.7.2/Godot_v4.7.2-stable_win64_console.exe" \
  --headless --path "E:/app/games/digital-path" --quit-after 90
```

回归覆盖：24 关按标准解完整重放（落子 / 合并边）、整笔撤销、不变量、99 条边与唯一 `1-100` 段、
道具派生约束、四种拒绝原因、多段线 / 擦除 / 手动连线去重、提示规则、星级边界、存档非法输入与最佳成绩合并、
竖屏与长屏布局，以及主场景自动进入已解锁关卡。

---

## 6. 待办

- [ ] 在 Godot 编辑器中打开工程，人工确认中文字体与图标显示（headless 无法验证像素）。
- [ ] 微信小游戏 / 抖音小游戏导出适配（`platform.gd` 替换实现 + 平台 UI 差异）。
- [ ] 首包体积测量并回填工作区 `AGENTS.md` 的资源预算表。
- [ ] 真机试玩三档线索数是否对应 60~120 秒目标时长。
