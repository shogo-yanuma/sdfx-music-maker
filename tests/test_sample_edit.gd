extends SceneTree
## サンプルの編集（非破壊）: エンジンの切り取り・逆再生・音量・ピッチ・チョップ・波形・立ち上がりの検出、
## 音程補正（ケロケロ）・画面（サンプルのタブ）の操作・Undo・ピアノロールへの並べ・保存。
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
	_test_tune()
	_test_warp()
	_test_tempo()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	await process_frame
	await _test_ui()
	await _test_tempo_ui()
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


## 音程の揺れた声の代わり（倍音つき・ビブラート）。0.5 秒ずつ C4+30 セント → D4+30 → E4-35、間に 0.1 秒の息（雑音）
func _make_singing() -> String:
	var f := PackedVector2Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var ph := 0.0
	for m in [60.3, -1.0, 62.3, -1.0, 63.65]:
		var n := RATE / 2 if m > 0.0 else RATE / 10
		for i in n:
			var v := 0.0
			if m > 0.0:
				var note: float = m + 0.25 * sin(TAU * 5.5 * i / RATE)
				ph += 440.0 * pow(2.0, (note - 69.0) / 12.0) / RATE
				for h in range(1, 9):
					v += sin(TAU * h * ph) / h
				v *= 0.25 * clampf(minf(i, n - i) / 400.0, 0.0, 1.0)
			else:
				v = rng.randf_range(-0.05, 0.05)
			f.append(Vector2(v, v))
	var p := ProjectSettings.globalize_path("res://tests/out/edit_singing.wav")
	TestUtil.save_wav(f, RATE, p)
	return p


## p_opts で補正して鳴らした音を保存し、その高さ（5ms ごと）を返す
func _tuned_pitch(p_engine: SfxEngineStream, p_path: String, p_opts: Dictionary, p_out: String) -> PackedFloat32Array:
	var frames := int(p_engine.get_sample_info(p_path).frames)
	p_engine.load_sample_edit(7, p_path, {"one_shot": true, "autotune": p_opts})
	var out := ProjectSettings.globalize_path("res://tests/out/" + p_out)
	var f := _render(p_engine, 60, frames)
	TestUtil.save_wav(f, RATE, out)
	return p_engine.get_pitch(out)


## 一番近い許された音からの外れ（半音）の、小さいほうから p_rank（0..1）の値
func _off_scale(p_pitch: PackedFloat32Array, p_mask: int, p_rank: float) -> float:
	var off := []
	for m in p_pitch:
		if m < 0.0:
			continue
		var best := 99.0
		for k in range(int(m) - 12, int(m) + 13):
			if (p_mask >> posmod(k, 12)) & 1:
				best = minf(best, absf(m - k))
		off.append(best)
	off.sort()
	return off[int((off.size() - 1) * p_rank)] if not off.is_empty() else 99.0


func _test_tune() -> void:
	print("[tune] 音程補正（ケロケロ）")
	var path := _make_singing()
	var e := _new_engine()
	var raw := e.get_pitch(path)
	var voiced := Array(raw).filter(func(m: float) -> bool: return m >= 0.0).size()
	_check(absi(voiced - 300) < 25, "声の所だけ音程を見つける（1.5 秒 = 300 フレーム） (%d)" % voiced)
	_check(absf(raw[50] - 60.3) < 0.3 and raw[110] < 0.0, "高さ (%.2f)、息の所は音程なし" % raw[50])
	_check(_off_scale(raw, 0xfff, 0.5) > 0.2, "補正前は音階から外れている (%.2f 半音)" % _off_scale(raw, 0xfff, 0.5))
	_check(e.guess_major_key(path) == 0, "C・D・E の声からキー C を推定")
	_check(e.guess_major_key(_path.replace("edit_voice", "nothing_here")) == -1, "読めないファイルは -1")

	var major := 0xab5 # C メジャー
	var hard := _tuned_pitch(e, path, {"scale_mask": major, "speed": 0.0, "mix": 1.0}, "edit_tuned.wav")
	_check(_off_scale(hard, major, 0.9) < 0.04, "最速: ビブラートも消えて音階にぴったり (9 割が %.3f 半音以内)" % _off_scale(hard, major, 0.9))
	_check(absf(hard[50] - 60.0) < 0.05 and absf(hard[170] - 62.0) < 0.05 and absf(hard[290] - 64.0) < 0.05, "C4・D4・E4 になる (%.2f / %.2f / %.2f)" % [hard[50], hard[170], hard[290]])
	var penta := _tuned_pitch(e, path, {"scale_mask": 1 << 7, "speed": 0.0, "mix": 1.0}, "edit_tuned_g.wav")
	_check(_off_scale(penta, 1 << 7, 0.5) < 0.05, "1 つの音だけにもできる（G） (%.2f)" % penta[50])
	var soft := _tuned_pitch(e, path, {"scale_mask": major, "speed": 80.0, "mix": 1.0}, "edit_tuned_soft.wav")
	_check(_off_scale(soft, major, 0.5) > 0.05, "遅くすると揺れが残る (%.2f 半音)" % _off_scale(soft, major, 0.5))

	var plain := _render_opts(e, path, {})
	var tuned := _render_opts(e, path, {"scale_mask": major, "speed": 0.0, "mix": 1.0})
	var dry := _render_opts(e, path, {"scale_mask": major, "speed": 0.0, "mix": 0.0})
	_check(_length(tuned) == _length(plain) and absf(_rms(tuned, 4000, 20000) / _rms(plain, 4000, 20000) - 1.0) < 0.1, "長さと音量は変わらない")
	_check(_max_diff(plain, tuned, 23000, 25500) < 1e-4, "息の所は元のまま")
	_check(_max_diff(plain, dry, 0, plain.size()) < 1e-4 and _max_diff(plain, tuned, 4000, 20000) > 0.05, "かかり具合 0% なら元の声")


## ピッチと長さを別々に変える（warp）
func _test_warp() -> void:
	print("[warp] 長さを保つピッチ・音程を保つ長さ")
	var path := ProjectSettings.globalize_path("res://tests/out/edit_singing.wav") # _test_tune で作った歌声（C・D・E、間に息）
	var e := _new_engine()
	var n := int(e.get_sample_info(path).frames)
	var up := _warp(e, path, {"semitones": 3.0, "stretch": 1.0}, n * 2, "warp_up.wav")
	_check(absi(_length(up.frames) - n) < 200, "ピッチ +3: 長さは同じ (%d / %d)" % [_length(up.frames), n])
	_check(absf(_mid(up.pitch, 20, 80) - 63.3) < 0.1 and absf(_mid(up.pitch, 260, 310) - 66.65) < 0.1, "高さは 3 半音上 (%.2f / %.2f)" % [_mid(up.pitch, 20, 80), _mid(up.pitch, 260, 310)])
	var down := _warp(e, path, {"semitones": -4.0, "stretch": 1.0}, n * 2, "warp_down.wav")
	_check(absf(_mid(down.pitch, 20, 80) - 56.3) < 0.1, "ピッチ -4 (%.2f)" % _mid(down.pitch, 20, 80))
	for s: float in [1.3, 0.75]:
		var w := _warp(e, path, {"semitones": 0.0, "stretch": s}, n * 2, "warp_len.wav")
		var third := [_mid(w.pitch, int(20 * s), int(80 * s)), _mid(w.pitch, int(260 * s), int(310 * s))]
		var raw := e.get_pitch(path)
		_check(absi(_length(w.frames) - int(n * s)) < 300 and absf(third[0] - _mid(raw, 20, 80)) < 0.1 and absf(third[1] - _mid(raw, 260, 310)) < 0.1,
			"長さ %d%%: 高さは同じで、音の並びも同じ割合でずれる (%.2f / %.2f、元 %.2f / %.2f、長さ %d / %d)" % [s * 100, third[0], third[1], _mid(raw, 20, 80), _mid(raw, 260, 310), _length(w.frames), int(n * s)])
		var plain := _rms(_render_opts(e, path, {}), 4000, 18000)
		_check(absf(_rms(w.frames, int(4000 * s), int(18000 * s)) / plain - 1.0) < 0.12, "音量は変わらない")
	e.load_sample_edit(7, path, {"one_shot": true, "autotune": {"scale_mask": 0xab5, "speed": 0.0, "mix": 1.0}, "warp": {"semitones": 2.0, "stretch": 1.2}})
	var both := _render(e, 60, n * 2)
	TestUtil.save_wav(both, RATE, ProjectSettings.globalize_path("res://tests/out/warp_both.wav"))
	var bp := e.get_pitch(ProjectSettings.globalize_path("res://tests/out/warp_both.wav"))
	_check(absf(_mid(bp, 24, 96) - 62.0) < 0.05 and absi(_length(both) - int(n * 1.2)) < 300, "ケロケロと一緒に使える（補正してから +2） (%.2f)" % _mid(bp, 24, 96))

	# 声ではないもの: 0.5 秒ごとの打音（ノイズ）＋和音
	var f := PackedVector2Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for i in RATE * 2:
		var t := fmod(float(i) / RATE, 0.5)
		var v := rng.randf_range(-0.6, 0.6) * exp(-t * 40.0)
		f.append(Vector2(v, v))
	var beat := ProjectSettings.globalize_path("res://tests/out/warp_beat.wav")
	TestUtil.save_wav(f, RATE, beat)
	var slow := _warp(e, beat, {"semitones": -5.0, "stretch": 1.25}, RATE * 3, "warp_beat_slow.wav")
	var hits := e.detect_onsets(ProjectSettings.globalize_path("res://tests/out/warp_beat_slow.wav"), 0.5)
	var ok := hits.size() == 4
	for i in hits.size():
		ok = ok and absf(hits[i] * 3.0 - i * 0.625) < 0.03
	_check(ok, "声でない素材も、打音の間隔が 1.25 倍になる（%d 打）" % hits.size())
	f.clear()
	for i in RATE * 2:
		var t := float(i) / RATE
		var v := 0.2 * (sin(TAU * 261.63 * t) + sin(TAU * 370.0 * t) + sin(TAU * 493.9 * t))
		f.append(Vector2(v, v))
	var chord := ProjectSettings.globalize_path("res://tests/out/warp_chord.wav")
	TestUtil.save_wav(f, RATE, chord)
	var high := _warp(e, chord, {"semitones": 12.0, "stretch": 1.0}, RATE * 3, "warp_chord_up.wav")
	var g := [_goertzel(high.frames, 523.25), _goertzel(high.frames, 740.0), _goertzel(high.frames, 987.8), _goertzel(high.frames, 261.63)]
	_check(absi(_length(high.frames) - RATE * 2) < 300 and g[0] > 0.07 and g[1] > 0.07 and g[2] > 0.07 and g[3] < 0.02, "和音も長さを保って 1 オクターブ上がる (%.2f %.2f %.2f / 元の高さ %.2f)" % g)


func _warp(p_engine: SfxEngineStream, p_path: String, p_warp: Dictionary, p_frames: int, p_out: String) -> Dictionary:
	p_engine.load_sample_edit(7, p_path, {"one_shot": true, "warp": p_warp})
	var out := ProjectSettings.globalize_path("res://tests/out/" + p_out)
	var f := _render(p_engine, 60, p_frames)
	TestUtil.save_wav(f, RATE, out)
	var fresh := _new_engine() # 同じ名前で書き直したファイルを、前の音のまま調べないように
	return {"frames": f, "pitch": fresh.get_pitch(out)}


## フレーム [from, to) の音程の真ん中の値
func _mid(p_pitch: PackedFloat32Array, p_from: int, p_to: int) -> float:
	var a := Array(p_pitch.slice(p_from, p_to)).filter(func(m: float) -> bool: return m >= 0.0)
	a.sort()
	return a[a.size() / 2] if not a.is_empty() else -1.0


## p_hz の成分の大きさ（0.5〜1.5 秒）
func _goertzel(p_frames: PackedVector2Array, p_hz: float) -> float:
	# 断片のつなぎ目で位相がずれても測れるよう、50ms ごとに測って平均する
	var sum := 0.0
	var block := RATE / 20
	for b in 20:
		var re := 0.0
		var im := 0.0
		for i in block:
			var v := p_frames[RATE / 2 + b * block + i].x
			re += v * cos(TAU * p_hz * i / RATE)
			im += v * sin(TAU * p_hz * i / RATE)
		sum += 2.0 * sqrt(re * re + im * im) / block
	return sum / 20.0


func _render_opts(p_engine: SfxEngineStream, p_path: String, p_tune: Dictionary) -> PackedVector2Array:
	p_engine.load_sample_edit(7, p_path, {"one_shot": true, "autotune": p_tune})
	return _render(p_engine, 60, int(p_engine.get_sample_info(p_path).frames))


func _max_diff(a: PackedVector2Array, b: PackedVector2Array, from: int, to: int) -> float:
	var d := 0.0
	for i in range(from, to):
		d = maxf(d, absf(a[i].x - b[i].x))
	return d


func _test_tempo() -> void:
	print("[model] 曲のテンポに合わせる")
	_check(TempoFit.bpm_from_name("C:/a/Loop_140bpm_Am.wav") == 140.0 and TempoFit.bpm_from_name("BPM 92.5 drums.wav") == 92.5 and TempoFit.bpm_from_name("174 BPM break.wav") == 174.0, "ファイル名の BPM を読む")
	_check(TempoFit.bpm_from_name("loop_128_2.wav", 7.5) == 128.0 and TempoFit.bpm_from_name("loop_128_2.wav", 5.1) == 0.0 and TempoFit.bpm_from_name("録音 5.wav", 10.0) == 0.0, "数字だけなら、長さが拍に合うときだけ信じる")
	var g := TempoFit.guess_from_length(60.0 / 140.0 * 16, 4)
	_check(absf(g.bpm - 140.0) < 0.001 and g.bars == 4, "長さから見当を付ける（4 小節 = 140 BPM）")
	var ch := ChannelData.new()
	_check(is_equal_approx(TempoFit.stretch_for(ch, 140.0, 128.0), 1.09375), "140 → 128 BPM は約 109%")
	_check(is_equal_approx(TempoFit.stretch_for(ch, 174.0, 80.0), 1.0875), "2 倍を超えるときは、半分のテンポとみなす")
	ch.pitch = 12.0
	_check(is_equal_approx(TempoFit.stretch_for(ch, 100.0, 100.0), 2.0), "早回しのピッチで縮む分を打ち消す")


## 140 BPM の 2 小節のループ（1 拍ごとの打音）を、128 BPM の曲に合わせる
func _test_tempo_ui() -> void:
	print("[ui] 曲のテンポに合わせる")
	var f := PackedVector2Array()
	var beat := 60.0 / 140.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in int(beat * 8 * RATE):
		var v := rng.randf_range(-0.6, 0.6) * exp(-fmod(float(i) / RATE, beat) * 40.0)
		f.append(Vector2(v, v))
	var path := ProjectSettings.globalize_path("res://tests/out/tempo_loop.wav")
	TestUtil.save_wav(f, RATE, path)
	pm.new_project()
	pm.set_bpm(128.0)
	var ch: ChannelData = pm.add_channel("ループ", path)
	main._show_tab(main.TAB_SAMPLE)
	await process_frame
	var ed = main.find_children("*", "SampleEditor", true, false)[0]
	ed._tempo.pressed.emit()
	var dlg = ed.tempo_dialog
	_check(dlg.visible and absf(dlg.bpm_box.value - 140.0) < 0.02, "長さから 140 BPM と見当を付ける (%.2f)" % dlg.bpm_box.value)
	dlg.set_bars(1)
	_check(absf(dlg.bpm_box.value - 70.0) < 0.02, "1 小節だとすると 70 BPM")
	dlg.set_bars(2)
	_check(dlg.result.text.contains("109%") and dlg.result.text.contains("8.00 拍"), "結果の表示: %s" % dlg.result.text)
	dlg.confirmed.emit()
	dlg.hide()
	_check(absf(ch.stretch - 1.09375) < 0.0005 and absf(ch.source_bpm - 140.0) < 0.02, "長さが 109% になる")
	var e := _new_engine()
	ChannelLoader.load(e, ch)
	e.preview_note(ch.id, ch.root_key, 1.0)
	var out := ProjectSettings.globalize_path("res://tests/out/tempo_fit.wav")
	TestUtil.save_wav(e.render_offline(RATE * 4, RATE), RATE, out)
	var hits := _new_engine().detect_onsets(out, 0.5)
	var ok := hits.size() == 8
	for i in hits.size():
		ok = ok and absf(hits[i] * 4.0 - i * 60.0 / 128.0) < 0.02
	_check(ok, "打音が 128 BPM の拍に乗る（%d 打）" % hits.size())
	ed.chop_by_beats(1.0)
	_check(ch.slices.size() == 8, "合わせた後に「拍で」切ると 8 拍に分かれる (%d)" % ch.slices.size())
	um.undo()
	_check(ed._tempo.text.contains("合わせる"), "合っているときの表示")
	pm.set_bpm(120.0)
	_check(ed._tempo.text.contains("合わせ直す"), "曲のテンポを変えると「合わせ直す」になる")
	var back := ChannelData.from_dict(JSON.parse_string(JSON.stringify(ch.to_dict(""))), "")
	_check(absf(back.source_bpm - ch.source_bpm) < 0.001, "素材の BPM が保存される")
	um.undo()
	um.undo()
	_check(ch.stretch == 1.0 and ch.source_bpm == 0.0, "1 回の Undo で元の長さに戻る")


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
	_check(is_equal_approx(ch.length_factor(), pow(2.0, -5.0 / 12.0)), "ふつうのピッチは早回し（長さも変わる）")
	ed._keep.button_pressed = true
	_check(ch.keep_length and is_equal_approx(ch.length_factor(), 1.0) and ch.edit_options().warp.semitones == 5.0 and ch.edit_options().tune == 0.0, "「長さを保つ」で長さが変わらなくなる")
	pm.update_channel(ch, {"stretch": 1.25})
	_check(ed._controls["stretch"].value_text() == "125%" and is_equal_approx(ch.length_factor(), 1.25), "長さのつまみ (%s)" % ed._controls["stretch"].value_text())
	var kept := ChannelData.from_dict(ch.to_dict(""), "")
	_check(kept.keep_length and is_equal_approx(kept.stretch, 1.25), "長さの設定が保存される")
	um.undo()
	um.undo()
	_check(not ch.keep_length and is_equal_approx(ch.stretch, 1.0), "元に戻す")
	_check(is_equal_approx(ed._controls["pitch"].get_knob().value, EffectCatalog.value_to_norm(ed.PARAMS[0], 5.0)), "ピッチのつまみに反映")
	ed._reverse.button_pressed = true
	_check(ch.reverse, "逆再生のチェック")
	um.undo()
	um.undo()

	# ケロケロ: オン・声から推定・音階・つまみ
	_check(ed._tune_scale.disabled and ch.edit_options().autotune.is_empty(), "ケロケロは最初はオフ")
	ed._tune_on.button_pressed = true
	_check(ch.tune_on and ch.edit_options().autotune.scale_mask == 0xfff and not ed._tune_scale.disabled and ed._tune_key.disabled, "オンにすると、すべての音が対象（キーは選べない）")
	ed._tune_guess.pressed.emit()
	_check(ch.tune_scale == "major" and not ed._tune_key.disabled and (ch.tune_scale_mask() >> 9) & 1, "声（440Hz = A）から、A を含むメジャーのキーを選ぶ (%d)" % ch.tune_key)
	ed._tune_key.item_selected.emit(9)
	ed._tune_scale.item_selected.emit(ChannelData.TUNE_SCALES.keys().find("minor"))
	_check(ch.tune_scale_mask() == 0xab5, "A マイナーは C メジャーと同じ 7 音 (%x)" % ch.tune_scale_mask())
	ed._controls["tune_speed"].previewed.emit(40.0)
	ed._controls["tune_speed"].committed.emit(40.0, 0.0)
	_check(ed._controls["tune_mix"].value_text() == "100%", "かかり具合の表示 (%s)" % ed._controls["tune_mix"].value_text())
	var d: Dictionary = JSON.parse_string(JSON.stringify(ch.to_dict("")))
	var back := ChannelData.from_dict(d, "")
	_check(back.tune_on and back.tune_key == 9 and back.tune_scale == "minor" and is_equal_approx(back.tune_speed, 40.0) and is_equal_approx(back.tune_mix, 1.0), "保存して読み込める")
	for i in 4: # オン・推定・音階・つまみ（キーは推定と同じ A なので履歴に入らない）
		um.undo()
	_check(not ch.tune_on and not ch.has_edits(), "Undo で元に戻る")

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
	# LiveInput は isolate_settings より前に本物の設定を読むので、PC キーボード演奏がオンだと R が鍵盤になる
	root.get_node("LiveInput").pc_keyboard = false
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
