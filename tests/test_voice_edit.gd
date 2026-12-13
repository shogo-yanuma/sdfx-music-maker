extends SceneTree
## 歌を 1 音ずつ直す: 音の分かれ方・1 音だけの音程／長さ／タイミング（エンジン）、位置の計算（VoiceNotes）、
## 画面（「歌」のタブ）の操作・Undo・保存。
## 実行: Godot --headless --path . -s res://tests/test_voice_edit.gd

const RATE := 44100
## 歌の代わり [始まり, 終わり, 高さ]。1・2 つ目は続けて、3・4 つ目は同じ高さで音量だけくぼむ
const SUNG := [[0.2, 0.7, 57.3], [0.7, 1.2, 60.2], [1.5, 1.95, 62.0], [1.95, 2.4, 62.0]]
const SECS := 2.7

var _failed := 0
var pm
var um
var ae
var main: Control
var _path := ""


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
	_path = _make_song()
	_test_engine()
	_test_math()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.size = Vector2i(1600, 900)
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	ae = root.get_node("AudioEngine")
	await process_frame
	await _test_ui()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


## 倍音のある声のような音（ビブラートと、ごく小さな雑音つき）
func _make_song() -> String:
	var f := PackedVector2Array()
	f.resize(int(RATE * SECS))
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var phase := 0.0
	for i in f.size():
		var t := float(i) / RATE
		var v := 0.0
		for s: Array in SUNG:
			if t >= s[0] and t < s[1]:
				var hz := 440.0 * pow(2.0, (s[2] + 0.25 * sin(TAU * 5.5 * t) - 69.0) / 12.0)
				phase += TAU * hz / RATE
				for h in range(1, 9):
					v += sin(phase * h) / h * (1.3 if h in [3, 4] else 0.7)
				var edge := minf(t - s[0], s[1] - t)
				v *= 0.2 * (clampf(edge / 0.04, 0.12, 1.0) if s[0] >= 1.5 else clampf(edge / 0.01, 0.6, 1.0))
		v += rng.randf_range(-0.002, 0.002)
		f[i] = Vector2(v, v)
	var p := ProjectSettings.globalize_path("res://tests/out/voice_song.wav")
	TestUtil.save_wav(f, RATE, p)
	return p


func _new_engine() -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_tempo(120.0)
	e.set_ppq(96)
	return e


## p_notes を反映した音を書き出して、音程を調べる
func _render(p_engine: SfxEngineStream, p_notes: Array, p_name: String, p_more := {}) -> Dictionary:
	var opts := {"one_shot": true, "notes": p_notes}
	opts.merge(p_more)
	p_engine.load_sample_edit(7, _path, opts)
	p_engine.preview_note(7, 60, 1.0)
	var f: PackedVector2Array = p_engine.render_offline(int(RATE * SECS), RATE)
	p_engine.all_notes_off()
	var out := ProjectSettings.globalize_path("res://tests/out/" + p_name)
	TestUtil.save_wav(f, RATE, out)
	return {"frames": f, "pitch": _new_engine().get_pitch(out), "notes": _new_engine().get_voice_notes(out)}


## [p_from, p_to) 秒の音程の真ん中の値（音程が無ければ -1）
func _mid(p_pitch: PackedFloat32Array, p_from: float, p_to: float) -> float:
	var a := Array(p_pitch.slice(int(p_from * 200), int(p_to * 200))).filter(func(m: float) -> bool: return m >= 0.0)
	a.sort()
	return a[a.size() / 2] if not a.is_empty() else -1.0


func _rms(f: PackedVector2Array, p_from: float, p_to: float) -> float:
	var s := 0.0
	for i in range(int(p_from * RATE), int(p_to * RATE)):
		s += f[i].x * f[i].x
	return sqrt(s / maxf(1.0, (p_to - p_from) * RATE))


func _near(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol


func _test_engine() -> void:
	print("[engine] 1 音ずつの直し")
	var e := _new_engine()
	var found: Array = e.get_voice_notes(_path)
	var ok := found.size() == SUNG.size()
	for i in mini(found.size(), SUNG.size()):
		ok = ok and _near(found[i].start * SECS, SUNG[i][0], 0.03) and _near(found[i].end * SECS, SUNG[i][1], 0.03) and _near(found[i].key, SUNG[i][2], 0.15)
	_check(ok, "高さの変わり目・無音・音量のくぼみで分かれる（ビブラートでは切れない） %s" % [found.map(func(n: Dictionary) -> String: return "%.2f-%.2f:%.2f" % [n.start * SECS, n.end * SECS, n.key])])
	if not ok:
		return
	var base := VoiceNotes.from_detected(found)
	var plain := _render(e, [], "voice_plain.wav")

	# 1 音だけ高さを変える
	var up := _render(e, VoiceNotes.shift_pitch(base, [1], 2.8), "voice_up.wav")
	_check(_near(_mid(up.pitch, 0.8, 1.1), 63.0, 0.1), "2 つ目だけ +2.8 半音 (%.2f)" % _mid(up.pitch, 0.8, 1.1))
	_check(_near(_mid(up.pitch, 0.3, 0.6), 57.3, 0.1) and _near(_mid(up.pitch, 1.6, 1.85), 62.0, 0.1), "ほかの音はそのまま (%.2f / %.2f)" % [_mid(up.pitch, 0.3, 0.6), _mid(up.pitch, 1.6, 1.85)])
	_check(_near(_rms(up.frames, 0.8, 1.1) / _rms(plain.frames, 0.8, 1.1), 1.0, 0.2), "音量もほぼ同じ")

	# 2 つ目を 0.2 秒長く（間は 0.3 秒あるので、後ろの音は動かない）
	var longer := VoiceNotes.move_edge(base, 1, true, base[1].to_end + 0.2 / SECS, SECS)
	var lg := _render(e, longer, "voice_long.wav")
	_check(_near(_mid(lg.pitch, 1.22, 1.36), 60.2, 0.3) and _mid(plain.pitch, 1.24, 1.36) < 0.0, "伸ばした所まで同じ高さで鳴る (%.2f)" % _mid(lg.pitch, 1.22, 1.36))
	_check(lg.notes.size() == 4 and _near(lg.notes[2].start * SECS, 1.5, 0.03) and _near(_mid(lg.pitch, 1.6, 1.85), 62.0, 0.1), "後ろの音の位置と高さは変わらない")

	# つながっている音の境目を動かす
	var edge := VoiceNotes.move_edge(base, 0, true, base[0].to_end + 0.15 / SECS, SECS)
	var ed := _render(e, edge, "voice_edge.wav")
	_check(_near(_mid(ed.pitch, 0.72, 0.82), 57.3, 0.15) and _near(_mid(ed.pitch, 0.9, 1.15), 60.2, 0.15) and _near(ed.notes[1].end * SECS, 1.2, 0.03), "続いている音は、境目だけ動く (%.2f / %.2f)" % [_mid(ed.pitch, 0.72, 0.82), _mid(ed.pitch, 0.9, 1.15)])

	# 後ろへずらす・全体の長さやピッチ・ケロケロと一緒に
	var moved := _render(e, VoiceNotes.move_time(base, [2, 3], 0.1 / SECS, SECS), "voice_move.wav")
	_check(_near(moved.notes[2].start * SECS, 1.6, 0.03) and _near(moved.notes[1].end * SECS, 1.2, 0.03), "後ろの 2 音を 0.1 秒遅らせる (%.2f)" % (moved.notes[2].start * SECS))
	var both := _render(e, VoiceNotes.shift_pitch(base, [0], 1.0), "voice_both.wav", {"warp": {"semitones": 2.0, "stretch": 0.8}, "autotune": {"scale_mask": 0xfff, "speed": 0.0, "mix": 1.0}})
	_check(_near(_mid(both.pitch, 0.26, 0.5), 60.0, 0.05) and _near(_mid(both.pitch, 0.64, 0.9), 62.0, 0.05), "全体のピッチ・長さ・ケロケロと一緒に使える (%.2f / %.2f)" % [_mid(both.pitch, 0.26, 0.5), _mid(both.pitch, 0.64, 0.9)])

	# 何も変えていない指定は、元とほぼ同じ音
	var same := _render(e, base, "voice_same.wav")
	var worst := 0.0
	for t in [0.3, 0.5, 0.9, 1.1, 1.7, 2.1]:
		worst = maxf(worst, absf(_rms(same.frames, t, t + 0.05) / _rms(plain.frames, t, t + 0.05) - 1.0))
	_check(worst < 0.1 and _near(_mid(same.pitch, 0.8, 1.1), _mid(plain.pitch, 0.8, 1.1), 0.03), "動かさなければ変わらない（音量の差 %.1f%%）" % (worst * 100.0))


func _test_math() -> void:
	print("[model] 位置の計算")
	var secs := 10.0
	var b := VoiceNotes.from_detected([{"start": 0.1, "end": 0.2, "key": 60.4}, {"start": 0.2, "end": 0.3, "key": 62.0}, {"start": 0.5, "end": 0.6, "key": 64.9}])
	var before := b.duplicate(true)
	var m := VoiceNotes.move_edge(b, 1, true, 0.9, secs)
	_check(_near(m[1].to_end, 0.5 - VoiceNotes.MIN_GAP_SEC / secs, 0.0001), "次の音の手前で止まる (%.3f)" % m[1].to_end)
	m = VoiceNotes.move_edge(b, 0, true, 0.9, secs)
	_check(_near(m[0].to_end, 0.275, 0.0001) and _near(m[1].to_start, 0.275, 0.0001) and m[1].to_end == 0.3, "つながった隣は 1/4 まで縮む")
	m = VoiceNotes.move_edge(b, 1, false, 0.0, secs)
	_check(_near(m[1].to_start, 0.125, 0.0001) and _near(m[0].to_end, 0.125, 0.0001) and m[0].to_start == 0.1, "左端を動かすと、前の音の終わりも付いてくる")
	m = VoiceNotes.move_edge(b, 2, true, 5.0, secs)
	_check(m[2].to_end < 1.0 and _near(m[2].to_end, 0.9, 0.0001), "伸ばすのは 4 倍まで (%.3f)" % m[2].to_end)
	m = VoiceNotes.move_edge(b, 2, true, 0.0, secs)
	_check(_near(m[2].to_end - m[2].to_start, 0.025, 0.0001), "縮めるのは 1/4 まで")
	m = VoiceNotes.move_time(b, [0, 1], 0.5, secs)
	_check(_near(m[1].to_end, 0.495, 0.0001) and _near(m[0].to_end, m[1].to_start, 0.00001), "まとめて動かしても、次の音の手前で止まる")
	m = VoiceNotes.move_time(b, [0], -0.5, secs)
	_check(m[0].to_start > 0.0 and m[1].to_end == 0.3, "前はファイルの頭まで")
	_check(_near(VoiceNotes.to_edited(m, 0.15), (m[0].to_start + m[0].to_end) * 0.5, 0.0001) and _near(VoiceNotes.to_source(m, VoiceNotes.to_edited(m, 0.42)), 0.42, 0.0001), "元の位置と直した後の位置を行き来できる")
	m = VoiceNotes.snap_pitch(b, [0, 2], 0xab5) # C メジャー
	_check(_near(m[0].key + m[0].shift, 60.0, 0.001) and _near(m[2].key + m[2].shift, 65.0, 0.001) and m[1].shift == 0.0, "近い音階の音に合わせる")
	m = VoiceNotes.split(b, 0, 0.15, secs)
	_check(m.size() == 4 and not VoiceNotes.is_edited(m), "分けただけでは音は変わらない")
	_check(VoiceNotes.join(m, 0).size() == 3 and _near(VoiceNotes.join(m, 0)[0].end, 0.2, 0.0001), "つなぐと元に戻る")
	_check(VoiceNotes.split(b, 0, 0.1001, secs).size() == 3, "端すぎる所では分けない")
	m = VoiceNotes.move_time(b, [2], -0.15, secs)
	m = VoiceNotes.move_edge(m, 1, true, 0.4, secs)
	var r := VoiceNotes.reset_notes(m, [2])
	_check(r[2].to_start == 0.5 and r[2].to_end == 0.6 and r[1].to_end <= r[2].to_start, "1 音だけ元に戻す")
	_check(b == before, "渡した配列は書き換えない")
	_check(VoiceNotes.sanitize([{"start": 0.1}, "x", before[1], before[0]]).size() == 1 and VoiceNotes.sanitize(null).is_empty(), "壊れたデータは捨てる")


func _press(v, p_pos: Vector2, p_double := false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.double_click = p_double
	ev.position = p_pos
	v._gui_input(ev)


func _move(v, p_pos: Vector2) -> void:
	var mv := InputEventMouseMotion.new()
	mv.position = p_pos
	v._gui_input(mv)


func _release(v, p_pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.position = p_pos
	v._gui_input(ev)


func _drag(v, p_from: Vector2, p_to: Vector2) -> void:
	_press(v, p_from)
	_move(v, p_from.lerp(p_to, 0.5))
	_move(v, p_to)
	_release(v, p_to)


func _test_ui() -> void:
	print("[ui] 「歌」のタブ")
	var ch: ChannelData = pm.add_channel("うた", _path)
	var sample_editor = main.find_children("*", "SampleEditor", true, false)[0]
	var ed = main.find_children("*", "VoiceEditor", true, false)[0]
	var v = ed.view
	_check(v.notes().is_empty(), "開くまでは解析しない")
	sample_editor.voice_editor_requested.emit()
	await process_frame
	await process_frame
	_check(main._bottom_tabs.current_tab == main.TAB_VOICE and v.notes().size() == 4, "サンプルのタブのボタンで開くと、音が 4 つ出る (%d)" % v.notes().size())
	if v.notes().size() != 4:
		return
	_check(not ch.has_edits(), "開いただけでは何も変わらない")
	_check(v.note_rect(v.notes()[0]).position.x >= v.KEY_W and v.note_rect(v.notes()[3]).end.x <= v.size.x and v.grid_rect().has_point(v.note_rect(v.notes()[1]).get_center()), "全体が見えている")
	_check(ed.get_combined_minimum_size().x < 1340.0, "ツールバーが画面に収まる (%d)" % ed.get_combined_minimum_size().x)

	# 上へドラッグ: 半音ちょうどに止まる
	var c: Vector2 = v.note_rect(v.notes()[0]).get_center()
	_drag(v, c, c + Vector2(6, -v.row_h * 2.0))
	_check(_near(v.note_key(v.notes()[0]), 59.0, 0.001) and _near(ch.voice_notes[0].to_start, ch.voice_notes[0].start, 0.00001), "上へ 2 行: 57.3 → 59.0（タイミングはそのまま） (%.2f)" % v.note_key(v.notes()[0]))
	_check(v._part_started >= 0, "直した音が鳴る")
	_check(not ch.edit_options().notes.is_empty() and ch.has_edits(), "エンジンに渡る")
	um.undo()
	_check(ch.voice_notes.is_empty() and _near(v.note_key(v.notes()[0]), 57.3, 0.15), "1 回の Undo で戻る")
	um.redo()
	_check(_near(v.note_key(v.notes()[0]), 59.0, 0.001), "Redo")
	um.undo()

	# 半音に合わせない
	ed._snap.button_pressed = false
	c = v.note_rect(v.notes()[0]).get_center()
	_drag(v, c, c + Vector2(0, -v.row_h * 0.5))
	_check(_near(v.notes()[0].shift, 0.5, 0.01), "「半音に合わせる」をオフにすると自由な高さ (%.2f)" % v.notes()[0].shift)
	um.undo()
	ed._snap.button_pressed = true

	# クリックは聴くだけ
	v.stop_part()
	_press(v, c)
	_release(v, c)
	_check(ch.voice_notes.is_empty() and v.selection == [0] and v._part_started >= 0, "クリックで聴くだけ（変わらない）")

	# 右端・横の移動
	var r: Rect2 = v.note_rect(v.notes()[1])
	var px: float = v.zoom * 0.1 # 0.1 秒
	_drag(v, Vector2(r.end.x - 2, r.get_center().y), Vector2(r.end.x - 2 + px, r.get_center().y))
	_check(_near((ch.voice_notes[1].to_end - ch.voice_notes[1].end) * SECS, 0.1, 0.005) and ch.voice_notes[2].to_start == ch.voice_notes[2].start, "右端のドラッグで 0.1 秒長く")
	um.undo()
	c = v.note_rect(v.notes()[3]).get_center()
	_drag(v, c, c + Vector2(px, 3))
	_check(_near((ch.voice_notes[3].to_start - ch.voice_notes[3].start) * SECS, 0.1, 0.005) and ch.voice_notes[3].shift == 0.0, "横のドラッグで 0.1 秒遅く（高さはそのまま）")
	um.undo()

	# 拍に合わせる（120BPM: 1/2 拍 = 0.25 秒）。パターンの 2 拍目に置いたとき
	var pat: PatternData = pm.current_pattern()
	var at_note := NoteData.create(ch.id, 96, 480, 60)
	pm.edit_notes("置く", pat, [at_note] as Array[NoteData], [] as Array[NoteData])
	_check(_near(v.tick_to_pos(96), 0.0, 0.0001) and _near(v.pos_to_tick(0.5 / SECS), 192.0, 0.01), "小節の線が、置いた位置に合う")
	v.snap_beats = 0.5
	c = v.note_rect(v.notes()[2]).get_center()
	_drag(v, c, c + Vector2(v.zoom * 0.18, 0))
	_check(_near(ch.voice_notes[2].to_start * SECS, 1.75, 0.005), "1/2 拍に合わせて動く (%.3f)" % (ch.voice_notes[2].to_start * SECS))
	um.undo()
	v.snap_beats = 0.0

	# 範囲選択 → 近い音へ
	var r2: Rect2 = v.note_rect(v.notes()[2])
	var r3: Rect2 = v.note_rect(v.notes()[3])
	_drag(v, Vector2(r2.position.x - 10, r2.position.y - 12), Vector2(r3.end.x + 5, r3.end.y + 8))
	_check(v.selection == [2, 3], "空きのドラッグで範囲選択 %s" % [v.selection])
	var key := InputEventKey.new()
	key.keycode = KEY_UP
	key.pressed = true
	v._gui_input(key)
	_check(ch.voice_notes[2].shift == 1.0 and ch.voice_notes[3].shift == 1.0 and ch.voice_notes[0].shift == 0.0, "↑ で選んだ音を半音上へ")
	ed._reset.pressed.emit()
	_check(not VoiceNotes.is_edited(ch.voice_notes), "選んだ音を戻す")
	v.selection = []
	ed._key.select(0)
	ed._scale.select(ChannelData.TUNE_SCALES.keys().find("major"))
	ed._apply_scale()
	_check(ed.scale_mask() == 0xab5 and v.scale_mask == 0xab5, "C メジャーの行が明るくなる")
	ed._fit_key.pressed.emit()
	_check(v.notes().map(func(n: Dictionary) -> int: return roundi(v.note_key(n) * 100.0)) == [5700, 6000, 6200, 6200], "選んでいなければ全部を、近い音に合わせる")

	# 分ける・つなぐ
	var before := ch.voice_notes.duplicate(true)
	_press(v, v.note_rect(v.notes()[0]).get_center(), true)
	_check(ch.voice_notes.size() == 5 and _near(ch.voice_notes[0].end, ch.voice_notes[1].start, 0.00001), "ダブルクリックで分ける")
	v.selection = [0, 1]
	ed._join.pressed.emit()
	_check(ch.voice_notes.size() == 4, "つなぐ")
	um.undo()
	um.undo()
	_check(ch.voice_notes == before, "Undo で戻る（履歴の配列は書き換えない）")

	# 保存・全部戻す・書き出し
	var back := ChannelData.from_dict(JSON.parse_string(JSON.stringify(ch.to_dict(""))), "")
	_check(back.voice_notes.size() == 4 and _near(back.voice_notes[0].shift, ch.voice_notes[0].shift, 0.001), "保存して読み込める")
	_check(SongRenderer.create_engine(pm.project) != null, "書き出し用のエンジンにも読み込める")
	ed._reset_all.pressed.emit()
	_check(ch.voice_notes.is_empty() and v.notes().size() == 4 and ed._reset_all.disabled, "全部戻す")

	# 再生位置
	ae.play()
	var deadline := Time.get_ticks_msec() + 5000
	while v.playing_pos() <= 0.0 and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(v.playing_pos() > 0.0, "曲の再生中に、歌の中の位置が出る")
	ae.stop()

	# 声ではないチャンネル
	var synth: ChannelData = pm.add_synth_channel("シンセ")
	_check(v.notes().is_empty() and ed._empty.text.contains("サンプル"), "シンセのチャンネルでは案内を出す")
	pm.select_channel(ch.id)
	_check(v.notes().size() == 4, "歌のチャンネルに戻すと出る")
	pm.remove_channel(synth)
