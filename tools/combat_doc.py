"""由 data/moves.csv、move_hits.csv、combat_state_config.csv、enemy_moves.csv、enemy_roles.csv、boss_phases.csv 產生 docs/combat-design.md。

    python3 tools/combat_doc.py
"""
import csv
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
rd = lambda n: list(csv.DictReader((ROOT / "data" / f"{n}.csv").open(encoding="utf-8")))
moves, hits, cfg = rd("moves"), rd("move_hits"), {r["key"]: r for r in rd("combat_state_config")}
chars = {r["char_id"]: r for r in rd("characters")}
feel = {r["key"]: r for r in rd("feel_config")}
ccfg = {r["key"]: r for r in rd("combat_config")}
enemies = rd("enemies")
emoves, eroles, bphases = rd("enemy_moves"), {r["role"]: r for r in rd("enemy_roles")}, rd("boss_phases")
KEYS = {"attack": "左鍵", "skill1": "右鍵", "skill2": "Q", "skill3": "E", "skill4": "R", "skill5": "1", "skill6": "2", "skill7": "3", "ult": "V"}
WEAPON = {"nangong": "太刀", "han": "巨劍", "tang": "柳葉飛刀"}
STYLE = {"nangong": "快、連段長、擅長把敵人挑空追打；靠無敵招閃避，破霸體手段少（拔刀・一閃、大招）。",
         "han": "慢、每一下都重、出招大多帶霸體可以硬換；破霸體手段最多（衝撞、擒殺、大招）。",
         "tang": "遠程、靠陷阱與毒霧控場、近身用燕返脫離；破霸體靠穿雲錐與大招。"}
SELF = {"": "", "armor": "霸體", "invincible": "無敵"}
f = lambda v: ("%g" % float(v))
c = lambda k: f(cfg[k]["value"])
pct = lambda k: f(float(cfg[k]["value"]) * 100) + "%"


def landings():
    """第幾次落地會直接起身（浮空效率低於門檻）。"""
    eff, n = 1.0, 0
    while True:
        n += 1
        eff *= float(cfg["air_eff_per_landing"]["value"])
        if eff < float(cfg["air_eff_min"]["value"]) or n > 20:
            return n
by = {}
for h in hits:
    by.setdefault(h["move_id"], []).append(h)
NAME = {cid: chars[cid]["name_zh"] for cid in ("nangong", "han", "tang")}
ROLE = {"nangong": "連段型", "han": "霸體重擊型", "tang": "遠程控場型"}
PLAN = {"nangong": "用挑月或普攻第三段起手，把對手留在空中打完整連段；危險時靠無敵招閃開。",
        "han": "頂著霸體硬換招，用破霸體招式拆掉對手的霸體，再用擊倒與範圍浮空收割。",
        "tang": "保持距離，用毒霧與絲網限制走位；被貼身時用燕返踢開並後撤。"}
WEAK = {"nangong": "破霸體手段只有拔刀・一閃與大招，遇到霸體對手要等冷卻。",
        "han": "出招慢、除了大招沒有無敵招式，打不到人時容易被繞背或風箏。",
        "tang": "沒有霸體，被近身後只有燕返與影遁兩招能脫身。"}


def key_of(m):
    return KEYS[m["action"]] + (f"（第 {m['slot'][-1]} 段）" if m["slot"].startswith("normal") else "")


def has(m, col):
    return any(h[col] == "1" for h in by.get(m["move_id"], []))


def count(cid, pred):
    return sum(1 for m in moves if m["char_id"] == cid and pred(m))


n_moves, n_hits = len(moves), len(hits)
L = ["# 《天魔劫》戰鬥設計文件", "",
     "第三人稱動作遊戲《天魔劫》的戰鬥規則。狀態體系參考《疾風之刃》的霸體、無敵與浮空連段，再依自己的需求調整。",
     f"目前有三個角色、{n_moves} 招、{n_hits} 段判定，可以單人闖關、區網雙人合作，以及區網 1v1 三命單挑。", "",
     "> 這份文件由 `tools/combat_doc.py` 從遊戲實際使用的資料表產生，文件上的數字就是遊戲裡的數字。", "",
     "## 目錄", "",
     "1. [設計目標](#1-設計目標)",
     "2. [六種角色狀態](#2-六種角色狀態)",
     "3. [每一下攻擊的五個屬性](#3-每一下攻擊的五個屬性)",
     "4. [防無限連與防圍毆](#4-防無限連與防圍毆)",
     "5. [霸體攻防](#5-霸體攻防)",
     "6. [擊退與站位](#6-擊退與站位)",
     "7. [三個角色的定位](#7-三個角色的定位)",
     "8. [浮空與連段](#8-浮空與連段)",
     "9. [1v1 單挑與雙人合作](#9-1v1-單挑與雙人合作)",
     "10. [完整招式表](#10-完整招式表)",
     "11. [敵人 AI](#11-敵人-ai)",
     "12. [操作](#12-操作)",
     "13. [附錄：資料與實作](#13-附錄資料與實作)", "",
     "## 1. 設計目標", "",
     "- **每一下攻擊都有明確後果。** 打中之後對手會硬直多久、會不會浮空、會不會倒地，都由招式資料決定，玩家可以預期。",
     "- **空中可以一直連，落地才收尾。** 空中追打不衰減，考驗玩家的手法；每碰到一次地板浮空效率就下降，效率太低落地直接起身。被連的人另有「金蟬脫殼」可以強制脫身。",
     "- **霸體與破霸體是核心攻防。** 霸體讓角色能硬吃攻擊出招，破霸體招式是它的解法；三個角色擁有的數量不同，形成各自的打法。",
     "- **玩家與敵人同一套規則。** 敵人會被挑空、追打，也能把玩家打出硬直與浮空；同一套規則直接用在玩家對玩家。", "",
     "## 2. 六種角色狀態", "",
     "```mermaid", "stateDiagram-v2", "    direction LR",
     '    state "正常" as N', '    state "受擊" as H', '    state "浮空" as A', '    state "倒地" as D', '    state "霸體" as R', '    state "無敵" as I',
     "    N --> H: 被打中", "    N --> A: 被浮空招打中", "    N --> D: 被擊倒招打中",
     "    H --> N: 硬直結束", "    H --> A: 被浮空招打中",
     "    A --> A: 空中再被打（不衰減）", "    A --> D: 落地（浮空效率仍夠）", "    A --> I: 落地（浮空效率太低）",
     "    H --> I: 金蟬脫殼", "    A --> I: 金蟬脫殼",
     "    D --> A: 倒地時被打", f"    D --> I: {c('hit_down_time_s')} 秒沒被打，起身",
     "    I --> N: 無敵結束", "    N --> I: 閃避或無敵招",
     "    N --> R: 使用霸體招", "    R --> N: 霸體結束", "    R --> H: 被破霸體招打中",
     "```", "",
     "| 狀態 | 能否操控 | 被打到會怎樣 | 怎麼結束 |", "|---|---|---|---|",
     "| 正常 | 可以 | 依招式進入受擊、浮空或倒地 | — |",
     "| 受擊 | 不行 | 重新計算硬直；浮空招照樣打浮空 | 硬直時間到，回到正常 |",
     f"| 浮空 | 不行 | 再往上彈，高度＝招式自己的高度×浮空效率，空中不衰減 | 落地時效率 ×{c('air_eff_per_landing')}；低於 {pct('air_eff_min')} 直接起身無敵，否則進入倒地 |",
     f"| 倒地 | 不行 | 重新浮空，至少彈起 {c('down_hit_launch_h_m')} 公尺（再乘浮空效率） | {c('hit_down_time_s')} 秒內沒被打就起身，起身無敵 {c('getup_invincible_s')} 秒 |",
     "", "敵人倒地時躺在起身動作的第一格；時間到先把起身動作播完（約 0.7 秒，播放倍率 `ai_getup_speed`），播完才會移動或出手，不會從地上直接接跑步。",
     "| 霸體 | 可以 | 照樣受傷並有頓幀，但不會被打斷 | 霸體時間到，或被破霸體招式打中 |",
     "| 無敵 | 可以 | 打不到、不受傷 | 無敵時間到 |", "",
     "**畫面提示**：霸體中的角色（玩家，以及平時就有霸體的精英、首領）沿畫面上的外輪廓描一圈線，寬度固定以畫面畫素計，不受距離影響；整圈同一個顏色，由全紅慢慢變成橙色再轉回紅色，來回循環。破霸體或霸體結束，線就消失。數值在 `data/feel_config.csv` 的 `armor_outline_*`，程式在 `scripts/armor_outline.gd`。無敵則是全身週期閃白。", "",
     "## 3. 每一下攻擊的五個屬性", "",
     "一招可以有很多段判定，每一段各自設定下面五個屬性。", "",
     "| 屬性 | 作用 | 設計用途 |", "|---|---|---|",
     "| 硬直時間 | 對手被打中後不能操控的秒數 | 決定這一下之後還能不能接下一招 |",
     "| 是否浮空 | 是否把站著的對手打上半空 | 區分連段起手招與一般招式 |",
     "| 浮空高度 | 打上去多高（公尺） | 越高，後面能接的招越多 |",
     "| 是否破霸體 | 能否打斷霸體中的對手 | 霸體的解法，數量少、冷卻長 |",
     "| 是否擊倒 | 是否讓站著的對手直接倒地 | 連段收尾，或製造倒地追打的機會 |", "",
     "「擊倒」是後來才加的屬性。最初只有浮空，而浮空落地就會起身，沒有任何招式能讓站著的對手進入倒地，倒地追打這條規則用不到，所以補上擊倒。", "",
     "## 4. 防無限連與防圍毆", "",
     "| 規則 | 數值 | 目的 |", "|---|---|---|",
     f"| 浮空效率 | 從 100% 開始，每碰到一次地板 ×{c('air_eff_per_landing')}，起身後恢復 | 空中可以一直連，但每落地一次，後面的浮空都變低 |",
     f"| 落地直接起身 | 浮空效率低於 {pct('air_eff_min')} 時，碰到地板立即起身並無敵 | 給連段一個硬性終點（目前是第 {landings()} 次落地） |",
     f"| 浮空最低高度 | 乘上效率後低於 {c('juggle_min_h_m')} 公尺就不再彈起 | 效率很低時，小托空招托不住人 |",
     f"| 空中被一般招式打到 | 只小彈 {c('air_hit_pop_h_m')} 公尺 | 不帶浮空的招式也能續連，但效率較差 |",
     f"| 起身無敵 | {c('getup_invincible_s')} 秒 | 倒地的人起身時不會被壓制到死 |",
     f"| 受擊保護 | 從受擊恢復後 {c('player_hit_guard_s')} 秒內再被打，只受傷、不硬直 | 玩家被一群敵人圍住時仍然能動 |",
     f"| 閃避 | 無敵 {c('dodge_invincible_s')} 秒，冷卻 {c('dodge_cd_s')} 秒 | 每個角色都有的基本脫身手段 |",
     f"| 金蟬脫殼（C） | 受擊或浮空時才能用：無敵 {c('burst_invincible_s')} 秒，震開半徑 {c('burst_radius_m')} 公尺內所有人 {c('burst_push_m')} 公尺，沒有霸體的人硬直 {c('burst_stun_s')} 秒 | 被連段時的保命手段 |",
     f"| 金蟬脫殼次數 | 每局開始 {c('burst_charges_start')} 次；氣血第一次掉到 {c('burst_refill_hp_pct')}% 以下時再補 1 次；擂台每條命重置 | 次數有限，要選對時機用 |", "",
     "一般小怪沒有任何防連段的保護，可以一直連到死；精英與首領靠常駐霸體：空窗結束後就算還在空中也不能再被挑起，落地直接起身。", "",
     "## 5. 霸體攻防", "",
     "- 玩家的霸體來自招式：招式資料標明霸體從第幾秒開始、到第幾秒結束。",
     f"- 精英與首領常駐霸體。被破霸體招式打中後有 {c('armor_break_s')} 秒空窗，這段時間可以打出硬直、浮空與倒地。",
     f"- 精英的硬直時間 ×{c('hitstun_elite_mult')}、首領 ×{c('hitstun_boss_mult')}，即使破了霸體，也不能像小怪一樣連到底。",
     f"- 大招全程無敵並帶破霸體，靠怒氣施放：命中 +{c('rage_per_hit')}、受擊 +{c('rage_per_hurt')}，集滿 {c('rage_max')}。", "",
     "## 6. 擊退與站位", "",
     "被打中的一方會往後退，退多遠由攻擊者這一下攻擊決定（招式表的「擊退」欄）。受擊、浮空、倒地被追打時都會退。", "",
     "| 規則 | 內容 | 目的 |", "|---|---|---|",
     "| 擊退方向 | 近戰往攻擊者的出招方向推；範圍招從中心往外推；飛行道具往飛行方向推 | 近戰連打時對手一直留在正前方 |",
     "| 擊退與位移配對 | 普攻每一段的擊退距離，不超過下一段往前踏的距離 | 連打時不會把對手推出攻擊範圍 |",
     f"| 位移不穿過目標 | 出招往前踏時，停在離目標邊緣 {c('lunge_stop_gap_m')} 公尺處 | 不會走到對手身後而揮空 |",
     "| 穿越招例外 | " + "、".join(m["name_zh"] for m in moves if m.get("lunge_pass") == "1") + " 可以穿過目標 | 保留繞背與脫身的手段 |",
     f"| 霸體減免 | 霸體吃招、或玩家受擊保護期間，只退原本的 {float(feel['knock_armor_mult']['value']) * 100:g}% | 霸體的人站得住 |",
     f"| 體型減免 | 精英只退 {float(feel['knock_mass_elite']['value']) * 100:g}%、首領 {float(feel['knock_mass_boss']['value']) * 100:g}% | 大型敵人不會被推著跑 |", "",
     f"敵人打玩家同樣有擊退：一般敵人 {c('enemy_push_m')} 公尺、精英 {c('enemy_push_elite_m')} 公尺、首領 {c('enemy_push_boss_m')} 公尺。", "",
     "## 7. 三個角色的定位", "",
     "| | " + " | ".join(f"{NAME[k]}（{WEAPON[k]}）" for k in NAME) + " |", "|---|---|---|---|",
     "| 定位 | " + " | ".join(ROLE[k] for k in NAME) + " |",
     "| 普攻段數 | " + " | ".join(str(count(k, lambda m: m["slot"].startswith("normal"))) for k in NAME) + " |",
     "| 自帶霸體的招式 | " + " | ".join(str(count(k, lambda m: m["self_state"] == "armor")) for k in NAME) + " |",
     "| 自帶無敵的招式 | " + " | ".join(str(count(k, lambda m: m["self_state"] == "invincible")) for k in NAME) + " |",
     "| 破霸體的招式 | " + " | ".join(str(count(k, lambda m: has(m, "break_armor"))) for k in NAME) + " |",
     "| 能浮空的招式 | " + " | ".join(str(count(k, lambda m: has(m, "launch"))) for k in NAME) + " |",
     "| 能擊倒的招式 | " + " | ".join(str(count(k, lambda m: has(m, "knockdown"))) for k in NAME) + " |",
     "| 打法 | " + " | ".join(PLAN[k] for k in NAME) + " |",
     "| 弱點 | " + " | ".join(WEAK[k] for k in NAME) + " |", "",
     "招式數量含普攻與大招。", ""]
# ---- 浮空與連段
L += ["## 8. 浮空與連段", "",
      "浮空有三個來源：", "",
      "1. **起手招**：把站著的對手打上半空。浮空高度決定後面能接幾下。",
      f"2. **托空招**：對手已經在空中時把它托住。任何攻擊打到浮空的對手都會讓它再彈起 {c('air_hit_pop_h_m')} 公尺；帶浮空屬性的招式用自己的高度。",
      f"3. **倒地追打**：對手倒地時被任何攻擊打到，都會彈起至少 {c('down_hit_launch_h_m')} 公尺，可以重新起連段。", "",
      "霸體中的對手不會被打浮空。", "",
      "| 角色 | 招式 | 按鍵 | 浮空高度 | 類型 | 用途 |", "|---|---|---|---|---|---|"]
PURPOSE = {"nan_n3": "普攻連段中自然把敵人帶離地面，第四段接著打", "nan_s1": "主要起手，最高，後面可接完整連段",
           "nan_s3": "空中托住：五下每下都把敵人往上帶，連段中段用", "nan_s6": "反擊成功時挑空，反守為攻",
           "nan_ult": "八連斬一路把敵人帶上去，最後一劍劈落倒地",
           "han_s1": "範圍起手：把周圍一圈敵人全部震起", "han_s7": "最高的範圍起手，落點周圍都浮空", "han_ult": "三記橫掃捲上半空，最後一擊劈落倒地",
           "tang_s1": "近身自保：踢飛貼臉的敵人並後撤", "tang_s6": "針雨把浮空的敵人釘在半空，遠距離續連", "tang_ult": "十二輪針雨托空，爆裂暗器炸落倒地"}
for m in moves:
    la = [h for h in by.get(m["move_id"], []) if h["launch"] == "1"]
    if not la:
        continue
    hs = sorted({float(h["launch_h_m"]) for h in la})
    opener = "起手" if max(hs) >= 1.0 else "托空"
    L.append(f"| {chars[m['char_id']]['name_zh']} | {m['name_zh']} | {key_of(m)} | {'～'.join(f(x) for x in hs)} m{'×' + str(len(la)) if len(la) > 1 else ''} | {opener} | {PURPOSE.get(m['move_id'], '')} |")
L += ["", "**連段範例（南宮逸）**", "",
      "1. 左鍵 ×3：第三段上撩把對手帶離地面。",
      "2. 左鍵第四段：縱劈追打。",
      "3. 右鍵挑月：重新挑高。",
      "4. E 追風連斬：五下托空。",
      "5. 左鍵追打，落地前用 R 落雁斬收尾。", "",
      f"對手倒地後再補一刀會重新彈起，可以再接挑月；但浮空效率已經降到 {pct('air_eff_per_landing')}，所有浮空都變低，能接的招數比第一輪少。高浮空的起手招（挑月、天狼躍擊）在第二輪特別重要。", "",
      f"敵人打玩家：一般近戰與飛行道具只造成硬直；地上有預警圈的範圍攻擊會把玩家打浮空 {c('enemy_aoe_launch_h_m')} 公尺。", "",
      "## 9. 1v1 單挑與雙人合作", "",
      "**問劍坪單挑（1v1）**", "",
      "| 項目 | 規則 |", "|---|---|",
      f"| 勝負 | 每人 {c('lan_lives')} 條命，先讓對手用完的一方獲勝 |",
      f"| 氣血 | 每條命 {c('lan_duel_hp')} |",
      "| 每命結束 | 雙方回到出生點，氣血、怒氣、技能冷卻與場上暗器全部重置 |",
      "| 同時倒下 | 最後一命同時倒下時進入加賽 |",
      f"| 開戰 | 倒數 {c('lan_round_delay')} 秒 |",
      f"| 場地 | {f(float(cfg['lan_arena_half']['value']) * 2)} 公尺見方，開局間距 {c('lan_spawn_gap')} 公尺 |", "",
      "每命重置冷卻與怒氣，是為了讓每一命都從相同條件開始，上一命的優勢不會滾到下一命。", "",
      "**雙人合作**", "",
      "兩人共闖原本的四張地圖。武學與成長各自計算；倒下時觀戰，隊友清完當前區域後復起，兩人都倒下才結算。", "",
      "**連線方式**", "",
      f"區域網路連線。戰鬥判定由房主執行，房主每秒送出 {c('lan_snapshot_hz')} 次狀態；另一方先在本機預測自己的移動與出招，再依房主的結果校正，自己的操作會立即有反應。", "",
      "## 10. 完整招式表", "",
      "傷害是基礎攻擊力的百分比。「自身狀態」是出招者在招式第幾秒到第幾秒帶有霸體或無敵。「擊退」是打中後對手後退的距離，多段招式是每一段的距離。", "",
      "![三個角色的招式姿勢](previews/hero-moves.jpg)", ""]
for cid in ("nangong", "han", "tang"):
    L += [f"### {NAME[cid]}（{WEAPON[cid]}）：{ROLE[cid]}", "", STYLE[cid], "",
          "| 按鍵 | 招式 | 冷卻 | 自身狀態 | 段數×傷害 | 硬直 | 浮空 | 擊退 | 破霸體 | 擊倒 | 說明 |", "|---|---|---|---|---|---|---|---|---|---|---|"]
    for m in [m for m in moves if m["char_id"] == cid]:
        hs = by.get(m["move_id"], [])
        dm = "—"
        if hs:
            ds = [f(h["dmg_pct"]) for h in hs]
            dm = f"{len(ds)}×{ds[0]}%" if len(set(ds)) == 1 else "＋".join(sorted(set(f"{ds.count(d)}×{d}%" for d in ds), key=lambda s_: -int(s_.split('×')[0])))
        stun = "—" if not hs else "～".join(sorted({f(h["hitstun_s"]) for h in hs}, key=float)) + " 秒"
        la = [h for h in hs if h["launch"] == "1"]
        launch = "—" if not la else "～".join(sorted({f(h["launch_h_m"]) for h in la}, key=float)) + " m"
        ps = sorted({float(h["push_m"]) for h in hs})
        push = "—" if not hs or max(ps) == 0 else "～".join(f(x) for x in ps) + " m"
        br = "✓" if has(m, "break_armor") else ""
        kd = "✓" if has(m, "knockdown") else ""
        ss = SELF[m["self_state"]]
        if ss:
            ss += f" {f(m['self_from_s'])}–{f(m['self_to_s'])} 秒"
        cd = "—" if float(m["cooldown_s"]) == 0 else f(m["cooldown_s"]) + " 秒"
        if m["slot"] == "ult":
            cd = "怒氣滿"
        L.append(f"| {key_of(m)} | {m['name_zh']} | {cd} | {ss} | {dm} | {stun} | {launch} | {push} | {br} | {kd} | {m['desc']} |")
    L.append("")
a = lambda k: ("%g" % float(ccfg[k]["value"]))
ENAME = {r["enemy_id"]: r["name_zh"] for r in enemies}
RANKN = {"minion": "小怪預設", "elite": "精英預設", "boss": "首領預設", "*": "專屬技能"}
FORM = {"flank": "側翼包圍", "front": "前排擋路", "ranged": "遠程（找掩護）", "none": "自由行動"}
yes = lambda v: "✓" if v == "1" else ""
L += ["## 11. 敵人 AI", "",
      "敵人跟玩家用同一套六種狀態，也被同一套攻擊屬性打。這一節是敵人怎麼決定「什麼時候、誰、用哪一招」打玩家。", "",
      "### 群戰：出手權與外圈包圍", "",
      f"- **出手權**：同一時間能起手的近戰小怪最多 {a('ai_tokens_base')} 隻，每往後一張地圖多 {a('ai_tokens_per_map')} 隻，上限 {a('ai_tokens_max')} 隻。精英、首領、遠程不佔出手權。",
      f"- **輪流**：出完招交回出手權，至少休息 {a('ai_token_rest_s')} 秒才能再拿；拿著卻 {a('ai_token_hold_s')} 秒沒出手也要讓出來。",
      f"- **外圈**：沒拿到出手權的小怪站在外圈（距離見下表），在玩家鏡頭前方 {a('ai_ring_spread_deg')}° 內平均散開，左右小幅晃動，沿圓周移動、不穿過玩家。",
      "- **目的**：玩家看得清楚誰要出手；被圍住時不會同時挨五刀，靠受擊保護硬撐。", "",
      "### 看玩家狀態", "",
      "| 玩家狀態 | 敵人反應 |", "|---|---|",
      f"| 無敵（起身、閃避） | 不起手；貼身的退開 {a('ai_backoff_m')} 公尺 |",
      f"| 霸體或放大招 | 怕霸體的小怪交回出手權，退到 {a('ai_armor_retreat_m')} 公尺外 |",
      "| 浮空或倒地 | 一般敵人不追打；刺客、高手、獵殺型會搶出手權追擊 |",
      f"| 出長招（{a('ai_punish_move_s')} 秒以上） | 多給 {a('ai_punish_extra_tokens')} 個出手權，懲罰硬直長的招式 |", "",
      "### 鏡頭外", "",
      f"第三人稱看不到背後。鏡頭外的敵人每次想出手只有 {float(ccfg['ai_offscreen_attack_chance']['value']) * 100:g}% 機率真的出手（沒出手就等 {a('ai_offscreen_retry_s')} 秒再判斷），起手時間 ×{a('ai_offscreen_windup_mult')}，並保留起手音效當提示。遠程與專屬技能一樣適用。區網對方沒有鏡頭資訊，改用面向判斷，超過 {a('ai_behind_deg')}° 算在背後。", "",
      "### 被連段與反擊", "",
      f"- **跳開**：小怪被連打 {a('ai_combo_escape_hits')} 下以上，硬直結束時有 {float(ccfg['ai_escape_chance']['value']) * 100:g}% 機率往後跳開（{a('ai_escape_speed')} 公尺／秒，{a('ai_escape_time_s')} 秒），讓連段有收尾的理由。",
      f"- **反擊**：精英與首領被破霸體後，空窗一結束就準備反擊；{a('ai_counter_window_s')} 秒內走得到玩家身邊就放出「反擊」（破霸體）。首領自己放技能留下的破綻不會觸發反擊。", "",
      "### 起手光", "",
      "起手時身上發光，顏色告訴玩家這一招的性質：**金色＝破霸體**（不能用霸體硬吃）、**暗紅＝擊倒或挑空**、**橘紅＝一般攻擊**。", "",
      "### 定位分工", "",
      "| 定位 | 敵人 | 出手權 | 外圈距離 | 站位 | 追擊浮空倒地 | 怕霸體 | 被連後跳開 |", "|---|---|---|---|---|---|---|---|"]
for role, r in eroles.items():
    who = "、".join(e["name_zh"] for e in enemies if e["role"] == role)
    if not who:
        continue
    L.append(f"| {role} | {who} | {yes(r['token'])} | {r['ring_m'] + ' m' if float(r['ring_m']) > 0 else '—'} | {FORM[r['formation']]} | {yes(r['pursue_down'])} | {yes(r['fear_armor'])} | {yes(r['escape'])} |")
L += ["", f"遠程敵人附近有刀盾手時，會站到刀盾手背後 {a('ai_cover_offset_m')} 公尺處，刀盾手則擋在玩家與遠程隊友之間。", "",
      "### 首領階段", "",
      "首領依血量換階段：技能變快、移動變快、起手變短，並解鎖新招式。每次放完範圍技或召喚，都會留下**破綻**：霸體消失、原地停一小段，這是玩家輸出的時機。", "",
      "| 首領 | 階段 | 血量低於 | 技能速度 | 移動速度 | 起手時間 | 破綻 | 台詞 |", "|---|---|---|---|---|---|---|---|"]
for r in bphases:
    L.append(f"| {ENAME[r['enemy_id']]} | {r['phase']} | {float(r['hp_below']) * 100:g}% | ×{r['skill_rate']} | ×{r['speed_mult']} | ×{r['windup_mult']} | {r['opening_s']} 秒 | {r['message'] or '—'} |")
# 首領連招：每套一行（招式名 → 下一下 → …）
combos = []
for m in emoves:
    if m.get("commit") == "1" and float(m["weight"]) > 0:
        seq, cur, gaps = [m["name_zh"]], m, []
        while cur["chain"]:
            nxt = next(x for x in emoves if x["enemy_id"] == m["enemy_id"] and x["move_id"] == cur["chain"])
            gaps.append(float(cur["recover_s"]) + float(nxt["windup_s"]))
            seq.append(nxt["name_zh"].split("・")[-1]); cur = nxt
        end = "、".join(t for t, k in [("破霸體", cur["break_armor"]), ("擊倒", cur["knockdown"]), ("挑空", cur["launch"])] if k == "1") or "—"
        combos.append(f"| {ENAME[m['enemy_id']]} | {m['name_zh']} | {m['min_phase']} | {len(seq)} 下 | {m['windup_s']} 秒 | {min(gaps):.2f}～{max(gaps):.2f} 秒 | {end} | {cur['recover_s']} 秒 | {m['cd_s']} 秒 |")
L += ["", "### 首領連招", "",
      "首領有幾套固定連招（`enemy_moves.csv` 中 `commit`＝1 的招式串）：",
      "", f"- **起手很慢**：第一下的起手 1 秒以上，攻擊動作放慢播放（起手越長越慢，揮出的瞬間剛好對上判定），頭上報出招名。起手期間會轉向玩家，出手前 {a('ai_combo_track_stop_s')} 秒停止轉向。",
      "- **出手後打完整套**：一般攻擊只會被霸體吸收，不會中斷；玩家閃開或退遠也照樣打完，每一下出手前往前踏 `lunge_m` 公尺追上去。只有**破霸體**的攻擊（或霸體被破後的空窗）能打斷。",
      "- **每下之間有空檔**：每一下的硬直都短於「收招＋下一下起手」，被打中後還來得及閃開下一下。最後一下收招最長，是反擊的時機。",
      "- 連招進行中不放範圍技、不召喚。", "",
      "| 首領 | 連招 | 階段 | 下數 | 起手 | 每下間隔 | 收招效果 | 最後收招 | 冷卻 |", "|---|---|---|---|---|---|---|---|---|"] + combos
L += ["", "### 敵人招式表", "",
      "硬直與擊退留空的招式用階級預設（小怪、精英、首領各一組，見附錄）。「接」是打完之後立刻接出的下一招。", "",
      "| 敵人 | 招式 | 階段 | 起手 | 範圍 | 傷害 | 硬直 | 浮空 | 擊退 | 破霸體 | 擊倒 | 收招 | 冷卻 | 接 |", "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
for m in emoves:
    if m["kind"] == "skill":
        continue
    who = ENAME.get(m["enemy_id"], RANKN.get(m["enemy_id"], m["enemy_id"]))
    nm = m["name_zh"] + ("（反擊）" if m["kind"] == "counter" else "")
    rng = f"+{m['reach_add_m']} m／{m['arc_deg']}°"
    st = (m["hitstun_s"] + " 秒") if m["hitstun_s"] else "預設"
    pu = (m["push_m"] + " m") if m["push_m"] else "預設"
    la = (m["launch_h_m"] + " m") if m["launch"] == "1" else "—"
    cd = (m["cd_s"] + " 秒") if float(m["cd_s"]) > 0 else "—"
    chain = next((x["name_zh"] for x in emoves if x["enemy_id"] == m["enemy_id"] and x["move_id"] == m["chain"]), "") if m["chain"] else ""
    L.append(f"| {who} | {nm} | {m['min_phase']} | {m['windup_s']} 秒 | {rng} | ×{m['dmg_mult']} | {st} | {la} | {pu} | {yes(m['break_armor'])} | {yes(m['knockdown'])} | {m['recover_s']} 秒 | {cd} | {chain} |")
L += ["", "專屬技能（跳擊、衝撞、俯衝、撲擊、突進斬）的命中屬性：", "",
      "| 技能 | 硬直 | 擊退 | 擊倒 |", "|---|---|---|---|"]
for m in emoves:
    if m["kind"] == "skill":
        L.append(f"| {m['name_zh']} | {m['hitstun_s']} 秒 | {m['push_m']} m | {yes(m['knockdown'])} |")
L += ["",
      f"範圍招的「範圍」是在敵人本身攻擊距離上再加多少公尺、扇形幾度。同一隻敵人兩招之間至少隔 {a("ai_attack_gap_s")} 秒（連招除外）。", ""]
L += ["## 12. 操作", "",
      "| 按鍵 | 功能 |", "|---|---|", "| WASD／滑鼠 | 移動／轉動鏡頭（越肩第三人稱） |", "| 左鍵 | 普攻（連按接下一段） |",
      "| 右鍵、Q、E、R、1、2、3 | 技能一～七 |", "| V | 大招 |", "| Shift | 閃避（短暫無敵） |", "| C | 金蟬脫殼（受擊或浮空時，無敵並震開周圍） |", "| 空白鍵 | 跳 |", "| F | 互動（參悟、鐵匠、商人） |", "| K | 經脈 |", "",
      "每個角色固定一把兵器，技能開局全部可用，只受冷卻限制。", "",
      "視角一律由滑鼠自由控制，不做鎖定目標：出招、暗器與箭都朝鏡頭（準星）方向。", "",
      "## 13. 附錄：資料與實作", "",
      "| 內容 | 位置 |", "|---|---|",
      "| 招式（動作、時間、位移、冷卻、自身狀態） | `data/moves.csv` |",
      "| 每一段判定的五個屬性與傷害 | `data/move_hits.csv` |",
      "| 狀態相關數值（浮空效率、無敵時間、空窗、金蟬脫殼、擂台規則） | `data/combat_state_config.csv` |",
      "| 擊退衰減與減免、頓幀、震屏 | `data/feel_config.csv` |",
      "| 六種狀態的邏輯（玩家與敵人共用） | `scripts/combat_state.gd` |",
      "| 招式執行（連段、輸入緩衝、冷卻、怒氣） | `scripts/move_runner.gd` |",
      "| 敵人招式與專屬技能的命中屬性 | `data/enemy_moves.csv` |",
      "| 敵人定位分工 | `data/enemy_roles.csv` |",
      "| 首領階段 | `data/boss_phases.csv` |",
      "| 敵人 AI 數值（出手權、外圈、鏡頭外、跳開、反擊） | `data/combat_config.csv` 的 `ai_*` |",
      "| 敵人 AI（玩家與敵人共用的狀態以外的部分） | `scripts/enemy.gd` |",
      "| 區網連線 | `scripts/lan_session.gd` |",
      "| 自動化測試 | `tests/smoke_test.gd`、`tests/lan_integration.gd` |", "",
      "改完資料表後執行 `python3 tools/combat_doc.py` 重新產生這份文件。", "",
      "**尚未完成**", "",
      "- 敵人的遠程攻擊與範圍技（預警圈）還是用設定表的共用值，沒有逐招設定。",
      "- 數值為初版，尚未做完整的對戰平衡。", "",
      "**素材來源**", "",
      "- 角色模型與基礎動作：Quaternius Universal Animation Library 1、2（CC0）。",
      "- 動作預覽工具：[MotionStage](https://github.com/jbang2004/motion-stage)（MIT）。"]
(ROOT / "docs" / "combat-design.md").write_text("\n".join(L) + "\n", encoding="utf-8")
print(len(L), "行")
