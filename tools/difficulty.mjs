#!/usr/bin/env node
/**
 * 项目唯一难度评价器（离线，零依赖）
 *
 * 职责：
 *   1) 提供与 scripts/core/solver.gd 同口径的 DFS 搜索统计（buildGrid / countSolutions）
 *   2) 提供与 scripts/core/logic_solver.gd / experiments/logic_solver/solver.py 同规则的逻辑求解器
 *   3) 读取 data/difficulty-model.json，计算 gf / stuck_ratio / score / tier
 *   4) 给 gen-levels.mjs 打标，或对已有关卡文件写难度 sidecar（默认不改原文件）
 *
 * 用法：
 *   node tools/difficulty.mjs --evaluate data/levels.json
 *   node tools/difficulty.mjs --relabel data/levels-pool.json
 *   node tools/difficulty.mjs --relabel data/levels-pool.json --apply
 *   node tools/difficulty.mjs --golden data/levels.json --out tools/difficulty_golden.json --limit 6 --boundary
 */

import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
export const DEFAULT_MODEL_PATH = resolve(HERE, '../data/difficulty-model.json');
export const TRANSFORMS = ['identity', 'rot180', 'flip_h', 'flip_v'];
export const MODEL_VERSION = 'difficulty-v1';

/* -------------------------------------------------------------------- 网格 */

export function buildGrid(w, h) {
  const N = w * h;
  const nb = new Array(N);
  const adj = new Uint8Array(N * N);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const c = y * w + x;
      const list = [];
      for (let dy = -1; dy <= 1; dy++) {
        for (let dx = -1; dx <= 1; dx++) {
          if (dx === 0 && dy === 0) continue;
          const nx = x + dx;
          const ny = y + dy;
          if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;
          const t = ny * w + nx;
          list.push(t);
          adj[c * N + t] = 1;
        }
      }
      nb[c] = list;
    }
  }
  return { w, h, N, nb, adj };
}

export function chebOf(grid, a, b) {
  const { w } = grid;
  const ax = a % w;
  const ay = (a - ax) / w;
  const bx = b % w;
  const by = (b - bx) / w;
  return Math.max(Math.abs(ax - bx), Math.abs(ay - by));
}

/* ------------------------------------------------------------ 求解器内核 */

export function makeEngine(grid, clueAt) {
  const { N, nb, adj } = grid;
  const numOf = new Int32Array(N);
  const cellOf = new Int32Array(N + 1).fill(-1);
  const clueCell = new Int32Array(N + 1).fill(-1);
  let occupied = 0;

  for (let c = 0; c < N; c++) {
    const v = clueAt[c];
    if (v) {
      numOf[c] = v;
      cellOf[v] = c;
      clueCell[v] = c;
      occupied++;
    }
  }

  const cellX = new Uint8Array(N);
  const cellY = new Uint8Array(N);
  for (let c = 0; c < N; c++) {
    cellX[c] = c % grid.w;
    cellY[c] = (c / grid.w) | 0;
  }

  const laterClues = new Array(N + 2);
  laterClues[N + 1] = new Int32Array(0);
  const laterClueCount = new Int32Array(N + 2);
  for (let k = N; k >= 1; k--) {
    laterClueCount[k] = laterClueCount[k + 1] + (clueCell[k] >= 0 ? 1 : 0);
    const cj = clueCell[k];
    if (cj < 0) {
      laterClues[k] = laterClues[k + 1];
      continue;
    }
    const tail = laterClues[k + 1];
    const merged = new Int32Array(tail.length + 2);
    merged[0] = cj;
    merged[1] = k;
    merged.set(tail, 2);
    laterClues[k] = merged;
  }

  const seen = new Int32Array(N);
  const queue = new Int32Array(N);
  let stamp = 0;

  function feasible(k, c) {
    if (numOf[c] !== 0) return false;
    if (clueAt[c] !== 0 && clueAt[c] !== k) return false;
    if (k > 1) {
      const p = cellOf[k - 1];
      if (p >= 0 && adj[c * N + p] === 0) return false;
    }
    if (k < N) {
      const q = cellOf[k + 1];
      if (q >= 0 && adj[c * N + q] === 0) return false;
    }
    const lc = laterClues[k];
    const ax = cellX[c];
    const ay = cellY[c];
    for (let i = 0; i < lc.length; i += 2) {
      const cj = lc[i];
      const j = lc[i + 1];
      const d = Math.max(Math.abs(ax - cellX[cj]), Math.abs(ay - cellY[cj]));
      if (d > j - k) return false;
    }
    return true;
  }

  function connectedAfter(c, k) {
    stamp++;
    let head = 0;
    let tail = 0;
    let cnt = 0;
    const passable = (t) => numOf[t] === 0 || numOf[t] > k;

    seen[c] = stamp;
    queue[tail++] = c;
    cnt++;
    while (head < tail) {
      const u = queue[head++];
      const list = nb[u];
      for (let i = 0; i < list.length; i++) {
        const t = list[i];
        if (passable(t) && seen[t] !== stamp) {
          seen[t] = stamp;
          queue[tail++] = t;
          cnt++;
        }
      }
    }
    const need = 1 + (N - occupied) + Math.max(0, laterClueCount[k + 1]);
    return cnt === need;
  }

  function place(k, c) {
    numOf[c] = k;
    cellOf[k] = c;
    occupied++;
  }

  function unplace(k, c) {
    numOf[c] = 0;
    cellOf[k] = -1;
    occupied--;
  }

  return {
    numOf, cellOf, clueCell, feasible, connectedAfter, place, unplace,
    get occupied() { return occupied; },
  };
}

/**
 * 解数计数（到 limit 即停）。nodes / trial_nodes 只统计非线索格尝试次数，
 * 与 GDScript solver.gd 的 trial_nodes 同口径。
 */
export function countSolutions(grid, clueAt, limit = 2, nodeBudget = 300000) {
  const { N, nb } = grid;
  const eng = makeEngine(grid, clueAt);
  const { cellOf } = eng;
  let count = 0;
  let nodes = 0;
  let solution = null;
  let stop = false;
  let backtracks = 0;
  let maxDepth = 0;
  let maxBranching = 0;

  const all = [];
  for (let c = 0; c < N; c++) all.push(c);

  function dfs(k) {
    while (k <= N && cellOf[k] >= 0) k++;
    if (stop) return true;
    if (k > N) {
      count++;
      if (solution === null) solution = Array.from(eng.numOf);
      if (count >= limit) stop = true;
      return true;
    }
    if (++nodes > nodeBudget) {
      stop = true;
      return true;
    }
    if (k > maxDepth) maxDepth = k;
    const cands = k === 1 ? all : nb[cellOf[k - 1]];
    let placed = 0;

    for (let i = 0; i < cands.length; i++) {
      const c = cands[i];
      if (!eng.feasible(k, c)) continue;
      eng.place(k, c);
      placed++;
      if (placed > maxBranching) maxBranching = placed;
      const found = eng.connectedAfter(c, k) ? dfs(k + 1) : false;
      eng.unplace(k, c);
      if (!found) backtracks++;
      if (stop) return true;
    }
    return false;
  }

  dfs(1);
  return {
    count, nodes, trial_nodes: nodes, solution,
    hitBudget: stop && count < limit,
    backtracks, maxDepth, maxBranching,
  };
}

/* ------------------------------------------------------ 逻辑求解器（Python 移植） */

const RULES = [
  'R0_ADJACENCY_PROPAGATION',
  'R4_BIDIRECTIONAL',
  'R3_INTERVAL_DISTANCE',
  'R2_UNIQUE_POSITION',
  'R1_UNIQUE_CANDIDATE',
];

function buildNeighbors(w, h) {
  const n = w * h;
  const nb = Array.from({ length: n }, () => []);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const c = y * w + x;
      for (let dy = -1; dy <= 1; dy++) {
        for (let dx = -1; dx <= 1; dx++) {
          if (dx === 0 && dy === 0) continue;
          const nx = x + dx;
          const ny = y + dy;
          if (nx >= 0 && nx < w && ny >= 0 && ny < h) nb[c].push(ny * w + nx);
        }
      }
    }
  }
  return nb;
}

function cheb(w, a, b) {
  return Math.max(Math.abs((a % w) - (b % w)), Math.abs(Math.floor(a / w) - Math.floor(b / w)));
}

export function solveLogic(clues, w = 10, h = 10, maxPasses = 60) {
  const n = w * h;
  const neighbors = buildNeighbors(w, h);
  const cellOf = new Map();
  const numOf = new Map();
  const candNum = Array.from({ length: n + 1 }, () => new Set());
  const candCell = Array.from({ length: n }, () => new Set());
  const chain = new Array(n + 1).fill(0);
  const ruleCounts = Object.fromEntries(RULES.map((r) => [r, 0]));
  let steps = 0;

  for (let c = 0; c < n; c++) {
    const k = Number(clues[c] || 0);
    if (k > 0) {
      cellOf.set(k, c);
      numOf.set(c, k);
    }
  }
  for (let k = 1; k <= n; k++) {
    if (cellOf.has(k)) candNum[k].add(cellOf.get(k));
    else for (let c = 0; c < n; c++) if (!numOf.has(c)) candNum[k].add(c);
  }
  for (let c = 0; c < n; c++) {
    if (numOf.has(c)) candCell[c].add(numOf.get(c));
    else for (let k = 1; k <= n; k++) if (!cellOf.has(k)) candCell[c].add(k);
  }

  function bump(rule) {
    ruleCounts[rule] += 1;
    steps += 1;
  }

  function assign(k, c, rule) {
    if (!candNum[k].has(c)) return false;
    if (cellOf.has(k)) return false;
    if (numOf.has(c)) return false;
    cellOf.set(k, c);
    numOf.set(c, k);
    candNum[k] = new Set([c]);
    candCell[c] = new Set([k]);
    for (let other = 1; other <= n; other++) if (other !== k) candNum[other].delete(c);
    for (let cell = 0; cell < n; cell++) if (cell !== c) candCell[cell].delete(k);
    let best = 0;
    for (const [j, cj] of cellOf) {
      if (j !== k && cheb(w, cj, c) <= Math.abs(j - k)) best = Math.max(best, chain[j]);
    }
    chain[k] = best + 1;
    bump(rule);
    return true;
  }

  function r0() {
    let changed = false;
    for (const [k, c] of [...cellOf]) {
      for (const nxt of [k - 1, k + 1]) {
        if (nxt < 1 || nxt > n || cellOf.has(nxt)) continue;
        const allowed = new Set();
        for (const cell of neighbors[c]) if (candNum[nxt].has(cell)) allowed.add(cell);
        if (allowed.size !== candNum[nxt].size) {
          candNum[nxt] = allowed;
          for (let cell = 0; cell < n; cell++) if (!allowed.has(cell)) candCell[cell].delete(nxt);
          bump('R0_ADJACENCY_PROPAGATION');
          changed = true;
        }
      }
    }
    return changed;
  }

  function r4() {
    let changed = false;
    for (let k = 2; k < n; k++) {
      if (cellOf.has(k)) continue;
      const hasLo = cellOf.has(k - 1);
      const hasHi = cellOf.has(k + 1);
      if (!hasLo && !hasHi) continue;
      const allowed = new Set(candNum[k]);
      if (hasLo) {
        const lo = cellOf.get(k - 1);
        const near = new Set(neighbors[lo]);
        for (const cell of [...allowed]) if (!near.has(cell)) allowed.delete(cell);
      }
      if (hasHi) {
        const hi = cellOf.get(k + 1);
        const near = new Set(neighbors[hi]);
        for (const cell of [...allowed]) if (!near.has(cell)) allowed.delete(cell);
      }
      if (allowed.size !== candNum[k].size) {
        candNum[k] = allowed;
        for (let cell = 0; cell < n; cell++) if (!allowed.has(cell)) candCell[cell].delete(k);
        bump('R4_BIDIRECTIONAL');
        changed = true;
      }
    }
    return changed;
  }

  function r3() {
    let changed = false;
    const known = [...cellOf.keys()].sort((a, b) => a - b);
    for (let i = 0; i + 1 < known.length; i++) {
      const a = known[i];
      const b = known[i + 1];
      const ca = cellOf.get(a);
      const cb = cellOf.get(b);
      for (let k = a + 1; k < b; k++) {
        if (cellOf.has(k)) continue;
        const allowed = new Set();
        for (const c of candNum[k]) {
          if (cheb(w, ca, c) <= k - a && cheb(w, c, cb) <= b - k) allowed.add(c);
        }
        if (allowed.size !== candNum[k].size) {
          candNum[k] = allowed;
          for (let cell = 0; cell < n; cell++) if (!allowed.has(cell)) candCell[cell].delete(k);
          bump('R3_INTERVAL_DISTANCE');
          changed = true;
        }
        if (allowed.size === 0) return changed;
      }
    }
    return changed;
  }

  function r2() {
    let changed = false;
    for (let c = 0; c < n; c++) {
      if (numOf.has(c)) continue;
      if (candCell[c].size === 1) {
        const k = candCell[c].values().next().value;
        if (!cellOf.has(k) && assign(k, c, 'R2_UNIQUE_POSITION')) changed = true;
      }
    }
    return changed;
  }

  function r1() {
    let changed = false;
    for (let k = 1; k <= n; k++) {
      if (cellOf.has(k)) continue;
      if (candNum[k].size === 1) {
        const c = candNum[k].values().next().value;
        if (assign(k, c, 'R1_UNIQUE_CANDIDATE')) changed = true;
      }
    }
    return changed;
  }

  function result(status) {
    return {
      status,
      solved: cellOf.size,
      total: n,
      steps,
      max_chain: Math.max(0, ...chain),
      rule_counts: { ...ruleCounts },
      stuck_remaining: n - cellOf.size,
    };
  }

  for (let pass = 0; pass < maxPasses; pass++) {
    if (cellOf.size === n) return result('SOLVED');
    for (let k = 1; k <= n; k++) {
      if (!cellOf.has(k) && candNum[k].size === 0) return result('INVALID');
    }
    let changed = false;
    changed = r0() || changed;
    changed = r4() || changed;
    changed = r3() || changed;
    changed = r2() || changed;
    changed = r1() || changed;
    if (!changed) return result('STUCK');
  }
  return result('STUCK');
}

/* ------------------------------------------------------------------ 变换 */

export function transformClues(clues, w, h, kind) {
  const n = w * h;
  const out = new Int32Array(n);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let src = y * w + x;
      if (kind === 'rot180') src = (h - 1 - y) * w + (w - 1 - x);
      else if (kind === 'flip_h') src = y * w + (w - 1 - x);
      else if (kind === 'flip_v') src = (h - 1 - y) * w + x;
      out[y * w + x] = Number(clues[src] || 0);
    }
  }
  return out;
}

/* ------------------------------------------------------------------ 模型 */

export function loadModel(file = DEFAULT_MODEL_PATH) {
  const model = JSON.parse(readFileSync(file, 'utf8'));
  if (model.version !== MODEL_VERSION) {
    throw new Error(`难度模型版本不匹配：${model.version}（期望 ${MODEL_VERSION}）`);
  }
  return model;
}

function median(values) {
  if (!values.length) return 0;
  const s = [...values].sort((a, b) => a - b);
  const m = s.length >> 1;
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
}

function z(value, norm) {
  const std = Number(norm?.std || 0);
  return std > 0 ? (value - Number(norm.mean || 0)) / std : 0;
}

/** 原始特征；与 scripts/core/difficulty.gd:compute_features 同口径。 */
export function computeFeatures(clues, w, h, grid, model) {
  const g = grid || buildGrid(w, h);
  const n = g.N;
  const solver = model.solver || {};
  const limit = Number(solver.limit ?? 1);
  const budget = Number(solver.budget ?? 200000);
  let blanks = 0;
  for (let c = 0; c < n; c++) if (!Number(clues[c] || 0)) blanks++;

  const gfByTransform = {};
  const gfValues = [];
  let censored = false;
  for (const kind of TRANSFORMS) {
    const t = transformClues(clues, w, h, kind);
    const res = countSolutions(g, t, limit, budget);
    if (res.hitBudget || res.count < 1) {
      censored = true;
      gfByTransform[kind] = null;
      continue;
    }
    const gf = res.trial_nodes / Math.max(1, blanks);
    gfByTransform[kind] = gf;
    gfValues.push(gf);
  }

  const gf = gfValues.length ? median(gfValues) : Math.max(1, blanks);
  const logic = solveLogic(clues, w, h, Number(solver.logic_max_passes ?? 60));
  const stuckRatio = logic.stuck_remaining / Math.max(1, n);
  return {
    gf,
    log_gf: Math.log1p(gf),
    gf_by_transform: gfByTransform,
    logic_status: logic.status,
    logic_solved: logic.solved,
    logic_total: logic.total,
    logic_steps: logic.steps,
    logic_max_chain: logic.max_chain,
    logic_rule_counts: logic.rule_counts,
    stuck_ratio: stuckRatio,
    censored,
    model: model.version,
  };
}

/** 原始特征 → score / tier；与 GDScript score_features 同口径。 */
export function scoreFeatures(feats, model) {
  if (feats.censored) return { score: 999.0, tier: 3 };
  const norm = model.normalization || {};
  const weights = model.weights || {};
  const thresholds = model.thresholds || {};
  const score =
    Number(weights.log_gf ?? 0.7) * z(feats.log_gf, norm.log_gf) +
    Number(weights.stuck_ratio ?? 0.3) * z(feats.stuck_ratio, norm.stuck_ratio);
  const t1 = Number(thresholds.tier1_max ?? 0);
  const t3 = Number(thresholds.tier3_min ?? 0);
  let tier = 1;
  if (score >= t3) tier = 3;
  else if (score >= t1) tier = 2;
  return { score, tier };
}

export function evaluateLevel(level, grid, model) {
  const clues = level.clues;
  const w = level.width || grid.w;
  const h = level.height || grid.h;
  const feats = computeFeatures(clues, w, h, grid, model);
  const scored = scoreFeatures(feats, model);
  return {
    difficulty: scored.tier,
    difficulty_score: scored.score,
    difficulty_model: model.version,
    difficulty_features: feats,
  };
}

/* ------------------------------------------------------------------ CLI */

function parseArgs(argv) {
  const out = {
    evaluate: null,
    relabel: null,
    golden: null,
    out: null,
    model: DEFAULT_MODEL_PATH,
    apply: false,
    boundary: false,
    limit: 0,
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => argv[++i];
    if (a === '--evaluate') out.evaluate = resolve(process.cwd(), next());
    else if (a === '--relabel') out.relabel = resolve(process.cwd(), next());
    else if (a === '--golden') out.golden = resolve(process.cwd(), next());
    else if (a === '--out') out.out = resolve(process.cwd(), next());
    else if (a === '--model') out.model = resolve(process.cwd(), next());
    else if (a === '--apply') out.apply = true;
    else if (a === '--boundary') out.boundary = true;
    else if (a === '--limit') out.limit = Number(next());
    else if (a === '--help' || a === '-h') {
      console.log(
        'node tools/difficulty.mjs --evaluate <pack> | --relabel <pack> [--apply] [--out sidecar] | ' +
        '--golden <pack> [--out golden] [--limit N] [--boundary] [--model path]'
      );
      process.exit(0);
    } else {
      console.error(`未知参数：${a}`);
      process.exit(2);
    }
  }
  return out;
}

function readPack(file) {
  const data = JSON.parse(readFileSync(file, 'utf8'));
  if (!data.grid || !Array.isArray(data.levels)) throw new Error(`${file} 不是合法关卡包`);
  return data;
}

function evalPack(file, model) {
  const data = readPack(file);
  const grid = buildGrid(data.grid.w, data.grid.h);
  return data.levels.map((lv) => ({ level: lv, result: evaluateLevel(lv, grid, model) }));
}

function distribution(rows) {
  const dist = { 1: 0, 2: 0, 3: 0 };
  for (const r of rows) dist[r.result.difficulty]++;
  return dist;
}

function cmdEvaluate(args, model) {
  const rows = evalPack(args.evaluate, model);
  const shown = args.limit > 0 ? rows.slice(0, args.limit) : rows;
  for (const r of shown) {
    const f = r.result.difficulty_features;
    console.log(
      `${String(r.level.id).padEnd(22)} tier ${r.result.difficulty}  score ${r.result.difficulty_score.toFixed(3)}  ` +
      `gf ${f.gf.toFixed(2)}  stuck ${f.stuck_ratio.toFixed(3)}  logic ${f.logic_status}` +
      `${f.censored ? '  [censored]' : ''}`
    );
  }
  if (shown.length < rows.length) console.log(`... 仅显示前 ${shown.length}/${rows.length} 关`);
  console.log(`分布：${JSON.stringify(distribution(rows))}`);
}

/** 对关卡文件重标：默认写 sidecar；apply=true 才原地改。供两个 CLI 复用。 */
export function relabelFile(file, { apply = false, out = null, model = null } = {}) {
  const m = model || loadModel();
  const rows = evalPack(file, m);
  const entries = rows.map(({ level, result }) => ({
    id: level.id,
    difficulty: result.difficulty,
    difficulty_score: result.difficulty_score,
    difficulty_model: result.difficulty_model,
    difficulty_features: result.difficulty_features,
  }));

  if (apply) {
    const data = readPack(file);
    const byId = new Map(entries.map((e) => [e.id, e]));
    for (const lv of data.levels) {
      const e = byId.get(lv.id);
      if (!e) continue;
      lv.difficulty = e.difficulty;
      lv.difficulty_score = e.difficulty_score;
      lv.difficulty_model = e.difficulty_model;
    }
    writeFileSync(file, JSON.stringify(data, null, 2) + '\n', 'utf8');
    return { rows, outPath: file, applied: true, dist: distribution(rows) };
  }

  const outPath = out || `${file}.difficulty.json`;
  const sidecar = {
    version: 1,
    source: file.split(/[\\/]/).pop(),
    model: m.version,
    levels: entries,
  };
  writeFileSync(outPath, JSON.stringify(sidecar, null, 2) + '\n', 'utf8');
  return { rows, outPath, applied: false, dist: distribution(rows) };
}

function cmdRelabel(args, model) {
  const res = relabelFile(args.relabel, { apply: args.apply, out: args.out, model });
  if (res.applied) {
    console.log(`已原地重标 ${res.outPath}（--apply 显式授权），分布 ${JSON.stringify(res.dist)}`);
  } else {
    console.log(`已写入难度 sidecar ${res.outPath}（原文件未改），分布 ${JSON.stringify(res.dist)}`);
  }
}

function cmdGolden(args, model) {
  const data = readPack(args.golden);
  const grid = buildGrid(data.grid.w, data.grid.h);
  const total = data.levels.length;
  const take = args.limit > 0 ? Math.min(args.limit, total) : total;
  const indices = [];
  for (let i = 0; i < take; i++) indices.push(take === total ? i : Math.floor((i * total) / take));
  const cases = indices.map((idx) => {
    const lv = data.levels[idx];
    const result = evaluateLevel(lv, grid, model);
    return {
      id: lv.id,
      width: data.grid.w,
      height: data.grid.h,
      clues: Array.from(lv.clues),
      expected: result,
    };
  });
  const outPath = args.out || resolve(HERE, 'difficulty_golden.json');
  const payload = {
    version: 1,
    model: model.version,
    source: args.golden.split(/[\\/]/).pop(),
    cases,
  };
  if (args.boundary) payload.boundary_cases = boundaryCases(data, grid, model);
  writeFileSync(outPath, JSON.stringify(payload) + '\n', 'utf8');
  console.log(
    `已写入 golden ${outPath}（${cases.length} 关` +
    `${payload.boundary_cases ? ` + ${payload.boundary_cases.length} 条边界样本` : ''}，模型 ${model.version}）`
  );
}

/* ------------------------------------------------------------- 边界样本 */

/** 无限预算下四个变换中最大的 trial_nodes（limit 与模型一致，否则不是同一口径）；解数 <1 则返回 null。 */
function maxTrialNodes(grid, clues, limit) {
  let max = 0;
  for (const kind of TRANSFORMS) {
    const res = countSolutions(grid, transformClues(clues, grid.w, grid.h, kind), limit, Number.MAX_SAFE_INTEGER);
    if (res.hitBudget || res.count < 1) return null;
    if (res.trial_nodes > max) max = res.trial_nodes;
  }
  return max;
}

/**
 * 两条固定边界样本，锁住两个容易漂移的口径：
 *   1) 预算恰好等于最大 trial_nodes —— 若把线索层算进预算，就会在此误判 censored；
 *   2) 抹掉唯一线索 1 —— 搜索必须全盘枚举 1，而不是直接判无解后拿 censored 兜底。
 * 两条都故意使用「关卡包不变式之外的输入」，只用于跨实现一致性回归。
 */
function boundaryCases(data, grid, model) {
  const cases = [];
  const limit = Number((model.solver || {}).limit ?? 1);
  let pick = null;
  for (const lv of data.levels) {
    const maxTrial = maxTrialNodes(grid, lv.clues, limit);
    if (maxTrial !== null && (!pick || maxTrial > pick.maxTrial)) pick = { lv, maxTrial };
  }
  if (!pick) return cases;

  const maxTrial = pick.maxTrial;
  const solver = { ...(model.solver || {}), budget: maxTrial };
  const tight = { ...model, solver };
  const tightFeats = computeFeatures(Array.from(pick.lv.clues), data.grid.w, data.grid.h, grid, tight);
  const tightScore = scoreFeatures(tightFeats, tight);
  cases.push({
    id: `budget-boundary-${maxTrial}`,
    note: '预算取四变换中最大 trial_nodes：预算计数若含线索层会在此误判 censored',
    width: data.grid.w,
    height: data.grid.h,
    clues: Array.from(pick.lv.clues),
    solver,
    expected: {
      difficulty: tightScore.tier,
      difficulty_score: tightScore.score,
      difficulty_model: tight.version,
      difficulty_features: tightFeats,
    },
  });

  const oneAt = Array.from(pick.lv.clues).indexOf(1);
  if (oneAt >= 0) {
    const noOne = Array.from(pick.lv.clues);
    noOne[oneAt] = 0;
    const feats = computeFeatures(noOne, data.grid.w, data.grid.h, grid, model);
    const scored = scoreFeatures(feats, model);
    cases.push({
      id: 'no-clue-1',
      note: '抹掉唯一线索 1（levels.gd 会拒绝此类包）：搜索须全盘枚举 1，不得直接判无解',
      width: data.grid.w,
      height: data.grid.h,
      clues: noOne,
      expected: {
        difficulty: scored.tier,
        difficulty_score: scored.score,
        difficulty_model: model.version,
        difficulty_features: feats,
      },
    });
  }
  return cases;
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const model = loadModel(args.model);
  if (args.evaluate) return cmdEvaluate(args, model);
  if (args.relabel) return cmdRelabel(args, model);
  if (args.golden) return cmdGolden(args, model);
  console.error('需要 --evaluate / --relabel / --golden 之一；--help 查看用法');
  process.exit(2);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main();
}
