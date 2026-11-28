extends SceneTree
## シンセのチャンネル: 追加・編集画面のつまみ → Undo、プリセット、保存と読み込み、再生（メーター）を確かめる。
## 実行: Godot --headless --path . -s res://tests/test_synth.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

var _failed := 0
var pm
var um
var engine
var main: Control
var editor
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
	editor = main.find_children("*", "SynthEditor", true, false)[0]
	rack = main.find_children("*", "ChannelRack", true, false)[0]

	_test_empty_state()
	var ch := _test_add_from_rack()
	_test_knob(ch)
	_test_option(ch)
	_test_preset(ch)
	await _test_playback(ch)
	_test_save_roundtrip(ch)
	_test_replace_with_sample(ch)
	_test_undo_add()

	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _btn(target: Control, pressed: bool, pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	ev.position = pos
	target._gui_input(ev)


func _move(target: Control, pos: Vector2, rel: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.relative = rel
	target._gui_input(ev)


func _test_empty_state() -> void:
	print("[empty] サンプラーを選んでいるとき")
	_check(editor._empty.visible and not editor._body.visible, "シンセでなければ案内を出す")


func _test_add_from_rack() -> ChannelData:
	print("[add] チャンネルラックの「＋ チャンネルを追加」→ シンセ")
	var before: int = pm.project.channels.size()
	var add: MenuButton = rack.find_child("AddChannel", true, false)
	var pop := add.get_popup()
	var idx := -1
	for i in pop.item_count:
		if pop.get_item_text(i) == "シンセ: Supersaw Lead":
			idx = i
	_check(idx >= 0, "メニューにプリセットが並ぶ")
	pop.id_pressed.emit(pop.get_item_id(idx))
	var ch: ChannelData = pm.project.channels[-1]
	_check(pm.project.channels.size() == before + 1 and ch.is_synth() and ch.name == "Supersaw Lead", "シンセのチャンネルが増える")
	_check(int(ch.synth.osc1_unison) == 7 and ch.synth.size() == SynthCatalog.params().size(), "プリセットの値が入る")
	_check(pm.selected_channel_id == ch.id, "追加したチャンネルが選択される")
	_check(main._bottom_tabs.current_tab == main.TAB_SYNTH, "シンセのタブが開く")
	_check(ch.mixer_track == 7 and pm.project.mixer_track(7).name == "Supersaw Lead", "空いているインサートへ送る")
	_check(editor._body.visible and editor._controls.size() == SynthCatalog.params().size(), "編集画面につまみが全部並ぶ (%d)" % editor._controls.size())
	return ch


func _test_knob(ch: ChannelData) -> void:
	print("[knob] つまみのドラッグ → 1 回の Undo")
	var pc = editor._controls["cutoff"]
	var k: Knob = pc.get_knob()
	var before: float = ch.synth.cutoff
	var dict_before: Dictionary = ch.synth
	var ver: int = um.get_version()
	_btn(k, true, Vector2(10, 10))
	_move(k, Vector2(10, 50), Vector2(0, 40))
	_check(ch.synth.cutoff < before and um.get_version() == ver, "ドラッグ中は値だけ変わる (%.0f Hz)" % ch.synth.cutoff)
	_btn(k, false, Vector2(10, 50))
	_check(um.get_version() == ver + 1, "離すと Undo 1 回分")
	var after: float = ch.synth.cutoff
	um.undo()
	_check(is_equal_approx(ch.synth.cutoff, before), "Undo で元の周波数 (%.0f)" % ch.synth.cutoff)
	_check(is_equal_approx(k.value, EffectCatalog.value_to_norm(SynthCatalog.param_info("cutoff"), before)), "つまみも戻る")
	um.redo()
	_check(is_equal_approx(ch.synth.cutoff, after), "Redo")
	_check(dict_before.cutoff == before, "Undo 用の古い辞書は書き換わらない")
	um.undo()


func _test_option(ch: ChannelData) -> void:
	print("[option] 選択式（波形）")
	var ob: OptionButton = editor._controls["osc1_wave"].get_option()
	_check(ob != null, "波形は選択式")
	ob.item_selected.emit(3)
	_check(ch.synth.osc1_wave == 3.0, "サイン波に")
	um.undo()
	_check(ch.synth.osc1_wave == 0.0, "Undo でノコギリ波に")


func _test_preset(ch: ChannelData) -> void:
	print("[preset]")
	pm.apply_synth_preset(ch, "Wobble Bass")
	_check(ch.synth.mono == 1.0 and ch.synth.lfo_cutoff == 4.0 and ch.synth.osc1_unison == 1.0, "Wobble Bass の値")
	_check(is_equal_approx(editor._controls["lfo_cutoff"].get_knob().value, EffectCatalog.value_to_norm(SynthCatalog.param_info("lfo_cutoff"), 4.0)), "画面に反映")
	um.undo()
	_check(ch.synth.osc1_unison == 7.0, "Undo で元の音色")
	for n in SynthCatalog.preset_names():
		for k in SynthCatalog.PRESETS[n]:
			if SynthCatalog.param_info(k).is_empty():
				_check(false, "プリセット %s の %s はカタログに無い" % [n, k])


func _test_playback(ch: ChannelData) -> void:
	print("[play] パターンに置いて再生するとインサートのメーターが振れる")
	var pat: PatternData = pm.current_pattern()
	var n := NoteData.create(ch.id, 0, pm.project.ppq * 2, 60)
	var added: Array[NoteData] = [n]
	pm.edit_notes("テスト", pat, added, [] as Array[NoteData])
	main._show_tab(0)
	engine.play()
	var got := false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000 and not got:
		await create_timer(0.05).timeout
		got = engine.take_track_peak(ch.mixer_track).x > 0.01
	engine.stop()
	_check(got, "シンセ（インサート %d）のメーターが振れる" % ch.mixer_track)
	um.undo()


func _test_save_roundtrip(ch: ChannelData) -> void:
	print("[save]")
	pm.set_synth_param(ch, "resonance", 0.42)
	var path := "res://tests/out/synth_test.sfxproj"
	_check(pm.save_project(path) == OK, "保存")
	var q := SongProject.load_from_file(path)
	var c := q.find_channel(ch.id)
	_check(c != null and c.is_synth(), "シンセとして読める")
	if c:
		_check(is_equal_approx(c.synth.resonance, 0.42) and c.synth.osc1_unison == 7.0, "パラメータ")
		_check(c.synth.size() == SynthCatalog.params().size(), "全パラメータがそろう")
	var d := {"id": 99, "type": "synth", "synth": {"cutoff": 500.0, "unknown_param": 1.0}}
	var c2 := ChannelData.from_dict(d, "")
	_check(c2.synth.cutoff == 500.0 and not c2.synth.has("unknown_param") and c2.synth.has("volume"), "知らない値は捨て、無い値は既定値")


func _test_replace_with_sample(ch: ChannelData) -> void:
	print("[replace] シンセに WAV を落とすとサンプラーになる")
	rack.replace_sample(ch, "res://samples/kit_basic/kick.wav")
	_check(not ch.is_synth() and ch.sample_path.ends_with("kick.wav"), "サンプラーに変わる")
	_check(editor._empty.visible, "シンセの画面は案内に切り替わる")
	um.undo()
	_check(ch.is_synth() and editor._body.visible, "Undo でシンセに戻る")


func _test_undo_add() -> void:
	print("[undo add]")
	var before: int = pm.project.channels.size()
	var ch: ChannelData = pm.add_synth_channel("Bass", "Sub Bass")
	var track := ch.mixer_track
	_check(track > 0 and pm.project.mixer_track(track).name == "Bass", "インサートの名前を引き継ぐ")
	um.undo()
	_check(pm.project.channels.size() == before and pm.project.mixer_track(track).has_default_name(track), "Undo でチャンネルもトラック名も戻る")
