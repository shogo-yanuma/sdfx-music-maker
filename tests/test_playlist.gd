extends SceneTree
## プレイリストの操作 → モデル → Undo、ソングの開始位置・ループ範囲・トラックのミュートを確かめる。
## 実行: Godot --headless --path . -s res://tests/test_playlist.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

var _failed := 0
var pm
var um
var engine
var view
var main: Control
var bar := 384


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
	view = main.find_children("*", "PlaylistView", true, false)[0]
	view.size = Vector2(1400, 400)
	view.snap_ticks = bar
	await process_frame

	_test_place_move()
	_test_resize()
	_test_duplicate_erase()
	_test_select_pattern_by_click()
	_test_box_delete()
	_test_ruler()
	_test_track_mute()
	await _test_song_playback()
	_test_save_roundtrip()

	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _pos(tick: float, track: int) -> Vector2:
	return Vector2(view.tick_to_x(tick) + 3, view.track_to_y(track) + view.TRACK_H * 0.6)


func _btn(button: MouseButton, pressed: bool, pos: Vector2, shift := false, ctrl := false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = pos
	ev.shift_pressed = shift
	ev.ctrl_pressed = ctrl
	view._gui_input(ev)


func _move(pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	view._gui_input(ev)


func _clips() -> Array:
	return pm.project.clips


func _find(track: int, start: int) -> ClipData:
	for c in _clips():
		if c.track == track and c.start_tick == start:
			return c
	return null


func _test_place_move() -> void:
	print("[place/move] 置いてそのままドラッグ → 1 回の Undo")
	pm.new_project()
	var pat: PatternData = pm.current_pattern()
	var before := _clips().size()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 2 + 100, 1))
	_check(_clips().size() == before + 1, "クリックでクリップが置かれる")
	var c: ClipData = view.selection[0]
	_check(c.track == 1 and c.start_tick == bar * 2 and c.pattern_id == pat.id, "トラック 2・3 小節目・選択中のパターン")
	_move(_pos(bar * 4 + 100, 3))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 4 + 100, 3))
	_check(c.track == 3 and c.start_tick == bar * 4, "ドラッグで別トラックへ移動")
	um.undo()
	_check(_clips().size() == before, "Undo 1 回で置く前に戻る")
	um.redo()
	_check(_find(3, bar * 4) != null, "Redo で移動後の位置に戻る")

	c = _find(3, bar * 4)
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 4 + 10, 3))
	_move(_pos(bar * 1 + 10, 0))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 1 + 10, 0))
	_check(c.track == 0 and c.start_tick == bar, "既存クリップの移動")
	um.undo()
	_check(c.track == 3 and c.start_tick == bar * 4, "移動の Undo")
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 4 + 10, 3))
	_move(Vector2(-500, -500))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(-500, -500))
	_check(c.track == 0 and c.start_tick == 0, "先頭・最初のトラックより外へは出ない")
	um.undo()


func _test_resize() -> void:
	print("[resize] 右端のドラッグで長さ変更")
	var c := _find(3, bar * 4)
	_check(c.length_ticks == 0 and c.effective_length(pm.project) == bar, "最初はパターンの長さに追従（0）")
	var y: float = view.track_to_y(3) + 20
	var right: float = view.clip_rect(c).end.x - 2
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(right, y))
	_move(Vector2(right + bar * 2 * view.zoom_x, y))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(right + bar * 2 * view.zoom_x, y))
	_check(c.length_ticks == bar * 3, "3 小節に (%d)" % c.length_ticks)
	var ev := SequenceCompiler.compile_song(pm.project)
	_check(ev.all(func(e: Dictionary) -> bool: return e.tick < bar * 7), "パターンより長くしても、繰り返さず無音")
	um.undo()
	_check(c.length_ticks == 0, "Undo で追従に戻る")


func _test_duplicate_erase() -> void:
	print("[duplicate/erase] Shift+ドラッグで複製、右ドラッグで削除")
	var before := _clips().size()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 4 + 10, 3), true)
	_move(_pos(bar * 6 + 10, 3))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 6 + 10, 3))
	_check(_clips().size() == before + 1 and _find(3, bar * 4) != null and _find(3, bar * 6) != null, "元を残して複製")
	_btn(MOUSE_BUTTON_RIGHT, true, _pos(bar * 4 + 10, 3))
	_move(_pos(bar * 6 + 10, 3))
	_btn(MOUSE_BUTTON_RIGHT, false, _pos(bar * 6 + 10, 3))
	_check(_find(3, bar * 4) == null and _find(3, bar * 6) == null, "右ドラッグで 2 つとも削除")
	um.undo()
	_check(_find(3, bar * 4) != null and _find(3, bar * 6) != null, "Undo 1 回で両方戻る")
	um.undo()
	_check(_clips().size() == before, "複製の Undo")


func _test_select_pattern_by_click() -> void:
	print("[pattern] クリップのクリックでパターンを選択、置くのは選択中のパターン")
	var p2: PatternData = pm.add_pattern()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 8 + 10, 2))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 8 + 10, 2))
	_check(_find(2, bar * 8).pattern_id == p2.id, "新しいパターンが置かれる")
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 4 + 10, 3))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 4 + 10, 3))
	_check(pm.current_pattern_id == pm.project.patterns[0].id, "Pattern 1 のクリップをクリック → Pattern 1 が選択される")


func _test_box_delete() -> void:
	print("[select] Ctrl+ドラッグで範囲選択 → Delete")
	var before := _clips().size()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 3, 2), false, true)
	_move(_pos(bar * 9, 3))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 9, 3), false, true)
	_check(view.selection.size() == 2, "2 つ選択 (%d)" % view.selection.size())
	var key := InputEventKey.new()
	key.keycode = KEY_DELETE
	key.pressed = true
	view._gui_input(key)
	_check(_clips().size() == before - 2, "Delete で削除")
	um.undo()
	_check(_clips().size() == before, "Undo で戻る")


func _test_ruler() -> void:
	print("[ruler] 開始位置とループ範囲")
	var y := 10.0
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(bar * 2 + 50), y))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(bar * 2 + 50), y))
	_check(engine.song_start_tick == bar * 2, "クリックで開始位置 = 3 小節目 (%d)" % engine.song_start_tick)
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(bar * 1 + 20), y))
	_move(Vector2(view.tick_to_x(bar * 5 - 20), y))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(bar * 5 - 20), y))
	_check(pm.project.loop_start == bar and pm.project.loop_end == bar * 5, "ドラッグでループ範囲 2〜5 小節 (%d-%d)" % [pm.project.loop_start, pm.project.loop_end])

	engine.set_play_mode(engine.PlayMode.SONG)
	_check(engine.loop_range() == Vector2i(bar, bar * 5), "SONG モードのループ = 指定範囲")
	_btn(MOUSE_BUTTON_RIGHT, true, Vector2(view.tick_to_x(bar * 3), y))
	_btn(MOUSE_BUTTON_RIGHT, false, Vector2(view.tick_to_x(bar * 3), y))
	_check(not pm.project.has_song_loop(), "右クリックでループ範囲を解除")
	_check(engine.loop_range() == Vector2i(0, pm.project.song_length_ticks()), "解除すると曲全体をループ")
	um.undo()
	_check(pm.project.has_song_loop(), "解除の Undo")
	engine.set_play_mode(engine.PlayMode.PATTERN)
	_check(engine.loop_range() == Vector2i(0, bar), "PAT モードはパターンの長さ")


func _test_track_mute() -> void:
	print("[mute] トラックのミュート")
	var c := _find(3, bar * 4)
	var count_all := SequenceCompiler.compile_song(pm.project).size()
	var led: Rect2 = view._led_rect(3)
	_btn(MOUSE_BUTTON_LEFT, true, led.get_center())
	_btn(MOUSE_BUTTON_LEFT, false, led.get_center())
	_check(pm.project.is_track_muted(3), "● のクリックでミュート")
	var count_muted := SequenceCompiler.compile_song(pm.project).size()
	var notes_in_clip: int = pm.project.find_pattern(c.pattern_id).notes.size()
	_check(count_muted == count_all - notes_in_clip, "ミュートしたトラックのクリップは鳴らない (%d → %d)" % [count_all, count_muted])
	um.undo()
	_check(not pm.project.is_track_muted(3), "ミュートの Undo")


func _test_song_playback() -> void:
	print("[playback] SONG モードは開始位置から再生し、停止で開始位置に戻る")
	engine.set_song_start(bar * 2)
	engine.set_play_mode(engine.PlayMode.SONG)
	engine.play()
	# ヘッドレスの Dummy ドライバはミックスの進みが不規則なので、位置が動くまで（最大 3 秒）待つ
	await _wait_until(func() -> bool: return engine.stream.get_position_tick() > bar * 2)
	var pos: float = engine.stream.get_position_tick()
	_check(pos > bar * 2 and pos < bar * 5, "開始位置（3 小節目）から進んでいる (%.0f)" % pos)
	engine.stop()
	await _wait_until(func() -> bool: return absf(engine.stream.get_position_tick() - bar * 2) < 1.0)
	_check(absf(engine.stream.get_position_tick() - bar * 2) < 1.0, "停止で開始位置に戻る")
	engine.set_play_mode(engine.PlayMode.PATTERN)


func _wait_until(p_cond: Callable, p_timeout := 3.0) -> void:
	var t := 0.0
	while not p_cond.call() and t < p_timeout:
		await create_timer(0.05).timeout
		t += 0.05


func _test_save_roundtrip() -> void:
	print("[file] ループ範囲・ミュート・トラック数の保存")
	pm.set_track_muted(5, true)
	var dir := ProjectSettings.globalize_path("res://tests/out")
	var path := dir.path_join("playlist_test.sfxproj")
	pm.save_project(path)
	var saved := JSON.stringify(pm.project.to_dict(dir))
	pm.new_project()
	_check(pm.open_project(path).is_empty(), "開き直せる")
	var p: SongProject = pm.project
	_check(p.loop_start == bar and p.loop_end == bar * 5 and p.is_track_muted(5), "ループ範囲とミュートが復元される")
	_check(JSON.stringify(p.to_dict(dir)) == saved, "内容が一致")
	var old := SongProject.from_dict({"format": "sfxproj", "version": 1})
	_check(old.track_count == 16 and not old.has_song_loop() and old.muted_tracks.is_empty(), "古いファイル（項目なし）は既定値")
