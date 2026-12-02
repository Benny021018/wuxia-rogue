"""從 results.json 畫經脈分析的圖。用法：python3 tools/meridian_math/make_figures.py"""
import json
import logging
import os

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib import font_manager  # noqa: E402

logging.getLogger("matplotlib.font_manager").setLevel(logging.ERROR)
_have = {f.name for f in font_manager.fontManager.ttflist}
_font = next((f for f in ["Microsoft JhengHei", "PingFang TC", "Heiti TC", "Noto Sans CJK TC", "Noto Sans TC"] if f in _have), "DejaVu Sans")
plt.rcParams.update({"font.family": [_font, "DejaVu Sans"], "axes.unicode_minus": False, "figure.dpi": 120,
                     "axes.spines.top": False, "axes.spines.right": False, "axes.grid": True, "grid.alpha": 0.25})
BLUE, ORANGE, RED, GREY = "#2f6db5", "#e07b28", "#c63d3d", "#888888"

HERE = os.path.dirname(os.path.abspath(__file__))
FIG = os.path.join(HERE, "figures")
os.makedirs(FIG, exist_ok=True)
r = json.load(open(os.path.join(HERE, "results.json"), encoding="utf-8"))
NAME = {m["meridian"]: m["name"] for m in r["meridians"]}

# 1. 一局的戰力曲線：每打通一穴的 DPS 變化，全通標出來
ev = r["sample_run"]
fig, ax = plt.subplots(figsize=(9, 4.2))
x = list(range(1, len(ev) + 1))
ax.step(x, [e["after"] for e in ev], where="post", color=BLUE, lw=1.4, label="每打通一穴時的總 DPS（中間的大跳來自武學、兵器）")
for i, e in enumerate(ev, start=1):
    if e["done"]:
        g = 100 * (e["after"] / e["before"] - 1)
        ax.plot([i, i], [e["before"], e["after"]], color=RED, lw=3)
        ax.annotate(f"{NAME[e['mid']]}全通 +{g:.1f}%\n第 {e['stage']} 區", (i, e["after"]), textcoords="offset points",
                    xytext=(-10, 8), fontsize=8, color=RED, ha="right")
ax.set_xlabel("第幾個打通的穴位")
ax.set_ylabel("總 DPS（含兵器、武學）")
ax.set_title("一局的總 DPS：全通（紅線）的跳幅，比武學、兵器帶來的跳動還小")
ax.legend(fontsize=8, loc="upper left")
fig.tight_layout()
fig.savefig(os.path.join(FIG, "sample_run.png"))
plt.close(fig)

# 2. 第 k 次全通的跳幅 vs 一般穴位
s = r["sim"]
ks = sorted(s["jump_pct_by_k"], key=int)
vals = [s["jump_pct_by_k"][k]["mean"] for k in ks]
stages = [s["complete_stage_by_k"][k]["p50"] for k in ks]
fig, ax = plt.subplots(figsize=(7.5, 4))
bars = ax.bar([f"第 {k} 條\n(第 {st} 區)" for k, st in zip(ks, stages)], vals, color=ORANGE)
for b, v, k in zip(bars, vals, ks):
    share = s["complete_stage_by_k"][k]["share_of_runs"]
    ax.text(b.get_x() + b.get_width() / 2, v + 0.3, f"+{v:.1f}%" + ("" if share > 0.95 else f"\n({share:.0%} 的局)"),
            ha="center", fontsize=9)
ax.axhline(s["small_step_pct"]["mean"], color=GREY, ls="--", label=f"一般穴位平均 +{s['small_step_pct']['mean']:.1f}%")
ax.set_ylabel("全通那一刻總 DPS 增加")
ax.set_title("全通的「大提升」越來越小：第 5 條只剩一般穴位的一半")
ax.legend(fontsize=8)
fig.tight_layout()
fig.savefig(os.path.join(FIG, "jump_by_k.png"))
plt.close(fig)

# 3. 境界（全通條數）隨區域：P10/P50/P90
rb = s["realm_by_stage"]
st = sorted(rb, key=int)
fig, ax = plt.subplots(figsize=(8, 3.8))
p50 = [rb[k]["p50"] for k in st]
lo = [rb[k]["p50"] - rb[k]["p10"] for k in st]
hi = [rb[k]["p90"] - rb[k]["p50"] for k in st]
ax.errorbar([int(k) for k in st], p50, yerr=[lo, hi], fmt="o", color=BLUE, capsize=3, label="P50（誤差線 P10–P90）")
ax.set_xticks(range(1, 21))
ax.set_yticks(range(0, 9))
ax.axhline(8, color=RED, ls=":", lw=1)
ax.text(1, 7.6, "自然境／大周天：八脈全通（需約 27,400 真氣，一局約 15,000）", color=RED, fontsize=8)
ax.set_xlabel("區域（該區結束、衝完穴之後）")
ax.set_ylabel("全通經脈數（境界）")
ax.set_title("境界進度幾乎沒有個體差異：衝穴保底讓節奏很穩定")
ax.legend(fontsize=8, loc="lower right")
fig.tight_layout()
fig.savefig(os.path.join(FIG, "realm_by_stage.png"))
plt.close(fig)
print("figures ->", FIG)
