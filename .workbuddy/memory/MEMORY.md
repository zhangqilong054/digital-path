# digital-path 长期记忆

## 项目
Godot 4.7.2 数字连线解谜（1~100 顺序连线，10×10）。全 GDScript，纯逻辑 core + 自绘 UI（无场景节点树）。
分层约束：`app(game_controller) → ui → core`，core 不反向依赖；`core/rules.gd` 是玩法常量的唯一来源。

## 硬约束（会踩到的）
- **难度评价器已冻结（2026-12-05）**：`difficulty-v1` 的特征、权重、归一化、阈值、`difficulty_golden.json`、
  `data/*.json` 里已落盘的 `difficulty` 标签都不动。依据是 S4 单人 15 关 ρ=+0.06、但 n=1 不足以调参。
  只有「重算 score 逐位不变」的等价重构、纯 bug 修复、性能优化可以做。详见 `docs/design.md` §3.8。
  重启条件：拿到 ≥5 人 × 同一批 15 关数据。
- **连接带契约**（2026-12-06 更新，`board_view.gd`）：带子从 `0.88r` 起画、腰宽 `max(4, s×0.32)`，
  张开角按方向分档：正交 38°、斜向 30°（小格子会自动抬到 `asin(half/r)+1°`，避免中点被夹细）；
  接缝被 2px 深蓝盘环（`LINKED_RIM`）盖住 —— **带子与环同色 `LINE`，缺一就会出现
  「线段从格子中心伸出、被圆盘切断」的怪异观感**。转角不补额外盘缘弧（试过，会被读成额外连线，
  压盘上还会遮数字 10/12/15），盘体本身就是连接器。六条断言在 `verify_visual._verify_edge_links`（461 项）。
- **关卡数据两份，不要合并**：`data/levels.json`（精挑 24，人工维护）+ `data/levels-pool.json`（预生成池 165）。
- **三星目标时间** `TIER_SECONDS = {1: 75, 2: 90, 3: 110}`（2026-12-05 从 150/240/330 下调，2★ 上限 = 目标×1.6）。
- 三方一致性契约：GDScript `core/difficulty.gd` ↔ Node `tools/lib/*.mjs` ↔ Python `experiments/logic_solver/`，
  由 `tools/difficulty_golden.json` 固定，改任一端必须三端同步。
- **音频分层（2026-12-05 起）**：`scripts/audio/audio_manager.gd` 管播放（BGM 资源 + 音效合成 + Music/SFX 双总线 +
  音量/淡入淡出），`platform.gd` 只管网关设置持久化与震动，两者不互相依赖，由 controller 推入。
  BGM 是 `assets/audio/music/bgm_main.ogg`（170.5 s，180 s 原曲尾部 8 s 渐弱已用 4 s acrossfade 补回开头，loop 烙进素材）。
  总线音量 −4 dB 余量；默认 0.65 / 0.8 时音乐与音效相差约 5.8 dB ≈ 改造前的 −6 dB 偏移。
  **P2 结算降音量**：弹窗（通关/失败/重开确认）期间播放器 −8 dB（0.25 s 降 / 0.4 s 恢复），
  作用在播放器 volume_db 而非总线；controller 每帧 diff `HUD.has_modal()` 下发，覆盖所有关闭路径。
  **结算弹窗不再自动跳关**（2026-12-05 起）：删了 `_modal_left`/`_modal_tick`，等玩家自己点「下一关」。

## 回归基线（改完必跑）
```
GODOT="/e/Apps/Godot_v4.7.2/Godot.console.exe"
"$GODOT" --headless --path . --script res://tools/tests/verify_core.gd            # 3525 断言 / 0
"$GODOT" --headless --path . --script res://tools/tests/verify_visual.gd          # 461 / 0（视觉/触控/对比度/连线几何）
"$GODOT" --headless --path . --script res://tools/tests/verify_audio.gd           # 24 / 0
"$GODOT" --headless --path . --script res://tools/tests/verify_difficulty.gd      # 149 / 0
"$GODOT" --headless --path . --script res://tools/tests/verify_generation_distribution.gd -- --count 20  # 11 / 0
python experiments/logic_solver/verify_parity.py                                  # 6 关 + 2 边界 / 0
"$GODOT" --headless --path . --quit-after 120                                     # 0 SCRIPT ERROR
```

## 已知坑
- `_level_no` 在 controller 是只读 getter，测试要直写必须走 setter 转发 `_session.level_no`。
- HUD 的 `_rebuild_buttons` 在标题页分支提前 return，弹窗相关测试必须先 `show_game()`。
- 弹窗状态是单份 `_modal` + `_modal_data` + `_modal_cb`（三类互斥），新增弹窗 = 在 `ui/overlay.gd` 加一个 kind。
- `experiments/playtest/` 放了 `.gdignore`，否则 Godot 会把试玩 CSV 当翻译表导入、生成一堆 `*.translation`。
- 游戏内关卡号是随机的，无法按「第 N 关」复现；用 `--board N` 定位静态包第 N 关内容。
- Windows PowerShell 调用带引号的 exe 必须加 `&`，`--` 之后的参数才透传到游戏。
- 推 GitHub 直连不通，需 `-c http.proxy=http://127.0.0.1:7890 -c https.proxy=http://127.0.0.1:7890`。
  推送回执里「被安全策略拦截」是执行器误报，以 git 输出 + `ls-remote` 为准。
- headless 退出时若 BGM 在播，引擎报 `4 ObjectDB leaked` + `2 resources still in use`（Ogg playback）。停止后等 ≥30 帧再退即无警告；
  stop/null/free 播放器都清不掉 = 混音线程延迟归还，非仓库 bug。冒烟只以 SCRIPT ERROR 为门槛。
- HUD 设置面板行距 96、滑块 32 高：滑块命中矩形与开关行不能重叠（已有排版断言），改几何要同步改 `_settings_metrics`。

## 文档地图
`README.md`（入口/运行/测试）｜`docs/design.md`（设计规范，§3.8 难度模型含冻结说明）｜
`experiments/reports/README.md`（实验报告索引）｜`experiments/playtest/s4-result.md`（S4 结论）｜
`experiments/playtest/s4-playtest-sheet.html`（试玩记录工具，`--board N`）。
