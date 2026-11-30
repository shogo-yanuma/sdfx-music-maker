extends SceneTree
## ミキサー画面の操作 → モデル → Undo、エンジンへの反映（メーター）、保存と読み込みを確かめる。
## 実行: Godot --headless --path . -s res://tests/test_mixer.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

var _failed := 0
var pm
var um
var engine
var main: Control
var mixer
var rack


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


func _run() -> void:
	TestUtil.isolate_settings()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	engine = root.get_node("AudioEngine")
	await process_frame
	main._show_tab(2)
	mixer = main.find_children("*", "Mixer", true, false)[0]
	rack = mixer.effect_rack
	await process_frame
	await process_frame

	_test_default_routing()
	_test_fader()
	_test_mute_solo()
	_test_effects()
	_test_effect_copy_paste()
	_test_effect_knob()
	_test_channel_track_box()
	_test_route_free()
	await _test_meter_and_mute()
	_test_save_roundtrip()
	_test_old_file_gets_limiter()

	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _strip(i: int):
	return mixer.strips[i]


func _btn(target: Control, button: MouseButton, pressed: bool, pos: Vector2, double := false, ctrl := false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = pos
	ev.double_click = double
	ev.command_or_control_autoremap = ctrl
	target._gui_input(ev)


func _move(target: Control, pos: Vector2, rel := Vector2.ZERO) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.relative = rel
	target._gui_input(ev)


func _test_default_routing() -> void:
	print("[default] 新規プロジェクトの割り当て")
	var p: SongProject = pm.project
	_check(p.mixer_tracks.size() == 33, "ミキサートラック 33 本")
	_check(p.channels[0].mixer_track == 1 and p.mixer_track(1).name == "Kick", "Kick → インサート 1（名前を引き継ぐ）")
	_check(p.channels[5].mixer_track == 6 and p.mixer_track(6).name == "Piano", "Piano → インサート 6")
	_check(p.mixer_track(0).effects.size() == 1 and p.mixer_track(0).effects[0].type == "limiter", "マスターにリミッター")
	_check(mixer.strips.size() == 33, "ストリップ 33 本")


func _test_fader() -> void:
	print("[fader] フェーダーのドラッグ → 1 回の Undo")
	var s = _strip(2)
	var fr: Rect2 = s._fader_rect()
	var hy: float = fr.end.y - fr.size.y * _strip(0).gain_to_pos(1.0)
	var start := Vector2(fr.get_center().x, hy)
	_btn(s, MOUSE_BUTTON_LEFT, true, start)
	_move(s, start + Vector2(0, 20))
	_move(s, start + Vector2(0, 40))
	var v: float = pm.project.mixer_track(2).volume
	_check(v < 0.7 and v > 0.05, "ドラッグ中に音量が下がる (%.3f)" % v)
	var ver: int = um.get_version()
	_btn(s, MOUSE_BUTTON_LEFT, false, start + Vector2(0, 40))
	_check(um.get_version() == ver + 1, "離すと Undo 1 回分")
	_check(pm.selected_mixer_track == 2, "クリックしたトラックが選択される")
	um.undo()
	_check(pm.project.mixer_track(2).volume == 1.0, "Undo で 0dB に戻る")
	um.redo()
	_btn(s, MOUSE_BUTTON_LEFT, true, start + Vector2(0, 40), true)
	_check(pm.project.mixer_track(2).volume == 1.0, "ダブルクリックで 0dB")
	_check(_strip(0).gain_to_text(1.0) == "+0.0 dB" and _strip(0).gain_to_text(0.0) == "-inf dB", "dB 表示")
	_check(absf(_strip(0).pos_to_gain(_strip(0).gain_to_pos(0.37)) - 0.37) < 1e-5, "位置 ⇔ 音量の往復")


func _test_mute_solo() -> void:
	print("[mute / solo]")
	var s = _strip(3)
	var led: Rect2 = s._led_rect()
	_btn(s, MOUSE_BUTTON_LEFT, true, led.get_center())
	_check(pm.project.mixer_track(3).muted, "LED クリックでミュート")
	_btn(s, MOUSE_BUTTON_RIGHT, true, led.get_center())
	_check(pm.project.mixer_track(3).solo, "LED 右クリックでソロ")
	um.undo()
	um.undo()
	_check(not pm.project.mixer_track(3).muted and not pm.project.mixer_track(3).solo, "Undo で元に戻る")


func _test_effects() -> void:
	print("[effects] 追加・移動・無効化・削除 → Undo")
	pm.select_mixer_track(4)
	var t: MixerTrackData = pm.project.mixer_track(4)
	var rev: EffectData = pm.add_effect(4, "reverb")
	var flt: EffectData = pm.add_effect(4, "filter")
	_check(t.effects == [rev, flt], "末尾に追加される")
	_check(rev.params.has("wet") and is_equal_approx(rev.params.wet, 0.25), "既定のパラメータが入る")
	_check(rack._widgets.has(rev.id) and rack._widgets.has(flt.id), "エフェクトラックにスロットが出る")
	pm.move_effect(4, flt, -1)
	_check(t.effects == [flt, rev], "上へ移動")
	pm.set_effect_enabled(rev, false)
	_check(not rev.enabled and not (rack._widgets[rev.id]["_enabled"] as CheckBox).button_pressed, "無効化がチェックボックスに反映")
	pm.remove_effect(4, flt)
	_check(t.effects == [rev], "削除")
	um.undo()
	_check(t.effects == [flt, rev] and t.effects[0].id == flt.id, "Undo で同じエフェクト（同じ id）が戻る")
	um.undo()
	um.undo()
	um.undo()
	um.undo()
	_check(t.effects.is_empty(), "全部 Undo すると空")
	for i in pm.MAX_EFFECTS:
		pm.add_effect(4, "eq")
	_check(pm.add_effect(4, "eq") == null and rack._add.disabled, "8 個で満杯")
	for i in pm.MAX_EFFECTS:
		um.undo()



func _test_effect_copy_paste() -> void:
	print("[copy/paste] エフェクトのコピーと貼り付け")
	pm.select_mixer_track(4)
	var src: MixerTrackData = pm.project.mixer_track(4)
	var dst: MixerTrackData = pm.project.mixer_track(5)
	var rev: EffectData = pm.add_effect(4, "reverb")
	var cho: EffectData = pm.add_effect(4, "chorus")
	pm.set_effect_param(rev, "wet", 0.6)
	pm.set_effect_enabled(cho, false)
	_check(rack._paste.disabled or not pm.effect_clipboard.is_empty(), "コピー前の貼り付けボタン")
	# 1 つだけ（⧉）
	var slot: Control = rack._list.get_child(0)
	var copy_btn: Button = slot.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text == "⧉")[0]
	copy_btn.pressed.emit()
	_check(pm.effect_clipboard.size() == 1 and pm.effect_clipboard[0].type == "reverb", "⧉ でそのエフェクトをコピー")
	_check(rack._paste.text.contains("リバーブ") and not rack._paste.disabled, "貼り付けボタンに中身が出る (%s)" % rack._paste.text)
	pm.select_mixer_track(5)
	var dst_before := dst.effects.size()
	rack._paste.pressed.emit()
	_check(dst.effects.size() == dst_before + 1, "別のトラックに貼れる")
	var pasted: EffectData = dst.effects[dst.effects.size() - 1]
	_check(pasted.type == "reverb" and is_equal_approx(pasted.params.wet, 0.6) and pasted.id != rev.id, "設定ごと・新しい id で貼られる")
	_check(rack._widgets.has(pasted.id), "貼ったエフェクトがラックに出る")
	pm.set_effect_param(pasted, "wet", 0.1)
	_check(is_equal_approx(rev.params.wet, 0.6), "貼ったものを変えても元は変わらない")
	um.undo()
	um.undo()
	_check(dst.effects.size() == dst_before, "貼り付けは 1 回の Undo")
	# すべて（ボタンとミキサーのメニュー）
	pm.select_mixer_track(4)
	rack._copy_all.pressed.emit()
	_check(pm.effect_clipboard.size() == 2, "すべてコピー（2 個）")
	pm.set_effect_param(rev, "wet", 0.9)
	_check(is_equal_approx(pm.effect_clipboard[0].params.wet, 0.6), "コピーした後で元を変えても、コピーは変わらない")
	mixer._open_menu(5)
	mixer._menu.hide()
	mixer._on_menu(mixer.StripMenu.PASTE_EFFECTS)
	var types := dst.effects.slice(dst_before).map(func(e: EffectData) -> String: return e.type)
	_check(types == ["reverb", "chorus"], "メニューの「エフェクトを貼り付け」で並び順のまま (%s)" % [types])
	_check(not dst.effects[dst.effects.size() - 1].enabled, "無効のものは無効のまま")
	_check(pm.selected_mixer_track == 5, "貼ったトラックを選ぶ")
	_check(um.undo().begins_with("エフェクトの貼り付け") and dst.effects.size() == dst_before, "まとめて 1 回の Undo")
	# 入りきらない分は貼らない
	for k in pm.MAX_EFFECTS - dst.effects.size() - 1:
		pm.add_effect(5, "eq")
	var added: Array = pm.paste_effects(5)
	_check(added.size() == 1 and dst.effects.size() == pm.MAX_EFFECTS, "空きが 1 つなら 1 つだけ貼る")
	while dst.effects.size() > dst_before:
		um.undo()
	while src.effects.size() > 0:
		um.undo()

func _test_effect_knob() -> void:
	print("[knob] エフェクトのつまみ → プレビュー → 1 回の Undo")
	pm.select_mixer_track(5)
	var e: EffectData = pm.add_effect(5, "filter")
	var k: Knob = rack._widgets[e.id]["cutoff"].get_knob()
	_check(k != null, "周波数はつまみ")
	_check(rack._widgets[e.id]["mode"].get_option() != null, "種類は選択式")
	var before: float = e.params.cutoff
	var ver: int = um.get_version()
	_btn(k, MOUSE_BUTTON_LEFT, true, Vector2(10, 10))
	_move(k, Vector2(10, 40), Vector2(0, 30))
	_check(e.params.cutoff < before and um.get_version() == ver, "ドラッグ中は値だけ変わる (%.0f Hz)" % e.params.cutoff)
	_check(rack._widgets[e.id]["cutoff"].value_text().ends_with("Hz"), "値の表示 (%s)" % rack._widgets[e.id]["cutoff"].value_text())
	_btn(k, MOUSE_BUTTON_LEFT, false, Vector2(10, 40))
	_check(um.get_version() == ver + 1, "離すと Undo 1 回分")
	um.undo()
	_check(is_equal_approx(e.params.cutoff, before), "Undo で元の周波数")
	_check(is_equal_approx(rack._widgets[e.id]["cutoff"].get_knob().value, EffectCatalog.value_to_norm(EffectCatalog.param_info("filter", "cutoff"), before)), "つまみも戻る")
	rack._widgets[e.id]["mode"].get_option().item_selected.emit(1)
	_check(e.params.mode == 1.0, "選択式でハイパスに")
	_check(EffectCatalog.format_value(EffectCatalog.param_info("filter", "mode"), 1.0) == "ハイパス", "選択式の表示")
	_check(EffectCatalog.format_value(EffectCatalog.param_info("compressor", "sidechain"), 1.0) == "1", "サイドチェインの表示")


func _test_channel_track_box() -> void:
	print("[track box] チャンネルラックのトラック番号")
	var ch: ChannelData = pm.project.channels[1] # Snare → 2
	var box = null
	for b in main.find_children("Track", "", true, false):
		if b.get("channel") == ch:
			box = b
	_check(box != null, "行にトラック番号がある")
	if box == null:
		return
	_btn(box, MOUSE_BUTTON_LEFT, true, Vector2(15, 17))
	_move(box, Vector2(15, 17 - 8 * 8))
	_check(ch.mixer_track == 2, "ドラッグ中はまだ確定しない")
	_btn(box, MOUSE_BUTTON_LEFT, false, Vector2(15, 17 - 8 * 8))
	_check(ch.mixer_track == 10, "8 段上げて 10 へ (%d)" % ch.mixer_track)
	_check(pm.project.mixer_track(10).name == "Snare", "空きトラックはチャンネル名を引き継ぐ")
	_check(pm.selected_mixer_track == 10, "ミキサーでそのトラックを選択")
	um.undo()
	_check(ch.mixer_track == 2 and pm.project.mixer_track(10).has_default_name(10), "Undo で戻り、名前も既定に")
	_btn(box, MOUSE_BUTTON_LEFT, true, Vector2(15, 17))
	_btn(box, MOUSE_BUTTON_LEFT, false, Vector2(15, 17))
	var m: PopupMenu = box.menu
	_check(m != null and m.visible, "クリックでトラックの一覧が出る")
	if m:
		_check(m.get_item_text(m.get_item_index(6)).contains("Piano"), "一覧に名前が出る (%s)" % m.get_item_text(m.get_item_index(6)))
		_check(m.is_item_checked(m.get_item_index(2)) and not m.is_item_checked(m.get_item_index(6)), "今の送り先にチェック")
		m.id_pressed.emit(6)
		m.hide()
	_check(ch.mixer_track == 6 and pm.project.mixer_track(6).name == "Piano", "一覧で選ぶと送り先が変わる（使用中のトラック名はそのまま）")
	_check(pm.selected_mixer_track == 6, "ミキサーでもそのトラックを選択")
	um.undo()
	_check(ch.mixer_track == 2, "Undo で戻る")
	_btn(box, MOUSE_BUTTON_WHEEL_DOWN, true, Vector2(15, 17))
	_check(ch.mixer_track == 1 and pm.project.mixer_track(1).name == "Kick", "ホイールで 1 へ。使用中のトラックは名前を変えない")
	um.undo()


func _test_route_free() -> void:
	print("[route] 空いているトラックへ (Ctrl+L)")
	var ch: ChannelData = pm.add_channel("Lead", "res://samples/vcsl/instruments/fm_piano.wav")
	_check(ch.mixer_track == 0, "追加したチャンネルはマスター行き")
	var i: int = pm.route_channel_to_free_track(ch)
	_check(i == 7 and ch.mixer_track == 7 and pm.project.mixer_track(7).name == "Lead", "空いている 7 へ送り、名前を引き継ぐ (%d)" % i)
	um.undo()
	um.undo()


func _test_meter_and_mute() -> void:
	print("[meter] 再生してメーターが振れる / ミュートで止まる")
	main._show_tab(0) # ミキサーが見えているとストリップがピークを先に読んでしまう
	await process_frame
	var p: SongProject = pm.project
	engine.play()
	var got := false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000 and not got:
		await create_timer(0.05).timeout
		got = engine.take_track_peak(1).x > 0.01
	_check(got, "キック（インサート 1）のメーターが振れる")
	pm.set_mixer_muted(1, true)
	await create_timer(0.2).timeout
	engine.take_track_peak(1)
	var max_pk := 0.0
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1200:
		await create_timer(0.05).timeout
		max_pk = maxf(max_pk, engine.take_track_peak(1).x)
	_check(max_pk == 0.0, "ミュートするとメーターが 0 (%.4f)" % max_pk)
	um.undo()
	engine.stop()
	_check(not p.mixer_track(1).muted, "Undo でミュート解除")


func _test_save_roundtrip() -> void:
	print("[save] ミキサーの保存と読み込み")
	pm.update_mixer_track(3, {"volume": 0.5, "pan": -0.25}, "テスト")
	pm.rename_mixer_track(3, "Clap Bus")
	var e: EffectData = pm.add_effect(3, "delay")
	pm.set_effect_param(e, "feedback", 0.6)
	pm.set_effect_enabled(e, false)
	var path := "res://tests/out/mixer_test.sfxproj"
	_check(pm.save_project(path) == OK, "保存")
	var err := []
	var q := SongProject.load_from_file(path, err)
	_check(q != null, "読み込み %s" % str(err))
	if q == null:
		return
	var t := q.mixer_track(3)
	_check(t.name == "Clap Bus" and is_equal_approx(t.volume, 0.5) and is_equal_approx(t.pan, -0.25), "名前・音量・パン")
	_check(t.effects.size() == 1 and t.effects[0].id == e.id and t.effects[0].type == "delay", "エフェクトの種類と id")
	_check(is_equal_approx(t.effects[0].params.feedback, 0.6) and not t.effects[0].enabled, "パラメータと無効状態")
	_check(q.mixer_track(0).effects.size() == 1, "マスターのリミッター")
	_check(q.channels[0].mixer_track == 1, "チャンネルの割り当て")
	_check(q.mixer_track(20).is_default(20), "触っていないトラックは既定のまま")


func _test_old_file_gets_limiter() -> void:
	print("[compat] ミキサーより前のファイル")
	var d := SongProject.create_default().to_dict()
	d.erase("mixer")
	var q := SongProject.from_dict(d)
	_check(q.mixer_track(0).effects.size() == 1 and q.mixer_track(0).effects[0].type == "limiter", "マスターにリミッターが入る")
	var d2 := SongProject.create_default().to_dict()
	for md in d2.mixer:
		if md.index == 0:
			md.effects = []
	_check(SongProject.from_dict(d2).mixer_track(0).effects.is_empty(), "新しいファイルでリミッターを外していれば、外したまま")
