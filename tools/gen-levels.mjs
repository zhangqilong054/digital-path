#!/usr/bin/env node
/**
 * number-path 关卡生成器（离线 / 零依赖 / 不联网）
 *
 * 用法
 *   node tools/gen-levels.mjs
 *   node tools/gen-levels.mjs --count 30 --seed 7 --easy 20 --medium 16 --hard 13
 *   node tools/gen-levels.mjs --validate assets/resources/data/levels.json
 *
 * 产出（默认 assets/resources/data/levels.json）
 *   { "version": 1, "grid": { "w": 6, "h": 6 },
 *     "levels": [ { "id", "difficulty", "clues": [N], "solution": [N] } ] }
 *   格子索引 c = y * w + x（行主序）；clues[c] / solution[c] 都以 c 为下标。
 *
 * 算法
 *   1) 随机 Warnsdorff 启发式 DFS 生成一条八方向哈密顿路径
 *   2) 沿路径赋号 1..N
 *   3) 随机顺序挖空：每挖一个跑「解数计数到 2 即停」，仍唯一才保留
 *      → 局部极小线索集（保证有解且唯一）
 *   4) 按目标线索密度「加回」线索：优先补离现有线索最远的格子，
 *      得到指定难度、且空间分布较均匀的题面（加线索不会破坏唯一性）
 *
 * 硬规则：**数字 1 必须是线索**。
 *   输入规则是单调递增（只能从已有数字往 a+1 方向延伸），而 1 没有前驱，
 *   所以 1 若为空格则玩家永远无法落子 → 唯一性再好的题也不可完成。
 *
 * 不变量（与 docs/design.md 一致）
 *   ① 每格至多一个数 ② 每个数至多出现一次 ③ 已放置的 k 与 k+1 必须八方向相邻
 *   三者成立且数字填满 ⇒ 自动构成覆盖全盘的单条路径，无需额外连通性检查。
 */

import { mkdirSync, writeFileSync, readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import {
  buildGrid, chebOf, countSolutions,
  loadModel, evaluateLevel, relabelFile,
} from './difficulty.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const DEFAULT_OUT = resolve(HERE, '../assets/resources/data/levels.json');

/* ------------------------------------------------------------------ 随机数 */

function mulberry32(seed) {
  let a = seed >>> 0;
  return function rng() {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function shuffle(arr, rng) {
  for (let i = arr.length - 1; i > 0; i--) {
    const j = (rng() * (i + 1)) | 0;
    const t = arr[i];
    arr[i] = arr[j];
    arr[j] = t;
  }
  return arr;
}

/* 网格与求解内核统一由 tools/difficulty.mjs 提供（buildGrid / chebOf / countSolutions）。 */

/* ------------------------------------------------------- 1) 随机哈密顿路径 */

function randomPath(grid, rng, nodeBudget = 400000) {
  const { N, nb } = grid;
  const vis = new Uint8Array(N);
  const path = new Int32Array(N);
  let budget = nodeBudget;

  function deg(c) {
    let d = 0;
    for (const t of nb[c]) if (vis[t] === 0) d++;
    return d;
  }

  function dfs(dep, cur) {
    if (dep === N) return true;
    const cands = [];
    for (const t of nb[cur]) {
      if (vis[t] === 0) cands.push({ c: t, k: deg(t), r: rng() });
    }
    // Warnsdorff：优先走"出口最少"的格子
    cands.sort((a, b) => a.k - b.k || a.r - b.r);
    for (const { c } of cands) {
      if (--budget < 0) return false;
      vis[c] = 1;
      path[dep] = c;
      if (dfs(dep + 1, c)) return true;
      vis[c] = 0;
    }
    return false;
  }

  const start = (rng() * N) | 0;
  vis[start] = 1;
  path[0] = start;
  return dfs(1, start) ? Array.from(path) : null;
}

/* 求解内核统一由 tools/difficulty.mjs 提供，避免三份实现漂移。 */

/* --------------------------------------------------------------- 3) 挖空 */

function carve(grid, path, rng, floor) {
  const { N } = grid;
  const clueAt = new Int32Array(N);
  for (let k = 1; k <= N; k++) clueAt[path[k - 1]] = k;

  const keep = path[0]; // 数字 1 所在格：永不挖掉（输入规则决定了它必须是线索）
  const order = [];
  for (let c = 0; c < N; c++) order.push(c);
  shuffle(order, rng);

  let count = N;
  for (let pass = 0; pass < 4; pass++) {
    let changed = false;
    for (const c of order) {
      if (count <= floor) return clueAt;
      if (c === keep) continue;
      const saved = clueAt[c];
      if (saved === 0) continue;
      clueAt[c] = 0;
      const r = countSolutions(grid, clueAt, 2, 120000);
      if (r.count === 1 && !r.hitBudget) {
        count--;
        changed = true;
      } else {
        clueAt[c] = saved;
      }
    }
    if (!changed) break;
  }
  return clueAt;
}

/* ------------------------------------------------- 4) 按目标密度加回线索 */

/**
 * 从极小线索集加回到 target 条线索。
 * 每次挑「离最近线索最远」的格子补，让线索分布更均匀（聚在一起的线索更虐）。
 * 加线索只会缩小解集，唯一性不受影响。
 */
function densify(grid, path, clueAt, target, rng) {
  const { N } = grid;
  const pos = new Int32Array(N);
  for (let k = 1; k <= N; k++) pos[path[k - 1]] = k;

  let count = 0;
  for (let c = 0; c < N; c++) if (clueAt[c]) count++;

  while (count < target) {
    let best = -1;
    let bestScore = -1;
    for (let c = 0; c < N; c++) {
      if (clueAt[c]) continue;
      let dmin = Infinity;
      for (let x = 0; x < N; x++) {
        if (!clueAt[x]) continue;
        const d = chebOf(grid, c, x);
        if (d < dmin) dmin = d;
      }
      const score = dmin + rng() * 0.5;
      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }
    if (best < 0) break;
    clueAt[best] = pos[best];
    count++;
  }
  return clueAt;
}

/* ------------------------------------------------------------------ 展示 */

function renderAscii(grid, clueAt) {
  const { w, h, N } = grid;
  const cells = [];
  let width = 1;
  for (let c = 0; c < N; c++) {
    const v = clueAt[c];
    cells.push(v ? String(v) : '.');
    if (v) width = Math.max(width, String(v).length);
  }
  const lines = [];
  for (let y = 0; y < h; y++) {
    const row = [];
    for (let x = 0; x < w; x++) row.push(cells[y * w + x].padStart(width, ' '));
    lines.push('  ' + row.join(' '));
  }
  return lines.join('\n');
}

function median(list) {
  if (!list.length) return 0;
  const s = [...list].sort((a, b) => a - b);
  const m = s.length >> 1;
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
}

function clueCountOf(clueAt) {
  let n = 0;
  for (let c = 0; c < clueAt.length; c++) if (clueAt[c]) n++;
  return n;
}

/* ------------------------------------------------------------------ 校验 */

function validate(file) {
  const data = JSON.parse(readFileSync(file, 'utf8'));
  const { w, h } = data.grid;
  const grid = buildGrid(w, h);
  const { N, adj } = grid;
  let bad = 0;
  let warned = 0;

  for (const lv of data.levels) {
    const errs = [];
    const sol = lv.solution;
    const cl = lv.clues;
    if (!Array.isArray(sol) || sol.length !== N) errs.push(`solution 长度应为 ${N}`);
    if (!Array.isArray(cl) || cl.length !== N) errs.push(`clues 长度应为 ${N}`);
    if (errs.length) {
      console.log(`✗ ${lv.id}: ${errs.join('; ')}`);
      bad++;
      continue;
    }

    const pos = new Int32Array(N + 1).fill(-1);
    for (let c = 0; c < N; c++) {
      const v = sol[c];
      if (v < 1 || v > N) errs.push(`solution[${c}]=${v} 越界`);
      else if (pos[v] >= 0) errs.push(`数字 ${v} 重复`);
      else pos[v] = c;
    }
    if (!errs.length) {
      for (let k = 1; k < N; k++) {
        if (adj[pos[k] * N + pos[k + 1]] === 0) {
          errs.push(`${k} 与 ${k + 1} 不相邻（格 ${pos[k]} / ${pos[k + 1]}）`);
          break;
        }
      }
    }
    for (let c = 0; c < N; c++) {
      if (cl[c] !== 0 && cl[c] !== sol[c]) {
        errs.push(`线索格 ${c} 标 ${cl[c]}，解里是 ${sol[c]}`);
        break;
      }
    }

    // 玩法可完成性：1 必须是线索
    const cellOf1 = pos[1];
    if (cl[cellOf1] !== 1) {
      console.log(`⚠ ${lv.id}: 数字 1 不是线索（格 ${cellOf1}）→ 按单调递增输入规则玩家无法落子`);
      warned++;
    }

    if (!errs.length) {
      const r = countSolutions(grid, Int32Array.from(cl), 2, 500000);
      // 超预算时即使 count===1 也只是"找到 1 个解"，无法证明唯一 → 必须判失败
      if (r.hitBudget || r.count !== 1) {
        errs.push(`解数 = ${r.count}${r.hitBudget ? '（超预算，唯一性未知）' : ''}，应为 1`);
      }
    }

    if (errs.length) {
      console.log(`✗ ${lv.id}: ${errs.join('; ')}`);
      bad++;
    }
  }
  const total = data.levels.length;
  console.log(`\n校验 ${total} 关：通过 ${total - bad}，失败 ${bad}，可完成性警告 ${warned}`);
  return bad === 0;
}

/* -------------------------------------------------------------------- 主 */

function parseArgs(argv) {
  const out = {
    w: 6,
    h: 6,
    seed: 20261124,
    perTier: 8,
    easy: 20,
    medium: 16,
    hard: 13,
    outPath: DEFAULT_OUT,
    validate: null,
    relabel: null,
    apply: false,
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => argv[++i];
    if (a === '--w') out.w = Number(next());
    else if (a === '--h') out.h = Number(next());
    else if (a === '--seed') out.seed = Number(next());
    else if (a === '--per') out.perTier = Number(next());
    else if (a === '--easy') out.easy = Number(next());
    else if (a === '--medium') out.medium = Number(next());
    else if (a === '--hard') out.hard = Number(next());
    else if (a === '--out') out.outPath = resolve(process.cwd(), next());
    else if (a === '--validate') out.validate = resolve(process.cwd(), next());
    else if (a === '--relabel') out.relabel = resolve(process.cwd(), next());
    else if (a === '--apply') out.apply = true;
    else if (a === '--help' || a === '-h') {
      console.log(
        'node tools/gen-levels.mjs [--w 6] [--h 6] [--seed N] [--per 8] [--easy 20] [--medium 16] [--hard 13] [--out path] [--validate path] [--relabel path [--apply]]'
      );
      process.exit(0);
    } else {
      console.error(`未知参数：${a}`);
      process.exit(2);
    }
  }
  return out;
}

/* ------------------------------------------------------------ 难度模型 */

// 难度标签统一由 tools/difficulty.mjs 按 data/difficulty-model.json 计算；
// guessFactor 仅保留为报告用的辅助指标，不再直接决定档位。

/* ------------------------------------------------------- 生成（可复用） */

/**
 * 按参数生成一批关卡（不写文件、不打印报告）。
 * 返回 { grid, data, levels, minimalClues, stats, ms }，供主流程与统计脚本复用。
 */
function generateLevels(args) {
  const grid = buildGrid(args.w, args.h);
  const model = args.model || loadModel();
  const { N } = grid;
  const tiers = [
    { key: 'easy', label: '易', clues: args.easy },
    { key: 'medium', label: '中', clues: args.medium },
    { key: 'hard', label: '难', clues: args.hard },
  ];

  const t0 = Date.now();
  const levels = [];
  const minimalClues = [];
  const stats = [];

  for (let t = 0; t < tiers.length; t++) {
    const tier = tiers[t];
    const picked = [];
    let attempts = 0;
    const fail = { path: 0, carve: 0, uniqueness: 0, uniquenessBudget: 0 };

    while (picked.length < args.perTier && attempts < args.perTier * 12) {
      attempts++;
      const rng = mulberry32((args.seed + t * 100003 + attempts * 2654435761) >>> 0);
      const path = randomPath(grid, rng);
      if (!path) {
        fail.path++;
        continue;
      }

      // 挖到比目标略稀一点（留出「加回线索」的余地，用来优化线索分布）
      const floor = Math.max(2, tier.clues - 4);
      const clueAt = carve(grid, path, rng, floor);
      const minimal = clueCountOf(clueAt);
      minimalClues.push(minimal);

      // 这条路径"太死"：挖不到目标密度，换一条
      if (minimal > tier.clues) {
        fail.carve++;
        continue;
      }

      densify(grid, path, clueAt, tier.clues, rng);
      const clueCount = clueCountOf(clueAt);

      // 兜底：limit=2 完整重证唯一性；超预算视为未证明，保守丢弃
      const probe = countSolutions(grid, clueAt, 2, 400000);
      if (probe.hitBudget) fail.uniquenessBudget++;
      if (probe.hitBudget || probe.count !== 1) {
        fail.uniqueness++;
        continue;
      }

      picked.push({
        clueAt,
        path,
        clues: clueCount,
        minimal,
        guessFactor: probe.nodes / Math.max(1, N - clueCount),
        backtracks: probe.backtracks,
        maxDepth: probe.maxDepth,
        maxBranching: probe.maxBranching,
      });
    }

    if (picked.length < args.perTier) {
      console.error(`难度「${tier.label}」只生成出 ${picked.length} 题（目标 ${args.perTier}）。失败原因：路径 ${fail.path}，挖空过死 ${fail.carve}，唯一性未证 ${fail.uniqueness}（其中超预算 ${fail.uniquenessBudget}）`);
    }

    // 同档内按试错量从小到大排：越前面的越"顺"
    picked.sort((a, b) => a.guessFactor - b.guessFactor);

    const idx = levels.length;
    for (const m of picked) {
      const sol = new Array(N).fill(0);
      for (let k = 1; k <= N; k++) sol[m.path[k - 1]] = k;
      const clues = Array.from(m.clueAt);
      const evaluated = evaluateLevel({ clues }, grid, model);
      m.difficulty = evaluated.difficulty;
      m.difficultyScore = evaluated.difficulty_score;
      levels.push({
        id: `np-${args.w}x${args.h}-${tier.key[0]}${String(levels.length - idx + 1).padStart(2, '0')}`,
        difficulty: evaluated.difficulty,
        difficulty_score: evaluated.difficulty_score,
        difficulty_model: evaluated.difficulty_model,
        clues,
        solution: sol,
      });
    }
    stats.push({ tier, picked, attempts, fail });
  }

  const data = {
    version: 1,
    grid: { w: args.w, h: args.h },
    generator: 'tools/gen-levels.mjs',
    seed: args.seed,
    levels,
  };

  return { grid, data, levels, minimalClues, stats, ms: Date.now() - t0 };
}

/* ------------------------------------------------------- difficulty 重标 */

/**
 * 对已有关卡文件按统一难度模型重算 difficulty。
 * 默认只写 <file>.difficulty.json sidecar；apply=true 才原地修改（显式授权）。
 */
function relabel(file, apply = false) {
  const res = relabelFile(file, { apply });
  if (res.applied) {
    console.log(`已原地重标 ${file}（--apply 显式授权），分布 ${JSON.stringify(res.dist)}`);
  } else {
    console.log(`已写入难度 sidecar ${res.outPath}（原文件未改），分布 ${JSON.stringify(res.dist)}`);
  }
  return res;
}

/* -------------------------------------------------------------------- 主 */

function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.validate) {
    process.exit(validate(args.validate) ? 0 : 1);
  }
  if (args.relabel) {
    relabel(args.relabel, args.apply);
    return;
  }

  const N = args.w * args.h;
  if (N > 100) {
    console.error(`棋盘过大（${N} 格），生成器上限为 10×10（100 格）。`);
    process.exit(2);
  }
  // 10×10 的稀疏线索求解成本极高（40 线索跑 4 分钟仍出不来），
  // 这里按格数给出线索下限：低于该值直接提示，避免卡死。
  const clueFloor = N >= 100 ? 60 : 0;
  for (const [key, t] of [['easy', args.easy], ['medium', args.medium], ['hard', args.hard]]) {
    if (t < clueFloor) {
      console.error(`${key} 线索数 ${t} 偏低，${N} 格棋盘至少给 ${clueFloor}（求解器预算限制）。`);
      process.exit(2);
    }
  }

  const res = generateLevels(args);

  if (args.outPath) {
    mkdirSync(dirname(args.outPath), { recursive: true });
    writeFileSync(args.outPath, JSON.stringify(res.data, null, 2) + '\n', 'utf8');
  }

  /* ---- 报告 ---- */
  const levels = res.levels;
  console.log(`\n棋盘 ${args.w}×${args.h}（${N} 格），共 ${levels.length} 关，用时 ${res.ms} ms`);
  console.log(`局部极小线索数（挖到底时）：最少 ${Math.min(...res.minimalClues)}，中位 ${median(res.minimalClues)}，最多 ${Math.max(...res.minimalClues)}`);

  for (const s of res.stats) {
    const g = s.picked.map((m) => m.guessFactor);
    const dd = { 1: 0, 2: 0, 3: 0 };
    for (const m of s.picked) dd[m.difficulty]++;
    console.log(
      `  难度「${s.tier.label}」：${s.picked.length}/${s.attempts} 关，线索 ${s.tier.clues}，试错系数中位 ${median(g).toFixed(2)}，difficulty 分布 ${JSON.stringify(dd)}`
    );
  }

  const samples = [levels[0], levels[Math.floor(levels.length / 2)], levels[levels.length - 1]].filter(Boolean);
  for (const lv of samples) {
    console.log(`\n${lv.id}  难度 ${lv.difficulty}  线索 ${lv.clues.filter((v) => v).length}`);
    console.log(renderAscii(res.grid, Int32Array.from(lv.clues)));
  }

  if (args.outPath) {
    console.log(`\n已写入 ${args.outPath}`);
  }
}

// 直接运行才进主流程；被 import 时只导出函数（供统计脚本复用）
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main();
}

export {
  mulberry32, shuffle, buildGrid, chebOf, randomPath,
  countSolutions, carve, densify,
  renderAscii, median, clueCountOf, validate, parseArgs,
  generateLevels, relabel, loadModel, evaluateLevel, relabelFile,
};
