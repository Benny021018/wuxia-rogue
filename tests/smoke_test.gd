extends Node
## 自動冒煙測試：三名角色各自跑完 4 張地圖 20 區，並測試武器、參悟、全武學圓滿、受傷與介面
## 執行：run_tests.bat（或 godot --headless --fixed-fps 60 --path . res://tests/Smoke.tscn）

const MAIN := preload("res://scripts/main.gd")
var main
var errors := 0


func _ready() -> void:
	Settings.save_enabled = false     # 不寫入玩家的設定檔
	Settings.values["hitstop"] = 0.0   # 頓幀以真實時間計算，整局流程測試先關掉（_check_game_feel 會單獨測）
	main = MAIN.new()
	add_child(main)
	await _frames(5)
	_check_music("menu")
	var first_btn = get_viewport().gui_get_focus_owner()
	_check(first_btn is ComicButton and first_btn.accessibility_name == "踏上江湖" and first_btn.get_child(0).texture.resource_path == "res://assets/ui/journey-title.svg", "主選單焦點在「踏上江湖」（Enter 可直接開始）")
	UIKit.kbd_nav = false
	first_btn._on_focus(true)
	_check(not first_btn.has_theme_stylebox_override("normal"), "滑鼠操作時「踏上江湖」預設不顯示高亮")
	var down := InputEventKey.new()
	down.keycode = KEY_DOWN
	down.physical_keycode = KEY_DOWN
	down.pressed = true
	main._input(down)
	_check(UIKit.kbd_nav and first_btn.has_theme_stylebox_override("normal") and get_viewport().gui_get_focus_owner() == first_btn, "第一次按方向鍵先亮出目前焦點")
	var mv := InputEventMouseMotion.new()
	mv.relative = Vector2(10, 0)
	main._input(mv)
	_check(not UIKit.kbd_nav and not first_btn.has_theme_stylebox_override("normal"), "動滑鼠後焦點高亮消失")
	await _check_audio_settings()
	main._open_lan()
	var lan = main.get_node("LanSession")
	_check(lan.heroes.item_count == Data.char_order.size() and lan.modes.item_count == 2, "局域網房間提供合作與三命單挑選項")
	_check(lan.rooms_found.is_visible_in_tree() and not lan.heroes.is_visible_in_tree(), "多人遊玩先顯示房間列表")
	lan._record_room("192.0.2.1","coop")
	lan._record_room("192.0.2.1","duel")
	_check(lan.rooms_found.item_count == 1 and lan.rooms_found.get_item_text(0).begins_with("擂台單挑"), "列表直接顯示房間並更新玩法")
	lan.leave()
	var duel_row: Dictionary = Data.music.get("duel", {})
	var duel_stream = load(duel_row.file) if not duel_row.is_empty() else null
	_check(duel_stream is AudioStreamOggVorbis and float(duel_row.loop_offset_s) < duel_stream.get_length(), "問劍坪單挑有自己的配樂，循環點在曲長之內")
	_check(main.mode == "menu", "離開房間返回主選單")
	_check_combat_state()
	for cid in Data.char_order:
		await _run_character(cid)
	print("SMOKE_DONE errors=%d" % errors)
	get_tree().quit(0 if errors == 0 else 1)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _click() -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	return e


func _check(cond: bool, what: String) -> void:
	if not cond:
		errors += 1
		push_error("SMOKE_FAIL: " + what)


func _run_character(cid: String) -> void:
	print("--- 角色 ", cid)
	main._start(cid)
	await _frames(3)
	var world = main.world
	var player = main.player
	player.invuln_t = 1.0e9
	for mid in Data.char_moves[cid].values():
		var mv: Dictionary = Data.moves[mid]
		_check(player.model.has(mv.anim), "%s 專屬動作已載入" % mid)
		if cid != "nangong":
			var anim: Animation = player.model.anim.get_animation(mid)
			_check(anim.get_track_count() > 0 and is_equal_approx(anim.length, float(mv.duration_s)), "%s 骨架與時長" % mid)
	if cid == "tang":
		_check(Game.current_weapon().id == "W006" and player.model.weapon is MeshInstance3D, "唐七手持柳葉飛刀")
		for slot in ["skill3", "skill5"]:
			player.runner.press(slot)
			player.runner.update(.41)
			var fields: Array = world.level_root.get_children().filter(func(n): return n.get_script() == preload("res://scripts/hidden_weapon_field.gd"))
			_check(fields.size() == 1 and fields[0].trap == (slot == "skill5"), "唐七毒區與機關生成於本張地圖")
			for field in fields:
				field.free()
			player.runner.interrupt()
		player.runner.cds.clear()
	if cid == Data.char_order[0]:
		_check_music(Data.map_order[0])
		await _check_loot_and_shops(world, player)
		_check_meridians_and_shrine(player)
		_check_wheel()
		await _check_cover_tactics(world, player)
		await _check_hit_reactions(world)
		await _check_game_feel(world, player)
		_check_burst(player)
		await _check_third_person(world, player)
		await _check_knockback(world, player)
		await _check_enemy_ai(world, player)
		await _check_armor_outline(world, player)
		await _check_enemy_getup(world, player)
		await _check_boss_combos(world, player)
		var gate = world.rooms[0].gate_out
		var meshes := (gate as Node).find_children("*", "MeshInstance3D", true, false)
		_check(meshes.size() == 1, "山寨門只有一個可見模型")
		if meshes.size() == 1:
			var gate_mesh: MeshInstance3D = meshes[0]
			var bounds := gate_mesh.global_transform * gate_mesh.get_aabb()
			_check(bounds.size.distance_to(Vector3(0.6, 4, 6)) < 0.03 and absf(bounds.position.y) < 0.01, "寨門與門洞對齊")
		var planned := {}
		for motion_row in Data._csv("enemy_motion"):
			if not planned.has(motion_row.enemy_id):
				planned[motion_row.enemy_id] = []
			planned[motion_row.enemy_id].append(motion_row.action)
		for monster_id in Data.enemies:
			var pack: PackedScene = load("res://assets/models/enemy-motion/%s.glb" % monster_id)
			var sample := pack.instantiate()
			var library: AnimationPlayer = sample.find_child("AnimationPlayer", true, false)
			var listed := Array(library.get_animation_list())
			listed.erase("RESET")
			listed.sort()
			planned[monster_id].sort()
			_check(listed == planned[monster_id], "%s 僅收錄遊戲動作" % monster_id)
			for clip in listed:
				_check(library.get_animation(clip).get_track_count() > 0, "%s 的 %s 有動作軌" % [monster_id, clip])
			sample.free()
		for id in ["H01", "H02", "H03", "H07", "H08"]:
			var enemy = world.spawn_enemy(id, Vector3(-10, 0, 0), false)
			var parts: Array = enemy._flash_meshes
			_check(parts.size() >= 3 and parts.all(func(m): return m.material_overlay == enemy._body_mat), "%s 換成配裝角色，所有部位都有攻擊預警光" % id)
			var motion: AnimationPlayer = enemy._anim
			_check(motion != null and motion.has_animation("Walk") and motion.has_animation("Shoot" if id == "H02" else "Slash"), "%s 的移動與攻擊動作可播放" % id)
			var low := INF
			var high := -INF
			for part in parts:
				var bounds: AABB = part.global_transform * part.get_aabb()
				low = minf(low, bounds.position.y)
				high = maxf(high, bounds.end.y)
			_check(absf(low) < 0.25 and high - low > 1.4 * enemy.size and high - low < 2.3 * enemy.size, "%s 站在地上、身高與膠囊相近（%.2f～%.2f）" % [id, low, high])
			if id == "H02":
				_check_draw(enemy, world)
			enemy.queue_free()
		var spark := FX.play(world, Vector3.ZERO, &"hit-spark", 1.0, 0.1)
		await _frames(12)
		_check(not is_instance_valid(spark), "一次性命中特效播放完畢會釋放")
	var wids: Array = Game.FEATURED_WEAPONS.duplicate()
	for mi in Data.map_order.size():
		if mi > 0:
			world.build_map(mi)
			await _frames(3)
		_check(world.map_index == mi, "換圖 %d" % mi)
		if mi == 0:
			var arts: Array = world.level_root.get_children().filter(func(n): return String(n.name).begins_with("RoomArt"))
			_check(arts.size() == 5 and arts.all(func(a): return a.find_children("*terrain", "MeshInstance3D", true, false).size() == 1), "綠林五區都載入 Blender 佈景與地形（%d）" % arts.size())
			var fires := 0
			for a in arts:
				fires += a.find_children("Fire", "Node3D", true, false).size()
			_check(fires >= 10, "聚義廳前與聚義廳的火盆有火焰與煙（%d）" % fires)
		for ri in 5:
			var r: Dictionary = world.rooms[ri]
			# 從門外走進去（確認入口沒有被擋住），失敗才傳送
			player.global_position = Vector3(r.x0 - 3.0, 0.5, 0.0)
			player.yaw = -PI / 2.0
			player.rotation.y = player.yaw
			Input.action_press("move_forward")
			var walk := 0
			while world.state != "fighting" and walk < 180:
				walk += 1
				await get_tree().physics_frame
			Input.action_release("move_forward")
			_check(world.state == "fighting", "第%d區入口可走進（%d 幀）" % [r.stage, walk])
			if world.state != "fighting":
				player.global_position = Vector3(r.x0 + 3.0, 0.5, 0.0)
				await _frames(3)
			_check(world.state == "fighting", "第%d區鎖陣" % r.stage)
			# 換一把武器測試攻擊方式
			var wid: String = wids[(mi * 5 + ri) % wids.size()]
			Game.weapons[0] = {"id": wid, "lv": 1}
			Game.recompute()
			var guard := 0
			while world.state == "fighting" and guard < 6000:
				guard += 1
				await get_tree().physics_frame
				if guard % 20 == 0:
					player.use(["attack", "skill1", "skill3", "skill7"][(guard / 20) % 4])
				for e in get_tree().get_nodes_in_group("enemies"):
					if guard % 30 == 0:
						player.deal(e, 1.0e7, false)
			_check(world.state == "cleared", "第%d區破陣（%d 幀）" % [r.stage, guard])
			if String(Data.stage_row(r.stage).rest_stop) == "1":
				var learnable: bool = Data.martial.keys().any(func(mid): return Game.can_learn(mid))
				_check(world.smith_node != null and world.merchant_node != null and (Game.merchant_stock.size() > 0 or not learnable), "第%d區破陣後出現鐵匠與商人" % r.stage)
			# 參悟
			if r.stage < Data.stages.size():
				Game.gold += 5000.0
				for d in 3:
					var c: Array = Game.roll_choices()
					_check(not c.is_empty(), "參悟有候選")
					if not c.is_empty():
						Game.describe(c[0])
						Game.choose(c[0], 1)
				main.gacha.open()
				main.gacha._on_draw()
				main.gacha._skip()
				_check(main.gacha.state == "result" and not main.gacha.current.is_empty(), "天機輪轉完有候選")
				main.gacha._set_state("cards")
				main.gacha._on_pick(main.gacha.current[0], 1)
				main.gacha._on_close()
				main.mode = "play"
			if ri < 4:
				var nx: Dictionary = world.rooms[ri + 1]
				player.global_position = Vector3(r.x0 + r.w - 3.0, 0.5, 0.0)
				player.cs.reset()
				# 這裡只測出口的地形：清掉擋在出口路上的敵人（召喚物、跑得快的敵人可能堵在門口）
				for e in get_tree().get_nodes_in_group("enemies"):
					if absf(e.global_position.x - (r.x0 + r.w)) < 6.0 and absf(e.global_position.z) < 4.0:
						e.queue_free()
				await get_tree().physics_frame
				Input.action_press("move_forward")
				var go := 0
				while player.global_position.x < r.x0 + r.w + 2.0 and go < 180:
					go += 1
					await get_tree().physics_frame
				Input.action_release("move_forward")
				_check(player.global_position.x >= r.x0 + r.w + 2.0, "第%d區出口可走出" % r.stage)
			print("  區域 %d 完成，境界 %s，武學 %d 門，抽數 %d" % [r.stage, Game.realm_name(), Game.martial.size(), Game.total_draws])
		# 走到出口
		player.global_position = Vector3(world.portal_x, 0.5, 0.0)
		await _frames(3)
	# 全部武學圓滿＋全武器，測試所有特效路徑
	Game.martial = {}
	Game.martial_order = []
	for mid in Data.martial:
		Game.martial[mid] = 5
		Game.martial_order.append(mid)
	Game.zhenqi = 1.0e9
	for mid in Data.meridian_order:
		var guard := 0
		while not Game.next_point(mid).is_empty() and guard < 60:
			guard += 1
			Game.try_break(mid)
	Game.recompute()
	world.build_map(0)
	await _frames(3)
	var r0: Dictionary = world.rooms[4]
	player.global_position = Vector3(r0.x0 + 3.0, 0.5, 0.0)
	await _frames(5)
	for wid in wids:
		Game.weapons = [{"id": wid, "lv": 5}, {"id": wids[0], "lv": 5}]
		Game.recompute()
		for k in 3:
			player.use("attack")
			await _frames(2)
	player.invuln_t = 0.0
	for k in 30:
		player.take_damage(5.0, null)
		player.hp = Game.max_hp()
		await _frames(1)
	player.invuln_t = 1.0e9
	await _frames(400)
	# 介面
	_check(main.screens.theme == UIKit.theme() and main.hud.theme == UIKit.theme() and main.gacha.theme == UIKit.theme(), "介面根節點套用條漫主題")
	_check(UIKit.serif() is FontFile and UIKit.sans() is FontFile, "載入隨附的裁切字型")
	for pid in Data.char_order:
		var crop = UIKit.portrait_crop(pid, 1.5, 0.3)
		var full: Texture2D = load("res://assets/portraits/%s.webp" % pid)
		_check(crop is AtlasTexture and Rect2(Vector2.ZERO, Vector2(full.get_size())).encloses(crop.region) and absf(crop.region.size.aspect() - 1.5) < 0.01, "%s 立繪依臉部位置裁切" % pid)
	Game.weapons = [{"id": "W001", "lv": 2}, {"id": "W007", "lv": 1}]
	Game.active_weapon = 0
	Game.recompute()
	main.gacha.open()
	main.gacha.current = [{"kind": "W", "id": "W301", "rarity": "legendary"}]
	main.gacha._set_state("cards")
	await _frames(2)
	var labels: Array = []
	var btns: Array = main.gacha.cards_root.find_children("*", "Button", true, false)
	for b in btns:
		labels.append(b.text)
	_check(labels.has("替換主武器\n太刀") and labels.has("替換副武器\n竹弓"), "參悟卡以主副武器替換：%s" % str(labels))
	if btns.size() == 2:
		var br0: Rect2 = btns[0].get_global_rect()
		var br1: Rect2 = btns[1].get_global_rect()
		_check(absf(br0.position.y - br1.position.y) < 1.0 and br0.end.x <= br1.position.x, "替換主／副武器按鈕左右並排")
		var extra_bottom := 0.0
		for l in main.gacha.cards_root.find_children("*", "Label", true, false):
			if l.text.begins_with("器靈覺醒") or l.text.begins_with("詞條"):
				extra_bottom = maxf(extra_bottom, l.get_global_rect().end.y)
		_check(extra_bottom < br0.position.y, "按鈕不蓋住詞條與覺醒說明")
	main.gacha._on_close()
	main.mode = "play"
	main.hud.show_banner("鎖　陣", "測試", "lock")
	main.hud.push_message("器靈覺醒：測試")
	await _frames(2)
	_check(main.hud.banner_burst.visible and main.hud.msg_box.get_child_count() > 0, "鎖陣橫幅與系統訊息")
	# 掉落比較、鐵匠、商人
	var hud_texts: Array = main.hud.find_children("*", "Label", true, false).map(func(l): return l.text)
	_check(not hud_texts.any(func(t): return String(t).contains("切換主副武器")), "戰鬥 HUD 不再顯示武器卡與切換提示")
	main.hud.show_drop_compare(Game.make_gear("G09", 3))
	_check(main.hud.drop_panel.visible and main.hud.drop_panel.get_child_count() > 3, "配件掉落比較面板")
	main.hud.show_drop_compare(null)
	Game.gold = 5000.0
	Game.weapons = [Game.make_weapon("W001", 0), null]
	Game.gear = {"charm": Game.make_gear("G01", 2), "token": null, "jade": null}
	Game.recompute()
	main.open_shop("smith")
	await _frames(2)
	var smith_texts: Array = main.shop.body.find_children("*", "Label", true, false).map(func(l): return l.text)
	_check(smith_texts.has("尚未取得") and smith_texts.has("平安符"), "鐵匠頁列出三個配件欄（沒有的顯示尚未取得）")
	var lv0: int = Game.weapons[0].lv
	main.shop._on_upgrade(0)
	_check(Game.weapons[0].lv == lv0 + 1 and main.mode == "shop", "鐵匠頁淬煉兵器")
	var base0: Dictionary = Game.gear.charm.base.duplicate()
	main.shop._on_reforge_gear("charm")
	_check(Game.gear.charm.reforges == 1 and Game.gear.charm.base == base0 and Game.gear.charm.affixes.size() == 2, "鐵匠頁重鑄配件：本體不變、詞條數不變")
	main.shop._on_close()
	main.open_shop("merchant")
	Game.restock_merchant()
	main.shop._refresh()
	await _frames(2)
	var cards: Array = main.shop.body.find_children("MerchantCard*", "", false, false)
	var inside := cards.size() == Game.merchant_stock.size()
	for c in cards:
		var rr: Rect2 = c.get_global_rect()
		var vp := get_viewport().get_visible_rect().size
		if rr.position.x < 0 or rr.end.x > vp.x * 1.001 or rr.end.y > vp.y * 0.93:
			inside = false
	_check(inside, "商人 %d 門武學全部在畫面內（網格）" % cards.size())
	main.shop._on_buy(0)
	var stamps: int = main.shop.body.find_children("*", "ComicSeal", true, false).filter(func(n): return n.text == "已售出").size()
	_check(Game.merchant_stock.is_empty() or (Game.merchant_stock[0].sold and stamps == 1), "商人賣出後蓋已售出印章")
	main.shop._on_close()
	_check(main.mode == "play" and not main.shop.visible, "離開商人回到遊戲")
	# 經脈頁
	var keep_acu: Dictionary = Game.acu_open.duplicate()
	var keep_zq := Game.zhenqi
	Game.acu_open = {"du": 3}
	Game.zhenqi = 1.0e6
	main.open_meridian()
	await _frames(2)
	_check(main.mode == "meridian" and main.meridian.visible and main.meridian.chart.pos.size() == Data.meridian_len(main.meridian.mid), "K 打開經脈頁，穴位照該脈數量畫出")
	var open0 := Game.acu_total()
	main.meridian._on_break()
	_check(Game.acu_total() >= open0 and Game.zhenqi < 1.0e6, "經脈頁衝擊扣真氣")
	main.meridian._cycle(1)
	_check(main.meridian.mid != "" and main.meridian.chart.mid == main.meridian.mid, "A／D 切換經脈")
	main.meridian._on_close()
	_check(main.mode == "play" and not main.meridian.visible, "離開經脈頁回到遊戲")
	Game.acu_open = keep_acu
	Game.zhenqi = keep_zq
	Game.recompute()
	main.screens.show_pause()
	main.screens.show_inventory(true)
	main.screens.show_end(true)
	main.screens.show_select()
	main.screens.show_help()
	await _frames(2)
	print("SMOKE_OK ", cid)
	main._to_menu()
	await _frames(3)


func _check_meridians_and_shrine(player) -> void:
	var keep := [Game.zhenqi, Game.acu_open.duplicate(), Game.acu_fails.duplicate(), Game.level, Game.gold, Game.shrine_charges, Game.refreshes_this_stage, Game.free_draws, Game.realm]
	# 真氣與衝穴
	Game.acu_open = {}
	Game.acu_fails = {}
	Game.level = 1
	Game.realm = 0
	Game.zhenqi = 0.0
	Game.recompute()
	_check(Data.meridian_order.size() == 8 and Data.acupoints.size() == 61 and Data.realm_list.size() == 9, "奇經八脈 61 穴、九個境界")
	var lens_ok := true
	for mid in Data.meridian_order:
		lens_ok = lens_ok and Data.meridian_len(mid) >= 6 and Data.meridian_len(mid) <= 10
	_check(lens_ok, "每條經脈 6～10 個穴位")
	_check(Game.try_break("du") == -1, "真氣不夠時不能衝穴")
	var pid: String = Game.next_point("du").point_id
	var c0 := Game.break_chance(pid)
	Game.acu_fails[pid] = 2
	_check(is_equal_approx(Game.break_chance(pid), minf(1.0, c0 + 2.0 * float(Data.meridian_cfg.chance_step))), "同一穴位衝擊越多次成功率越高")
	Game.acu_fails = {}
	var dmg0 := Game.st("dmg_pct")
	Game.zhenqi = 1.0e9
	var tries := 0
	while Game.acu_level("du") < 1 and tries < 30:
		tries += 1
		Game.try_break("du")
	_check(Game.acu_level("du") == 1 and Game.st("dmg_pct") > dmg0 and Game.realm == 0, "打通長強：傷害提升，還沒進境界")
	tries = 0
	while not Game.next_point("du").is_empty() and tries < 200:
		tries += 1
		Game.try_break("du")
	_check(Game.realm == 1 and Game.realm_name() == "二流" and Game.special_on("du"), "督脈全通：進入二流、啟動督脈貫頂")
	_check(Game.realm_list_ok(), "境界加成依 realms.csv")
	# 特殊效果
	player.du_charged = false
	var a0: int = player.attack_count
	for k in int(Game.special("du", "a")):
		player.attack_count += 1
		player._count_du()
	_check(player.du_charged or a0 < 0, "督脈貫頂：出招數到了會充能")
	player.du_charged = false
	for mid in Data.meridian_order:
		tries = 0
		while not Game.next_point(mid).is_empty() and tries < 200:
			tries += 1
			Game.try_break(mid)
	_check(Game.acu_total() == 61 and Game.realm == 8 and Game.realm_name() == "自然境" and Game.ren_du_open(), "八脈全通：自然境、小周天")
	var sp0: float = player.atk_speed_now()
	player.chong_t = 0.0
	player.chong_t = Game.special("chong", "b")
	_check(player.atk_speed_now() > sp0, "氣血奔湧：擊殺後攻速提升")
	player.chong_t = 0.0
	var hp_keep: float = player.hp
	player.ren_cd = 0.0
	player.invuln_t = 0.0
	for k in 20:   # 可能被閃避或減傷吃掉，多打幾下
		if player.ren_cd > 0.0:
			break
		player.hp = Game.max_hp() * 0.29
		player.take_damage(1.0)   # 低於 30% 時受到任何傷害就觸發；傷害很小不會死
		player.invuln_t = 0.0
	_check(player.hp > Game.max_hp() * 0.5 and player.ren_cd > 0.0, "任脈歸元：低血量時回復")
	player.hp = hp_keep
	player.invuln_t = 1.0e9
	# 悟道碑：每區免費參悟、刷新花銀兩（陰蹻脈全通：每區第一次刷新免費）
	Game.shrine_charges = 0
	Game.free_draws = 0
	Game.stage_zhenqi = 100.0
	var zq0 := Game.zhenqi
	Game.on_zone_cleared()
	_check(Game.zhenqi > zq0, "心靜神凝：破陣額外獲得真氣")
	var n := Game.draws_left()
	_check(n >= 1 and Game.take_draw() and Game.draws_left() == n - 1, "破陣後悟道碑可免費參悟")
	Game.gold = 1000.0
	_check(Game.refresh_cost() == 0 and Game.pay_refresh() and Game.refresh_cost() > 0, "心靜神凝：每區第一次刷新免費，之後花銀兩")
	var r0 := Game.refresh_cost()
	_check(Game.pay_refresh() and Game.refresh_cost() > r0 and Game.gold < 1000.0, "刷新候選花銀兩，同區越刷越貴")
	Game.zhenqi = keep[0]
	Game.acu_open = keep[1]
	Game.acu_fails = keep[2]
	Game.level = keep[3]
	Game.gold = keep[4]
	Game.shrine_charges = keep[5]
	Game.refreshes_this_stage = keep[6]
	Game.free_draws = keep[7]
	Game.realm = keep[8]
	Game.recompute()


func _check_wheel() -> void:
	## 天機輪：遊戲實作（GDScript）和數學模型（tools/shrine_math/wheel.py）分別驗證，再逐盤面對照
	var f := FileAccess.open("res://tests/wheel_golden.json", FileAccess.READ)
	_check(f != null, "找到天機輪黃金樣本 tests/wheel_golden.json")
	if f == null:
		return
	var cases: Array = JSON.parse_string(f.get_as_text()).cases
	var bad := 0
	for c in cases:
		var r := Game.wheel_eval(c.stops.map(func(x): return int(x)))
		if r.outcome != c.outcome or r.sect != c.sect or int(r.scatters) != int(c.scatters):
			bad += 1
			if bad <= 3:
				print("  天機輪不一致：", c, " → ", r)
	_check(cases.size() > 400 and bad == 0, "天機輪逐盤面判定與數學模型一致（%d 組）" % cases.size())
	# 機率公示：遊戲窮舉的精確機率＝模型的精確機率
	var rf := FileAccess.open("res://docs/shrine-math/results.json", FileAccess.READ)
	if rf:
		var th: Dictionary = JSON.parse_string(rf.get_as_text())
		var odds := Game.wheel_odds()
		_check(is_equal_approx(odds.sense, th.P.sense) and is_equal_approx(odds.resonance, th.P.resonance) and is_equal_approx(odds.bagua, th.P.bagua) and is_equal_approx(odds.trigger, th.p_trigger), "機率公示與數學模型的精確值相同")
	# 遊戲的亂數實際轉：頓悟率、門派共鳴率要落在理論的 99.9% 區間（|z| ≤ 3.29）
	var n := 20000
	var trig := 0
	var res := 0
	var saved_state := Game.rng.state
	Game.rng.seed = 20261113          # 固定種子：結果可重現，不會有千分之一的隨機失敗
	for i in n:
		var r := Game.wheel_eval(Game.wheel_spin())
		if int(r.scatters) >= 3:
			trig += 1
		if r.outcome == "resonance":
			res += 1
	Game.rng.state = saved_state
	var odds2 := Game.wheel_odds()
	var z1: float = (float(trig) / n - odds2.trigger) / sqrt(odds2.trigger * (1.0 - odds2.trigger) / n)
	var z2: float = (float(res) / n - odds2.resonance) / sqrt(odds2.resonance * (1.0 - odds2.resonance) / n)
	print("  天機輪 20,000 轉：頓悟 z=%.2f、門派共鳴 z=%.2f" % [z1, z2])
	_check(absf(z1) <= 3.29 and absf(z2) <= 3.29, "遊戲亂數的頓悟率與共鳴率符合理論")
	if rf:
		_check_wheel_budget(JSON.parse_string(FileAccess.get_file_as_string("res://docs/shrine-math/results.json")))
	# 結果套用到候選
	var keep_l := Game.since_legendary
	var keep_m: Dictionary = Game.martial.duplicate()
	var keep_free := Game.wheel_free
	Game.martial = {}
	var cands := Game.roll_choices({"sect": "tangmen", "sect_slots": 99, "bump": 1})
	_check(cands.size() >= 3 and cands.all(func(c): return c.kind == "M" and Data.martial[c.id].sect == "tangmen"), "門派共鳴：三張候選都是該門派")
	cands = Game.roll_choices({"legendary": true, "bump": 1})
	_check(cands.any(func(c): return c.rarity == "legendary") and cands.all(func(c): return c.rarity != "common"), "八卦歸一：必出絕世、其餘升階")
	Game.wheel_free = 0
	var trig_stops: Array = []
	for c in cases:
		if int(c.scatters) >= 3:
			trig_stops = c.stops.map(func(x): return int(x))
			break
	Game.wheel_roll(trig_stops)
	_check(Game.wheel_free == int(Data.wheel_cfg.free_spins) and Game.draws_left() >= Game.wheel_free, "頓悟送免費參悟")
	Game.since_legendary = keep_l
	Game.martial = keep_m
	Game.wheel_free = keep_free
	Game.recompute()


func _check_wheel_budget(th: Dictionary) -> void:
	## 候選稀有度：讓 Game.roll_choices() 實際抽，平均預算要符合模型的期望值（|z| ≤ 3.29）
	## 模型的計算邊界是起始狀態：沒學過武學、無幸運、無保底、無額外候選與保證效果
	var keep_l := Game.since_legendary
	var keep_m: Dictionary = Game.martial.duplicate()
	var keep_d := [Game.draws_this_stage, Game.total_draws]
	var keep_rng: int = Game.rng.state
	Game.rng.seed = 20261112   # 固定種子，結果可重現
	Game.martial = {}
	Game.recompute()
	var clean: bool = Game.st("luck") == 0.0 and Game.f("extra_choice") == 0.0 and Game.f("guarantee_tangmen") == 0.0 and Game.f("guarantee_upgrade") == 0.0
	_check(clean, "天機輪預算檢查的前提：無幸運、無額外候選與保證效果")
	if clean:
		var budget := {}
		for r in Data.rarity_order:
			budget[r] = float(Data.rarity[r].power_budget)
		var cases: Array = [["一般", {}, float(th.g.none)],
			["八卦歸一", {"legendary": true, "bump": int(Data.wheel_cfg.bagua_bump)}, float(th.g.bagua)]]
		for sect in th.g.resonance_by_sect:
			cases.append(["共鳴・" + String(sect), {"sect": sect, "sect_slots": 99, "bump": int(Data.wheel_cfg.resonance_bump)}, float(th.g.resonance_by_sect[sect])])
		var n := 4000
		var bad: Array = []
		var line: Array = []
		for c in cases:
			var s := 0.0
			var s2 := 0.0
			for i in n:
				Game.martial = {}
				Game.since_legendary = 0
				var tot := 0.0
				for cand in Game.roll_choices(c[1]):
					tot += float(budget[cand.rarity])
				s += tot
				s2 += tot * tot
			var mean := s / n
			var sd := sqrt(maxf(1e-12, (s2 / n - mean * mean) * n / (n - 1)))
			var z: float = (mean - float(c[2])) / (sd / sqrt(n))
			var extra := ""
			if String(c[0]).begins_with("共鳴"):
				extra = "（v1 %.2f）" % ((mean - float(th.naive_v1.g_resonance)) / (sd / sqrt(n)))
			line.append("%s %.3f/%.3f z=%+.2f%s" % [c[0], mean, float(c[2]), z, extra])
			if absf(z) > 3.29:
				bad.append(c[0])
		print("  天機輪候選預算（種子 20261112，實抽/理論，各 %d 次）：" % n, "、".join(line))
		_check(bad.is_empty(), "天機輪候選預算符合模型 %s" % [bad])
	Game.since_legendary = keep_l
	Game.martial = keep_m
	Game.draws_this_stage = keep_d[0]
	Game.total_draws = keep_d[1]
	Game.rng.state = keep_rng
	Game.recompute()


func _check_loot_and_shops(world, player) -> void:
	var old_weapons: Array = Game.weapons.duplicate(true)
	var old_gold: float = Game.gold
	var old_martial: Dictionary = Game.martial.duplicate()
	var old_order: Array = Game.martial_order.duplicate()
	# 起手武器
	_check(Game.starter_weapons() == ["W001", "W006", "W301"], "角色起手太刀、飛刀、大劍")
	# 詞條
	var affixes: Array = Game.roll_affixes("W007", 4)
	var ids := {}
	var in_range := true
	for a in affixes:
		ids[a.id] = true
		var row: Dictionary = Data.affixes[a.id]
		var t: float = Game.affix_tier(row)
		in_range = in_range and float(a.v) >= float(row.min) * t - 0.01 and float(a.v) <= float(row.max) * t + 0.01 and row.range_type != "melee"
	_check(affixes.size() == 4 and ids.size() == 4 and in_range, "遠程武器抽 4 條不重複、在範圍內、沒有近戰限定的詞條")
	# 詞條品階：後面區域數值較高，輸出詞條成長比生存詞條快
	var keep_stage: int = Game.stage
	Game.stage = 20
	var late_tier: float = Game.affix_tier(Data.affixes["A01"])
	_check(late_tier > 3.0 and Game.affix_tier(Data.affixes["A07"]) < 2.0, "第20區輸出詞條品階>3、減傷詞條品階<2")
	Game.stage = keep_stage
	# 淬煉傳承
	var heir: Dictionary = Game.make_weapon("W007", 1)
	Game.inherit_level(heir, {"id": "W001", "lv": 4, "affixes": [], "reforges": 0})
	_check(int(heir.lv) == 4 - int(Data.cfg("inherit_lv_loss")), "換武器時沿用舊武器的淬煉等級")
	# 悟道碑不再為已持有武器淬煉
	var keep_w: Array = Game.weapons.duplicate(true)
	Game.weapons = [Game.make_weapon("W001", 0), null]
	var pw: Array = Game._pool(Data.weapons["W001"].rarity, "W", {})
	_check(pw[0].is_empty(), "角色固定兵器：悟道碑不再出武器候選")
	Game.weapons = keep_w
	# 配件：首領必掉、本體不跟詞條重複、戴上後屬性生效、換下回傳舊的
	var boss_drop: Dictionary = Game.roll_gear_drop("boss")
	_check(boss_drop.get("kind", "") == "gear" and boss_drop.affixes.size() >= 3, "首領必掉配件，至少 3 條詞條")
	var g1: Dictionary = Game.make_gear("G09", 4)
	_check(not g1.affixes.any(func(a): return a.id == g1.base.id), "配件的詞條不會跟本體屬性重複")
	Game.gear = {"charm": null, "token": null, "jade": null}
	Game.recompute()
	var dmg0 := Game.st("dmg_pct")
	_check(Game.equip_gear(g1) == null and Game.st("dmg_pct") > dmg0, "戴上墨玉珮，本體的傷害加成生效")
	var g2: Dictionary = Game.make_gear("G08", 1)
	_check(Game.equip_gear(g2) == g1 and Game.gear.jade == g2, "同一欄換上新配件，回傳舊的")
	_check(Game.gear_quality(g2) == "common" and Game.gear_quality(g1) == "legendary", "配件品質依詞條數：1 凡品、4 絕世")
	var gnode: Node3D = world.spawn_drop(player.global_position, g1)
	main.mode = "play"
	main._on_interact()
	_check(Game.gear.jade == g1 and world.drops.size() == 1 and world.drops[0].get_meta("item") == g2, "撿起配件戴上，換下的掉在地上")
	for d in world.drops:
		d.queue_free()
	world.drops = []
	Game.gear = {"charm": null, "token": null, "jade": null}
	Game.recompute()
	# 手上那把的詞條才生效
	Game.weapons = [Game.make_weapon("W001", 0), {"id": "W007", "lv": 1, "affixes": [{"id": "A01", "v": 10.0}], "reforges": 0}]
	Game.active_weapon = 0
	Game.recompute()
	var base_dmg := Game.st("dmg_pct")
	Game.switch_weapon(1)
	_check(is_equal_approx(Game.st("dmg_pct"), base_dmg + 10.0), "切到副武器後它的詞條生效")
	Game.switch_weapon(0)
	_check(is_equal_approx(Game.st("dmg_pct"), base_dmg), "收起的武器詞條不生效")
	# 撿取
	Game.weapons[1] = null
	var drop: Dictionary = Game.make_weapon("W301", 2)
	_check(Game.pick_up(drop) == null and Game.weapons[1] == drop, "副武器格空著時撿起放進副武器")
	var again: Dictionary = Game.make_weapon("W007", 1)
	var swapped = Game.pick_up(again)
	_check(swapped != null and swapped.id == "W001" and Game.weapons[0] == again, "兩格都有武器時換掉手上那把")
	var node: Node3D = world.spawn_drop(player.global_position, Game.make_weapon("W001", 3))
	main.mode = "play"
	main._on_interact()
	_check(not is_instance_valid(node) or node.is_queued_for_deletion(), "站在掉落武器上按 E 撿起")
	_check(Game.current_weapon().id == "W001" and Game.current_weapon().affixes.size() == 3, "撿起的武器換到手上")
	_check(world.drops.size() == 1, "換下的武器掉在地上")
	for d in world.drops:
		d.queue_free()
	world.drops = []
	# 鐵匠
	Game.gold = 1000.0
	var cost := Game.upgrade_cost(0)
	var lv: int = Game.weapons[0].lv
	_check(cost > 0 and Game.upgrade_weapon(0) and Game.weapons[0].lv == lv + 1 and is_equal_approx(Game.gold, 1000.0 - cost), "鐵匠強化扣銀兩並淬煉+1")
	var before: Array = Game.weapons[0].affixes.duplicate(true)
	cost = Game.reforge_cost(0)
	_check(cost > 0 and Game.reforge_weapon(0) and Game.weapons[0].affixes.size() == before.size() and Game.weapons[0].reforges == 1, "重鑄詞條數不變並記錄次數")
	_check(Game.reforge_cost(0) > cost, "重鑄越多次越貴")
	Game.weapons[1] = Game.make_weapon("W007", 0)
	_check(Game.reforge_cost(1) == -1 and not Game.reforge_weapon(1), "沒有詞條的武器不能重鑄")
	# 商人
	Game.martial = {}
	Game.martial_order = []
	Game.restock_merchant()
	_check(Game.merchant_stock.size() == int(Data.cfg("merchant_slots")), "商人上架 %d 門武學" % int(Data.cfg("merchant_slots")))
	var first: Dictionary = Game.merchant_stock[0]
	var price := Game.martial_price(first.id)
	var gold_before := Game.gold
	_check(Game.buy_martial(0) and Game.martial.get(first.id, 0) == 1 and is_equal_approx(Game.gold, gold_before - price), "買武學扣銀兩並習得")
	_check(not Game.buy_martial(0), "賣出的武學不能再買")
	var refresh := Game.merchant_refresh_cost()
	gold_before = Game.gold
	_check(Game.refresh_merchant() and is_equal_approx(Game.gold, gold_before - refresh), "刷新上架扣銀兩")
	Game.weapons = old_weapons
	Game.active_weapon = 0
	Game.gold = old_gold
	Game.martial = old_martial
	Game.martial_order = old_order
	Game.recompute()
	await _frames(2)


func _check_combat_state() -> void:
	# 招式表：三個角色各有普攻、七個技能、一個大招
	for cid in Data.char_order:
		var slots: Dictionary = Data.char_moves.get(cid, {})
		var ok := slots.has("normal1") and slots.has("ult")
		for i in range(1, 8):
			ok = ok and slots.has("skill%d" % i)
		_check(ok, "%s 有普攻、七技能、大招" % Data.characters[cid].name_zh)
	var hit := {"hitstun_s": 0.4, "launch": 0, "launch_h_m": 0, "break_armor": 0, "knockdown": 0}
	var launcher := {"hitstun_s": 0.4, "launch": 1, "launch_h_m": 2.0, "break_armor": 0, "knockdown": 0}
	var breaker := {"hitstun_s": 0.5, "launch": 0, "launch_h_m": 0, "break_armor": 1, "knockdown": 0}
	var sweep := {"hitstun_s": 0.5, "launch": 0, "launch_h_m": 0, "break_armor": 0, "knockdown": 1}
	var S := CombatState.S
	var c := CombatState.new()
	# 受擊：硬直期間不能操控，時間到恢復
	c.apply_hit(hit)
	_check(c.state() == S.HIT and not c.can_act(), "被打進入受擊，無法操控")
	c.tick(0.39, true)
	_check(c.state() == S.HIT, "硬直時間內維持受擊")
	c.tick(0.02, true)
	_check(c.state() == S.NORMAL and c.can_act(), "硬直結束回到正常")
	# 霸體：受傷但不被打斷；破霸體的招式才打得斷
	c.give_armor(1.0)
	var r: Dictionary = c.apply_hit(hit)
	_check(c.state() == S.ARMOR and r.taken and r.absorbed and c.can_act(), "霸體吃招不進入受擊，仍可操控")
	r = c.apply_hit(breaker)
	_check(c.state() == S.HIT and not r.absorbed, "破霸體的招式打斷霸體")
	c.reset()
	# 無敵：打不到
	c.give_invincible(0.5)
	r = c.apply_hit(launcher)
	_check(c.state() == S.INVINCIBLE and not r.taken and c.can_act(), "無敵時打不到，可操控")
	c.reset()
	# 浮空：不能操控；空中追打不衰減；每碰到一次地板浮空效率下降，太低就直接起身無敵
	var g := CombatState.cfg("air_gravity")
	var per := CombatState.cfg("air_eff_per_landing")
	r = c.apply_hit(launcher)
	var v0: float = r.launch_v
	_check(c.state() == S.AIR and not c.can_act() and v0 > 0.0, "浮空招把目標打上半空")
	c.tick(0.2, false)
	var r1: Dictionary = c.apply_hit(hit)
	var r2: Dictionary = c.apply_hit(hit)
	var r2b: Dictionary = c.apply_hit(launcher)
	_check(r1.launch_v > 0.0 and absf(r2.launch_v - r1.launch_v) < 0.001 and c.state() == S.AIR, "空中追打不衰減，可以一直連")
	_check(absf(r2b.launch_v - v0) < 0.001, "空中被浮空招打到用招式自己的高度")
	c.tick(0.2, true)
	_check(c.state() == S.DOWN and absf(c.air_eff - per) < 0.0001, "第一次落地：浮空效率下降，倒地等待追擊")
	c.tick(0.19, true)
	_check(c.state() == S.DOWN and c.hittable(), "著地後未滿 0.2 秒仍可追擊")
	r = c.apply_hit(hit)
	var lift := sqrt(2.0 * g * CombatState.cfg("down_hit_launch_h_m") * per)
	_check(c.state() == S.AIR and absf(r.launch_v - lift) < 0.001, "倒地追擊重新浮空，高度乘上浮空效率")
	c.tick(0.2, false)
	var r3: Dictionary = c.apply_hit(hit)
	_check(r3.launch_v > 0.0 and r3.launch_v < r1.launch_v, "落地一次後，空中追打也變低")
	c.tick(0.2, true)
	if per * per < CombatState.cfg("air_eff_min"):
		_check(c.state() == S.INVINCIBLE and c.can_act() and c.air_eff == 1.0, "浮空效率低於門檻：落地直接起身無敵")
	else:
		_check(c.state() == S.DOWN, "浮空效率仍夠：再次倒地等待追擊")
		c.tick(Data.combat_state.hit_down_time_s + 0.01, true)
		_check(c.state() == S.INVINCIBLE and c.can_act(), "倒地沒被打，起身無敵")
	c.tick(Data.combat_state.getup_invincible_s + 0.01, true)
	_check(c.state() == S.NORMAL, "起身無敵結束回到正常")
	# 倒地：不能操控；被打就浮空；沒被打則起身無敵
	c.apply_hit(sweep)
	_check(c.state() == S.DOWN and not c.can_act(), "擊倒招讓目標倒地")
	r = c.apply_hit(hit)
	_check(c.state() == S.AIR and r.launch_v > 0.0, "倒地時再被打到就浮空")
	c.reset()
	c.apply_hit(sweep)
	c.tick(Data.combat_state.hit_down_time_s + 0.01, true)
	_check(c.state() == S.INVINCIBLE, "倒地結束沒被打，起身無敵")
	# 常駐霸體（精英、首領）：破除後有空窗，之後恢復
	var e := CombatState.new()
	e.armor_always = true
	e.apply_hit(hit)
	_check(e.state() == S.ARMOR, "精英常駐霸體")
	e.apply_hit(breaker)
	e.tick(1.0, true)
	e.apply_hit(hit)
	_check(e.state() == S.HIT, "霸體被破除後的空窗內會吃硬直")
	e.tick(Data.combat_state.armor_break_s, true)
	_check(e.state() == S.ARMOR, "空窗結束恢復霸體")
	# 空窗中被挑空、空窗在空中結束：不能再被挑，落地直接起身
	e.reset()
	e.apply_hit(breaker)
	e.tick(0.5, true)
	r = e.apply_hit(launcher)
	_check(e.state() == S.AIR, "霸體空窗內可以被挑空")
	e.tick(Data.combat_state.armor_break_s, false)
	r = e.apply_hit(hit)
	_check(r.absorbed and float(r.launch_v) == 0.0, "空窗結束後在空中不能再被挑")
	e.tick(0.2, true)
	_check(e.can_act(), "霸體恢復後落地直接起身")


## 金蟬脫殼：只能在受擊或浮空時用；用完回到可操控並無敵；氣血第一次掉到門檻以下補一次
func _check_burst(player) -> void:
	var S := CombatState.S
	var keep_hp: float = player.hp
	var keep_shield: float = player.shield
	var keep_invuln: float = player.invuln_t
	player.invuln_t = 0.0
	player.cs.reset()
	player.reset_burst()
	var start: int = player.burst_charges
	_check(start == int(CombatState.cfg("burst_charges_start")), "金蟬脫殼：開局次數")
	_check(not player.try_burst() and player.burst_charges == start, "正常狀態不能用金蟬脫殼")
	player.cs.apply_hit({"hitstun_s": 0.5})
	_check(player.can_burst(), "受擊時可以用金蟬脫殼")
	_check(player.try_burst() and player.burst_charges == start - 1, "使用後次數減一")
	_check(player.cs.can_act() and player.cs.state() == S.INVINCIBLE, "金蟬脫殼後回到可操控並無敵")
	player.cs.reset()
	player.burst_charges = 0
	player.cs.apply_hit({"hitstun_s": 0.5})
	_check(not player.can_burst(), "沒有次數時受擊也不能用")
	player.cs.reset()
	player.burst_charges = 1
	player.cs.apply_hit({"hitstun_s": 0.4, "launch": 1, "launch_h_m": 1.5})
	_check(player.cs.base == S.AIR and player.can_burst(), "浮空時可以用金蟬脫殼")
	player.cs.reset()
	player.cs.apply_hit({"hitstun_s": 0.4, "knockdown": 1})
	_check(player.cs.base == S.DOWN and not player.can_burst(), "倒地時不能用金蟬脫殼")
	player.cs.reset()
	var before: int = player.burst_charges
	player.shield = 0.0
	player.hp = player.build.max_hp() * (CombatState.cfg("burst_refill_hp_pct") + 0.5) / 100.0
	player.take_damage(player.build.max_hp() * 0.05, null, true)
	_check(player.burst_refilled and player.burst_charges == before + 1, "氣血掉到門檻以下補一次金蟬脫殼")
	player.take_damage(1.0, null, true)
	_check(player.burst_charges == before + 1, "每局只補一次")
	player.hp = keep_hp
	player.shield = keep_shield
	player.invuln_t = keep_invuln
	player.cs.reset()
	player.reset_burst()


func _check_audio_settings() -> void:
	# 預設值：音樂 30%、音效 50%（data/settings_config.csv）
	_check(is_equal_approx(float(Data.settings_cfg.music_volume.default), 0.3) and is_equal_approx(float(Data.settings_cfg.sfx_volume.default), 0.5), "預設音樂 30%、音效 50%")
	var mi := AudioServer.get_bus_index("Music")
	var si := AudioServer.get_bus_index("SFX")
	_check(mi > 0 and si > 0, "建立 Music／SFX 匯流排")
	_check(Music.players[0].bus == "Music" and Sfx._p2[0].bus == "SFX" and Sfx._p3[0].bus == "SFX", "配樂與音效走各自的匯流排")
	var old := Settings.get_value("music_volume")
	Settings.set_value("music_volume", 0.5)
	_check(absf(AudioServer.get_bus_volume_db(mi) - linear_to_db(0.5)) < 0.01, "音樂音量套用到匯流排")
	Settings.set_value("music_volume", 0.0)
	_check(AudioServer.is_bus_mute(mi), "音樂調到 0 會靜音")
	Settings.set_value("music_volume", old)
	_check(not AudioServer.is_bus_mute(mi) or old <= 0.001, "還原音樂音量")
	# 每個音效都載得到
	var missing: Array = []
	for id in Data.sfx:
		if Sfx.streams(id).is_empty():
			missing.append(id)
	_check(missing.is_empty(), "sfx.csv 的音效檔都在（缺：%s）" % str(missing))
	_check(Data.sfx.size() >= 60, "音效清單至少 60 個（實際 %d）" % Data.sfx.size())
	Sfx._last_ms.clear()
	_check(Sfx.play("ui_click") != null and Sfx.play("ui_click") == null, "同一音效最短間隔內不重播")
	_check(Sfx.play("not_a_sound") == null, "未知音效不會當機")
	# 設定頁
	main.screens.show_settings(false)
	await _frames(2)
	var sl = main.screens.settings_sliders.get("sfx_volume")
	_check(sl != null and main.screens.settings_sliders.size() == 5, "設定頁有 5 個滑桿（實際 %d）" % main.screens.settings_sliders.size())
	if sl:
		var before := Settings.get_value("sfx_volume")
		sl.value = 0.8
		_check(is_equal_approx(Settings.get_value("sfx_volume"), 0.8), "拖滑桿改音效音量")
		Settings.set_value("sfx_volume", before)
	var esc := InputEventKey.new()
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	main.screens._unhandled_key_input(esc)
	await _frames(1)
	_check(not main.screens.has_meta("settings_from"), "Esc 離開設定頁")
	main.screens.show_main()


func _check_game_feel(world, player) -> void:
	# 頓幀：時間變慢，之後自動恢復；關掉設定就沒有
	Feel.reset()
	Settings.values["hitstop"] = 1.0
	Feel.hitstop(0.05)
	_check(Engine.time_scale < 0.2, "命中頓幀壓低時間")
	var waited := 0
	while Engine.time_scale < 1.0 and waited < 2000:
		await get_tree().process_frame
		waited += 1
	_check(Engine.time_scale == 1.0, "頓幀結束恢復正常時間")
	Settings.values["hitstop"] = 0.0
	Feel.hitstop(0.05)
	_check(Engine.time_scale == 1.0, "關閉頓幀設定後不停頓")
	# 震動
	Feel.shake(0.6)
	await get_tree().process_frame
	_check(Feel.trauma > 0.0 and absf(player.cam.h_offset) + absf(player.cam.v_offset) > 0.0, "畫面震動帶動相機")
	Settings.values["screen_shake"] = 0.0
	Feel.reset()
	Feel.shake(0.6)
	_check(Feel.trauma == 0.0, "畫面震動設為 0 就不震")
	Settings.values["screen_shake"] = 1.0
	Feel.reset()
	# 一次命中：分層音效、擊退、形變、粒子、跳字
	Sfx.log_plays = true
	Sfx.played.clear()
	Sfx._last_ms.clear()
	var e = world.spawn_enemy("H01", player.global_position + player.global_basis * Vector3(0, 0, -2.5), false)
	e.max_hp = 1.0e6
	e.hp = 1.0e6
	var before_nodes: Array = world.get_children()
	player._imp = {"crit": false, "kill": false, "metal": false}
	_check(player.deal(e, 10.0, false, 1.0), "測試命中成功")
	player._impact_feedback(1.0)
	_check(e._knock.length() > 0.5, "命中把敵人往後擊退")
	_check(Sfx.played.has("hit_low") and Sfx.played.has("hit_mid_flesh") and Sfx.played.has("hit_high"), "命中播三層音效（低頻、中頻、高頻）：%s" % str(Sfx.played))
	await _frames(2)
	_check(not e._impact_pivot.scale.is_equal_approx(Vector3.ONE), "受擊形變（擠壓伸展）")
	var parts := 0
	var nums := 0
	for c in world.get_children():
		if c in before_nodes:
			continue
		if c.get_script() == preload("res://scripts/burst.gd"):
			parts += 1
		elif c is Label3D:
			nums += 1
	_check(parts >= 2 and nums >= 1, "命中噴出粒子與傷害跳字（粒子 %d、跳字 %d）" % [parts, nums])
	# 擊殺：加層音效、屍身打飛後才消失
	Sfx.played.clear()
	Sfx._last_ms.clear()
	e.hp = 1.0
	player._imp = {"crit": false, "kill": false, "metal": false}
	player.deal(e, 50.0, false, 1.8)
	player._impact_feedback(1.8)
	_check(e.dead and is_instance_valid(e) and e.collision_layer == 0, "擊殺後屍身先被打飛（無碰撞）")
	_check(Sfx.played.has("kill_boom") and Sfx.played.has("enemy_death"), "擊殺加層音效")
	var gone := false
	for i in 200:
		await get_tree().physics_frame
		if not is_instance_valid(e):
			gone = true
			break
	_check(gone, "打飛結束後移除屍身")
	Sfx.log_plays = false
	Feel.reset()


func _check_music(key: String) -> void:
	_check(Music.current == key, "目前配樂是 %s（實際 %s）" % [key, Music.current])
	var row: Dictionary = Data.music.get(key, {})
	_check(not row.is_empty(), "music.csv 有 %s" % key)
	if row.is_empty():
		return
	var p: AudioStreamPlayer = Music.active_player()
	var s = p.stream
	_check(p.playing and s is AudioStreamOggVorbis, "%s 配樂正在播放" % key)
	if s is AudioStreamOggVorbis:
		_check(s.loop and absf(s.loop_offset - float(row.loop_offset_s)) < 0.001, "%s 配樂循環點正確" % key)
		_check(float(row.loop_offset_s) < s.get_length(), "%s 循環點在曲長之內" % key)


func _check_draw(enemy, world) -> void:
	var flat: Vector3 = Vector3.FORWARD * 12
	var shots: Array = []
	var capture := func(child):
		if child.get_script() == preload("res://scripts/projectile.gd"):
			shots.append(child)
	world.child_entered_tree.connect(capture)
	var ai: Dictionary = enemy.ai
	enemy.view_override = 1          # 這段只測弓手的出手流程，不受鏡頭外規則影響
	_check(ai.windup_s >= 1.0 and ai.lock_s > 0.2 and ai.lock_s < ai.windup_s, "弓手起手至少 1 秒，最後一段才鎖定")
	_check(ai.cd_min_s >= 2.0 and ai.attack_chance < 1.0, "弓手出手間隔拉長，不會每次輪到就射")
	ai.attack_chance = 1.0
	enemy._aim_cd = 0.0
	enemy._behaviour(.02, Vector3.FORWARD * 2, 2)
	_check(enemy._rstate == "move" and enemy._draw < 0, "玩家貼身時不起手，先後撤")
	enemy._aim_cd = 0.0
	enemy._behaviour(.02, flat, 12)
	_check(enemy._rstate == "aim" and shots.is_empty(), "舒適距離內起手拉弓")
	enemy._behaviour(.35, flat, 12)
	_check(shots.is_empty() and enemy._bow.arrow.visible, "拉弓中先搭箭")
	enemy._behaviour(ai.windup_s - ai.lock_s - .45, flat, 12)
	_check(shots.is_empty() and not enemy._lock.is_finite(), "鎖定前不出手")
	enemy._behaviour(.02, Vector3.FORWARD * 2, 2)
	_check(enemy._rstate == "move" and enemy._draw < 0 and shots.is_empty(), "鎖定前被逼近會收弓後撤")
	enemy._stun_t = 0.0
	enemy._aim_cd = 0.0
	enemy._behaviour(.02, flat, 12)
	enemy._behaviour(.3, flat, 12)
	enemy._stun_t = .05
	enemy._physics_process(.05)
	_check(enemy._rstate == "move" and enemy._draw < 0 and shots.is_empty(), "暈眩中斷引弓")
	enemy._stun_t = 0.0
	enemy._aim_cd = 0.0
	enemy._behaviour(.02, flat, 12)
	var start_gap: float = enemy._bow.palm(0).distance_to(enemy._bow.palm(1))
	enemy._behaviour(ai.windup_s - ai.lock_s + .05, flat, 12)
	var full_gap: float = enemy._bow.palm(0).distance_to(enemy._bow.palm(1))
	_check(shots.is_empty() and enemy._lock.is_finite() and full_gap > start_gap + .2, "鎖定時弓已拉開、方向固定，箭仍在弦上（%.2f → %.2f 公尺）" % [start_gap, full_gap])
	enemy._behaviour(.02, Vector3.FORWARD * 2, 2)
	_check(enemy._rstate == "aim", "鎖定後即使被逼近也照樣放箭（給玩家閃避的窗口）")
	enemy._behaviour(ai.lock_s, flat, 12)
	_check(shots.size() == 1 and enemy._rstate == "recover", "放弦只發射一支箭")
	enemy._behaviour(ai.recover_s + .02, flat, 12)
	_check(enemy._rstate == "move" and enemy._draw < 0 and shots.size() == 1, "收勢不會重複發射")
	_check(enemy._aim_cd >= ai.cd_min_s - .01, "收勢後至少等 %.1f 秒才再起手" % ai.cd_min_s)
	# 走位：太近後撤、太遠靠近、舒適距離橫移
	enemy._reposition(.02, Vector3.FORWARD * 3, 3, false)
	_check(enemy.velocity.dot(Vector3.FORWARD) < 0, "玩家靠近時拉開距離")
	enemy._reposition(.02, Vector3.FORWARD * 26, 26, false)
	_check(enemy.velocity.dot(Vector3.FORWARD) > 0, "超出射程時靠近")
	enemy._reposition(.02, Vector3.FORWARD * ai.pref_m, ai.pref_m, false)
	var v: Vector3 = enemy.velocity
	_check(absf(v.x) > absf(v.z), "在舒適距離繞著玩家橫移")
	world.child_entered_tree.disconnect(capture)
	for shot in shots:
		shot.queue_free()
	# 同時拉弓的上限
	var squad: Array = []
	for i in 3:
		var e = world.spawn_enemy("H02", Vector3(-10 + i, 0, 2), false)
		e.ai.attack_chance = 1.0
		squad.append(e)
	squad[0]._rstate = "aim"
	squad[1]._rstate = "aim"
	squad[2]._aim_cd = 0.0
	squad[2]._behaviour(.02, flat, 12)
	_check(squad[2]._rstate == "move", "已有 %d 名遠程在拉弓時，其他人先走位" % int(Data.cfg("ai_ranged_max_aiming")))
	for e in squad:
		e.queue_free()


func _check_cover_tactics(world, player) -> void:
	# 第一房的中央路障佔 x=28..30、z=-3..3。
	var original: Vector3 = player.global_position
	world.set_physics_process(false)
	player.set_physics_process(false)
	world.current = 0
	player.global_position = Vector3(33,.1,0)
	var archer = world.spawn_enemy("H02",Vector3(26,0,0),false)
	archer._aim_cd = 0
	archer.ai.attack_chance = 1.0
	archer.view_override = 1
	await _frames(3)
	_check(not archer._clear_shot() and archer._rstate == "move" and archer.velocity.slide(Vector3.UP).length() > .1, "隔著路障先換位，不原地拉弓")
	var bolt = preload("res://scripts/projectile.gd").new()
	world.add_child(bolt)
	bolt.global_position = Vector3(26,1,0)
	bolt.from_player = false
	bolt.direction = Vector3.RIGHT
	bolt.speed = 80
	bolt._physics_process(.1)
	_check(bolt.is_queued_for_deletion() and bolt.global_position.x < 30, "飛行中的敵箭在障礙物表面停止")
	var fired: Array = []
	var capture := func(node):
		if node.get_script() == preload("res://scripts/projectile.gd"):
			fired.append(node)
	world.child_entered_tree.connect(capture)
	for i in 650:
		await get_tree().physics_frame
		if not fired.is_empty():
			break
	_check(not fired.is_empty() and archer._clear_shot(), "弓手繞出掩體後能恢復射擊")
	world.child_entered_tree.disconnect(capture)
	for shot in fired:
		if is_instance_valid(shot):
			shot.queue_free()
	archer.queue_free()
	var fighter = world.spawn_enemy("H01",Vector3(25,0,0),false)
	var ally = world.spawn_enemy("H01",Vector3(26,0,0),false)
	_check(absf(fighter._flank_offset(Vector3.RIGHT).y) > .5, "前方已有近戰同伴會找側面空位")
	ally.queue_free()
	var widest := 0.0
	for i in 550:
		await get_tree().physics_frame
		widest = maxf(widest,absf(fighter.global_position.z))
		if fighter.global_position.x > 31:
			break
	_check(widest > 3 and fighter.global_position.x > 31, "近戰實際繞過中央路障並回到玩家這一側")
	fighter.queue_free()
	world.current = -1
	player.global_position = original
	player.set_physics_process(true)
	world.set_physics_process(true)
	await _frames(2)


func _check_hit_reactions(world) -> void:
	var e = world.spawn_enemy("H03", Vector3(-10, 0, 0), false)
	e.set_physics_process(false)
	e.rotation = Vector3.ZERO
	var origin: Vector3 = e.global_position
	var right: Vector3 = e.player.cam.global_basis.x.slide(Vector3.UP).normalized()
	e.take_hit(1, origin - right, false, .65)
	_check(e._flash_meshes[0].material_overlay == e._flash and e._flash.albedo_color.a > .5 and e._flash.albedo_color.g > .9, "受擊立即閃白")
	await _frames(3)
	var light: float = e._impact_pivot.position.dot(right)
	_check(e._flash.albedo_color.a > .3, "閃白後轉紅淡出")
	await _frames(4)
	_check(light > 0 and e._impact_pivot.position.dot(right) < 0, "單次受擊在畫面左右兩側擺動")
	e.take_hit(1, origin + right, false, 1.8)
	await _frames(3)
	_check(e._impact_pivot.position.dot(right) < -light, "重擊晃動更大")
	var before = e._recoil
	e._apply_damage(1, false, true)
	_check(before == e._recoil, "毒傷不重啟受擊動作")
	e.take_hit(1, origin + Vector3.FORWARD, true)
	await _frames(3)
	_check(e._impact_pivot.position.length() > .01 and e._flash.albedo_color.a > 0, "盾擋也晃動泛紅")
	await _frames(32)
	_check(e._flash_meshes[0].material_overlay == e._body_mat, "泛紅結束還原原本外觀（換回起手光疊層）")
	_check(e._impact_pivot.transform.is_equal_approx(Transform3D.IDENTITY) and e.global_position.is_equal_approx(origin), "連擊後完全回正，碰撞位置不漂移")
	e.queue_free()


# 擊退距離由招式決定；出招的位移不會穿過目標
func _check_knockback(world, player) -> void:
	var S := CombatState.S
	# 資料規則：普攻每一段的擊退距離不超過下一段往前的位移，連打不會把對手推出範圍
	for cid in Data.char_moves:
		var slots: Dictionary = Data.char_moves[cid]
		var i := 1
		while slots.has("normal%d" % (i + 1)):
			var cur: Dictionary = Data.moves[slots["normal%d" % i]]
			var nxt: Dictionary = Data.moves[slots["normal%d" % (i + 1)]]
			var push := 0.0
			for h in cur.hits:
				push += float(h.push_m)
			if float(nxt.lunge_m) > 0.0:
				_check(push <= float(nxt.lunge_m) + 0.001, "%s 的擊退 %.2f 不超過下一段位移 %.2f" % [cur.name_zh, push, float(nxt.lunge_m)])
			i += 1
	Feel.reset()
	player.cs.reset()
	player.runner.interrupt()
	player.velocity = Vector3.ZERO
	player.rotation.y = 0.0
	await _physics(2)
	# 找一個前後都有空間的方向（測試場地旁邊有牆和擺設）
	var keep_yaw: float = player.yaw
	for k in 8:
		player.yaw = keep_yaw + TAU * k / 8.0
		var probe: Vector3 = player.aim_flat()
		if not player.test_move(player.global_transform, probe * 9.0) and not player.test_move(player.global_transform, -probe * 3.0):
			break
	var fwd: Vector3 = player.aim_flat()
	var e = world.spawn_enemy("H01", player.global_position + fwd * 2.0, false)
	e.max_hp = 1.0e7
	e.hp = 1.0e7
	await _physics(2)
	# 受擊：沿攻擊者出招方向退 push_m
	var p0: Vector3 = e.global_position
	var strike := {"hitstun_s": 0.6, "push_m": 1.0, "push_from": player.global_position, "push_fwd": fwd}
	e.take_hit(1.0, player.global_position, false, 1.0, strike)
	await _physics(26)
	var moved: Vector3 = e.global_position - p0
	_check(absf(moved.dot(fwd) - 1.0) < 0.2 and absf(moved.cross(fwd).y) < 0.15, "受擊沿出招方向退一公尺（實際 %.2f）" % moved.dot(fwd))
	# 浮空：一樣會退
	e.cs.reset()
	p0 = e.global_position
	strike["launch"] = 1
	strike["launch_h_m"] = 1.5
	e.take_hit(1.0, player.global_position, false, 1.0, strike)
	await _physics(26)
	_check(e.cs.state() == S.AIR and (e.global_position - p0).dot(fwd) > 0.8, "浮空同時被擊退（實際 %.2f）" % (e.global_position - p0).dot(fwd))
	# 範圍招：從中心往外推
	e.cs.reset()
	e.global_position = player.global_position + fwd * 2.0
	e.velocity = Vector3.ZERO
	await _physics(2)
	p0 = e.global_position
	e.take_hit(1.0, player.global_position, false, 1.0, {"hitstun_s": 0.6, "push_m": 1.0, "push_from": player.global_position + fwd * 3.0})
	await _physics(26)
	_check((e.global_position - p0).dot(fwd) < -0.8, "範圍招從中心往外推")
	# 連打四段普攻：不會走到目標身後，四段都打得到
	e.cs.reset()
	e.global_position = player.global_position + fwd * 1.6
	e.velocity = Vector3.ZERO
	var keep_inv: float = player.invuln_t
	player.invuln_t = 30.0
	player.runner.combo = 0
	var hits := 0
	var last_hp: float = e.hp
	var behind := false
	for f in 150:
		if f % 6 == 0:
			player.use("attack")
		Feel.reset()      # 測試不等頓幀（頓幀用真實時間計時）
		await get_tree().physics_frame
		if e.hp < last_hp:
			hits += 1
			last_hp = e.hp
		var gap: float = (e.global_position - player.global_position).dot(fwd)
		if gap < e.hit_radius:
			behind = true
	_check(hits >= 4, "連打四段普攻全部命中（命中 %d 次）" % hits)
	_check(not behind, "出招的位移不會穿過目標")
	player.runner.interrupt()
	player.invuln_t = keep_inv
	e.queue_free()
	Feel.reset()
	# 玩家被打也會退
	player.cs.reset()
	player.hit_guard = 0.0
	player.invuln_t = 0.0
	player.hp = Game.max_hp()
	player.velocity = Vector3.ZERO
	await _physics(2)
	p0 = player.global_position
	player.take_damage(1.0, null, false, {"hitstun_s": 0.3, "push_m": 1.0, "push_fwd": -fwd})
	await _physics(26)
	_check((player.global_position - p0).dot(-fwd) > 0.8, "玩家受擊被擊退（實際 %.2f）" % (player.global_position - p0).dot(-fwd))
	player.invuln_t = keep_inv
	player.cs.reset()
	player.hit_guard = 0.0
	player.hp = Game.max_hp()
	player.yaw = keep_yaw
	Feel.reset()


func _physics(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


# 敵人 AI：招式表、出手權、外圈包圍、看玩家狀態、鏡頭外、跳開、反擊、首領階段、站位分工
func _check_enemy_ai(world, player) -> void:
	var S := CombatState.S
	# ---- 資料
	for id in Data.enemies:
		var r: Dictionary = Data.enemies[id]
		_check(Data.enemy_roles.has(r.role), "%s 的定位「%s」在 enemy_roles.csv" % [id, r.role])
		var table: Dictionary = Data.enemy_moves.get(id, Data.enemy_moves.get(r.rank, {}))
		var melee := 0
		for mid in table:
			var mv: Dictionary = table[mid]
			if mv.kind == "melee" and float(mv.weight) > 0.0:
				melee += 1
			if mv.chain != "":
				_check(table.has(mv.chain), "%s 的 %s 接的 %s 存在" % [id, mid, mv.chain])
		_check(melee > 0, "%s 至少有一招近戰" % id)
		if r.rank == "boss":
			var ph: Array = Data.boss_phases.get(id, [])
			_check(ph.size() >= 2, "首領 %s 有分階段" % id)
			for i in range(1, ph.size()):
				_check(float(ph[i].hp_below) < float(ph[i - 1].hp_below), "%s 第 %d 階段的血量門檻遞減" % [id, i + 1])
	for key in ["hop", "charge", "dive", "pounce", "dash"]:
		_check(Data.enemy_moves.get("*", {}).has(key), "專屬技能 %s 有命中屬性" % key)
	for rk in ["elite", "boss"]:
		_check(Data.enemy_moves[rk].has("counter"), "%s 有反擊招" % rk)

	# ---- 場地
	Feel.reset()
	player.cs.reset()
	player.runner.interrupt()
	player.invuln_t = 0.0
	player.hit_guard = 0.0
	player.velocity = Vector3.ZERO
	# 找一塊四周 7 公尺都沒有牆的空地（嘍囉要能在外圈繞、往後跳）
	var home: Vector3 = player.global_position
	var open := home
	for gx in range(-4, 5):
		for gz in range(-4, 5):
			var cand: Vector3 = home + Vector3(gx * 4.0, 0, gz * 4.0)
			var xf := Transform3D(Basis(), cand + Vector3.UP * 0.1)
			if player.test_move(Transform3D(Basis(), home + Vector3.UP * 0.1), cand - home):
				continue
			var clear := true
			for k in 8:
				var dv := Vector3(cos(TAU * k / 8.0), 0, sin(TAU * k / 8.0)) * 7.0
				if player.test_move(xf, dv):
					clear = false
					break
			if clear:
				open = cand
				break
		if open != home:
			break
	player.global_position = open + Vector3.UP * 0.1
	await _physics(2)
	var c: Vector3 = player.global_position
	var made: Array = []
	var spawn := func(id: String, pos: Vector3):
		var e = world.spawn_enemy(id, pos, false)
		e.view_override = 1
		e.max_hp = 1.0e7
		e.hp = 1.0e7
		made.append(e)
		return e
	var keep_dmg := {}

	# ---- 出手權：六個嘍囉同時圍上來，同一時間出手的不超過上限
	var pack: Array = []
	for i in 6:
		var a := TAU * i / 6.0
		pack.append(spawn.call("H01", c + Vector3(cos(a), 0, sin(a)) * 2.4))
	var limit: int = pack[0].token_limit()
	var max_busy := 0
	var max_tokens := 0
	var starts := 0
	for f in 300:
		player.hp = Game.max_hp()
		player.invuln_t = 0.0
		for e in pack:
			if e._windup > 0.0 and is_equal_approx(e._windup, e._windup_total):
				starts += 1
		await get_tree().physics_frame
		var busy := 0
		var tokens := 0
		for e in pack:
			if e._windup > 0.0 or e._recover_t > 0.0:
				busy += 1
			if e._token:
				tokens += 1
		max_busy = maxi(max_busy, busy)
		max_tokens = maxi(max_tokens, tokens)
	_check(max_tokens <= limit and max_busy <= limit, "同時出手的嘍囉不超過出手權上限 %d（最多 %d 人起手、%d 人拿出手權）" % [limit, max_busy, max_tokens])
	_check(starts >= 3, "嘍囉輪流上前出手（起手 %d 次）" % starts)
	var ring_ok := 0
	var waiting := 0
	for e in pack:
		if not e._token and e._windup <= 0.0 and e._recover_t <= 0.0:
			waiting += 1
			var d: float = (e.global_position - player.global_position).slide(Vector3.UP).length()
			if d > float(e.role.ring_m) - Data.cfg("ai_ring_band_m") - 0.8:
				ring_ok += 1
	_check(waiting > 0 and ring_ok >= waiting - 1, "沒輪到的嘍囉在外圈等（%d／%d 在外圈）" % [ring_ok, waiting])

	# ---- 玩家無敵（起身、閃避）時不起手
	for e in pack:
		e._abort_move()
	player.cs.give_invincible(1.5)
	var started := false
	for f in 60:
		player.hp = Game.max_hp()
		await get_tree().physics_frame
		for e in pack:
			if e._windup > 0.0:
				started = true
	_check(not started, "玩家無敵時敵人不起手")
	player.cs.reset()

	# ---- 玩家開霸體：怕霸體的嘍囉退到外面
	player.cs.give_armor(3.0)
	for f in 120:
		player.hp = Game.max_hp()
		await get_tree().physics_frame
	var near := 0
	for e in pack:
		if (e.global_position - player.global_position).slide(Vector3.UP).length() < Data.cfg("ai_armor_retreat_m") - 1.2:
			near += 1
	_check(near == 0 and not pack.any(func(e): return e._token), "玩家霸體時嘍囉交回出手權、退到 %.1f 公尺外（太近的 %d 隻）" % [Data.cfg("ai_armor_retreat_m"), near])
	player.cs.reset()

	# ---- 玩家倒地：一般嘍囉不追打，刺客會搶著追擊
	player.cs.base = S.DOWN
	player.cs.t = 5.0
	var assassin = spawn.call("H06", c + Vector3(1.5, 0, 0))
	pack[0]._abort_move()
	pack[0]._token = true
	pack[0]._atk_cd = 0.0
	_check(not pack[0]._may_attack(), "玩家倒地時一般嘍囉不追打")
	assassin._token_rest = 0.0
	_check(assassin._take_token(assassin._player_view()) and assassin._may_attack(), "刺客在玩家倒地時搶出手權追擊")
	player.cs.reset()
	assassin._release_token(0.0)

	# ---- 鏡頭外：起手變長
	var e0 = pack[1]
	e0._abort_move()
	e0.view_override = -1
	var slash: Dictionary = e0._move_table().slash
	e0._start_move(slash)
	_check(absf(e0._windup_total - float(slash.windup_s) * Data.cfg("ai_offscreen_windup_mult")) < 0.01, "鏡頭外起手 ×%.1f" % Data.cfg("ai_offscreen_windup_mult"))
	e0._abort_move()
	e0.view_override = 1
	# 判斷畫面內外：鏡頭正前方算在內，正後方算在外
	var probe = pack[2]
	probe.view_override = 0
	var fwd: Vector3 = player.aim_flat()
	probe.global_position = player.cam.global_position + fwd * 6.0 - Vector3.UP * player.cam.global_position.y
	var inside: bool = probe._onscreen()
	probe.global_position = player.cam.global_position - fwd * 4.0 - Vector3.UP * player.cam.global_position.y
	_check(inside and not probe._onscreen(), "鏡頭前方算畫面內、背後算畫面外")
	probe.view_override = 1

	# ---- 被連打後跳開
	var keep_esc: float = Data.combat.ai_escape_chance
	Data.combat.ai_escape_chance = 1.0
	var vic = pack[3]
	vic._abort_move()
	vic.global_position = player.global_position + fwd * 2.0
	await _physics(2)
	var d0: float = (vic.global_position - player.global_position).slide(Vector3.UP).length()
	vic._combo_taken = int(Data.cfg("ai_combo_escape_hits"))
	vic.stun(0.05)
	var hopped := false
	for f in 20:
		await get_tree().physics_frame
		hopped = hopped or vic._evade_t > 0.0
	var d1: float = (vic.global_position - player.global_position).slide(Vector3.UP).length()
	_check(hopped and d1 > d0 + 1.0, "被連打 %d 下後起身往後跳開（%.1f → %.1f 公尺）" % [int(Data.cfg("ai_combo_escape_hits")), d0, d1])
	Data.combat.ai_escape_chance = keep_esc

	for e in pack:
		e.queue_free()
	assassin.queue_free()
	await _physics(2)

	# ---- 精英：霸體空窗結束時反擊；連招會接下去
	var blade = spawn.call("H07", player.global_position + fwd * 1.8)
	await _physics(2)
	blade._broken_by_hit = true
	blade.cs.armor_broken_t = 0.05
	var countered := false
	for f in 60:
		player.hp = Game.max_hp()
		player.invuln_t = 0.0
		player.cs.reset()
		await get_tree().physics_frame
		if blade._mv.get("kind", "") == "counter":
			countered = true
			break
	_check(countered, "精英的霸體空窗結束後反擊")
	blade._abort_move()
	blade._mv_cds.clear()
	blade._atk_cd = 0.0
	blade._start_move(blade._move_table().slash)
	var chained := false
	for f in 90:
		player.hp = Game.max_hp()
		player.invuln_t = 0.0
		player.cs.reset()
		await get_tree().physics_frame
		if blade._mv.get("move_id", "") == "slash3":
			chained = true
			break
	_check(chained, "血刀客三連斬一路接到第三下")
	blade.queue_free()

	# ---- 首領階段與破綻
	var boss = spawn.call("H08", player.global_position + fwd * 12.0)
	await _physics(2)
	_check(boss._phase == 1 and boss.cs.has_armor(), "首領開場第一階段、常駐霸體")
	boss.hp = boss.max_hp * 0.4
	await _physics(2)
	_check(boss._phase == 2 and float(boss.phase_row.skill_rate) > 1.0, "首領血量過半進第二階段，技能變快")
	boss._open_window()
	_check(not boss.cs.has_armor() and boss._recover_t > 0.0, "首領放完技能有破綻：霸體消失、原地停頓")
	boss.queue_free()

	# ---- 刀盾手站在玩家與弓手之間；弓手躲在刀盾手後面
	var archer = spawn.call("H02", player.global_position + fwd * 9.0)
	var shield = spawn.call("H03", player.global_position + fwd.rotated(Vector3.UP, 1.2) * 4.0)
	await _physics(2)
	var ang: float = shield._formation_angle(0.0)
	var want: Vector3 = archer.global_position - player.global_position
	_check(absf(wrapf(ang - atan2(want.x, want.z), -PI, PI)) < 0.2, "刀盾手選擇擋在弓手前面")
	var cover: Vector3 = archer._cover_point()
	var sv: Vector3 = (shield.global_position - player.global_position).slide(Vector3.UP).normalized()
	_check(cover.is_finite() and (cover - shield.global_position).slide(Vector3.UP).normalized().dot(sv) > 0.95, "弓手的掩護點在刀盾手背後")
	archer.queue_free()
	shield.queue_free()

	await _physics(2)
	player.global_position = home
	player.cs.reset()
	player.hp = Game.max_hp()
	player.invuln_t = 0.0
	Feel.reset()


## 敵人倒地躺著、時間到播完整段起身才行動；跑步速度與腳步播放速度
func _check_enemy_getup(world, player) -> void:
	for row in Data._csv("enemy_motion"):
		if row.action == "Walk" and row.enemy_id != "B04":
			_check(Data.enemy_stride.has(row.enemy_id), "%s 的跑步動作有步速" % row.enemy_id)
	var r: Dictionary = world.rooms[1]
	var home: Vector3 = player.global_position
	player.global_position = Vector3(r.x0 + 3.0, 0.5, 0.0)
	player.invuln_t = 1.0e9
	var e = world.spawn_enemy("H01", Vector3(r.x0 + 11.0, 0.5, 0.0), false)
	e.max_hp = 1.0e7
	e.hp = 1.0e7
	_check(is_equal_approx(e.speed, float(e.row.move_speed) * Data.cfg("ai_move_speed_mult")), "敵人移速套用整體倍率")
	_check(e._anim.has_animation(&"GetUp"), "人形敵人有起身動作")
	await _physics(30)
	var v: float = Vector2(e.velocity.x, e.velocity.z).length()
	if e._anim.current_animation == &"Walk" and v > 0.5:
		var want := clampf(v / e._stride, Data.cfg("ai_run_rate_min"), Data.cfg("ai_run_rate_max"))
		_check(is_equal_approx(e._anim.get_playing_speed(), want), "跑步動作的播放速度跟著移動速度（%.2f）" % e._anim.get_playing_speed())
	else:
		_check(false, "敵人追擊時播放跑步動作")
	var skel: Skeleton3D = e._skeleton
	var head := skel.find_bone("Head")
	e.cs.base = CombatState.S.DOWN
	e.cs.t = 0.3
	await _physics(4)
	var head_y := func(): return (skel.global_transform * skel.get_bone_global_pose(head)).origin.y - e.global_position.y
	_check(e._anim.assigned_animation == &"GetUp" and not e._anim.is_playing() and head_y.call() < 0.6, "倒地時躺在地上（頭高 %.2f）" % head_y.call())
	var frames := 0
	while e.cs.base == CombatState.S.DOWN and frames < 60:
		await _physics(1)
		frames += 1
	var start: Vector3 = e.global_position
	await _physics(2)
	_check(e._anim.current_animation == &"GetUp" and e._anim.is_playing(), "倒地結束播起身動作，不直接接跑步")
	await _physics(30)
	_check(e._anim.current_animation == &"GetUp" and e.global_position.distance_to(start) < 0.05, "起身途中不移動")
	await _physics(20)
	_check(e._anim.current_animation in [&"Walk", &"Idle", &"Slash"] and head_y.call() > 1.2, "起身完畢恢復行動（頭高 %.2f）" % head_y.call())
	e.queue_free()
	player.global_position = home
	await _physics(2)


## 首領連招：起手慢、出手後打完整套（一般攻擊打不斷、玩家閃開也照打），破霸體才中斷
func _check_boss_combos(world, player) -> void:
	for id in Data.enemies:
		if Data.enemies[id].rank != "boss":
			continue
		var table: Dictionary = Data.enemy_moves.get(id, {})
		var roots := 0
		for mid in table:
			var mv: Dictionary = table[mid]
			if int(mv.get("commit", 0)) != 1 or float(mv.weight) <= 0.0:
				continue
			roots += 1
			_check(float(mv.windup_s) >= 1.0, "%s %s 起手夠慢（%s 秒）" % [id, mv.name_zh, mv.windup_s])
			var cur: Dictionary = mv
			var n := 1
			while cur.chain != "":
				var nxt: Dictionary = table[cur.chain]
				_check(int(nxt.get("commit", 0)) == 1, "%s 的每一下都標了 commit" % nxt.name_zh)
				_check(float(cur.hitstun_s) < float(cur.recover_s) + float(nxt.windup_s), "%s 打中後玩家有空檔閃開下一下" % cur.name_zh)
				_check(float(cur.push_m) <= float(nxt.lunge_m) + float(nxt.reach_add_m), "%s 的擊退不超過下一下踏步＋攻擊距離" % cur.name_zh)
				_check(Data.enemy_beat.get(id, {}).has(String(nxt.anim)), "%s 的動作 %s 有出手時間" % [nxt.name_zh, nxt.anim])
				cur = nxt
				n += 1
			_check(n >= 3, "%s %s 至少三下（%d）" % [id, mv.name_zh, n])
		_check(roots >= 2, "首領 %s 至少兩套連招（%d）" % [id, roots])

	var r: Dictionary = world.rooms[1]
	var home: Vector3 = player.global_position
	player.global_position = Vector3(r.x0 + 3.0, 0.5, 0.0)
	player.invuln_t = 1.0e9
	await _physics(2)
	var run := func(break_at: int) -> Array:
		var b = world.spawn_enemy("H08", player.global_position + Vector3(2.4, 0, 0), false)
		b.max_hp = 1.0e8
		b.hp = 1.0e8
		b._skill_cd = 99.0
		b._skill2_cd = 99.0
		await _physics(2)
		b._start_move(b._move_table()["kaishan"])
		var slow: float = b._anim.get_playing_speed()
		var seen: Array = [slow]
		var hits := 0
		for i in 240:
			await _physics(1)
			if b._mv.is_empty():
				break
			if not seen.has(b._mv.move_id):
				seen.append(b._mv.move_id)
			if i % 12 == 6:
				hits += 1
				var brk := 1 if hits == break_at else 0
				b.take_hit(1.0, player.global_position, false, 1.0, {"hitstun_s": 0.5, "push_m": 0.3, "break_armor": brk})
			if i == 30:
				player.global_position += Vector3(-3.0, 0, 0)     # 玩家閃開：首領照樣打完
		var res: Array = [seen, b._mv.is_empty(), b.cs.state()]
		b.queue_free()
		await _physics(2)
		return res
	var full: Array = await run.call(-1)
	var ids: Array = full[0]
	_check(float(ids[0]) < 0.5, "連招起手的動作放慢（%.2f 倍）" % float(ids[0]))
	_check(ids.has("kaishan") and ids.has("kaishan2") and ids.has("kaishan3"), "被一般攻擊連打、玩家退開，首領照樣打完整套（%s）" % str(ids.slice(1)))
	player.global_position = Vector3(r.x0 + 3.0, 0.5, 0.0)
	await _physics(2)
	var broke: Array = await run.call(2)
	_check(not (broke[0] as Array).has("kaishan3") and broke[1], "破霸體才中斷連招（%s）" % str((broke[0] as Array).slice(1)))
	player.global_position = home
	await _physics(2)


# 取動畫與所有父節點變換後的世界頭部朝向。
func _face_points_up(skeleton: Skeleton3D, rest_forward: Vector3) -> bool:
	var head := skeleton.find_bone("Head")
	if head < 0:
		return false
	var rest := skeleton.get_bone_global_rest(head).basis.orthonormalized()
	var posed := skeleton.get_bone_global_pose(head).basis.orthonormalized()
	var face := (skeleton.global_basis * posed * rest.inverse() * rest_forward).normalized()
	return face.dot(Vector3.UP) > cos(deg_to_rad(35.0))


func _check_third_person(world, player) -> void:
	var S := CombatState.S
	_check(player.model != null and player.model.has("Sword_Regular_A") and player.model.has("Sword_Idle"), "角色模型載入兩個動作庫")
	if Game.char_id == "nangong":
		_check(player.model.seated_hilt != null and player.model.scabbard != null, "南宮載入平尾刀鞘與刀柄")
		_check(Data.toon_materials.has("face") and Data.toon_lighting.has(world.map_id), "角色與地圖光影配置齊全")
		_check(preload("res://assets/toon/character_material.gd").FACE_LIGHT.get_width() > 0, "載入臉部受光遮罩")
		if DisplayServer.get_name() != "headless":
			var face: ShaderMaterial = player.model.face_material
			_check(face != null and face.get_shader_parameter("face_map") is Texture2D, "南宮使用臉部受光遮罩")
			for part in [player.model.drawn_blade, player.model.emerging_blade, player.model.seated_hilt]:
				var blade_material: ShaderMaterial = part.get_active_material(0)
				_check(blade_material != null and blade_material.get_shader_parameter("surface_kind") == 3, "拔刀各階段皆用刀身材質")
		for clip_name in ["NG_CarryRun", "NG_CarrySprint", "NG_RaiseSlash", "NG_RisingCut", "NG_CrossCut", "NG_DrawCut"]:
			_check(player.model.has(clip_name), "南宮動作存在：" + clip_name)
		var cut: Animation = player.model.anim.get_animation("NG_DrawCut")
		for phase in [0.0, 0.35, 0.60, 0.98]:
			player.model.hold("NG_DrawCut", cut.length * phase)
			var model = player.model
			_check(int(model.seated_hilt.visible) + int(model.emerging_blade.visible) + int(model.drawn_blade.visible) == 1, "拔刀時只有一把照影刀")
			_check(model.emerging_blade.visible == (phase == 0.35), "局部出鞘的時間正確")
		player.model.play(player.model.idle, 1.0, 0.0, 0.0, true)
		# 刀光：揮砍時跟著手骨上的刀身畫出光帶，揮完後淡出
		var tr = player.model.trail
		_check(tr != null and tr.blades.size() == 2, "南宮有刀光拖尾，綁在拔出與出鞘中的刀身")
		if tr:
			# 實際按普攻：move_runner 依招式時間開關刀光
			player.runner.interrupt()
			player.runner.combo = 0
			player.runner.press("attack")
			var hit_t := float(Data.moves.nan_n1.hits[0].time_s)
			var span := 0.0
			var most := 0
			var drawn_on_screen := false
			for f in int(ceil(hit_t * 60.0)) + 2:
				await get_tree().process_frame
				var e: Array = tr.samples.filter(func(x): return x != null)
				most = maxi(most, e.size())
				if e.size() > 1:
					span = maxf(span, (e[e.size() - 1][2] as Vector3).distance_to(e[0][2]))
				drawn_on_screen = drawn_on_screen or tr.im.get_surface_count() == 1
			_check(span > 0.2 and drawn_on_screen, "揮刀時刀光有畫出來（%d 個取樣，刀尖移動 %.2f 公尺）" % [most, span])
			for f in 30:
				await get_tree().process_frame
			_check(tr.im.get_surface_count() == 0, "揮完後刀光淡出")
			player.model.play(player.model.idle, 1.0, 0.0, 0.0, true)

	_check(player.cam.get_parent() == player.pivot and player.cam.position.z > 2.0, "第三人稱鏡頭在角色後方")
	_check(Game.weapons[1] == null and Game.current_weapon().id == String(Data.characters[Game.char_id].weapon_id), "角色使用固定兵器，沒有副武器")
	var missing: Array = []
	for mid in Data.moves:
		var mv: Dictionary = Data.moves[mid]
		_check(FX.COMBAT_FRAMES.has_animation(mv.fx_clip) and Data.sfx.has(mv.strike_sfx), "%s 的招式視聽素材" % mid)
		if mv.char_id != Game.char_id:
			continue
		if not player.model.has(mv.anim):
			missing.append("%s:%s" % [mid, Data.moves[mid].anim])
	_check(missing.is_empty(), "招式表的動作都在動作庫裡（缺：%s）" % str(missing))
	_check(player.model.has("Jog_Fwd_Loop") and player.model.has("Jump_Loop") and player.model.has("Sprint_Loop"), "循環動作（跑步、跳躍、衝刺）找得到")
	# 走路要播跑步動作
	player.cs.reset()
	player.runner.interrupt()
	Input.action_press("move_forward")
	await _frames(12)
	_check(player.model.current == player.model.clip("Jog_Fwd_Loop") and player.model.anim.is_playing(), "移動時播放跑步動作（目前 %s）" % player.model.current)
	# 閃避：前傾衝刺，不翻滾，期間無敵
	player.dash_cd = 0.0
	Input.action_press("dash")
	await _frames(4)
	Input.action_release("dash")
	_check(player.dash_t > 0.0 and player.model.current == player.model.clip("Sprint_Loop") and player.model.rotation.x < -0.15 and not player.cs.hittable(), "閃避時身體前傾並無敵（動作 %s）" % player.model.current)
	Input.action_release("move_forward")
	await _frames(40)
	_check(player.model.current == player.model.idle and absf(player.model.rotation.x) < 0.05, "停下後回到待機、身體回正")
	Settings.values["hitstop"] = 0.0
	player.runner.setup(player, Game.char_id)
	player.cs.reset()
	player.yaw = 0.0
	player.rotation.y = 0.0
	var e = world.spawn_enemy("H01", player.global_position + Vector3(0, 0, -2.0), false)
	e.max_hp = 1.0e7
	e.hp = 1.0e7
	e.set_physics_process(false)
	await _frames(2)
	# 普攻：第一段打中，敵人進入受擊
	player.use("attack")
	_check(player.runner.busy() and player.runner.move.slot == "normal1", "左鍵出普攻第一段")
	await _frames(20)
	_check(e.hp < 1.0e7 and e.cs.state() == S.HIT, "普攻命中讓敵人受擊硬直")
	# 連段：預輸入接第二段
	player.use("attack")
	await _frames(30)
	_check(player.runner.combo >= 1, "連按接下一段普攻")
	await _frames(60)
	# 挑月：浮空
	e.cs.reset()
	e.set_physics_process(true)
	player.use("skill1")
	_check(player.runner.cd_left("skill1") > 0.0, "技能進入冷卻")
	var launched := false
	for i in 40:
		await get_tree().physics_frame
		if e.cs.state() == S.AIR and e.global_position.y > 0.5:
			launched = true
			break
	_check(launched and _face_points_up(e._visual.find_children("*", "Skeleton3D", true, false)[0], Vector3.BACK), "挑月浮空時，敵人頭部朝向天空")
	# 浮空追打
	var hp0: float = e.hp
	player.deal(e, 10.0, false, 1.0, Vector3.INF, {"hitstun_s": 0.2, "launch": 0})
	_check(e.hp < hp0 and e.cs.state() == S.AIR and e.velocity.y > 0.0, "浮空中追打會再彈起")
	var landed := false
	for i in 240:
		await get_tree().physics_frame
		if e.cs.base == S.NORMAL:
			landed = true
			break
	_check(landed and not e.cs.hittable(), "敵人落地後起身無敵")
	hp0 = e.hp
	player.deal(e, 10.0, false)
	_check(is_equal_approx(e.hp, hp0), "起身無敵期間打不到")
	e.queue_free()
	# 精英霸體：普通招式打不出硬直，破霸體才行
	var elite_id := ""
	for id in Data.enemies:
		if Data.enemies[id].rank == "elite":
			elite_id = id
			break
	var el = world.spawn_enemy(elite_id, player.global_position + Vector3(0, 0, -2.0), false)
	el.max_hp = 1.0e7
	el.hp = 1.0e7
	el.set_physics_process(false)
	player.deal(el, 10.0, false, 1.0, Vector3.INF, {"hitstun_s": 0.4})
	_check(el.cs.state() == S.ARMOR, "精英霸體吃招不硬直")
	player.deal(el, 10.0, false, 1.0, Vector3.INF, {"hitstun_s": 0.4, "break_armor": 1})
	_check(el.cs.state() == S.HIT, "破霸體的招式打出硬直")
	el.queue_free()
	# 玩家被打：硬直；範圍攻擊：浮空；落地起身無敵
	var keep_inv: float = player.invuln_t
	player.invuln_t = 0.0
	player.hp = Game.max_hp()
	player.hit_guard = 0.0
	player.take_damage(1.0, null, false, {"hitstun_s": 0.3})
	_check(player.cs.state() == S.HIT and not player.cs.can_act(), "玩家被打進入受擊")
	player.use("attack")
	_check(not player.runner.busy(), "受擊中不能出招")
	await _frames(30)
	_check(player.cs.can_act(), "硬直結束恢復操控")
	player.take_damage(1.0, null, false, {"hitstun_s": 0.3})
	_check(player.cs.can_act(), "受擊保護期間只受傷不硬直")
	player.take_damage(1.0, null, false, {"hitstun_s": 0.3, "launch": 1, "launch_h_m": 1.2})
	_check(player.cs.state() == S.AIR and player.velocity.y > 0.0, "玩家被範圍攻擊打浮空")
	player._animate(1.0 / 60.0)
	_check(_face_points_up(player.model.skeleton, Vector3.BACK), "玩家浮空時頭部朝向天空")
	var up := false
	for i in 240:
		await get_tree().physics_frame
		if player.cs.base == S.NORMAL:
			up = true
			break
	_check(up and not player.cs.hittable(), "玩家落地後起身無敵")
	# 閃避無敵
	player.cs.reset()
	player.cs.give_invincible(0.3)
	var hp1: float = player.hp
	player.take_damage(5.0, null, false, {"hitstun_s": 0.3})
	_check(is_equal_approx(player.hp, hp1), "無敵時不受傷")
	# 大招要怒氣
	player.cs.reset()
	player.runner.interrupt()
	player.runner.rage = 0.0
	player.use("ult")
	_check(not player.runner.busy(), "怒氣不足不能放大招")
	player.runner.rage = CombatState.cfg("rage_max")
	player.use("ult")
	_check(player.runner.busy() and player.runner.move.slot == "ult" and player.cs.state() == S.INVINCIBLE and player.runner.rage == 0.0, "怒氣滿放大招，全程無敵")
	player.runner.interrupt()
	player.cs.reset()
	_check(main.hud.skill_ui.size() == 8 and main.hud.skill_ui[0].name.text != "", "HUD 顯示七技能與大招")
	player.invuln_t = keep_inv
	player.hp = Game.max_hp()
	Settings.values["hitstop"] = 1.0


## 霸體外框：精英與首領平時有、小怪沒有；破霸體消失、死亡消失；玩家進霸體才有
func _check_armor_outline(world, player) -> void:
	var r: Dictionary = world.rooms[1]
	var base := Vector3(r.x0 + 6.0, 0.5, 0.0)
	var elite = world.spawn_enemy("H07", base, false)
	var minion = world.spawn_enemy("H01", base + Vector3(0, 0, 2.5), false)
	elite.max_hp = 1.0e7
	elite.hp = 1.0e7
	await _physics(2)
	_check(elite._body_mat.next_pass == ArmorOutline.with_mask(), "精英平時有霸體外框")
	_check(minion._body_mat.next_pass == null, "小怪沒有霸體外框")
	elite.cs.armor_broken_t = 2.0
	await _physics(2)
	_check(elite._body_mat.next_pass == null, "破霸體後外框消失")
	elite.cs.armor_broken_t = 0.0
	await _physics(2)
	_check(elite._body_mat.next_pass != null, "霸體恢復後外框回來")
	var mat: ShaderMaterial = ArmorOutline.passes()
	var n := 0
	while mat != null:
		n += 1
		mat = mat.next_pass
	_check(n == ArmorOutline.DIRS.size(), "外框由八個方向疊成（%d）" % n)
	elite.die()
	_check(elite._body_mat.next_pass == null, "死亡後外框消失")
	minion.queue_free()
	var was: float = player.cs.armor_t
	player.cs.armor_t = 1.0
	await _physics(1)
	_check(player.model.status_material.next_pass == ArmorOutline.passes(), "玩家霸體時有外框")
	player.cs.armor_t = 0.0
	await _physics(1)
	_check(player.model.status_material.next_pass == null, "玩家霸體結束外框消失")
	player.cs.armor_t = was
	await _physics(10)

