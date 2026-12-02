"""before.json（修改前）與 after.json（修改後）的對照圖。用法：python3 tools/balance_review/make_figures.py"""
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
GREY, BLUE = "#9a9a9a", "#2f6db5"
HERE = os.path.dirname(os.path.abspath(__file__))
FIG = os.path.join(HERE, "figures")
os.makedirs(FIG, exist_ok=True)
B = json.load(open(os.path.join(HERE, "before.json"), encoding="utf-8"))["rows"]
A = json.load(open(os.path.join(HERE, "after.json"), encoding="utf-8"))["rows"]

# 1. 清場時間 ÷ 目標（P50 點、P10–P90 誤差線）
fig, ax = plt.subplots(figsize=(10, 4.3))
for rows, color, dx, label in ((B, GREY, -0.15, "修改前"), (A, BLUE, 0.15, "修改後")):
    x = [r["stage"] + dx for r in rows]
    y = [100 * r["clear_p50"] / r["target_s"] for r in rows]
    lo = [100 * (r["clear_p50"] - r["clear_p90"]) / r["target_s"] for r in rows]
    hi = [100 * (r["clear_p10"] - r["clear_p50"]) / r["target_s"] for r in rows]
    ax.errorbar(x, y, yerr=[lo, hi], fmt="o", color=color, ms=4, capsize=2, lw=1, label=f"{label}（點＝P50，線＝快 10%～慢 10% 的玩家）")
ax.axhspan(90, 110, color=BLUE, alpha=0.07, label="目標 ±10%")
ax.axhline(100, color="k", lw=0.8)
ax.set_xticks(range(1, 21))
ax.set_xlabel("區域")
ax.set_ylabel("清場時間 ÷ 目標（%）")
ax.set_title("每一區的清場時間：修改後 P50 都在目標 ±7% 內，最慢 10% 的玩家不超過 +21%")
ax.legend(fontsize=8, loc="upper right")
fig.tight_layout()
fig.savefig(os.path.join(FIG, "clear_vs_target.png"))
plt.close(fig)

# 2. 戰力來源佔比（修改後）
keys = [("share_weapon", "本命兵器（含淬煉）"), ("share_affix", "兵器詞條"), ("share_gear", "配件"), ("share_martial", "武學（天機輪＋商人）"), ("share_meridian", "經脈")]
colors = ["#2f6db5", "#8fb3e0", "#3a9a5b", "#e07b28", "#9a5cf0"]
fig, ax = plt.subplots(figsize=(10, 4))
x = [r["stage"] for r in A]
bottom = [0] * len(A)
tot = [sum(r[k] for k, _ in keys) for r in A]   # 各來源是區域結算後的值，正規化成合計 100%
for (k, name), c in zip(keys, colors):
    v = [100 * r[k] / t for r, t in zip(A, tot)]
    ax.bar(x, v, bottom=bottom, color=c, label=name, width=0.75)
    bottom = [b + y for b, y in zip(bottom, v)]
ax.set_xticks(range(1, 21))
ax.set_ylim(0, 100)
ax.set_xlabel("區域")
ax.set_ylabel("佔總 DPS（%）")
ax.set_title("修改後的戰力來源（第 20 區）：武學 52%、配件 17%、經脈 17%、兵器含詞條 14%")
ax.legend(fontsize=8, ncol=5, loc="upper center", bbox_to_anchor=(0.5, -0.15))
fig.tight_layout()
fig.savefig(os.path.join(FIG, "power_sources.png"))
plt.close(fig)
print("figures ->", FIG)
