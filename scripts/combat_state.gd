class_name CombatState
extends RefCounted
## 角色戰鬥狀態（玩家與敵人共用）。六種狀態：
##   正常　　可操控
##   受擊　　硬直時間內無法操控
##   倒地　　無法操控；再被打到就浮空；時間到沒被打 → 起身無敵 → 正常
##   霸體　　照樣受傷、吃頓幀，但不進入受擊；可操控。帶「破霸體」的招式才打得斷
##   無敵　　可操控，打不到
##   浮空　　無法操控；被打會再往上彈（高度＝招式自己的高度×浮空效率，空中不衰減）；
##           碰到地板 → 浮空效率下降；效率仍夠就倒地等待追擊，效率太低就直接起身無敵
## 數值在 data/combat_state_config.csv；每一下攻擊的硬直、浮空高度、是否浮空、
## 是否破霸體、是否擊倒在 data/move_hits.csv。
## 這個類別只管狀態與計時；位移（浮空的垂直速度）由擁有者依 apply_hit() 的結果套用。

signal changed(from: int, to: int)

enum S { NORMAL, HIT, DOWN, ARMOR, INVINCIBLE, AIR }
const NAMES := ["正常", "受擊", "倒地", "霸體", "無敵", "浮空"]

var base := S.NORMAL          # 只會是 NORMAL、HIT、DOWN、AIR
var t := 0.0                  # 受擊／倒地剩餘時間，或浮空已經過的時間
var inv_t := 0.0              # 無敵剩餘時間
var armor_t := 0.0            # 招式或增益給的霸體剩餘時間
var armor_always := false     # 常駐霸體（精英、首領）
var armor_broken_t := 0.0     # 常駐霸體被破除後的空窗
var hitstun_mult := 1.0       # 硬直倍率（精英、首領較短）
var juggle := 0               # 這次浮空已經被追打幾下
var air_eff := 1.0            # 浮空效率：每碰到一次地板就下降，起身後恢復
var _last := S.NORMAL


static func cfg(key: String) -> float:
	return float(Data.combat_state.get(key, 0.0))


## 臉的正前方為 -Z；仰躺時與天頂夾二十度。
static func airborne_pitch() -> float:
	return PI / 2.0 - deg_to_rad(cfg("air_tilt_deg"))


func has_armor() -> bool:
	return armor_t > 0.0 or (armor_always and armor_broken_t <= 0.0)


## 對外的六選一狀態
func state() -> int:
	if inv_t > 0.0 and base == S.NORMAL:
		return S.INVINCIBLE
	if base == S.NORMAL and has_armor():
		return S.ARMOR
	return base


func state_name() -> String:
	return NAMES[state()]


func can_act() -> bool:
	return base == S.NORMAL


func hittable() -> bool:
	return inv_t <= 0.0


func give_armor(sec: float) -> void:
	armor_t = maxf(armor_t, sec)
	_emit()


func give_invincible(sec: float) -> void:
	inv_t = maxf(inv_t, sec)
	_emit()


## 套用一下攻擊。hit 來自 move_hits.csv（hitstun_s、launch、launch_h_m、break_armor、knockdown）。
## 回傳 {taken, absorbed, launch_v, state}：
##   taken     有沒有打中（無敵時 false，不受傷）
##   absorbed  被霸體吃掉（受傷但不改變狀態）
##   launch_v  > 0 表示擁有者要把垂直速度設成這個值（公尺／秒）
func apply_hit(hit: Dictionary) -> Dictionary:
	var out := {"taken": false, "absorbed": false, "launch_v": 0.0, "state": state()}
	if not hittable():
		return out
	out.taken = true
	var launch := int(hit.get("launch", 0)) == 1
	var h := float(hit.get("launch_h_m", 0.0))
	# 常駐霸體（精英、首領）的空窗結束後，就算還在空中或倒地也不能再被挑起
	var rearmed := armor_always and armor_broken_t <= 0.0
	if (base == S.DOWN or base == S.AIR) and rearmed:
		out.absorbed = true
		_emit()
		out.state = state()
		return out
	if base == S.DOWN:
		# 倒地被打 → 浮空（高度乘上目前的浮空效率）
		var lift := maxf(h if launch else 0.0, cfg("down_hit_launch_h_m")) * air_eff
		if lift >= cfg("juggle_min_h_m"):
			out.launch_v = _launch(lift)
	elif base == S.AIR:
		# 浮空追打：往上彈；空中不衰減，高度＝招式自己的高度×浮空效率
		juggle += 1
		var pop := (h if launch else cfg("air_hit_pop_h_m")) * air_eff
		if pop >= cfg("juggle_min_h_m"):
			out.launch_v = _launch(pop, false)
	else:
		if has_armor():
			if int(hit.get("break_armor", 0)) != 1:
				out.absorbed = true
				out.state = state()
				return out
			armor_t = 0.0
			if armor_always:
				armor_broken_t = cfg("armor_break_s")
		if launch and h > 0.0:
			out.launch_v = _launch(h)
		elif int(hit.get("knockdown", 0)) == 1:
			base = S.DOWN
			t = cfg("hit_down_time_s")
		else:
			var stun := float(hit.get("hitstun_s", 0.0)) * hitstun_mult
			if stun > 0.0:
				base = S.HIT
				t = maxf(t if base == S.HIT else 0.0, stun)
	_emit()
	out.state = state()
	return out


func _launch(height: float, reset := true) -> float:
	if reset or base != S.AIR:
		juggle = 0 if base != S.AIR else juggle
	base = S.AIR
	t = 0.0
	return sqrt(2.0 * cfg("air_gravity") * height)


## 每幀呼叫。on_floor：擁有者目前是否站在地上。
func tick(delta: float, on_floor: bool) -> void:
	inv_t = maxf(0.0, inv_t - delta)
	armor_t = maxf(0.0, armor_t - delta)
	armor_broken_t = maxf(0.0, armor_broken_t - delta)
	match base:
		S.HIT:
			t -= delta
			if t <= 0.0:
				base = S.NORMAL
		S.DOWN:
			if not on_floor:
				t = cfg("hit_down_time_s")
				return
			t -= delta
			if t <= 0.0:
				_get_up()
		S.AIR:
			t += delta
			if on_floor and t >= cfg("air_min_time_s"):
				# 碰到地板：浮空效率下降；太低（或霸體已恢復）就直接起身，否則倒地等待追擊
				air_eff *= cfg("air_eff_per_landing")
				if air_eff < cfg("air_eff_min") or (armor_always and armor_broken_t <= 0.0):
					_get_up()
				else:
					base = S.DOWN
					t = cfg("hit_down_time_s")
	_emit()


func _get_up() -> void:
	base = S.NORMAL
	t = 0.0
	juggle = 0
	air_eff = 1.0
	inv_t = maxf(inv_t, cfg("getup_invincible_s"))


## 金蟬脫殼：受擊或浮空時強制脫離，回到可操控並給無敵
func break_free(inv: float) -> void:
	base = S.NORMAL
	t = 0.0
	juggle = 0
	air_eff = 1.0
	inv_t = maxf(inv_t, inv)
	_emit()


func reset() -> void:
	base = S.NORMAL
	t = 0.0
	inv_t = 0.0
	armor_t = 0.0
	armor_broken_t = 0.0
	juggle = 0
	air_eff = 1.0
	_emit()


func _emit() -> void:
	var s := state()
	if s != _last:
		var old := _last
		_last = s
		changed.emit(old, s)


## 擊退方向（水平單位向量）。hit 可帶 push_from（攻擊中心）與 push_fwd（攻擊者出招方向）：
## 近戰兩者相加，目標會被推向攻擊者的正前方；範圍招只有中心，往外推；飛行道具只有方向。
static func push_dir(hit: Dictionary, victim_pos: Vector3, fallback: Vector3) -> Vector3:
	var fwd: Vector3 = hit.get("push_fwd", Vector3.ZERO)
	var d := fwd
	if hit.has("push_from"):
		var from: Vector3 = hit.push_from
		var radial := Vector3(victim_pos.x - from.x, 0, victim_pos.z - from.z)
		if radial.length() > 0.3:
			d += radial.normalized()
	d.y = 0
	if d.length() > 0.05:
		return d.normalized()
	fallback.y = 0
	return fallback.normalized() if fallback.length() > 0.05 else Vector3.ZERO
