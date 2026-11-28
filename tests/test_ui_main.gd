extends SceneTree
## メイン画面を組み立てて、チャンネルラックのマウス操作 → モデル → Undo の流れを確かめる。
## 実行: Godot --headless --path . -s res://tests/test_ui_main.gd
##
## 注意: autoload を参照するクラス（StepRow など）を型として書くと、このスクリプトのコンパイル時点では
## autoload がまだ無いためコンパイルに失敗する。UI のクラスは型を付けずに扱うこと。

var _failed := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


func _run() -> void:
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

	print("[title] ウィンドウタイトル")
	pm.set_bpm(128.0)
	await process_frame
	_check(main.get_window().title.contains("*"), "変更後はタイトルに * が付く: %s" % main.get_window().title)

	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _mouse(p_target: Control, p_button: MouseButton, p_pressed: bool, p_x: float) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = p_button
	ev.pressed = p_pressed
	ev.position = Vector2(p_x, 17.0)
	p_target._gui_input(ev)


func _motion(p_target: Control, p_x: float) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = Vector2(p_x, 17.0)
	p_target._gui_input(ev)
