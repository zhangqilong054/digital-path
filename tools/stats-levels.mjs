#!/usr/bin/env node
/**
 * 多种子批量生成统计：成功率、失败原因分布、试错系数与 difficulty 分布。
 *
 * 用法
 *   node tools/stats-levels.mjs
 *   node tools/stats-levels.mjs --seeds 10 --first-seed 1 --per 8
 *   node tools/stats-levels.mjs --w 10 --h 10 --easy 65 --medium 60 --hard 55
 *
 * 复用 tools/gen-levels.mjs 的生成内核（generateLevels），不写关卡文件，
 * 只输出统计报告，用于观察生成器的成功率与难度模型表现。
 */

import { generateLevels, median } from './gen-levels.mjs';

function parseArgs(argv) {
  const out = {
    w: 6,
    h: 6,
    perTier: 8,
    easy: 20,
    medium: 16,
    hard: 13,
    seeds: 5,
    firstSeed: 1,
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => argv[++i];
    if (a === '--w') out.w = Number(next());
    else if (a === '--h') out.h = Number(next());
    else if (a === '--per') out.perTier = Number(next());
    else if (a === '--easy') out.easy = Number(next());
    else if (a === '--medium') out.medium = Number(next());
    else if (a === '--hard') out.hard = Number(next());
    else if (a === '--seeds') out.seeds = Number(next());
    else if (a === '--first-seed') out.firstSeed = Number(next());
    else if (a === '--help' || a === '-h') {
      console.log(
        'node tools/stats-levels.mjs [--w 6] [--h 6] [--per 8] [--easy 20] [--medium 16] [--hard 13] [--seeds 5] [--first-seed 1]'
      );
      process.exit(0);
    } else {
      console.error(`未知参数：${a}`);
      process.exit(2);
    }
  }
  return out;
}

function pct(part, total) {
  return total > 0 ? `${((part / total) * 100).toFixed(1)}%` : '-';
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const N = args.w * args.h;
  if (N > 100) {
    console.error(`棋盘过大（${N} 格），统计脚本与生成器一样上限 10×10。`);
    process.exit(2);
  }

  console.log(
    `多种子生成统计：${args.w}×${args.h}（${N} 格），每档目标 ${args.perTier} 关` +
    `（线索 ${args.easy}/${args.medium}/${args.hard}），种子 ${args.firstSeed}..${args.firstSeed + args.seeds - 1}\n`
  );
  if (N !== 100) {
    console.log('注意：难度配置按 10×10 基线校准，当前尺寸的 difficulty 档位属于分布外，仅作参考。\n');
  }

  const rows = [];
  const total = { attempts: 0, picked: 0, fail: { path: 0, carve: 0, uniqueness: 0, uniquenessBudget: 0 }, diff: { 1: 0, 2: 0, 3: 0 }, ms: 0 };
  const gfAll = [];

  for (let s = 0; s < args.seeds; s++) {
    const seed = args.firstSeed + s;
    const res = generateLevels({
      w: args.w, h: args.h, seed,
      perTier: args.perTier, easy: args.easy, medium: args.medium, hard: args.hard,
      outPath: null, validate: null, relabel: null,
    });

    let attempts = 0;
    let picked = 0;
    const fail = { path: 0, carve: 0, uniqueness: 0, uniquenessBudget: 0 };
    const diff = { 1: 0, 2: 0, 3: 0 };
    const gf = [];
    for (const t of res.stats) {
      attempts += t.attempts;
      picked += t.picked.length;
      for (const k of Object.keys(fail)) fail[k] += t.fail[k];
      for (const m of t.picked) {
        diff[m.difficulty]++;
        gf.push(m.guessFactor);
      }
    }

    rows.push({
      seed,
      attempts,
      picked,
      fail,
      diff,
      gfMed: median(gf),
      ms: res.ms,
    });

    total.attempts += attempts;
    total.picked += picked;
    for (const k of Object.keys(total.fail)) total.fail[k] += fail[k];
    for (const k of Object.keys(total.diff)) total.diff[k] += diff[k];
    total.ms += res.ms;
    gfAll.push(...gf);
  }

  console.log('seed  尝试  成功  成功率   失败(路径/过死/唯一/超预算)   difficulty 1/2/3   gf中位   用时');
  for (const r of rows) {
    console.log(
      `${String(r.seed).padEnd(6)}${String(r.attempts).padEnd(6)}${String(r.picked).padEnd(6)}${pct(r.picked, r.attempts).padEnd(9)}` +
      `${r.fail.path}/${r.fail.carve}/${r.fail.uniqueness}/${r.fail.uniquenessBudget}`.padEnd(24) +
      `${r.diff[1]}/${r.diff[2]}/${r.diff[3]}`.padEnd(16) +
      `${r.gfMed.toFixed(2)}`.padEnd(9) +
      `${r.ms} ms`
    );
  }

  console.log(
    `\n合计：尝试 ${total.attempts}，成功 ${total.picked}（${pct(total.picked, total.attempts)}），用时 ${total.ms} ms`
  );
  console.log(
    `失败原因：路径 ${total.fail.path}，挖空过死 ${total.fail.carve}，唯一性未证 ${total.fail.uniqueness}（其中超预算 ${total.fail.uniquenessBudget}）`
  );
  console.log(
    `difficulty 分布：1=${total.diff[1]}，2=${total.diff[2]}，3=${total.diff[3]}；试错系数中位 ${median(gfAll).toFixed(2)}`
  );
}

main();
