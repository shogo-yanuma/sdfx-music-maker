extends SceneTree
## ボコーダーの一式（声のチャンネル → シンセに歌わせる）: ボタン・トラック分け・仮の和音・Undo・保存・書き出しの音、ミキサーの案内。
## エフェクト本体の音は test_mixer_engine で見る。
## 実行: Godot --headless --path . -s res://tests/test_vocoder.gd

const RATE := 44100

var _failed := 0
var pm
var um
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
	root.size = Vector2i(1600, 900)
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	await process_frame
	await _test_build()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


## 2 秒の声の代わり（倍音のある A3。0.5 秒ごとに鳴ったり止んだり）
func _make_voice() -> String:
	var f := PackedVector2Array()
	for i in RATE * 2:
		var t := float(i) / RATE
		var v := 0.0
		if fmod(t, 1.0) < 0.5:
			for h in range(1, 12):
				v += 0.15 * sin(TAU * 220.0 * h * t) / h
		f.append(Vector2(v, v))
	var p := ProjectSettings.globalize_path("res://tests/out/vocoder_voice.wav")
	TestUtil.save_wav(f, RATE, p)
	return p


func _rms(f: PackedVector2Array, from: float, to: float) -> float:
	var s := 0.0
	for i in range(int(from * RATE), int(to * RATE)):
		s += f[i].x * f[i].x
	return sqrt(s / ((to - from) * RATE))


## 中身を比べるための文字列（次に使う通し番号は、Undo しても戻らないので除く）
func _snapshot(p: SongProject) -> String:
	var d := p.to_dict("")
	d.erase("next_id")
	return JSON.stringify(d)


func _test_build() -> void:
	print("[vocoder] 声のチャンネルからボコーダーを作る")
	pm.new_project()
	var p: SongProject = pm.project
	for c in p.channels.duplicate(): # 最初から入っているドラムは使わない
		pm.remove_channel(c)
	var voice: ChannelData = pm.add_channel("うた", _make_voice())
	var first: PatternData = pm.current_pattern()
	pm.edit_notes("声を置く", first, [NoteData.create(voice.id, 48, 24, 60, 1.0)] as Array[NoteData], [] as Array[NoteData])
	pm.set_pattern_length(first, 2)
	pm.add_pattern() # 声の無いパターンを開いていても、声のあるパターンに作る
	var before := _snapshot(p)
	var sample_editor = main.find_children("*", "SampleEditor", true, false)[0]
	pm.select_channel(voice.id)
	main._show_tab(main.TAB_SAMPLE)
	await process_frame
	_check(sample_editor.get_combined_minimum_size().x < 1340.0, "サンプルのタブの幅に収まる (%d)" % sample_editor.get_combined_minimum_size().x)
	sample_editor.vocoder_requested.emit(voice)
	var synth: ChannelData = p.channels[p.channels.size() - 1]
	_check(synth.is_synth() and pm.selected_channel() == synth and pm.current_pattern() == first and main._bottom_tabs.current_tab == main.TAB_PIANO_ROLL, "シンセができて、ピアノロールが開く")
	var vt: int = voice.mixer_track
	var st: int = synth.mixer_track
	_check(vt > 0 and st > 0 and vt != st and p.mixer_track(vt).muted and p.mixer_track(vt).name == "うた", "声とシンセが別のトラックになり、元の声は消える (%d / %d)" % [vt, st])
	var fx: EffectData = p.mixer_track(st).effects[0]
	_check(fx.type == "vocoder" and int(fx.params.voice) == vt, "ボコーダーに声のトラックが入る")
	var notes := first.notes_for_channel(synth.id)
	_check(notes.size() == 4 and notes.all(func(n: NoteData) -> bool: return n.tick == 48 and n.length == 384), "声が鳴っている間（2 秒 = 384 tick）だけ和音が並ぶ (%d, %d)" % [notes[0].tick, notes[0].length])
	var scale := [0, 2, 4, 5, 7, 9, 11].map(func(i: int) -> int: return (i + notes[0].key) % 12)
	_check(scale.has(9), "声（A）に合うキーの和音（根音 %s）" % NoteUtil.key_name(notes[0].key))

	# 音: 声のある間だけ鳴る
	pm.edit_clips("置く", [ClipData.create(0, 0, first.id)] as Array[ClipData], p.clips.duplicate())
	var r := SongRenderer.new(p)
	while not r.step():
		pass
	var on := _rms(r.frames, 0.35, 0.7)
	var off := _rms(r.frames, 1.0, 1.2)
	_check(on > 0.03 and off < on * 0.05, "書き出した音も、声のある間だけシンセが鳴る (%.4f / %.4f)" % [on, off])
	um.undo()

	# ミキサーの案内
	main._show_tab(main.TAB_MIXER)
	await process_frame
	var rack = main.find_children("*", "EffectRack", true, false)[0]
	var w: Dictionary = rack._widgets[fx.id]
	_check(w.voice.get_option().get_item_text(vt) == "%d うた" % vt, "トラックの一覧に名前が出る (%s)" % w.voice.get_option().get_item_text(vt))
	_check(w["_mute"].text == "元の声も鳴らす", "元の声は消えている")
	w["_mute"].pressed.emit()
	_check(not p.mixer_track(vt).muted and w["_mute"].text == "元の声を消す", "ボタンで元の声も鳴らせる")
	um.undo()
	w.voice.get_option().item_selected.emit(0)
	_check(not w["_mute"].visible and w["_hint"].text.contains("選んでください"), "声を選んでいなければ案内を出す")
	um.undo()

	# 保存・Undo
	var back := SongProject.from_dict(JSON.parse_string(JSON.stringify(p.to_dict(""))), "")
	_check(back.mixer_track(st).effects[0].type == "vocoder" and int(back.mixer_track(st).effects[0].params.voice) == vt, "保存して読み込める")
	um.undo()
	_check(_snapshot(p) == before, "1 回の Undo ですべて元に戻る")
	um.redo()
	_check(p.mixer_track(st).effects.size() == 1 and first.notes_for_channel(synth.id).size() == 4, "Redo")

	# すでに声だけのトラックなら、そのまま使う
	um.undo()
	pm.set_channel_mixer_track(voice, 20)
	main.make_vocoder(voice)
	_check(voice.mixer_track == 20 and int(p.mixer_track(p.channels[-1].mixer_track).effects[0].params.voice) == 20, "声だけのトラックがあれば、それを使う")

	# 声をどこにも置いていないとき
	um.undo()
	pm.edit_notes("外す", first, [] as Array[NoteData], first.notes_for_channel(voice.id))
	main.make_vocoder(voice)
	_check(main._status.text.contains("置くと"), "声を置いていなければ、置くよう案内する")

	# 空きが無いとき
	um.undo()
	for i in range(1, SongProject.MIXER_TRACKS):
		pm.rename_mixer_track(i, "使用中 %d" % i)
	var count := p.channels.size()
	main.make_vocoder(voice)
	_check(p.channels.size() == count and main._status.text.contains("作れませんでした"), "空きトラックが無ければ何もせず知らせる")
