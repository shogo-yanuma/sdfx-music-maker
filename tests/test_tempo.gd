extends TestBase
## 曲の途中のテンポの切り替え（ソフラン）: エンジンの発音位置・またぐノートの長さ・ループ、TempoMap の計算、
## モデルの保存と Undo、書き出しの長さ、MIDI のテンポ、プレイリストのテンポの行の操作。
## 実行: Godot --headless --path . -s res://tests/test_tempo.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

const RATE := 44100
const PPQ := 96
const BEAT_120 := 22050 # 120BPM の 1 拍（フレーム）
const BEAT_240 := 11025

var pm
var um
var engine
var view
var main: Control


func _run() -> void:
	TestUtil.isolate_settings()
	_test_engine_onsets()
	_test_engine_gate_across()
	_test_engine_loop()
	_test_engine_seek()
	_test_tempo_map()
	_test_midi_tempos()

	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	engine = root.get_node("AudioEngine")
	await process_frame
	_test_model_undo_save()
	_test_render_length()
	await _test_playlist_lane()
	_test_pattern_mode_ignores()
	await _test_tempo_list()


func _new_engine() -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_tempo(120.0)
	e.set_ppq(PPQ)
	_check(TestUtil.load_kit(e), "kit loaded")
	return e


func _beats(n: int, p_sample := 6) -> Array: # rim（短いので 240BPM でも 1 打ずつ分かれる）
	var ev := []
	for b in n:
		ev.append({"tick": b * PPQ, "sample": p_sample, "velocity": 1.0})
	return ev


## 期待する位置（フレーム）と検出した発音を比べる（サンプルの頭の無音の分だけ全体がずれるので、1 打目からの間隔で見る）
func _match(p_onsets: PackedInt64Array, p_expected: Array, p_label: String) -> void:
	var ok := p_onsets.size() >= p_expected.size() and p_onsets.size() > 0 and absi(p_onsets[0] - int(p_expected[0])) <= 2
	var err := 0
	for i in mini(p_onsets.size(), p_expected.size()):
		err = maxi(err, absi((p_onsets[i] - p_onsets[0]) - (int(p_expected[i]) - int(p_expected[0]))))
	_check(ok and err <= 1, "%s（最大誤差 %d フレーム。検出 %s / 期待 %s）" % [p_label, err, str(p_onsets), str(p_expected)])


func _test_engine_onsets() -> void:
	print("[engine] 120BPM で 4 拍 → 5 拍目から 240BPM")
	var e := _new_engine()
	e.set_sequence(_beats(8))
	e.set_tempo_map(PackedFloat64Array([4 * PPQ, 240.0]))
	e.transport_play()
	var out := e.render_offline(BEAT_120 * 4 + BEAT_240 * 4 + 2000, RATE)
	var expected := []
	for b in 8:
		expected.append(b * BEAT_120 if b <= 4 else 4 * BEAT_120 + (b - 4) * BEAT_240)
	_match(TestUtil.detect_onsets(out), expected, "切り替えの前後で拍の間隔が変わる")

	print("[engine] 切り替えを外すと元のテンポに戻る")
	var e2 := _new_engine()
	e2.set_sequence(_beats(6))
	e2.set_tempo_map(PackedFloat64Array([4 * PPQ, 240.0]))
	e2.set_tempo_map(PackedFloat64Array())
	e2.transport_play()
	var out2 := e2.render_offline(BEAT_120 * 6 + 2000, RATE)
	var exp2 := []
	for b in 6:
		exp2.append(b * BEAT_120)
	_match(TestUtil.detect_onsets(out2), exp2, "空の一覧で 120BPM のまま")


func _test_engine_gate_across() -> void:
	print("[engine] 切り替えをまたぐノートの長さは、後のテンポで数える")
	var e := _new_engine()
	# pluck（one_shot=false）: 3 拍目の頭から 2 拍。1 拍は 120、もう 1 拍は 240
	e.set_sequence([{"tick": 3 * PPQ, "length": 2 * PPQ, "sample": 7, "key": 60, "velocity": 1.0}])
	e.set_tempo_map(PackedFloat64Array([4 * PPQ, 240.0]))
	e.transport_play()
	var out := e.render_offline(RATE * 3, RATE)
	var onsets := TestUtil.detect_onsets(out)
	var start := onsets[0] if onsets.size() > 0 else 0
	var length := _sounding_from(out, start)
	var expected := BEAT_120 + BEAT_240 + 220 # ＋リリース 5ms
	_check(absi(start - 3 * BEAT_120) <= 2, "3 拍目で鳴り始める (%d)" % start)
	_check(absi(length - expected) <= 10, "長さ %d (期待 約 %d)" % [length, expected])


func _test_engine_loop() -> void:
	print("[engine] ループの中に切り替え: 先頭に戻ると最初のテンポに戻る")
	var e := _new_engine()
	e.set_sequence(_beats(8))
	e.set_loop(0, 8 * PPQ, true)
	e.set_tempo_map(PackedFloat64Array([4 * PPQ, 240.0]))
	e.transport_play()
	var lap := 4 * BEAT_120 + 4 * BEAT_240
	var out := e.render_offline(lap * 2 + 2000, RATE)
	var expected := []
	for k in 2:
		for b in 8:
			expected.append(k * lap + (b * BEAT_120 if b <= 4 else 4 * BEAT_120 + (b - 4) * BEAT_240))
	_match(TestUtil.detect_onsets(out), expected, "2 周とも同じ間隔")


func _test_engine_seek() -> void:
	print("[engine] 切り替えより後ろから再生しても、その位置のテンポで進む")
	var e := _new_engine()
	e.set_sequence(_beats(10))
	e.set_tempo_map(PackedFloat64Array([4 * PPQ, 240.0]))
	e.transport_seek(6 * PPQ)
	e.transport_play()
	var out := e.render_offline(BEAT_240 * 4 + 2000, RATE)
	_match(TestUtil.detect_onsets(out), [0, BEAT_240, BEAT_240 * 2, BEAT_240 * 3], "6 拍目から 240BPM の間隔")
	var pos := e.get_position_tick()
	_check(absf(pos - (6 * PPQ + (BEAT_240 * 4 + 2000) * 240.0 * PPQ / 60.0 / RATE)) < 0.01, "位置も 240BPM で進む (%.3f)" % pos)


func _test_tempo_map() -> void:
	print("[TempoMap] tick と秒の行き来")
	var m := TempoMap.new(120.0, PPQ, [{"tick": 8 * PPQ, "bpm": 60.0}, {"tick": 4 * PPQ, "bpm": 240.0}])
	_check(m.has_changes(), "切り替えがある")
	_check(is_equal_approx(m.bpm_at(0), 120.0) and is_equal_approx(m.bpm_at(4 * PPQ - 1), 120.0), "切り替えの前は最初のテンポ")
	_check(is_equal_approx(m.bpm_at(4 * PPQ), 240.0) and is_equal_approx(m.bpm_at(8 * PPQ), 60.0), "切り替えの tick ちょうどから新しいテンポ（並べ直しも）")
	_check(is_equal_approx(m.seconds_at(4 * PPQ), 2.0) and is_equal_approx(m.seconds_at(8 * PPQ), 3.0) and is_equal_approx(m.seconds_at(9 * PPQ), 4.0), "秒: 2.0 / 3.0 / 4.0")
	_check(is_equal_approx(m.seconds_at(-PPQ), -0.5), "負の位置（カウントイン）は最初のテンポ")
	var ok := true
	for t in [0.0, 100.0, 4.0 * PPQ, 500.0, 8.0 * PPQ, 1000.0]:
		ok = ok and absf(m.tick_at_seconds(m.seconds_at(t)) - t) < 1e-6
	_check(ok, "tick → 秒 → tick で戻る")
	_check(is_equal_approx(m.tick_after(3 * PPQ, 1.0), 6.0 * PPQ), "3 拍目から 1 秒後は 6 拍目（0.5 秒 120 → 0.5 秒 240）")
	_check(m.to_engine() == PackedFloat64Array([4 * PPQ, 240.0, 8 * PPQ, 60.0]), "エンジンに渡す形")
	var n := SongProject.normalize_tempo_changes([[384, 150], [0, 90], [192, 100], {"tick": 384, "bpm": 160}, [10, 0.5]])
	_check(n == [{"tick": 192, "bpm": 100.0}, {"tick": 384, "bpm": 160.0}], "整理: 0 以下・1 未満を外し、同じ位置は後のもの (%s)" % str(n))


func _test_midi_tempos() -> void:
	print("[MIDI] テンポの切り替えをプロジェクトの tick に直す")
	var m := MidiFile.new()
	m.division = 480
	m.tempos = [[0, 140.0], [1920, 140.0], [3840, 70.0], [5760, 175.5]]
	_check(m.tempo_changes(96) == [{"tick": 768, "bpm": 70.0}, {"tick": 1152, "bpm": 175.5}], "tick 0 と同じテンポを除き、96 PPQ に (%s)" % str(m.tempo_changes(96)))


func _test_model_undo_save() -> void:
	print("[model] 置く・変える・消す・Undo・保存")
	pm.new_project()
	var p: SongProject = pm.project
	p.bpm = 120.0
	pm.put_tempo_change(4 * PPQ * 4, 180.0)
	_check(p.tempo_changes == [{"tick": 1536, "bpm": 180.0}], "置く")
	pm.put_tempo_change(1536, 200.0)
	_check(p.tempo_changes == [{"tick": 1536, "bpm": 200.0}], "同じ位置は BPM を変える")
	pm.put_tempo_change(768, 90.0)
	_check(p.tempo_changes.map(func(c: Dictionary) -> int: return c.tick) == [768, 1536], "並べ直す")
	_check(is_equal_approx(engine.tempo_map().bpm_at(800), 120.0) or engine.play_mode != engine.PlayMode.SONG, "PAT のときは途中の切り替えを使わない")
	um.undo()
	_check(p.tempo_changes == [{"tick": 1536, "bpm": 200.0}], "Undo で 1 つ前")
	um.redo()
	pm.remove_tempo_change(768)
	_check(p.tempo_changes == [{"tick": 1536, "bpm": 200.0}], "消す")
	# ドラッグ: preview → set_tempo_changes(old) で 1 回の Undo
	var old: Array = p.tempo_changes.duplicate(true)
	pm.preview_tempo_changes([{"tick": 1000, "bpm": 200.0}])
	pm.preview_tempo_changes([{"tick": 1152, "bpm": 200.0}])
	pm.set_tempo_changes([{"tick": 1152, "bpm": 200.0}], "テンポの切り替えの移動", old)
	_check(p.tempo_changes == [{"tick": 1152, "bpm": 200.0}], "ドラッグで移動")
	um.undo()
	_check(p.tempo_changes == [{"tick": 1536, "bpm": 200.0}], "移動を 1 回の Undo で戻す")
	um.redo()

	var path := "res://tests/out/tempo_roundtrip.sfxproj"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://tests/out"))
	_check(p.save_to_file(path) == OK, "保存")
	var q := SongProject.load_from_file(path)
	_check(q != null and q.tempo_changes == [{"tick": 1152, "bpm": 200.0}] and is_equal_approx(q.bpm, 120.0), "読み込み")
	var old_file := SongProject.from_dict({"format": "sfxproj", "version": 1, "bpm": 140})
	_check(old_file.tempo_changes.is_empty(), "前の形式（切り替えなし）も読める")


func _test_render_length() -> void:
	print("[export] 書き出しの長さもテンポの切り替えを反映する")
	var p: SongProject = pm.project
	p.bpm = 120.0
	pm.set_tempo_changes([{"tick": p.ticks_per_bar(), "bpm": 240.0}])
	var end := p.ticks_per_bar() * 3 # 1 小節 120（2 秒）＋ 2 小節 240（2 秒）
	var r := SongRenderer.new(p, end)
	_check(absi(r.song_frames - RATE * 4) <= 1, "曲の本体 %d フレーム（期待 %d）" % [r.song_frames, RATE * 4])


func _test_playlist_lane() -> void:
	print("[playlist] テンポの行: クリックで置く・BPM の入力・ドラッグ・右クリック")
	pm.new_project()
	var p: SongProject = pm.project
	view = main.find_children("*", "PlaylistView", true, false)[0]
	view.size = Vector2(1400, 400)
	view.snap_ticks = p.ticks_per_bar()
	await process_frame
	var y: float = view.RULER_H + view.TEMPO_H * 0.5
	var bar := p.ticks_per_bar()
	_check(view.track_to_y(0) >= view.TOP_H, "トラックの行はテンポの行の下から")

	# 空いた所をクリック → BPM を入力
	_click(MOUSE_BUTTON_LEFT, Vector2(view.tick_to_x(bar * 2) + 2, y))
	var dlg = view._text_dialog
	_check(dlg.visible and dlg._edit.text == "120", "入力欄が開き、その位置のテンポが入っている (%s)" % dlg._edit.text)
	dlg._edit.text = "175"
	dlg._accept()
	_check(p.tempo_changes == [{"tick": bar * 2, "bpm": 175.0}], "3 小節目に 175 (%s)" % str(p.tempo_changes))

	# 文字は無視
	_click(MOUSE_BUTTON_LEFT, Vector2(view.tick_to_x(bar * 4) + 2, y))
	dlg._edit.text = "はやい"
	dlg._accept()
	_check(p.tempo_changes.size() == 1, "数でなければ置かない")

	# ◆ をクリック（動かさない）→ BPM を変える
	_click(MOUSE_BUTTON_LEFT, Vector2(view.tick_to_x(bar * 2), y))
	_check(dlg.visible and dlg._edit.text == "175", "◆ のクリックで今の BPM が入った入力欄")
	dlg._edit.text = "87.5"
	dlg._accept()
	_check(p.tempo_changes == [{"tick": bar * 2, "bpm": 87.5}], "BPM を変えた")

	# ドラッグで移動（スナップ）
	var from := Vector2(view.tick_to_x(bar * 2), y)
	_btn(MOUSE_BUTTON_LEFT, true, from)
	_motion(Vector2(view.tick_to_x(bar * 5) + 10, y))
	_check(p.tempo_changes == [{"tick": bar * 5, "bpm": 87.5}], "ドラッグ中もその場に反映")
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(bar * 5) + 10, y))
	_check(p.tempo_changes == [{"tick": bar * 5, "bpm": 87.5}] and not dlg.visible, "離すと確定（入力欄は出さない）")
	um.undo()
	_check(p.tempo_changes == [{"tick": bar * 2, "bpm": 87.5}], "移動を Undo")
	um.redo()

	# 左端（曲の頭）は最初のテンポ
	_click(MOUSE_BUTTON_LEFT, Vector2(view.tick_to_x(0) + 3, y))
	_check(dlg.visible and dlg._edit.text == "120", "曲の頭は最初のテンポの入力")
	dlg._edit.text = "150"
	dlg._accept()
	_check(is_equal_approx(p.bpm, 150.0) and p.tempo_changes.size() == 1, "最初のテンポを変えた")

	# 右クリックで消す
	_click(MOUSE_BUTTON_RIGHT, Vector2(view.tick_to_x(bar * 5), y))
	_check(p.tempo_changes.is_empty(), "右クリックで消す")
	um.undo()
	_check(p.tempo_changes.size() == 1, "消したのを Undo")
	_check(view._get_tooltip(Vector2(view.tick_to_x(bar * 5), y)).contains("右クリック"), "◆ の上の説明")
	_check(view._get_tooltip(Vector2(20, y)).contains("テンポ"), "行の見出しの説明")
	main.get_viewport().get_texture() # 描画が通ること（エラーにならない）
	view.queue_redraw()
	await process_frame


func _test_tempo_list() -> void:
	print("[export] テンポの切り替え表")
	pm.new_project()
	var p: SongProject = pm.project
	p.title = "表のテスト"
	pm.set_bpm(120.0)
	pm.set_tempo_changes([{"tick": p.ticks_per_bar() * 4, "bpm": 240.0}, {"tick": p.ticks_per_bar() * 6 + 96 * 2, "bpm": 87.5}])
	var rows := TempoReport.rows(p)
	_check(rows.size() == 3 and rows[0].position == "1:1:00" and is_equal_approx(rows[0].seconds, 0.0), "先頭は曲の頭の最初のテンポ")
	_check(rows[1].position == "5:1:00" and is_equal_approx(rows[1].seconds, 8.0) and is_equal_approx(rows[1].beat, 16.0), "5 小節目 = 8 秒・16 拍")
	_check(rows[2].position == "7:3:00" and is_equal_approx(rows[2].seconds, 10.5) and is_equal_approx(rows[2].bpm, 87.5), "7 小節目 3 拍目 = 10.5 秒（8 秒 + 240BPM で 10 拍）")
	var txt := TempoReport.text(p, "a.ogg")
	_check(txt.contains("5:1:00\t16\t8.000\t8000\t240") and txt.contains("7:3:00\t26\t10.500\t10500\t87.5") and txt.contains("# 音声: a.ogg"), "テキストの行")

	var dlg = main.export_dialog
	var dir := ProjectSettings.globalize_path("res://tests/out/tempo_export")
	DirAccess.make_dir_recursive_absolute(dir)
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	main._on_menu(main.MenuId.EXPORT_AUDIO)
	_check(not dlg._tempo_list.disabled and dlg._tempo_list.button_pressed, "切り替えがある曲では、表のチェックが最初からオン")
	dlg._path.text = dir.path_join("song.wav")
	dlg._sync_format_from_path()
	_check(dlg._note.text.contains("song_tempo.txt"), "保存先の案内に表のファイル名")
	dlg.hide()
	var r: Dictionary = await dlg.run_audio_export(dir.path_join("song.wav"))
	var list_path := dir.path_join("song_tempo.txt")
	_check(r.ok and r.get("tempo_list", "") == list_path and FileAccess.file_exists(list_path), "音声の隣に表を書く")
	_check(FileAccess.get_file_as_string(list_path) == TempoReport.text(p, "song.wav"), "中身")
	_check(dlg._progress_label.text.contains("song_tempo.txt"), "結果に表のファイル名")
	dlg._progress_dialog.hide()
	# チェックを外すと書かない
	DirAccess.remove_absolute(list_path)
	dlg._tempo_list.button_pressed = false
	r = await dlg.run_audio_export(dir.path_join("song.wav"))
	_check(r.ok and not FileAccess.file_exists(list_path), "チェックを外すと書かない")
	dlg._progress_dialog.hide()
	# テンポが一定の曲では選べない
	pm.set_tempo_changes([])
	main._on_menu(main.MenuId.EXPORT_AUDIO)
	_check(dlg._tempo_list.disabled and not dlg.wants_tempo_list(), "テンポが一定なら選べない")
	dlg.hide()


func _test_pattern_mode_ignores() -> void:
	print("[engine] PAT は曲の最初のテンポだけ / SONG は切り替えを使う")
	var p: SongProject = pm.project
	engine.set_play_mode(engine.PlayMode.PATTERN)
	_check(not engine.tempo_map().has_changes(), "PAT のテンポの対応は切り替えなし")
	engine.set_play_mode(engine.PlayMode.SONG)
	_check(engine.tempo_map().has_changes() and is_equal_approx(engine.tempo_map().bpm_at(p.tempo_changes[0].tick), p.tempo_changes[0].bpm), "SONG は切り替えあり")


func _click(p_button: MouseButton, p_pos: Vector2) -> void:
	_btn(p_button, true, p_pos)
	_btn(p_button, false, p_pos)


func _btn(p_button: MouseButton, p_pressed: bool, p_pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = p_button
	ev.pressed = p_pressed
	ev.position = p_pos
	view._gui_input(ev)


func _motion(p_pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = p_pos
	view._gui_input(ev)


## p_from から鳴り終わるまでのフレーム数
func _sounding_from(p_frames: PackedVector2Array, p_from: int) -> int:
	var last := p_from
	for i in range(p_from, p_frames.size()):
		if absf(p_frames[i].x) > 1.0e-4 or absf(p_frames[i].y) > 1.0e-4:
			last = i
	return last - p_from + 1
