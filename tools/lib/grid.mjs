/**
 * 网格、邻接与对称变换（离线工具共用，零依赖）
 *
 * 与 scripts/core/grid.gd 同坐标约定：格子下标 c = y * w + x，行主序。
 */

export const TRANSFORMS = ['identity', 'rot180', 'flip_h', 'flip_v'];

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
