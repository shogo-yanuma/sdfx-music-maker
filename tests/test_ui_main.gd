extends TestBase
## メイン画面を組み立てて、チャンネルラックのマウス操作 → モデル → Undo の流れを確かめる。
## 実行: Godot --headless --path . -s res://tests/test_ui_main.gd
##
## 注意: autoload を参照するクラス（StepRow など）を型として書くと、このスクリプトのコンパイル時点では
## autoload がまだ無いためコンパイルに失敗する。UI のクラスは型を付けずに扱うこと。


func _run() -> void:
	TestUtil.isolate_settings()
	var main: Control = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	await process_frame

	var pm = root.get_node("ProjectMgr")
	var um = root.get_node("UndoMgr")
	var engine = root.get_node("AudioEngine")

	print("[step row] Clap の行で 2〜5 マス目をドラッグ入力 → 右ドラッグで削除 → Undo")
	var rows := main.find_children("*", "StepRow", true, false)
	_check(rows.size() == pm.project.channels.size(), "チャンネル数ぶんの行がある (%d)" % rows.size())
	var clap = null
	for r in rows:
		if r.channel.name == "Clap":
			clap = r
	var pat: PatternData = pm.current_pattern()
	var x := func(step: int) -> float: return clap._cell_x(step) + clap.CELL_W * 0.5
	var notes_before := pat.notes_for_channel(clap.channel.id).size()

	_mouse(clap, MOUSE_BUTTON_LEFT, true, x.call(1))
	for s in [2, 3, 4]:
		_motion(clap, x.call(s))
	_mouse(clap, MOUSE_BUTTON_LEFT, false, x.call(4))
	_check(pat.notes_for_channel(clap.channel.id).size() == notes_before + 4, "ドラッグで 4 マス入力")
	_check(pm.is_dirty(), "未保存になる")

	_mouse(clap, MOUSE_BUTTON_RIGHT, true, x.call(2))
	_motion(clap, x.call(3))
	_mouse(clap, MOUSE_BUTTON_RIGHT, false, x.call(3))
	_check(pat.notes_for_channel(clap.channel.id).size() == notes_before + 2, "右ドラッグで 2 マス削除")

	um.undo()
	_check(pat.notes_for_channel(clap.channel.id).size() == notes_before + 4, "Undo 1 回で削除の操作全体が戻る")
	um.undo()
	_check(pat.notes_for_channel(clap.channel.id).size() == notes_before, "Undo 2 回で入力前に戻る")
	_check(not pm.is_dirty(), "未保存フラグも消える")

	print("[transport] 再生・停止・モード切替")
	engine.play()
	_check(engine.is_playing(), "再生中")
	engine.set_play_mode(engine.PlayMode.SONG)
	_check(engine.play_mode == engine.PlayMode.SONG, "SONG モード")
	engine.stop()
	_check(not engine.is_playing(), "停止")

	print("[knob] 音量ノブのドラッグは 1 回の Undo")
	pm.new_project()
	await process_frame
	var rack = main.find_children("*", "ChannelRack", true, false)[0]
	var row0 = rack._rows.get_child(0)
	var ch0: ChannelData = row0.get_meta("channel")
	var knob = row0.get_node("Volume")
	var v0 := ch0.volume
	_press(knob, MOUSE_BUTTON_LEFT, true, Vector2(14, 14))
	for i in 5:
		var mm := InputEventMouseMotion.new()
		mm.relative = Vector2(0, 8) # 下へ = 小さく
		knob._gui_input(mm)
	_press(knob, MOUSE_BUTTON_LEFT, false, Vector2(14, 14))
	_check(ch0.volume < v0 - 0.1, "ドラッグで音量が下がる (%.2f → %.2f)" % [v0, ch0.volume])
	um.undo()
	_check(is_equal_approx(ch0.volume, v0) and not um.has_undo(), "Undo 1 回でドラッグ前に戻る")

	print("[drop] ブラウザからのドロップ")
	var tom_path := "res://samples/kit_basic/tom.wav"
	var data := {"type": "sample", "path": tom_path}
	var count: int = pm.project.channels.size()
	_check(rack._can_drop_data(Vector2.ZERO, data), "ラックはサンプルを受け付ける")
	_check(not rack._can_drop_data(Vector2.ZERO, {"type": "other"}), "サンプル以外は受け付けない")
	rack._drop_data(Vector2.ZERO, data)
	await process_frame
	_check(pm.project.channels.size() == count + 1 and pm.project.channels[-1].name == "tom", "空き場所へのドロップでチャンネル追加")
	_check(rack._rows.get_child_count() == count + 1, "行も増える")
	var snare: ChannelData = pm.project.channels[1]
	rack.replace_sample(snare, "res://samples/kit_basic/rim.wav")
	_check(snare.sample_path.ends_with("rim.wav"), "名前の上へのドロップでサンプル差し替え")
	_check(snare.name == "Snare", "名前を付け替えていたチャンネルは名前を変えない")
	var tom: ChannelData = pm.project.channels[-1]
	rack.replace_sample(tom, "res://samples/kit_basic/clap.wav")
	_check(tom.name == "clap", "サンプル名のままのチャンネルは名前も追従")

	print("[led] 右クリックでソロ")
	var led = rack._rows.get_child(2).get_node("Led")
	var ch2: ChannelData = rack._rows.get_child(2).get_meta("channel")
	var rmb := InputEventMouseButton.new()
	rmb.button_index = MOUSE_BUTTON_RIGHT
	rmb.pressed = true
	led.gui_input.emit(rmb)
	_check(ch2.solo, "ソロになる")

	print("[velocity] Alt+ホイール")
	var hat_row = rack._rows.get_child(3)
	var hat_steps = hat_row.find_children("*", "StepRow", true, false)[0]
	var hat: ChannelData = hat_row.get_meta("channel")
	var note: NoteData = pm.current_pattern().find_note(hat.id, 0)
	var vel := note.velocity
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.pressed = true
	wheel.alt_pressed = true
	wheel.position = Vector2(hat_steps.CELL_W * 0.5, 17)
	hat_steps._gui_input(wheel)
	hat_steps._gui_input(wheel)
	_check(is_equal_approx(note.velocity, vel - 0.1), "2 ノッチで 0.1 下がる")

	print("[scroll] ステップだけを横にスクロール（チャンネル名は残す）")
	var bars_before: int = pm.current_pattern().length_bars
	pm.set_pattern_length(pm.current_pattern(), 16)
	await process_frame
	await process_frame
	var hs: HScrollBar = rack._hscroll
	var name_x: float = hat_row.get_node("Name").global_position.x
	var step_x: float = hat_steps.global_position.x
	_check(hs.visible and hs.max_value > hs.page, "長いパターンでは横のスクロールバーが出る (%.0f > %.0f)" % [hs.max_value, hs.page])
	hs.value = 200.0
	_check(is_equal_approx(hat_row.get_node("Name").global_position.x, name_x) and is_equal_approx(hat_steps.global_position.x, step_x - 200.0),
		"チャンネル名はそのままで、ステップだけずれる")
	var other_steps = rack._rows.get_child(0).find_children("*", "StepRow", true, false)[0]
	_check(is_equal_approx(other_steps.position.x, -200.0), "全部の行が同じだけずれる")
	var sw := InputEventMouseButton.new()
	sw.button_index = MOUSE_BUTTON_WHEEL_DOWN
	sw.pressed = true
	sw.shift_pressed = true
	hat_row.get_node("Steps").gui_input.emit(sw)
	_check(hs.value > 200.0, "Shift+ホイールで横にスクロール")
	# 中ボタンのドラッグ: 左へ動かすと右側が見える
	var before_pan := hs.value
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_MIDDLE
	press.pressed = true
	press.position = rack._scroll.get_global_rect().get_center()
	press.global_position = press.position
	rack._input(press)
	var drag := InputEventMouseMotion.new()
	drag.relative = Vector2(-50, 0)
	drag.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	rack._input(drag)
	var release := press.duplicate()
	release.pressed = false
	rack._input(release)
	_check(rack._panning == false and is_equal_approx(hs.value, before_pan + 50.0), "中ボタンのドラッグで横に動く (%.0f → %.0f)" % [before_pan, hs.value])
	pm.set_pattern_length(pm.current_pattern(), bars_before)
	await process_frame
	await process_frame
	_check(hs.visible == (hs.max_value > hs.page + 0.5) and hat_steps.position.x >= -maxf(0.0, hs.max_value - hs.page) - 0.5,
		"短くすると、はみ出す分だけのスクロールになる（全部見えればバーを隠す）(%s %.0f/%.0f %.0f)" % [hs.visible, hs.max_value, hs.page, hat_steps.position.x])

	print("[browser] 同梱サンプルのフォルダは閉じておく")
	var browser = main.find_children("*", "SampleBrowser", true, false)[0]
	var builtin: TreeItem = browser._tree.get_root().get_first_child()
	var dirs := builtin.get_children().filter(func(c: TreeItem) -> bool: return c.get_child_count() > 0)
	_check(builtin.get_text(0) == "同梱サンプル" and not builtin.collapsed, "「同梱サンプル」は開いている")
	_check(not dirs.is_empty() and dirs.all(func(c: TreeItem) -> bool: return c.collapsed), "中のフォルダ（analog_kit など）は閉じている (%d)" % dirs.size())

	print("[recent] 最近使ったプロジェクトのメニュー")
	var missing := ProjectSettings.globalize_path("res://tests/out/does_not_exist.sfxproj")
	AppSettings.add_recent_project(missing)
	main._rebuild_recent_menu()
	_check(main._recent_menu.get_item_text(0).contains("does_not_exist.sfxproj"), "メニューに並ぶ")
	main.open_recent(missing)
	_check(not Array(AppSettings.recent_projects()).has(missing), "存在しないファイルは一覧から外れる")
	main._error_dialog.hide()

	print("[startup] 起動時に前回のプロジェクトを開く")
	var last := ProjectSettings.globalize_path("res://tests/out/startup_last.sfxproj")
	pm.project.bpm = 133.0
	pm.save_project(last)
	pm.new_project()
	_check(main.open_last_project() == last and is_equal_approx(pm.project.bpm, 133.0) and not pm.is_dirty(), "最後に保存したプロジェクトを開く")
	DirAccess.remove_absolute(last)
	pm.new_project()
	_check(main.open_last_project() == "" and pm.file_path.is_empty(), "ファイルが無くなっていたら新規のまま")
	var broken := ProjectSettings.globalize_path("res://tests/out/startup_broken.sfxproj")
	var bf := FileAccess.open(broken, FileAccess.WRITE)
	bf.store_string("{ broken")
	bf.close()
	AppSettings.add_recent_project(broken)
	_check(main.open_last_project() == "" and pm.file_path.is_empty() and pm.project.channels.size() > 0, "読めないファイルなら新規")
	DirAccess.remove_absolute(broken)

	print("[title] ウィンドウタイトル")
	pm.set_bpm(128.0)
	await process_frame
	_check(main.get_window().title.contains("*"), "変更後はタイトルに * が付く: %s" % main.get_window().title)
	_check(not AppInfo.version().is_empty() and main.get_window().title.ends_with("SDFX Music Maker " + AppInfo.version()), "タイトルにバージョンが出る")
	main._on_menu(main.MenuId.ABOUT)
	var about = main.about_dialog
	_check(about.visible and about.version_label.text.contains(AppInfo.version()), "ヘルプ → このアプリについて にバージョンが出る")
	var lic: String = about.license_text.text
	_check(lic.count("Xiph.org Foundation") >= 2 and lic.contains("shogo-yanuma") and lic.contains("Godot Engine contributors"), "ライブラリのライセンスが出る (%d 文字)" % lic.length())
	about.hide()


func _mouse(p_target: Control, p_button: MouseButton, p_pressed: bool, p_x: float) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = p_button
	ev.pressed = p_pressed
	ev.position = Vector2(p_x, 17.0)
	p_target._gui_input(ev)


func _press(p_target: Control, p_button: MouseButton, p_pressed: bool, p_pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = p_button
	ev.pressed = p_pressed
	ev.position = p_pos
	p_target._gui_input(ev)


func _motion(p_target: Control, p_x: float) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = Vector2(p_x, 17.0)
	p_target._gui_input(ev)
