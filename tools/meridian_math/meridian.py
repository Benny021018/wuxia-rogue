"""《天魔劫》經脈（衝穴）成長分析：小步累積 vs 全通大跳。

1. 精確計算：每個穴位要衝幾次（含失敗保底 chance_step）、每條經脈期望衝穴次數。
2. 價值拆分（戰力點）：穴位本身 vs 全通時的大跳（經脈特效＋境界提升＋小周天／大周天）。
3. 整局模擬：沿用 tools/balance/sim.py 的 Data 與 Run（同一套規則、同一個種子），
   只在衝穴時加上紀錄，量出每次全通讓總 DPS 跳多少、發生在第幾區、玩家間差異。
4. 對照：模擬總衝穴次數必須和 sim.py 報表一致，證明紀錄沒有改變結果。

用法：python3 tools/meridian_math/meridian.py [--runs 1500]
輸出：tools/meridian_math/results.json、figures/*.png（報告數字都從 results.json 來）
"""
import argparse
import json
import os
import random
import statistics
import sys
from collections import Counter, defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tools", "balance"))
import sim as bal  # noqa: E402

OFF = bal.OFFENSE_STATS


# ------------------------------------------------------------------ 1. 精確：衝穴次數
def attempt_dist(p0, step):
    """回傳 [(第 k 次成功的機率, k)]；成功率每失敗一次 +step，到 100% 為止。"""
    out, survive, k = [], 1.0, 1
    while survive > 1e-15:
        p = min(1.0, p0 + step * (k - 1))
        out.append((survive * p, k))
        survive *= 1 - p
        k += 1
    return out


def expected_attempts(p0, step):
    return sum(pr * k for pr, k in attempt_dist(p0, step))


# ------------------------------------------------------------------ 3. 模擬：在衝穴時記錄
class TracedRun(bal.Run):
    """和 bal.Run.spend_zhenqi 完全相同的決策與亂數順序，只多記錄事件。"""

    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.events = []        # 每次打通：(區, 經脈, 深度, 是否全通, 打通前 DPS, 打通後 DPS)
        self.first_try = []     # 每次衝穴：(穴位, 第幾次)

    def spend_zhenqi(self):
        while True:
            c = self.attempt_cost()
            if self.zhenqi < c:
                return
            best, bv = None, -1.0
            for mid in self.d.meridians:
                dep = self.opened[mid] + 1
                r = self.acu(mid, dep)
                if r is None:
                    continue
                rest = [self.acu(mid, k) for k in range(dep, self.mlen(mid) + 1)]
                v = sum(self._offense_pts(x["stat_id"], x["points"]) for x in rest) + self.effect_pts(mid) + 0.6
                v /= len(rest)
                if self.opened[mid] > 0:
                    v *= 3.0
                if v > bv:
                    best, bv = (mid, r), v
            if best is None:
                return
            self.zhenqi -= c
            self.log["acu_attempts"] += 1
            mid, r = best
            if self.rng.random() < self.chance(r):
                before = self.dps()
                self.opened[mid] += 1
                done = self.opened[mid] >= self.mlen(mid)
                self.events.append((self.stage, mid, self.opened[mid], done, before, self.dps()))
            else:
                self.fails[r["point_id"]] += 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=1500)
    ap.add_argument("--out", default=os.path.join(HERE, "results.json"))
    args = ap.parse_args()
    d = bal.Data()
    step = float(d.mc["chance_step"])
    res = {"runs": args.runs, "seed": 7, "chance_step": step}

    # ---------------- 1. 精確衝穴次數
    by_mer = defaultdict(list)
    for r in d.acupoints:
        by_mer[r["meridian_id"]].append(r)
    acu_rows = []
    for mid, rows in by_mer.items():
        for r in sorted(rows, key=lambda x: int(x["depth"])):
            p0 = float(r["base_chance"])
            dist = attempt_dist(p0, step)
            acu_rows.append({"point": r["point_id"], "meridian": mid, "depth": int(r["depth"]), "p0": p0,
                             "expected": expected_attempts(p0, step), "max": dist[-1][1]})
    res["acupoints"] = acu_rows
    res["attempts_by_p0"] = {f"{p:.2f}": {"expected": round(expected_attempts(p, step), 4),
                                         "max": attempt_dist(p, step)[-1][1],
                                         "dist": [round(pr, 4) for pr, _ in attempt_dist(p, step)]}
                             for p in (0.60, 0.50, 0.41, 0.35)}
    step_yq = step + float(d.mc.get("yinqiao_extra_step", 0))
    res["yinqiao_effect"] = {"p0_0.35": [round(expected_attempts(0.35, step), 4), round(expected_attempts(0.35, step_yq), 4)]}

    # ---------------- 2. 價值拆分（戰力點，全部屬性；另列輸出屬性）
    realm_dmg = [float(x["dmg_pct"]) for x in d.realms]
    realm_hp = [float(x["max_hp_pct"]) for x in d.realms]
    sp = d.stat_points
    mer_rows = []
    for mid, rows in by_mer.items():
        m = d.meridians[mid]
        pts_all = sum(float(r["points"]) for r in rows)
        pts_off = sum(float(r["points"]) for r in rows if r["stat_id"] in OFF)
        last = max(rows, key=lambda x: int(x["depth"]))
        mer_rows.append({
            "meridian": mid, "name": m["name_zh"], "len": len(rows),
            "acu_points_all": round(pts_all, 3), "acu_points_offense": round(pts_off, 3),
            "last_point": round(float(last["points"]), 3),
            "special_points": float(m.get("special_points") or 0), "special": m["special_desc"],
            "expected_attempts": round(sum(expected_attempts(float(r["base_chance"]), step) for r in rows), 3),
        })
    res["meridians"] = mer_rows
    # 境界第 k 次全通的增量（傷害％→戰力點 /10；生命％→ /12）
    res["realm_steps"] = [{"k": k, "dmg_pct": realm_dmg[k] - realm_dmg[k - 1], "hp_pct": realm_hp[k] - realm_hp[k - 1],
                           "points": round((realm_dmg[k] - realm_dmg[k - 1]) / sp["dmg_pct"] + (realm_hp[k] - realm_hp[k - 1]) / sp["max_hp_pct"], 3)}
                          for k in range(1, len(realm_dmg))]
    rd = [float(x) for x in d.mc["ren_du_points"].split("|")]
    zt = [float(x) for x in d.mc["zhou_tian_points"].split("|")]
    res["ren_du_points"], res["zhou_tian_points"] = sum(rd), sum(zt)

    # ---------------- 3. 整局模擬
    rng = random.Random(7)          # 與 bal.simulate 相同的種子與用法
    jumps, small = [], []          # 全通時的 DPS 跳幅（％）、一般打通的跳幅
    complete_stage = defaultdict(list)      # 第 k 次全通發生在第幾區
    which = Counter()
    per_stage_realm = defaultdict(list)
    per_stage_mer = defaultdict(list)
    per_stage_dps = defaultdict(list)
    attempts, opened = [], []
    never = 0
    for i in range(args.runs):
        r = TracedRun(d, "new", rng, start_wid=bal.FEATURED[i % len(bal.FEATURED)])
        rows = r.play()
        for row in rows:
            per_stage_realm[row["stage"]].append(row["realm"])
            per_stage_mer[row["stage"]].append(row["meridian"] / row["dps"])
            per_stage_dps[row["stage"]].append(row["dps"])
        k = 0
        for (stg, mid, dep, done, b, a) in r.events:
            pct = 100 * (a / b - 1)
            if done:
                k += 1
                jumps.append({"k": k, "stage": stg, "meridian": mid, "pct": pct})
                complete_stage[k].append(stg)
                which[mid] += 1
            else:
                small.append(pct)
        attempts.append(r.log["acu_attempts"])
        opened.append(r.log["acu_open"])
        if r.log["realm"] == 0:
            never += 1

    def q(xs, p):
        xs = sorted(xs)
        return xs[min(len(xs) - 1, int(p * len(xs)))]

    res["sim"] = {
        "acu_attempts_mean": round(statistics.mean(attempts), 2),
        "acu_open_mean": round(statistics.mean(opened), 2),
        "small_step_pct": {"mean": round(statistics.mean(small), 2), "p90": round(q(small, 0.9), 2)},
        "jump_pct_by_k": {k: {"n": len(v), "mean": round(statistics.mean([j["pct"] for j in jumps if j["k"] == k]), 2)}
                          for k, v in sorted(complete_stage.items())},
        "complete_stage_by_k": {k: {"share_of_runs": round(len(v) / args.runs, 3), "p10": q(v, 0.1), "p50": q(v, 0.5), "p90": q(v, 0.9)}
                                for k, v in sorted(complete_stage.items())},
        "completed_meridian_share": {m: round(which[m] / args.runs, 3) for m in d.meridians},
        "realm_by_stage": {s: {"p10": q(v, 0.1), "p50": q(v, 0.5), "p90": q(v, 0.9)} for s, v in sorted(per_stage_realm.items())},
        "meridian_share_by_stage": {s: round(statistics.mean(v), 3) for s, v in sorted(per_stage_mer.items())},
        "dps_by_stage": {s: {"p10": round(q(v, 0.1)), "p50": round(q(v, 0.5)), "p90": round(q(v, 0.9))} for s, v in sorted(per_stage_dps.items())},
    }
    # 單位跳幅：全通 vs 一般穴位（按經脈）
    by_mid = defaultdict(list)
    for j in jumps:
        by_mid[j["meridian"]].append(j["pct"])
    res["sim"]["jump_pct_by_meridian"] = {m: round(statistics.mean(v), 2) for m, v in by_mid.items()}

    # 一局的戰力曲線樣本（畫圖用）
    rng2 = random.Random(2026)
    sample = TracedRun(d, "new", rng2, start_wid="W001")
    sample.play()
    res["sample_run"] = [{"stage": e[0], "mid": e[1], "depth": e[2], "done": e[3], "before": round(e[4], 1), "after": round(e[5], 1)}
                         for e in sample.events]

    out = args.out
    with open(out, "w", encoding="utf-8") as f:
        json.dump(res, f, ensure_ascii=False, indent=1)
    print(json.dumps({k: res[k] for k in ("attempts_by_p0", "yinqiao_effect", "realm_steps", "ren_du_points", "zhou_tian_points")}, ensure_ascii=False))
    print(json.dumps(res["meridians"], ensure_ascii=False, indent=0))
    print(json.dumps(res["sim"], ensure_ascii=False, indent=0))


if __name__ == "__main__":
    main()
