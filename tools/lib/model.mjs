/**
 * 难度模型：特征计算、归一化与分档（零依赖）
 *
 * 配置来自 data/difficulty-model.json；与 scripts/core/difficulty.gd、
 * experiments/logic_solver/difficulty_model.py 保持同一口径。
 */

import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

import { TRANSFORMS, buildGrid, transformClues } from './grid.mjs';
import { countSolutions } from './solver.mjs';
import { solveLogic } from './logic.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
export const DEFAULT_MODEL_PATH = resolve(HERE, '../../data/difficulty-model.json');
export const MODEL_VERSION = 'difficulty-v1';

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
