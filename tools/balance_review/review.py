"""《天魔劫》整體戰力評估：兵器、配件、天機輪武學、經脈，一起看。

和 tools/balance/sim.py 的差別：sim.py 的掉落仍是「武器」，但遊戲現在掉的是配件
（護符、腰牌、玉珮：本體詞條＋1–4 條詞條，game.gd 的 roll_gear_drop／make_gear）。
這裡繼承 sim.py 的 Run，只把掉落換成配件並加上鐵匠重鑄配件，其他規則（天機輪、
商人、兵器淬煉、經脈）完全沿用。基準（舊規則 DPS）也沿用 sim.py。

用法：
    python3 tools/balance_review/review.py                  # 目前的 data/*.csv
    python3 tools/balance_review/review.py --runs 800 --out base.json
評估指標見 report()；結果寫成 JSON 給報告與比較用。
"""
import argparse
import json
import os
import random
import statistics
import sys
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tools", "balance"))
import sim as bal  # noqa: E402

OFF = bal.OFFENSE_STATS
SLOTS = ("charm", "token", "jade")


def load_accessories():
    import csv
    with open(os.path.join(ROOT, "data", "accessories.csv"), encoding="utf-8") as f:
        return {r["acc_id"]: r for r in csv.DictReader(f)}


class GearRun(bal.Run):
    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.acc = load_accessories()
        self.gear = {s: None for s in SLOTS}
        self.jumps = []            # (區, 來源, 跳幅比例)

    # ---- 配件
    def roll_one(self, aid):
        r = self.d.affixes[aid]
        return (aid, self.rng.uniform(float(r["min"]), float(r["max"])) * self.affix_tier(r))

    def make_gear(self, rank):
        acc_id = self.rng.choice(sorted(self.acc))
        row = self.acc[acc_id]
        base = self.roll_one(row["base_affix"])
        wid = self.weapons[0]["id"]
        rt = self.d.weapons[wid]["range_type"]
        pool = [(k, float(r["weight"])) for k, r in self.d.affixes.items()
                if k != row["base_affix"] and not (r["range_type"] == "melee" and rt == "ranged" or r["range_type"] == "ranged" and rt == "melee")]
        aff = []
        for _ in range(min(self.affix_count(rank), len(pool))):
            k = self.rng.choices([p[0] for p in pool], [p[1] for p in pool])[0]
            pool = [p for p in pool if p[0] != k]
            aff.append(self.roll_one(k))
        return {"kind": "gear", "id": acc_id, "slot": row["slot"], "base": base, "aff": aff, "ref": 0}

    def gear_value(self, g):
        if g is None:
            return 0.0
        return 10 * sum(self.d.affix_points(a) for a in [g["base"]] + g["aff"] if self.d.affixes[a[0]]["stat_id"] in OFF)

    def gear_total(self):
        return sum(self.gear_value(g) for g in self.gear.values())

    def drops(self, stage):
        out = []
        luck = 1.0
        for rank, n in (("minion", self.d.minions[stage]), ("elite", self.d.elites[stage]), ("boss", self.d.bosses[stage])):
            p = min(1.0, self.d.s("drop_chance_" + rank) * luck)
            for _ in range(n):
                if self.rng.random() < p:
                    out.append(self.make_gear(rank))
        return out

    def consider_drop(self, item):
        self.log["drops"] += 1
        cur = self.gear[item["slot"]]
        if cur is None or self.gear_value(item) > self.gear_value(cur):
            before = self.dps()
            self.gear[item["slot"]] = item
            self.log["drops_taken"] += 1
            self._jump("gear", before)

    def gear_reforge_cost(self, g):
        if g is None or not g["aff"]:
            return None
        return self.d.s("reforge_cost_base") * (1 + self.d.s("reforge_cost_growth")) ** g["ref"] * self.price_mult()

    def expected_gear_aff(self, g, samples=24):
        vals = []
        for _ in range(samples):
            t = dict(g)
            t["aff"] = self.make_gear_affixes(g, len(g["aff"]))
            vals.append(self.gear_value(t))
        return statistics.mean(vals)

    def make_gear_affixes(self, g, n):
        base_id = g["base"][0]
        rt = self.d.weapons[self.weapons[0]["id"]]["range_type"]
        pool = [(k, float(r["weight"])) for k, r in self.d.affixes.items()
                if k != base_id and not (r["range_type"] == "melee" and rt == "ranged" or r["range_type"] == "ranged" and rt == "melee")]
        aff = []
        for _ in range(min(n, len(pool))):
            k = self.rng.choices([p[0] for p in pool], [p[1] for p in pool])[0]
            pool = [p for p in pool if p[0] != k]
            aff.append(self.roll_one(k))
        return aff

    # ---- 戰力
    def dps(self):
        return super().dps() + (self.gear_total() if self.new else 0.0)

    def parts(self):
        p = super().parts()
        p["gear"] = self.gear_total() if self.new else 0.0
        return p

    def gold_mult(self):
        g = 100 * (super().gold_mult() - 1)
        for it in self.gear.values():
            if it:
                g += sum(a[1] for a in [it["base"]] + it["aff"] if self.d.affixes[a[0]]["stat_id"] == "gold_gain_pct")
        return 1 + g / 100

    def _jump(self, src, before):
        after = self.dps()
        if before > 0 and after > before:
            self.jumps.append((self.stage, src, after / before - 1))

    # ---- 記錄各來源的跳幅
    def apply(self, cand):
        before = self.dps()
        super().apply(cand)
        self._jump("martial" if cand[0] == "M" else "weapon", before)

    def spend_zhenqi(self):
        before = self.dps()
        super().spend_zhenqi()
        self._jump("meridian", before)

    # ---- 一區結算後的花錢（同 sim.py，多了重鑄配件）
    def shop(self, rest_stop):
        n_draws = 0
        if self.free_shrine:
            self.free_draws()
        if rest_stop and self.new:
            self.restock()
        while True:
            options = []
            c = self.draw_cost(n_draws)
            if self.gold >= c and not self.free_shrine:
                est = statistics.mean(max([self.gain(x) for x in self.roll(pity=False)] or [0]) for _ in range(4))
                options.append((est / c, "draw", c, None))
            if rest_stop and self.new:
                for i, w in enumerate(self.weapons):
                    uc = self.upgrade_cost(w)
                    if uc is not None and self.gold >= uc:
                        held = self.weapon_value(w) >= max(self.weapon_value(x) for x in self.weapons)
                        g = self.d.eff_dps(w["id"]) * self.d.g("weapon_levelup_pct") / 100 if held else 0.0
                        options.append((g / uc, "upgrade", uc, i))
                    rc = self.reforge_cost(w)
                    if rc is not None and self.gold >= rc:
                        cur = 10 * sum(self.d.affix_points(a) for a in w["aff"] if self.d.affixes[a[0]]["stat_id"] in OFF)
                        g = max(0.0, self.expected_affix_value(w) - cur)
                        options.append((g / rc, "reforge", rc, i))
                for slot, it in self.gear.items():
                    rc = self.gear_reforge_cost(it)
                    if rc is not None and self.gold >= rc:
                        g = max(0.0, self.expected_gear_aff(it) - self.gear_value(it))
                        options.append((g / rc, "reforge_gear", rc, slot))
                for j, mid in enumerate(self.stock):
                    if mid is None:
                        continue
                    p = self.martial_price(mid)
                    lv = self.martial.get(mid, 0)
                    if self.gold >= p and lv < 5 and (lv > 0 or len(self.martial) < int(self.d.g("martial_slots"))):
                        g = 10 * self.d.c("offense_share") * (self.d.martial_points(mid, lv + 1) - self.d.martial_points(mid, lv))
                        options.append((g / p, "merchant", p, j))
            options = [o for o in options if o[0] > 0]
            if not options:
                break
            _, kind, cost, arg = max(options, key=lambda o: o[0])
            self.gold -= cost
            self.log["spend_" + kind] += cost
            self.log["n_" + kind] += 1
            before = self.dps()
            if kind == "upgrade":
                self.weapons[arg]["lv"] += 1
                self._jump("weapon", before)
            elif kind == "reforge":
                w = self.weapons[arg]
                w["aff"] = self.roll_affixes(w["id"], len(w["aff"]))
                w["ref"] += 1
            elif kind == "reforge_gear":
                it = self.gear[arg]
                it["aff"] = self.make_gear_affixes(it, len(it["aff"]))   # 和遊戲一樣直接覆蓋
                it["ref"] += 1
                self._jump("gear", before)
            elif kind == "merchant":
                mid = self.stock[arg]
                self.martial[mid] = self.martial.get(mid, 0) + 1
                self.stock[arg] = None
                self._jump("martial", before)


def simulate(d, runs, seed=7):
    rng = random.Random(seed)
    curves, logs, jumps = defaultdict(list), [], []
    parts = defaultdict(lambda: defaultdict(list))
    for i in range(runs):
        r = GearRun(d, "new", rng, start_wid=bal.FEATURED[i % len(bal.FEATURED)])
        for row in r.play():
            curves[row["stage"]].append(row["dps"])
            for k in ("weapon", "affix", "gear", "martial", "meridian", "realm"):
                parts[row["stage"]][k].append(row[k])
        logs.append(r.log)
        jumps.append(r.jumps)
    return curves, logs, parts, jumps


def q(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(p * len(xs)))]


def evaluate(d, ref, runs):
    new, logs, parts, jumps = simulate(d, runs)
    rows = []
    for s in range(1, 21):
        t = d.target[s]
        p10, p50, p90 = q(new[s], 0.1), q(new[s], 0.5), q(new[s], 0.9)
        m = statistics.mean(new[s])
        rows.append({
            "stage": s, "target_s": t, "ref_dps": round(ref[s], 1),
            "p10": round(p10, 1), "p50": round(p50, 1), "p90": round(p90, 1),
            "clear_p50": round(t * ref[s] / p50, 1), "clear_p10": round(t * ref[s] / p10, 1), "clear_p90": round(t * ref[s] / p90, 1),
            "spread_p90_p10": round(p90 / p10, 3),
            **{"share_" + k: round(statistics.mean(parts[s][k]) / m, 3) for k in ("weapon", "affix", "gear", "martial", "meridian")},
            "realm": round(statistics.mean(parts[s]["realm"]), 2),
        })
    tot = defaultdict(float)
    for lg in logs:
        for k, v in lg.items():
            tot[k] += v / len(logs)
    # 獎勵節奏：每局 ≥5% 的戰力跳動次數，按來源
    big = defaultdict(float)
    for js in jumps:
        for (_, src, g) in js:
            if g >= 0.05:
                big[src] += 1 / len(jumps)
    return {"rows": rows, "totals": dict(tot), "big_jumps_per_run": dict(big)}


def old_reference(runs):
    old_d = bal.Data(rev="440139b")
    old, _, _ = bal.simulate(old_d, "old", runs)
    return {s: statistics.median(v) for s, v in old.items()}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=800)
    ap.add_argument("--out", default=os.path.join(HERE, "current.json"))
    ap.add_argument("--ref", default=os.path.join(HERE, "ref_dps.json"), help="舊規則基準快取（不存在就重算）")
    args = ap.parse_args()
    if os.path.exists(args.ref):
        ref = {int(k): v for k, v in json.load(open(args.ref, encoding="utf-8")).items()}
    else:
        ref = old_reference(args.runs)
        json.dump(ref, open(args.ref, "w", encoding="utf-8"), indent=1)
    res = evaluate(bal.Data(), ref, args.runs)
    json.dump(res, open(args.out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print(f"{'區':>2} {'目標':>4} {'P50清場':>7} {'P10慢':>6} {'P90快':>6} {'差距':>5} {'兵器':>5} {'詞條':>5} {'配件':>5} {'武學':>5} {'經脈':>5} {'境界':>4}")
    for r in res["rows"]:
        print(f"{r['stage']:>2} {r['target_s']:>4.0f} {r['clear_p50']:>7.1f} {r['clear_p10']:>6.1f} {r['clear_p90']:>6.1f} {r['spread_p90_p10']:>5.2f} "
              f"{r['share_weapon']:>5.2f} {r['share_affix']:>5.2f} {r['share_gear']:>5.2f} {r['share_martial']:>5.2f} {r['share_meridian']:>5.2f} {r['realm']:>4.1f}")
    t = res["totals"]
    print("配件掉落 %.1f、換上 %.1f；花費：" % (t.get("drops", 0), t.get("drops_taken", 0)),
          {k[6:]: round(v) for k, v in t.items() if k.startswith("spend_")}, "剩餘 %.0f" % t.get("gold_end", 0))
    print("每局 ≥5% 的戰力跳動：", {k: round(v, 1) for k, v in res["big_jumps_per_run"].items()})


if __name__ == "__main__":
    main()
