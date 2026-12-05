#!/usr/bin/env node
/**
 * 用基线快照校准 data/difficulty-model.json 的归一化参数与分档阈值。
 *
 * 只读 baseline，不改关卡数据；输出配置供运行时 / Node / Python 共用。
 * 步骤：
 *   1) 对每关计算对称平均 gf 与 logic stuck_ratio
 *   2) 用总体均值/标准差做 z-score
 *   3) score = 0.7*z(log_gf) + 0.3*z(stuck_ratio)，取 p33/p67 作为 tier1/tier3 切点
 *
 * 用法：
 *   node tools/calibrate-difficulty.mjs --input experiments/baseline/baseline_003.jsonl
 */

import { readFileSync, writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildGrid, computeFeatures, scoreFeatures } from './difficulty.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const DEFAULT_OUT = resolve(HERE, '../data/difficulty-model.json');
const VERSION = 'difficulty-v1';
const WEIGHTS = { log_gf: 0.7, stuck_ratio: 0.3 };

function parseArgs(argv) {
  const out = {
    input: resolve(HERE, '../experiments/baseline/baseline_003.jsonl'),
    out: DEFAULT_OUT,
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => argv[++i];
    if (a === '--input') out.input = resolve(process.cwd(), next());
    else if (a === '--out') out.out = resolve(process.cwd(), next());
    else if (a === '--help' || a === '-h') {
      console.log('node tools/calibrate-difficulty.mjs [--input baseline.jsonl] [--out data/difficulty-model.json]');
      process.exit(0);
    } else {
      console.error(`未知参数：${a}`);
      process.exit(2);
    }
  }
  return out;
}

function mean(values) {
  return values.reduce((a, b) => a + b, 0) / values.length;
}

function popStd(values, m) {
  return Math.sqrt(values.reduce((a, b) => a + (b - m) ** 2, 0) / values.length);
}

/** 线性插值分位（与 numpy 默认 linear 一致）。 */
function quantile(sorted, q) {
  const pos = (sorted.length - 1) * q;
  const lo = Math.floor(pos);
  const hi = Math.ceil(pos);
  if (lo === hi) return sorted[lo];
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo);
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const rows = readFileSync(args.input, 'utf8')
    .split(/\r?\n/)
    .filter((line) => line.trim())
    .map((line) => JSON.parse(line))
    .filter((r) => r.status === 'success' && Array.isArray(r.clues));

  if (!rows.length) {
    console.error('没有可用样本（需要 status=success 且含 clues）');
    process.exit(2);
  }

  const provisional = {
    version: VERSION,
    solver: { limit: 1, budget: 200000, logic_max_passes: 60 },
    weights: { ...WEIGHTS },
    normalization: {
      log_gf: { mean: 0, std: 0 },
      stuck_ratio: { mean: 0, std: 0 },
    },
    thresholds: { tier1_max: 0, tier3_min: 0 },
  };

  const features = [];
  for (const r of rows) {
    const w = Number(r.width || 10);
    const h = Number(r.height || 10);
    features.push(computeFeatures(r.clues, w, h, buildGrid(w, h), provisional));
  }

  const logGf = features.map((f) => f.log_gf);
  const stuck = features.map((f) => f.stuck_ratio);
  const meanGf = mean(logGf);
  const stdGf = popStd(logGf, meanGf);
  const meanStuck = mean(stuck);
  const stdStuck = popStd(stuck, meanStuck);

  provisional.normalization = {
    log_gf: { mean: meanGf, std: stdGf },
    stuck_ratio: { mean: meanStuck, std: stdStuck },
  };
  const scores = features.map((f) => scoreFeatures(f, provisional).score).sort((a, b) => a - b);
  const p33 = quantile(scores, 0.33);
  const p67 = quantile(scores, 0.67);

  const model = {
    version: VERSION,
    description: '单列难度契约：对称平均 gf + 逻辑求解器 stuck_ratio，z-score 加权后分档',
    solver: { limit: 1, budget: 200000, logic_max_passes: 60 },
    transforms: ['identity', 'rot180', 'flip_h', 'flip_v'],
    features: {
      gf: { aggregate: 'median', transform: 'log1p', unit: 'trial_nodes / blanks' },
      logic: { feature: 'stuck_ratio', unit: 'stuck_remaining / n' },
    },
    normalization: provisional.normalization,
    weights: { ...WEIGHTS },
    thresholds: { tier1_max: p33, tier3_min: p67 },
    calibration: {
      source: args.input.split(/[\\/]/).pop(),
      sample_count: rows.length,
      feature_stats: {
        log_gf: { mean: meanGf, std: stdGf, min: Math.min(...logGf), max: Math.max(...logGf) },
        stuck_ratio: { mean: meanStuck, std: stdStuck, min: Math.min(...stuck), max: Math.max(...stuck) },
      },
      score_quantiles: { p33, p67, min: scores[0], max: scores[scores.length - 1] },
      note: '阈值取基线 score 的 p33/p67；更换基线后重跑本脚本即可，不改关卡文件。',
    },
  };

  writeFileSync(args.out, JSON.stringify(model, null, 2) + '\n', 'utf8');

  const dist = { 1: 0, 2: 0, 3: 0 };
  for (const f of features) dist[scoreFeatures(f, model).tier]++;
  console.log(`已写入 ${args.out}`);
  console.log(
    `样本 ${rows.length}：log_gf μ/σ = ${meanGf.toFixed(4)}/${stdGf.toFixed(4)}，` +
    `stuck μ/σ = ${meanStuck.toFixed(4)}/${stdStuck.toFixed(4)}`
  );
  console.log(`score p33/p67 = ${p33.toFixed(4)} / ${p67.toFixed(4)}，分布 ${JSON.stringify(dist)}`);
}

main();
