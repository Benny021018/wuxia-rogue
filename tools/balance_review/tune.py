"""試算：在記憶體裡套用一組數值修改，跑 review.py 的評估，不動 data/*.csv。

用法：python3 tools/balance_review/tune.py --runs 300 --scenario s1
敵人側的修改（stages.csv 的 minion_budget_mult）以「清場時間 ∝ 敵人總血量」處理：基準 DPS 乘上同一個倍率。
"""
import argparse
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import review  # noqa: E402

bal = review.bal

SCENARIOS = {
    "base": {},
    "s1": {
        "rarity.*.lv5_ratio": 1.4,
        "gacha.weapon_levelup_pct": 32,
        "realms.dmg_hp": [0, 3, 6, 9, 13, 18, 24, 31, 39],
        "shop.shrine_free_per_stage": "1|2|2|1",
        "enemy.1": 0.66 / 0.51,
    },
    "s2": {
        "rarity.*.levelup_ratio": 0.7,
        "rarity.*.lv5_ratio": 1.5,
        "gacha.weapon_levelup_pct": 28,
        "realms.dmg_hp": [0, 3, 6, 9, 13, 18, 24, 31, 39],
        "shop.shrine_free_per_stage": "1|2|2|1",
        "enemy.1": 0.66 / 0.51,
        "enemy_growth": 1.038,
    },
    "s4": {
        "rarity.*.levelup_ratio": 0.7,
        "rarity.*.lv5_ratio": 1.5,
        "gacha.weapon_levelup_pct": 28,
        "realms.dmg_hp": [0, 3, 6, 9, 13, 18, 24, 31, 39],
        "shop.shrine_free_per_stage": "1|2|2|1",
        "enemy.1": 0.66 / 0.51,
        "enemy.4": 0.90,
        "enemy.5": 1.30,
        "enemy.6": 1.22,
        "enemy.7": 1.08,
        "enemy_growth": 1.038,
    },
    "s5": {
        "rarity.*.levelup_ratio": 0.7,
        "gacha.weapon_levelup_pct": 28,
        "realms.dmg_hp": [0, 3, 6, 9, 13, 18, 24, 31, 39],
        "shop.shrine_free_per_stage": "1|2|2|1",
        "enemy_r.1": 1.29,
        "enemy_r.4": 0.89,
        "enemy_r.5": 1.30,
        "enemy_r.6": 1.22,
        "enemy_r.7": 1.08,
        "enemy_growth": 1.038,
    },
    # 寫進 CSV 之後：玩家側的修改已在 data/*.csv，這裡只補敵人側（基準 DPS 與獎勵）
    "final": {
        "enemy_r.1": 0.66 / 0.51,
        "enemy_r.4": 0.89,
        "enemy_r.5": 1.30,
        "enemy_r.6": 3.34 / 2.74,
        "enemy_r.7": 3.19 / 2.95,
        "enemy_growth": 1.042,
    },
    "m1": {
        "shop.shrine_free_per_stage": "1|2|2|1",
        "enemy_r.1": 0.66 / 0.51,
        "enemy_r.4": 0.89,
        "enemy_r.5": 1.30,
        "enemy_r.6": 3.34 / 2.74,
        "enemy_r.7": 3.19 / 2.95,
        "enemy_growth": 1.042,
    },
    "s3": {
        "gacha.martial_slots": 7,
        "gacha.weapon_levelup_pct": 30,
        "realms.dmg_hp": [0, 3, 6, 9, 13, 18, 24, 31, 39],
        "shop.shrine_free_per_stage": "1|2|2|1",
        "enemy.1": 0.66 / 0.51,
        "enemy_growth": 1.040,
    },
}


def apply(d, ref, sc):
    ref = dict(ref)
    for k, v in sc.items():
        kind, _, key = k.partition(".")
        if kind == "rarity":
            rar, col = key.split(".")
            for r in (d.rarity if rar == "*" else [rar]):
                d.rarity[r][col] = str(v)
        elif kind == "gacha":
            d.gacha[key] = str(v)
        elif kind == "shop":
            d.shop[key] = str(v)
        elif kind == "mc":
            d.mc[key] = str(v)
        elif kind == "realms":
            for row, x in zip(d.realms, v):
                row["dmg_pct"] = row["max_hp_pct"] = str(x)
        elif kind == "acu":                      # acu.<point_id>.<col>
            pid, col = key.split(".")
            for row in d.acupoints:
                if row["point_id"] == pid:
                    row[col] = str(v)
        elif kind == "meridian":                 # meridian.<id>.<col>
            mid, col = key.split(".")
            d.meridians[mid][col] = str(v)
        elif kind == "enemy_growth":             # combat_config.enemy_hp_growth 由 1.030 改成 v
            r = float(v) / 1.030
            for st in ref:
                ref[st] = ref[st] * r ** (st - 1)
        elif kind == "enemy_r":                  # 敵人數量或威脅改變：血量、真氣、銀兩、掉落數一起乘（獎勵與 threat 成正比）
            st = int(key)
            ref[st] = ref[st] * float(v)
            d.xiuwei[st] *= float(v)
            d.gold[st] *= float(v)
            d.minions[st] = round(d.minions[st] * float(v))
        elif kind == "enemy":                    # enemy.<stage> = 敵人血量倍率
            ref[int(key)] = ref[int(key)] * float(v)
        else:
            raise KeyError(k)
    return d, ref


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=300)
    ap.add_argument("--scenario", default="base")
    ap.add_argument("--json", help="直接給一組修改（JSON 字串），覆蓋 --scenario")
    args = ap.parse_args()
    ref = {int(k): v for k, v in json.load(open(os.path.join(HERE, "ref_dps.json"), encoding="utf-8")).items()}
    sc = json.loads(args.json) if args.json else SCENARIOS[args.scenario]
    d, ref = apply(bal.Data(), ref, sc)
    res = review.evaluate(d, ref, args.runs)
    out = os.path.join(HERE, f"tune_{args.scenario}.json")
    json.dump({"scenario": sc, **res}, open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    worst = max(abs(r["clear_p50"] / r["target_s"] - 1) for r in res["rows"])
    slow = max(r["clear_p10"] / r["target_s"] - 1 for r in res["rows"])
    print(f"{args.scenario}: P50 最大偏差 {worst:+.1%}，P10 最慢 +{slow:.1%}")
    for r in res["rows"]:
        print(f"{r['stage']:>2} 目標{r['target_s']:>4.0f} P50 {r['clear_p50']:>5.1f} ({r['clear_p50']/r['target_s']-1:+.0%}) P10 {r['clear_p10']:>5.1f} "
              f"差距 {r['spread_p90_p10']:.2f} 兵{r['share_weapon']+r['share_affix']:.2f} 配{r['share_gear']:.2f} 武{r['share_martial']:.2f} 脈{r['share_meridian']:.2f} 境{r['realm']:.1f}")
    print("跳動：", {k: round(v, 1) for k, v in res["big_jumps_per_run"].items()}, "剩餘銀兩", round(res["totals"].get("gold_end", 0)))


if __name__ == "__main__":
    main()
