"""生成自包含 HTML 实验报告（无外部依赖，内联 SVG 图表）。

用法：
    python experiments/tools/build_report.py \
        --summary experiments/analysis/out/summary.json \
        --derived experiments/analysis/out/derived.jsonl \
        --heatmap experiments/analysis/out/heatmap.json \
        --jaccard experiments/analysis/out/jaccard_sample.json \
        --acceptance experiments/reports/M1-acceptance.json \
        --out experiments/reports/experiment-report.html
"""

from __future__ import annotations

import argparse
import html
import json
from pathlib import Path
from typing import Any

BG = "#f7f8fa"
FG = "#1f2329"
MUTED = "#646a73"
ACCENT = "#2f6fed"
GRID = "#e5e6eb"
WARM = "#d46b08"


def esc(s: Any) -> str:
    return html.escape(str(s))


def svg_hist(hist: dict[str, Any], color: str, width: int = 520, height: int = 190) -> str:
    counts = hist.get("counts", [])
    edges = hist.get("edges", [])
    if not counts:
        return "<p>无数据</p>"
    pad_l, pad_b, pad_t = 46, 30, 12
    plot_w = width - pad_l - 12
    plot_h = height - pad_b - pad_t
    mx = max(counts) or 1
    parts = [
        f'<svg viewBox="0 0 {width} {height}" width="100%" role="img" aria-label="分布直方图">',
        f'<rect x="0" y="0" width="{width}" height="{height}" fill="#ffffff"/>',
    ]
    for i in range(5):
        y = pad_t + plot_h * i / 4
        parts.append(f'<line x1="{pad_l}" y1="{y:.1f}" x2="{width-12}" y2="{y:.1f}" stroke="{GRID}"/>')
        parts.append(
            f'<text x="{pad_l-6}" y="{y+4:.1f}" text-anchor="end" font-size="10" fill="{MUTED}">'
            f'{int(mx*(4-i)/4)}</text>'
        )
    bw = plot_w / len(counts)
    for i, c in enumerate(counts):
        bh = plot_h * c / mx
        x = pad_l + i * bw
        y = pad_t + plot_h - bh
        parts.append(f'<rect x="{x+1:.1f}" y="{y:.1f}" width="{bw-2:.1f}" height="{bh:.1f}" fill="{color}" opacity="0.85"/>')
    for i in range(0, len(edges), max(1, len(edges) // 5)):
        x = pad_l + i * bw
        parts.append(
            f'<text x="{x:.1f}" y="{height-8}" text-anchor="middle" font-size="10" fill="{MUTED}">'
            f'{edges[i]:.2g}</text>'
        )
    parts.append("</svg>")
    return "".join(parts)


def svg_heatmap(counts: list[int], w: int, h: int, cell: int = 34) -> str:
    mx = max(counts, default=1)
    width = 34 + w * cell
    height = 30 + h * cell
    parts = [
        f'<svg viewBox="0 0 {width} {height}" width="100%" role="img" aria-label="线索位置热力图">',
        f'<rect width="{width}" height="{height}" fill="#ffffff"/>',
    ]
    for y in range(h):
        for x in range(w):
            v = counts[y * w + x]
            t = v / mx if mx else 0
            r = int(247 - 45 * t)
            g = int(250 - 105 * t)
            b = int(253 - 130 * t)
            px, py = 30 + x * cell, 26 + y * cell
            parts.append(f'<rect x="{px}" y="{py}" width="{cell-2}" height="{cell-2}" rx="3" fill="rgb({r},{g},{b})" stroke="{GRID}"/>')
            if v:
                parts.append(
                    f'<text x="{px+(cell-2)/2:.1f}" y="{py+(cell-2)/2+4:.1f}" text-anchor="middle" '
                    f'font-size="10" fill="{FG}">{v}</text>'
                )
    for x in range(w):
        parts.append(f'<text x="{30+x*cell+(cell-2)/2:.1f}" y="18" text-anchor="middle" font-size="10" fill="{MUTED}">{x}</text>')
    for y in range(h):
        parts.append(f'<text x="24" y="{26+y*cell+(cell-2)/2+4:.1f}" text-anchor="end" font-size="10" fill="{MUTED}">{y}</text>')
    parts.append("</svg>")
    return "".join(parts)


def svg_jaccard(matrix: list[list[float]], size: int, cell: int = 12) -> str:
    width = 32 + size * cell
    height = 30 + size * cell
    parts = [
        f'<svg viewBox="0 0 {width} {height}" width="100%" role="img" aria-label="Jaccard 相似度热图">',
        f'<rect width="{width}" height="{height}" fill="#ffffff"/>',
    ]
    for i in range(size):
        for j in range(size):
            v = matrix[i][j]
            if i == j:
                continue
            t = max(0.0, min(1.0, (v - 0.3) / 0.35))
            r = int(247 - 40 * t)
            g = int(250 - 120 * t)
            b = int(253 - 100 * t)
            parts.append(
                f'<rect x="{28+j*cell}" y="{26+i*cell}" width="{cell-1}" height="{cell-1}" '
                f'fill="rgb({r},{g},{b})"/>'
            )
    parts.append(f'<text x="{28+size*cell/2:.1f}" y="16" text-anchor="middle" font-size="10" fill="{MUTED}">样本索引（前 {size} 张）</text>')
    parts.append("</svg>")
    return "".join(parts)


def svg_scatter(rows: list[dict[str, Any]]) -> str:
    xs = [float(r["clue_gap_std"]) for r in rows]
    ys = [float(r["gf"]) for r in rows]
    if not xs:
        return "<p>无数据</p>"
    width, height = 520, 240
    pad_l, pad_b, pad_t = 50, 34, 12
    plot_w, plot_h = width - pad_l - 14, height - pad_b - pad_t
    x0, x1 = min(xs), max(xs)
    y0, y1 = min(ys), max(ys)
    if x1 == x0:
        x1 = x0 + 1
    if y1 == y0:
        y1 = y0 + 1
    parts = [
        f'<svg viewBox="0 0 {width} {height}" width="100%" role="img" aria-label="gf 与线索间隔散点图">',
        f'<rect width="{width}" height="{height}" fill="#ffffff"/>',
    ]
    for i in range(5):
        yy = pad_t + plot_h * i / 4
        parts.append(f'<line x1="{pad_l}" y1="{yy:.1f}" x2="{width-14}" y2="{yy:.1f}" stroke="{GRID}"/>')
        parts.append(
            f'<text x="{pad_l-6}" y="{yy+4:.1f}" text-anchor="end" font-size="10" fill="{MUTED}">'
            f'{y1-(y1-y0)*i/4:.2f}</text>'
        )
    for x, y in zip(xs, ys):
        px = pad_l + (x - x0) / (x1 - x0) * plot_w
        py = pad_t + plot_h - (y - y0) / (y1 - y0) * plot_h
        parts.append(f'<circle cx="{px:.1f}" cy="{py:.1f}" r="2.6" fill="{ACCENT}" opacity="0.5"/>')
    parts.append(f'<text x="{pad_l+plot_w/2:.1f}" y="{height-8}" text-anchor="middle" font-size="11" fill="{MUTED}">clue_gap_std</text>')
    parts.append(f'<text x="12" y="{pad_t+plot_h/2:.1f}" font-size="11" fill="{MUTED}" transform="rotate(-90 12 {pad_t+plot_h/2:.1f})">gf</text>')
    parts.append("</svg>")
    return "".join(parts)


def table(headers: list[str], rows: list[list[Any]]) -> str:
    head = "".join(f"<th>{esc(h)}</th>" for h in headers)
    body = "".join("<tr>" + "".join(f"<td>{esc(c)}</td>" for c in row) + "</tr>" for row in rows)
    return f'<table><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table>'


def card(title: str, body: str) -> str:
    return f'<section class="card"><h2>{esc(title)}</h2>{body}</section>'


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--summary", required=True, type=Path)
    ap.add_argument("--derived", required=True, type=Path)
    ap.add_argument("--heatmap", required=True, type=Path)
    ap.add_argument("--jaccard", required=True, type=Path)
    ap.add_argument("--acceptance", type=Path, default=None)
    ap.add_argument("--out", required=True, type=Path)
    args = ap.parse_args()

    summary = json.loads(args.summary.read_text(encoding="utf-8"))
    derived = [json.loads(l) for l in args.derived.read_text(encoding="utf-8").splitlines() if l.strip()]
    heat = json.loads(args.heatmap.read_text(encoding="utf-8"))
    jac = json.loads(args.jaccard.read_text(encoding="utf-8"))
    acc = json.loads(args.acceptance.read_text(encoding="utf-8")) if args.acceptance and args.acceptance.exists() else None

    mf = summary["manifest"]
    dist = summary["distributions"]
    overview = [
        ["实验 ID", mf["experiment_id"]],
        ["Git commit", mf["git_commit"]],
        ["Godot 版本", mf["godot_version"]],
        ["棋盘 / 目标线索", f"{mf['grid'][0]}x{mf['grid'][1]} / {mf['target_clues']}"],
        ["种子区间", f"{mf['seed_start']}..{mf['seed_start']+(mf['sample_count']-1)*mf['seed_step']}"],
        ["成功 / 失败", f"{summary['success_count']} / {summary['failed_count']}"],
        ["数据校验问题数", summary["validation_issue_count"]],
        ["线索布局重复率", f"{summary['duplicate_rate']:.2%}（{summary['duplicate_group_count']} 组）"],
        ["Jaccard 均值（{:,} 对）".format(summary["jaccard_pair_count"]), f"{summary['jaccard_mean']:.4f}"],
        ["唯一解求解节点中位数", dist["solver_nodes_final"]["median"]],
        ["gf 中位数 / p90", f"{dist['gf']['median']} / {dist['gf']['p90']}"],
        ["线索数字间隔标准差中位数", dist["clue_gap_std"]["median"]],
        ["生成尝试次数中位数", dist["attempts"]["median"]],
        ["单关生成耗时中位数（ms）", dist["generation_time_ms"]["median"]],
    ]

    if acc is None:
        acc_body = "<p>未找到 M1 对照报告。</p>"
    else:
        verdict = "PASS（改造前后关卡完全一致）" if acc.get("passed") else "FAIL"
        acc_body = table(
            ["项", "结果"],
            [
                ["结论", verdict],
                ["基准 / 改造后行数", f"{acc.get('before_count')} / {acc.get('after_count')}"],
                ["缺失 / 多余种子", f"{len(acc.get('missing_seeds', []))} / {len(acc.get('extra_seeds', []))}"],
                ["字段差异数", acc.get("mismatch_count")],
            ],
        )

    corr_rows = [[k, "—" if v is None else f"{v:.4f}"] for k, v in summary["correlations"].items()]
    cov = summary["coverage"]
    coverage_rows = [
        ["行覆盖率均值", cov["row_coverage_mean"]],
        ["列覆盖率均值", cov["column_coverage_mean"]],
        ["象限线索密度均值", " / ".join(str(v) for v in cov["quadrant_density_mean"])],
    ]

    hist_cards = "".join(
        card(name, svg_hist(summary["histograms"][name], ACCENT if i % 2 == 0 else WARM))
        for i, name in enumerate(summary["histograms"])
    )
    dist_rows = [[k, f"{v['min']} / {v['median']} / {v['mean']} / {v['p90']} / {v['max']}"] for k, v in dist.items()]

    css = f"""
    :root {{ color-scheme: light; }}
    * {{ box-sizing: border-box; }}
    body {{ margin:0; background:{BG}; color:{FG}; font-family:"Microsoft YaHei","PingFang SC",system-ui,sans-serif; line-height:1.6; }}
    header {{ background:#fff; border-bottom:1px solid {GRID}; padding:28px 40px; }}
    h1 {{ margin:0 0 6px; font-size:26px; }}
    header p {{ margin:0; color:{MUTED}; font-size:13px; }}
    main {{ max-width:1180px; margin:0 auto; padding:24px 32px 60px; }}
    .card {{ background:#fff; border:1px solid {GRID}; border-radius:10px; padding:20px 24px; margin:0 0 20px; }}
    h2 {{ font-size:17px; margin:0 0 14px; }}
    table {{ border-collapse:collapse; width:100%; font-size:13px; }}
    th,td {{ border:1px solid {GRID}; padding:8px 10px; text-align:left; vertical-align:top; }}
    th {{ background:#f2f3f5; font-weight:600; }}
    .grid2 {{ display:grid; grid-template-columns:1fr 1fr; gap:20px; }}
    .grid4 {{ display:grid; grid-template-columns:repeat(2,1fr); gap:20px; }}
    .note {{ font-size:12px; color:{MUTED}; margin-top:10px; }}
    code {{ background:#f2f3f5; padding:2px 5px; border-radius:4px; font-size:12px; }}
    @media (max-width:900px) {{ .grid2,.grid4 {{ grid-template-columns:1fr; }} }}
    """

    parts = [
        "<!DOCTYPE html><html lang='zh-CN'><head><meta charset='utf-8'>",
        "<meta name='viewport' content='width=device-width,initial-scale=1'>",
        "<title>Digital Path 关卡生成实验报告</title>",
        f"<style>{css}</style></head><body>",
        "<header><h1>Digital Path 关卡生成实验报告</h1>",
        "<p>方案 B：Godot 生成 + Python 分析 · 10×10 / 60 线索 · 固定种子 300 张</p></header><main>",
        card("实验概览", table(["项", "结果"], overview)),
        card("M1 验收：实验接口不改变生成结果", acc_body),
        f'<div class="grid2">{card("线索位置热力图", svg_heatmap(heat["counts"], heat["width"], heat["height"]) + "<div class=\"note\">格内数字为该位置出现线索的关卡数。</div>")}{card("Jaccard 相似度热图（前 40 张）", svg_jaccard(jac["matrix"], jac["size"]) + "<div class=\"note\">颜色越深，两张关卡线索布局越相似。</div>")}</div>',
        card("搜索复杂度与线索分布直方图", f'<div class="grid4">{hist_cards}</div>'),
        card("分布统计（最小值 / 中位数 / 均值 / P90 / 最大值）",
             table(["指标", "统计值"], dist_rows)
             + f'<div class="note">{esc(summary.get("metric_notes", {}).get("gf", ""))}</div>'
             + f'<div class="note">{esc(summary.get("metric_notes", {}).get("clue_gap", ""))}</div>'),
        f'<div class="grid2">{card("线索覆盖度", table(["指标", "值"], coverage_rows))}{card("相关性（Pearson r）", table(["指标对", "r"], corr_rows))}</div>',
        card("gf × clue_gap_std 散点", svg_scatter(derived)),
        card(
            "数据文件与复现",
            "<p>原始数据：<code>experiments/baseline/M1-before-20261205.jsonl</code> 与 "
            "<code>M1-after-20261205.jsonl</code>；派生指标：<code>experiments/analysis/out/derived.jsonl</code>；"
            "汇总：<code>summary.json</code>。</p>"
            "<p>复现命令：<code>python experiments/analysis/main.py --input &lt;jsonl&gt; --manifest &lt;manifest&gt; "
            "--out experiments/analysis/out</code>，再运行本脚本生成报告。</p>"
            "<div class='note'>过程类指标（attempts、solver_calls、generation_time_us）在基准快照中为 null，"
            "仅改造后快照包含；M1 对照不比较这些字段。</div>",
        ),
        "</main></body></html>",
    ]
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text("".join(parts), encoding="utf-8")
    print(f"[report] 已生成 {args.out}")


if __name__ == "__main__":
    main()
