extends SceneTree
## 鍵盤での演奏と録音（LiveInput）: PC キーボード・MIDI の発音、録音したノート、Undo、ショートカットとの両立。
## 実行: Godot --headless --path . -s res://tests/test_live_input.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

var _failed := 0
var pm
var um
var engine
var live
var main: Control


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
	live = root.get_node("LiveInput")
	await process_frame
	await process_frame

	await _test_pc_keyboard()
	_test_midi()
	_test_velocity_curve()
	await _test_record()
	await _test_count_in()
	_test_transport_ui()

	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _key(code: Key, pressed: bool, ctrl := false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	ev.command_or_control_autoremap = ctrl
	live._unhandled_key_input(ev)


func _midi(pitch: int, velocity: int, off := false) -> void:
	var ev := InputEventMIDI.new()
	ev.message = MIDI_MESSAGE_NOTE_OFF if off else MIDI_MESSAGE_NOTE_ON
	ev.pitch = pitch
	ev.velocity = velocity
	live._input(ev)


func _wait_until(p_cond: Callable, p_timeout := 3.0) -> void:
	var t := 0.0
	while not p_cond.call() and t < p_timeout:
		await create_timer(0.05).timeout
		t += 0.05


func _piano() -> ChannelData:
	for c in pm.project.channels:
		if c.name == "Piano":
			return c
	return pm.project.channels[0]


func _test_pc_keyboard() -> void:
	print("[pc] PC のキーボードで演奏")
	pm.select_channel(_piano().id)
	live.set_pc_keyboard(false)
	_key(KEY_Z, true)
	_check(live.held_count() == 0, "オフの間は鳴らない")
	live.set_pc_keyboard(true)
	live.set_octave(3)
	var keys := []
	live.live_note.connect(func(k: int, on: bool) -> void:
		if on:
			keys.append(k))
	_key(KEY_Z, true)
	_key(KEY_Q, true)
	_key(KEY_S, true)
	_check(live.held_count() == 3 and keys == [48, 60, 49], "Z=C3・Q=C4・S=C#3 (%s)" % [keys])
	await _wait_until(func() -> bool: return engine.stream.get_active_voice_count() >= 3)
	_check(engine.stream.get_active_voice_count() >= 3, "エンジンで鳴っている (%d 声)" % engine.stream.get_active_voice_count())
	_key(KEY_Z, false)
	_key(KEY_Q, false)
	_key(KEY_S, false)
	_check(live.held_count() == 0, "離すと止まる")
	await _wait_until(func() -> bool: return engine.stream.get_active_voice_count() == 0)
	_check(engine.stream.get_active_voice_count() == 0, "エンジンの声も消える")
	_key(KEY_Z, true, true)
	_check(live.held_count() == 0, "Ctrl+Z は鍵盤にしない（元に戻すのまま）")
	live.set_octave(5)
	keys.clear()
	_key(KEY_Z, true)
	_key(KEY_Z, false)
	_check(keys == [72], "オクターブを上げると Z=C5")
	live.set_octave(3)
	live.set_pc_keyboard(false)


func _test_midi() -> void:
	print("[midi] MIDI キーボード")
	_midi(64, 100)
	_check(live.held_count() == 1, "ノートオンで鳴る")
	_midi(64, 0)
	_check(live.held_count() == 0, "ベロシティ 0 のノートオンは離す")
	_midi(65, 100)
	_midi(65, 0, true)
	_check(live.held_count() == 0, "ノートオフで離す")



func _test_velocity_curve() -> void:
	print("[velocity] MIDI キーボードの強さの感じ方")
	live.set_velocity_curve(0)
	_check(is_equal_approx(live.apply_velocity_curve(0.25), 0.25), "そのまま")
	live.set_velocity_curve(1)
	_check(is_equal_approx(live.apply_velocity_curve(0.25), 0.5) and live.apply_velocity_curve(1.0) == 1.0, "強め（0.25 → 0.5）")
	live.set_velocity_curve(2)
	_check(absf(live.apply_velocity_curve(55.0 / 127.0) - 0.81) < 0.02 and live.apply_velocity_curve(90.0 / 127.0) > 0.9, "とても強め（55 → 約 0.81）")
	live.set_velocity_curve(3)
	_check(live.apply_velocity_curve(0.1) == 1.0, "いつも最大")
	_midi(60, 40)
	_check(live.last_midi_velocity == 40 and is_equal_approx(live._held["midi:60"].velocity, 1.0), "受けた強さを覚え、感じ方を当てて鳴らす")
	_midi(60, 0)
	var bar = main.find_children("*", "TransportBar", true, false)[0]
	bar._rebuild_input_menu()
	var pm_menu: PopupMenu = bar.input_menu.get_popup()
	var found := false
	for k in pm_menu.item_count:
		if pm_menu.is_item_separator(k) and pm_menu.get_item_text(k).contains("40 / 127"):
			found = true
	_check(found, "入力メニューに最後に弾いた強さが出る")
	bar._on_input_menu(bar.InputMenu.CURVE_BASE + 0)
	_check(live.velocity_curve == 0, "入力メニューで「そのまま」に戻す")

func _test_record() -> void:
	print("[rec] 録音")
	var pat: PatternData = pm.current_pattern()
	var ch := _piano()
	var before := pat.notes.size()
	# 録音オフ・停止中は書き込まない
	_midi(70, 100)
	_midi(70, 0)
	live.set_recording(true)
	live.set_count_in(false)
	_midi(70, 100)
	_midi(70, 0)
	_check(pat.notes.size() == before, "停止中・録音オフでは書き込まない")

	engine.set_play_mode(engine.PlayMode.PATTERN)
	engine.play()
	await _wait_until(func() -> bool: return engine.get_display_tick() > 10.0)
	_midi(72, 127)
	await create_timer(0.3).timeout
	_midi(72, 0)
	_check(pat.notes.size() == before + 1, "離したときにノートが書き込まれる")
	var n: NoteData = pat.notes[pat.notes.size() - 1]
	var step: int = pm.project.ticks_per_step()
	_check(n.channel_id == ch.id and n.key == 72 and absf(n.velocity - 1.0) < 0.01, "選択中のチャンネル・音・ベロシティ")
	_check(n.tick % step == 0 and n.length % step == 0 and n.length >= step, "16 分音符に合わせる (tick %d, 長さ %d)" % [n.tick, n.length])
	_check(n.tick < pat.length_ticks(pm.project), "パターンの中に収まる")
	_midi(74, 100)
	await create_timer(0.1).timeout
	_midi(74, 0)
	engine.stop()
	_check(pat.notes.size() == before + 2, "2 つ目も書き込まれる")
	_check(um.undo() == "録音（2 ノート）", "停止で 1 回の Undo にまとまる")
	_check(pat.notes.size() == before, "Undo で録音したノートが消える")
	um.redo()
	_check(pat.notes.size() == before + 2, "Redo で戻る")
	um.undo()

	# SONG では書き込まない
	engine.set_play_mode(engine.PlayMode.SONG)
	engine.play()
	await create_timer(0.1).timeout
	_midi(72, 100)
	_midi(72, 0)
	engine.stop()
	_check(pat.notes.size() == before, "SONG の再生中は書き込まない")
	engine.set_play_mode(engine.PlayMode.PATTERN)
	live.set_recording(false)



func _test_count_in() -> void:
	print("[count-in] 録音の前の 1 小節カウントとメトロノーム")
	var bar = main.find_children("*", "TransportBar", true, false)[0]
	var pat: PatternData = pm.current_pattern()
	var before := pat.notes.size()
	live.set_count_in(true)
	live.set_recording(true)
	engine.set_play_mode(engine.PlayMode.PATTERN)
	engine.play()
	await _wait_until(func() -> bool: return engine.count_in_beats_left() > 0, 1.0)
	_check(engine.count_in_beats_left() > 0, "カウントイン中 (残り %d 拍)" % engine.count_in_beats_left())
	await process_frame
	_check(bar._position.text.begins_with("カウント"), "位置の表示がカウントになる (%s)" % bar._position.text)
	_check(engine.get_display_tick() == 0.0, "カウントイン中の再生位置は 0")
	# カウント中に弾いた音は先頭に入る
	_midi(67, 100)
	await create_timer(0.1).timeout
	_midi(67, 0)
	_check(pat.notes.size() == before + 1 and pat.notes[pat.notes.size() - 1].tick == 0, "カウント中に弾いた音は先頭に入る")
	var bar_sec: float = 60.0 / pm.project.bpm * pm.project.beats_per_bar
	await _wait_until(func() -> bool: return engine.count_in_beats_left() == 0 and engine.get_display_tick() > 10.0, bar_sec + 2.0)
	_check(engine.count_in_beats_left() == 0 and engine.get_display_tick() > 10.0, "1 小節後に曲が始まる (%.0f)" % engine.get_display_tick())
	engine.stop()
	um.undo()
	_check(pat.notes.size() == before, "Undo")

	# 録音オフならカウントしない
	live.set_recording(false)
	engine.play()
	await create_timer(0.2).timeout
	_check(engine.count_in_beats_left() == 0, "録音オフならカウントしない")
	engine.stop()

	# メトロノームのボタン
	bar._metronome.button_pressed = true
	_check(engine.metronome and engine.stream.get_metronome(), "♩ でメトロノームがオン")
	bar._metronome.button_pressed = false
	_check(not engine.metronome and not engine.stream.get_metronome(), "もう一度でオフ")
	bar._rebuild_input_menu()
	bar._on_input_menu(bar.InputMenu.COUNT_IN)
	_check(not live.count_in, "入力メニューでカウントインをオフ")
	bar._on_input_menu(bar.InputMenu.COUNT_IN)

func _test_transport_ui() -> void:
	print("[ui] トランスポートの ● と入力メニュー")
	var bar = main.find_children("*", "TransportBar", true, false)[0]
	bar._rec_button.button_pressed = true
	_check(live.recording, "● を押すと録音オン")
	bar._rec_button.button_pressed = false
	_check(not live.recording, "もう一度でオフ")
	bar._rebuild_input_menu()
	bar._on_input_menu(bar.InputMenu.PC_KEYBOARD)
	_check(live.pc_keyboard and bar.input_menu.text.contains("⌨"), "メニューで PC キーボードをオン（表示: %s）" % bar.input_menu.text)
	bar._on_input_menu(bar.InputMenu.OCTAVE_UP)
	_check(live.octave == 4, "オクターブを上げる")
	bar._on_input_menu(bar.InputMenu.OCTAVE_DOWN)
	bar._on_input_menu(bar.InputMenu.PC_KEYBOARD)
	_check(not live.pc_keyboard and live.octave == 3, "オフに戻す")
