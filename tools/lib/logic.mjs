/**
 * 逻辑求解器（experiments/logic_solver/solver.py 的 JS 同规则实现）
 *
 * 只用于难度特征 stuck_ratio：不搜解，只跑人类可用的推理规则。
 */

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
