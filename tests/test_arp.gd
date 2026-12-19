extends SceneTree
## アルペジエーター: エンジンの刻み（並び方・速さ・長さ・オクターブ・曲の拍にそろう・止まっているときの鍵盤）、
## チャンネルの設定・保存・書き出し、ピアノロールの設定の行と Undo。
## 実行: Godot --headless --path . -s res://tests/test_arp.gd

const RATE := 44100
const PPQ := 96
const BPM := 120.0
const STEP := RATE / 8 ## 120BPM の 1/16 = 0.125 秒
const ID := 5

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
	_test_engine()
	_test_live()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	await process_frame
	await _test_ui()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


## サイン波・アタックの速い素直な音（高さを測りやすい）
func _engine(p_arp: Dictionary) -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_tempo(BPM)
	e.set_ppq(PPQ)
	e.set_synth(ID, {"osc1_wave": 3, "osc1_level": 1.0, "cutoff": 20000.0, "amp_attack": 0.5, "amp_sustain": 1.0, "amp_release": 5.0, "volume": 0.5, "spread": 0.0})
	var a := {"on": true, "mode": 0, "beats": 0.25, "gate": 0.5, "octaves": 1}
	a.merge(p_arp, true)
	e.set_arp(ID, a)
	return e


## p_keys を tick 0 から p_ticks の長さで押さえて鳴らす
func _play(e: SfxEngineStream, p_keys: Array, p_ticks: int, p_frames: int) -> PackedVector2Array:
	var ev := []
	for k in p_keys:
		ev.append({"tick": 0, "length": p_ticks, "sample": ID, "key": k, "channel": ID, "velocity": 1.0})
	e.set_sequence(ev)
	e.transport_play()
	return e.render_offline(p_frames, RATE)


## 区間の高さ（ゼロ交差から。音が無ければ 0）をノート番号に
func _key(f: PackedVector2Array, from: int, to: int) -> float:
	var xs := []
	for i in range(from + 1, to):
		if f[i - 1].x <= 0.0 and f[i].x > 0.0:
			xs.append(i)
	if xs.size() < 3:
		return 0.0
	var hz := float(xs.size() - 1) * RATE / float(xs[-1] - xs[0])
	return 69.0 + 12.0 * log(hz / 440.0) / log(2.0)


func _rms(f: PackedVector2Array, from: int, to: int) -> float:
	var s := 0.0
	for i in range(from, to):
		s += f[i].x * f[i].x
	return sqrt(s / maxf(1.0, to - from))


## 1 歩ずつの高さ（四捨五入したノート番号。鳴っていなければ 0）
func _steps(f: PackedVector2Array, p_count: int, p_step := STEP) -> Array:
	var out := []
	for i in p_count:
		var k := _key(f, i * p_step + 300, i * p_step + p_step / 2 - 200)
		out.append(roundi(k) if k > 0.0 else 0)
	return out


func _test_engine() -> void:
	print("[engine] 刻み方")
	var chord := [60, 64, 67]
	var f := _play(_engine({}), chord, PPQ * 2, STEP * 8) # 2 拍 = 1/16 が 8 歩
	_check(_steps(f, 8) == [60, 64, 67, 60, 64, 67, 60, 64], "上がる: C E G を 1/16 で繰り返す %s" % [_steps(f, 8)])
	_check(_rms(f, STEP / 2 + 400, STEP - 400) < 0.01 and _rms(f, 300, STEP / 2 - 300) > 0.2, "長さ 50%: 1 歩の後ろ半分は鳴らない")
	f = _play(_engine({"mode": 1}), chord, PPQ, STEP * 4)
	_check(_steps(f, 4) == [67, 64, 60, 67], "下がる %s" % [_steps(f, 4)])
	f = _play(_engine({"mode": 2, "octaves": 2}), chord, PPQ * 3, STEP * 12)
	_check(_steps(f, 12) == [60, 64, 67, 72, 76, 79, 76, 72, 67, 64, 60, 64], "上下・2 オクターブ %s" % [_steps(f, 12)])
	var played := _engine({"mode": 3})
	played.set_sequence([{"tick": 0, "length": PPQ, "sample": ID, "key": 67, "channel": ID}, {"tick": 0, "length": PPQ, "sample": ID, "key": 60, "channel": ID}])
	played.transport_play()
	f = played.render_offline(STEP * 4, RATE)
	_check(_steps(f, 4) == [67, 60, 67, 60], "弾いた順（並んでいる順） %s" % [_steps(f, 4)])
	f = _play(_engine({"mode": 5, "gate": 0.25}), [60], PPQ, STEP * 4)
	var hits := TestUtil.detect_onsets(f, 0.01, 200)
	_check(hits.size() == 4 and absi(hits[1] - STEP) < 40, "和音で刻む: 1/16 ごとに鳴り直す (%d 回)" % hits.size())
	f = _play(_engine({"beats": 0.5}), chord, PPQ, STEP * 8)
	_check(_steps(f, 4, STEP * 2).slice(0, 2) == [60, 64], "速さ 1/8 %s" % [_steps(f, 2, STEP * 2)])
	f = _play(_engine({"mode": 4}), chord, PPQ * 4, STEP * 16)
	var rnd := _steps(f, 16)
	_check(rnd.all(func(k: int) -> bool: return k in chord) and rnd.count(60) > 0 and rnd.count(67) > 0, "ランダムでも押さえた音だけ %s" % [rnd])

	# 和音を離したら止まる・曲の拍にそろう
	f = _play(_engine({}), chord, PPQ, STEP * 8) # 1 拍だけ押さえる
	_check(_rms(f, STEP * 4 + 200, STEP * 8) < 0.001, "和音を離したら止まる")
	var late := _engine({})
	late.set_sequence([{"tick": 10, "length": PPQ * 2, "sample": ID, "key": 60, "channel": ID}, {"tick": 10, "length": PPQ * 2, "sample": ID, "key": 72, "channel": ID}])
	late.transport_play()
	f = late.render_offline(STEP * 4, RATE)
	hits = TestUtil.detect_onsets(f, 0.01, 200)
	_check(hits.size() >= 2 and absi(hits[0] - STEP) < 40, "拍の途中で押さえると、次の 1/16 の拍から鳴る (%d)" % (hits[0] if hits.size() > 0 else -1))
	var off := _engine({"on": false})
	f = _play(off, chord, PPQ, STEP * 2)
	_check(TestUtil.detect_onsets(f, 0.01, 200).size() == 1 and _rms(f, STEP, STEP * 2) > 0.3, "オフなら和音のまま、伸ばして鳴る")


func _test_live() -> void:
	print("[engine] 止まっているときの鍵盤")
	var e := _engine({})
	e.live_note_on(ID, 60, 1.0, 0)
	e.live_note_on(ID, 67, 1.0, 0)
	var f := e.render_offline(STEP * 4, RATE)
	_check(_steps(f, 4) == [60, 67, 60, 67], "押さえた瞬間から刻む %s" % [_steps(f, 4)])
	e.live_note_off(ID, 60)
	f = e.render_offline(STEP * 2, RATE)
	_check(_steps(f, 2) == [67, 67], "離した音は抜ける %s" % [_steps(f, 2)])
	e.live_note_off(ID, 67)
	f = e.render_offline(STEP * 2, RATE)
	_check(_rms(f, 600, STEP * 2) < 0.001, "全部離すと止まる")
	e.set_synth(ID, {"osc1_wave": 0, "volume": 0.5}) # 音色を変えても設定は残る
	e.live_note_on(ID, 60, 1.0, 0)
	f = e.render_offline(STEP * 2, RATE)
	_check(TestUtil.detect_onsets(f, 0.01, 200).size() == 2, "音色を変えてもアルペジエーターは残る")
	e.all_notes_off()


func _test_ui() -> void:
	print("[ui] ピアノロールの設定")
	var p: SongProject = pm.project
	var ch: ChannelData = pm.add_synth_channel("アルペジオ", "Arp Pluck")
	main._show_tab(main.TAB_PIANO_ROLL)
	await process_frame
	var roll = main.find_children("*", "PianoRoll", true, false)[0]
	_check(not roll._arp_row.visible, "設定の行は、はじめはしまってある")
	roll._arp_button.button_pressed = true
	_check(roll._arp_row.visible and roll._arp_mode.disabled, "「♫ アルペジオ」で出す（オフの間は選べない）")
	roll._arp_on.button_pressed = true
	_check(ch.arp_on and not roll._arp_mode.disabled and roll._arp_button.text.contains("オン"), "オンにすると、ボタンにも出る")
	roll._arp_mode.item_selected.emit(2)
	roll._arp_rate.item_selected.emit(1)
	roll._arp_oct.item_selected.emit(1)
	roll._arp_gate.value = 0.8
	_check(ch.arp_mode == 2 and ch.arp_rate == 1 and ch.arp_octaves == 2 and is_equal_approx(ch.arp_gate, 0.8), "並び・速さ・オクターブ・長さ")
	var back := ChannelData.from_dict(JSON.parse_string(JSON.stringify(ch.to_dict(""))), "")
	_check(back.arp_values() == ch.arp_values(), "保存して読み込める")
	_check(ChannelData.new().to_dict("").get("arp", {}).is_empty(), "使っていなければ保存しない")
	for i in 4:
		um.undo()
	_check(ch.arp_on and ch.arp_mode == 0 and ch.arp_octaves == 1, "1 つずつ Undo できる")
	var piano: ChannelData = p.channels[0]
	pm.select_channel(piano.id)
	_check(not roll._arp_on.button_pressed and roll._arp_button.text == "♫ アルペジオ", "チャンネルを切り替えると、そのチャンネルの設定になる")
	pm.select_channel(ch.id)

	# 書き出しにも効く: 1 拍の C+G を 1/16 で
	for c in p.channels.duplicate():
		if c != ch:
			pm.remove_channel(c)
	var pat: PatternData = pm.current_pattern()
	pm.edit_notes("和音", pat, [NoteData.create(ch.id, 0, PPQ, 60, 1.0), NoteData.create(ch.id, 0, PPQ, 67, 1.0)] as Array[NoteData], [] as Array[NoteData])
	pm.update_channel(ch, {"synth": {"osc1_wave": 3, "osc1_level": 1.0, "cutoff": 20000.0, "amp_attack": 0.5, "amp_sustain": 1.0, "amp_release": 5.0, "volume": 0.5}})
	pm.edit_clips("置く", [ClipData.create(0, 0, pat.id)] as Array[ClipData], p.clips.duplicate())
	var r := SongRenderer.new(p)
	while not r.step():
		pass
	var step := RATE * 60 / int(p.bpm) / 4
	var hits := TestUtil.detect_onsets(r.frames, 0.01, 200)
	var even := hits.size() == 4 and hits[0] < 100
	for i in hits.size():
		even = even and absi(hits[i] - hits[0] - i * step) < 10
	_check(even, "書き出した曲でも 1/16 で刻む %s" % [hits])
	_check(_steps(r.frames, 4, step) == [60, 67, 60, 67], "高さも順番どおり %s" % [_steps(r.frames, 4, step)])
