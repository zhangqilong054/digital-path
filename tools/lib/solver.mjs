/**
 * DFS 解数计数内核（零依赖）
 *
 * 与 scripts/core/solver.gd 同口径：
 *   count        找到的解数（到 limit 即停）
 *   nodes        非线索格的尝试次数（gf 的分子）
 *   hitBudget    预算耗尽，count 不可信
 *   backtracks / maxDepth / maxBranching  搜索形态统计
 */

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
