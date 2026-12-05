#!/usr/bin/env node
/**
 * 项目唯一难度评价器（离线，零依赖）—— CLI 入口
 *
 * 实现按职责拆在 tools/lib/：
 *   grid.mjs   网格 / 邻接 / 对称变换
 *   solver.mjs DFS 解数计数（与 scripts/core/solver.gd 同口径）
 *   logic.mjs  逻辑求解器（与 Python 版同规则）
 *   model.mjs  读取难度配置，算 gf / stuck_ratio / score / tier
 * 本文件只做参数解析、子命令与仓库内 re-export（gen-levels.mjs 等仍按原路径引用）。
 *
 * 用法：
 *   node tools/difficulty.mjs --evaluate data/levels.json
 *   node tools/difficulty.mjs --relabel data/levels-pool.json
 *   node tools/difficulty.mjs --relabel data/levels-pool.json --apply
 *   node tools/difficulty.mjs --golden data/levels.json --out tools/difficulty_golden.json --limit 6 --boundary
 */

import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

import { TRANSFORMS, buildGrid, chebOf, transformClues } from './lib/grid.mjs';
import { makeEngine, countSolutions } from './lib/solver.mjs';
import { solveLogic } from './lib/logic.mjs';
import {
  DEFAULT_MODEL_PATH, MODEL_VERSION,
  loadModel, computeFeatures, scoreFeatures, evaluateLevel,
} from './lib/model.mjs';

export {
  TRANSFORMS, buildGrid, chebOf, transformClues,
  makeEngine, countSolutions, solveLogic,
  DEFAULT_MODEL_PATH, MODEL_VERSION,
  loadModel, computeFeatures, scoreFeatures, evaluateLevel,
};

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
