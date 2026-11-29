extends SceneTree
## サンプルの編集（非破壊）: エンジンの切り取り・逆再生・音量・ピッチ・チョップ・波形・立ち上がりの検出、
## 画面（サンプルのタブ）の操作・Undo・ピアノロールへの並べ・保存。
## 実行: Godot --headless --path . -s res://tests/test_sample_edit.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

const RATE := 44100

var _failed := 0
var pm
var um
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
	_path = _make_voice()
	_test_engine()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	await process_frame
	await _test_ui()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


## 声の代わり: 1 秒のファイルに 0.1s / 0.4s / 0.7s から 0.2 秒ずつ、振幅 0.2 / 0.5 / 0.8 の 440Hz（間は無音）
func _make_voice() -> String:
	var f := PackedVector2Array()
	f.resize(RATE)
	for i in f.size():
		var t := float(i) / RATE
		var a := 0.0
		if t >= 0.1 and t < 0.3:
			a = 0.2
		elif t >= 0.4 and t < 0.6:
			a = 0.5
		elif t >= 0.7 and t < 0.9:
			a = 0.8
		var v := a * sin(TAU * 440.0 * t)
		f[i] = Vector2(v, v)
	var p := ProjectSettings.globalize_path("res://tests/out/edit_voice.wav")
	TestUtil.save_wav(f, RATE, p)
	return p


func _render(e: SfxEngineStream, key: int, frames: int, reverse := false) -> PackedVector2Array:
	e.set_sequence([{"tick": 0, "length": 96 * 8, "sample": 7, "key": key, "velocity": 1.0, "reverse": reverse}])
	e.transport_seek(0)
	e.transport_play()
	var out := e.render_offline(frames, RATE)
	e.transport_stop()
	return out


func _rms(f: PackedVector2Array, from: int, to: int) -> float:
	var s := 0.0
	for i in range(from, mini(to, f.size())):
		s += f[i].x * f[i].x
	return sqrt(s / maxf(1.0, to - from))


func _length(f: PackedVector2Array) -> int:
	for i in range(f.size() - 1, -1, -1):
		if absf(f[i].x) > 1e-4:
			return i + 1
	return 0


func _new_engine() -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_tempo(120.0)
	e.set_ppq(96)
	return e


func _test_engine() -> void:
	print("[engine] 切り取り・逆再生・音量・ピッチ・チョップ・波形・立ち上がり")
	var e := _new_engine()
	var info: Dictionary = e.get_sample_info(_path)
	_check(info.get("frames", 0) == RATE and info.get("channels", 0) == 2 and absf(info.get("seconds", 0.0) - 1.0) < 0.001, "get_sample_info")
	var wf: PackedFloat32Array = e.get_waveform(_path, 0.0, 1.0, 100)
	_check(wf.size() == 200 and wf[2 * 5 + 1] < 0.01 and wf[2 * 80 + 1] > 0.7, "波形（無音の所は小さく、3 つ目の音は大きい）")
	var on: PackedFloat64Array = e.detect_onsets(_path, 0.5)
	var ok := on.size() == 3
	for k in mini(3, on.size()):
		ok = ok and absf(on[k] - [0.1, 0.4, 0.7][k]) < 0.01
	_check(ok, "立ち上がり 0.1 / 0.4 / 0.7 を見つける %s" % [on])

	# 切り取り: 0.4〜0.6 だけ（2 つ目の音）。最後まで鳴らす
	e.load_sample_edit(7, _path, {"start": 0.4, "end": 0.6, "one_shot": true})
	var f := _render(e, 60, RATE)
	_check(absi(_length(f) - RATE / 5) < 200 and absf(_rms(f, 1000, 8000) - 0.5 / sqrt(2.0)) < 0.02, "切り取り（長さ 0.2 秒・2 つ目の音） (%d)" % _length(f))
	# 音量 +6dB
	e.load_sample_edit(7, _path, {"start": 0.4, "end": 0.6, "gain": 6.0206})
	f = _render(e, 60, RATE / 4)
	_check(absf(_rms(f, 1000, 8000) - 1.0 / sqrt(2.0)) < 0.03, "音量 +6dB で 2 倍 (%.3f)" % _rms(f, 1000, 8000))
	# 逆再生: 0.05〜0.45 を反転 → 先頭が 2 つ目の音の終わり（振幅 0.5）、最後のほうが 1 つ目（0.2）
	e.load_sample_edit(7, _path, {"start": 0.05, "end": 0.45, "reverse": true})
	f = _render(e, 60, RATE)
	_check(absf(_rms(f, 200, 2000) - 0.5 / sqrt(2.0)) < 0.03 and _rms(f, 3000, 6000) < 0.01 and absf(_rms(f, 7000, 15000) - 0.2 / sqrt(2.0)) < 0.02, "逆再生 (%.3f / %.3f)" % [_rms(f, 200, 2000), _rms(f, 7000, 15000)])
	# ピッチ +12 半音: 長さが半分
	e.load_sample_edit(7, _path, {"start": 0.4, "end": 0.6, "tune": 12.0})
	f = _render(e, 60, RATE)
	_check(absi(_length(f) - RATE / 10) < 200, "ピッチ +12 で倍速（長さ半分 %d）" % _length(f))
	# チョップ: 3 つの断片 → C4 / C#4 / D4。2 つ目は逆再生
	e.load_sample_edit(7, _path, {"slices": [{"start": 0.1, "end": 0.3}, {"start": 0.4, "end": 0.6, "reverse": true}, {"start": 0.7, "end": 0.9}], "slice_key": 60, "one_shot": true})
	var r := []
	for k in [60, 61, 62]:
		r.append(_rms(_render(e, k, RATE / 4), 1000, 8000))
	_check(absf(r[0] - 0.2 / sqrt(2.0)) < 0.02 and absf(r[1] - 0.5 / sqrt(2.0)) < 0.03 and absf(r[2] - 0.8 / sqrt(2.0)) < 0.04, "断片ごとに別の鍵盤 %s" % [r])
	_check(_length(_render(e, 63, RATE / 4)) == 0, "断片の無い鍵盤は鳴らない")

	print("[note reverse] ノートごとの逆再生")
	# 0.05〜0.45（無音 → 0.2 の音 → 無音 → 0.5 の音）。順再生の頭は無音、ノートの逆再生なら頭が 0.5 の音
	e.load_sample_edit(7, _path, {"start": 0.05, "end": 0.45, "one_shot": true})
	var fwd := _render(e, 60, RATE / 2)
	var rev := _render(e, 60, RATE / 2, true)
	_check(_rms(fwd, 100, 1800) < 0.01 and absf(_rms(rev, 200, 1800) - 0.5 / sqrt(2.0)) < 0.03, "ノートの逆再生で後ろから鳴る (%.3f → %.3f)" % [_rms(fwd, 100, 1800), _rms(rev, 200, 1800)])
	var tail := int(RATE * 0.4) # 切り取った長さ 0.4 秒の最後の 0.04 秒（順再生は 0.5 の音、逆再生は元の頭の無音）
	_check(_rms(fwd, tail - 1700, tail - 200) > 0.3 and _rms(rev, tail - 1700, tail - 200) < 0.01, "終わりも入れ替わる（順: 音あり / 逆: 無音）")
	# 断片がもともと逆再生なら、ノートの逆再生で順方向に戻る
	e.load_sample_edit(7, _path, {"slices": [{"start": 0.05, "end": 0.45, "reverse": true}], "slice_key": 60, "one_shot": true})
	var back := _render(e, 60, RATE / 2, true)
	_check(_rms(back, 100, 1800) < 0.01, "逆再生の断片をノートで逆再生すると順方向")
	var rr := _render(e, 60, RATE / 2, false)
	_check(absf(_rms(rr, 200, 1800) - 0.5 / sqrt(2.0)) < 0.03, "同じ断片を、別のノートでは逆再生のまま鳴らせる")


func _test_ui() -> void:
	print("[ui] サンプルのタブ")
	var p: SongProject = pm.project
	var rack = main.find_children("*", "ChannelRack", true, false)[0]
	rack.add_channel_from_file(_path)
	var ch: ChannelData = p.channels[p.channels.size() - 1]
	pm.select_channel(ch.id)
	main._show_tab(main.TAB_SAMPLE)
	await process_frame
	var ed = main.find_children("*", "SampleEditor", true, false)[0]
	var wv = ed.waveform
	wv.size = Vector2(1000, 200)
	_check(ed._body.visible and not ed._empty.visible, "WAV のチャンネルで編集画面が出る")
	_check(not ch.has_edits() and ch.to_dict("").get("edit", {}).is_empty(), "最初は編集なし（保存にも書かない）")

	# 始まりのつまみをドラッグ（0 → 0.25）
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = Vector2(1, 5)
	wv._gui_input(ev)
	var mv := InputEventMouseMotion.new()
	mv.position = Vector2(250, 5)
	wv._gui_input(mv)
	ev = ev.duplicate()
	ev.pressed = false
	ev.position = Vector2(250, 5)
	wv._gui_input(ev)
	_check(absf(ch.sample_start - 0.25) < 0.002 and ch.has_edits(), "始まりのつまみをドラッグ (%.3f)" % ch.sample_start)
	um.undo()
	_check(ch.sample_start == 0.0, "1 回の Undo で戻る")

	# つまみ（ピッチ）と逆再生のチェック
	pm.update_channel(ch, {"pitch": 5.0})
	ed._refresh()
	_check(is_equal_approx(ed._controls["pitch"].get_knob().value, EffectCatalog.value_to_norm(ed.PARAMS[0], 5.0)), "ピッチのつまみに反映")
	ed._reverse.button_pressed = true
	_check(ch.reverse, "逆再生のチェック")
	um.undo()
	um.undo()

	# チョップ: 等分・言葉の頭・拍
	ed.chop_equal(4)
	_check(ch.slices.size() == 4 and absf(ch.slices[1].start - 0.25) < 0.001, "4 等分")
	ed.chop_by_onsets()
	_check(ch.slices.size() == 4 and absf(ch.slices[1].start - 0.1) < 0.01, "言葉の頭で切る（0.1 / 0.4 / 0.7 → 断片 4 つ）")
	um.undo()
	_check(ch.slices.size() == 4 and absf(ch.slices[1].start - 0.25) < 0.001, "Undo で前のチョップに戻る")
	ed.chop_by_beats(0.5) # 120BPM の半拍 = 0.25 秒
	_check(ch.slices.size() == 4 and absf(ch.slices[2].start - 0.5) < 0.001, "拍で切る（半拍ごと）")

	# 波形のダブルクリックで切れ目を足す・右クリックの逆再生・切れ目を消す
	wv.add_cut(0.6)
	_check(ch.slices.size() == 5, "切れ目を足す")
	wv._menu_pos = 0.65
	wv._on_menu(wv.Menu.REVERSE_SLICE)
	var rev_i := -1
	for i in ch.slices.size():
		if ch.slices[i].reverse:
			rev_i = i
	_check(rev_i == 3, "右クリックで断片 4 を逆再生")
	var before := ch.slices.duplicate(true)
	um.undo()
	_check(not ch.slices.any(func(s: Dictionary) -> bool: return s.reverse), "逆再生の Undo（履歴の配列は書き換えない）")
	um.redo()
	_check(ch.slices == before, "Redo")

	# ノートごとの逆再生（ピアノロールのボタン・R キー・コピー・保存）
	var pat: PatternData = pm.current_pattern()
	main._show_tab(main.TAB_PIANO_ROLL)
	await process_frame
	var roll = main.find_children("*", "PianoRoll", true, false)[0]
	var view = roll.view
	var a := NoteData.create(ch.id, 0, 96, ChannelData.SLICE_KEY)
	var b := NoteData.create(ch.id, 96, 96, ChannelData.SLICE_KEY)
	pm.edit_notes("テスト", pat, [a, b] as Array[NoteData], [] as Array[NoteData])
	view.selection = [b] as Array[NoteData]
	_check(not roll._edit_buttons.reverse.disabled, "選ぶと「↺ 逆再生」が押せる")
	roll._edit_buttons.reverse.pressed.emit()
	_check(b.reverse and not a.reverse, "同じ断片の 2 つ目だけ逆再生")
	var evs := SequenceCompiler.compile_pattern(p, pat).filter(func(x: Dictionary) -> bool: return x.sample == ch.id)
	_check(evs.size() == 2 and not evs[0].reverse and evs[1].reverse, "エンジンへのイベントにも逆再生")
	um.undo()
	_check(not b.reverse, "逆再生の Undo")
	var key_ev := InputEventKey.new()
	key_ev.keycode = KEY_R
	key_ev.pressed = true
	view._gui_input(key_ev)
	_check(b.reverse, "R キーでも切り替え")
	view._gui_input(key_ev)
	_check(not b.reverse, "もう一度で戻る")
	view._gui_input(key_ev)
	view.copy_selection()
	view.paste(384)
	_check(view.selection.size() == 1 and view.selection[0].reverse, "コピー・貼り付けでも逆再生が残る")
	view.duplicate_selection()
	_check(view.selection[0].reverse, "複製でも残る")
	_check(b.to_dict().get("rev", false) and NoteData.from_dict(b.to_dict()).reverse and not a.to_dict().has("rev"), "保存（逆再生のときだけ rev を書く）")
	pm.edit_notes("後片付け", pat, [] as Array[NoteData], pat.notes_for_channel(ch.id))
	main._show_tab(main.TAB_SAMPLE)
	await process_frame

	# ピアノロールに並べる
	var n_before := pat.notes.size()
	ed.place_slices_in_pattern()
	var added := pat.notes.slice(n_before)
	_check(added.size() == ch.slices.size() and added[0].key == ChannelData.SLICE_KEY and added[1].key == ChannelData.SLICE_KEY + 1, "断片をノートとして並べる")
	_check(added[2].tick == 96, "元の時間どおりの位置（0.5 秒 = 120BPM の 1 拍 = 96 tick） (%d)" % added[2].tick)
	um.undo()

	# 鳴る（エンジンにチョップが読み込まれている）
	var e := SongRenderer.create_engine(p)
	_check(e != null, "書き出し用のエンジンにも読み込める")

	# 保存して開き直す
	var save := ProjectSettings.globalize_path("res://tests/out/edit_song.sfxproj")
	pm.save_project(save)
	pm.new_project()
	pm.open_project(save)
	var again: ChannelData = pm.project.channels.filter(func(c: ChannelData) -> bool: return c.sample_path == _path)[0]
	_check(again.slices.size() == 5 and again.slices[3].reverse and absf(again.slices[2].start - 0.5) < 0.0001, "チョップと逆再生の印が保存される")

	# サンプルを差し替えたら編集は元に戻る
	pm.select_channel(again.id)
	rack.replace_sample(again, "res://samples/kit_basic/kick.wav")
	_check(not again.has_edits(), "サンプルを差し替えると編集はリセット")
