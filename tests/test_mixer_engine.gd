extends SceneTree
## 音声エンジンのミキサー（トラックへの振り分け・音量・パン・ミュート・メーター）とエフェクトを
## オフライン描画で検証する。
## 実行: Godot --headless --path . -s res://tests/test_mixer_engine.gd

const RATE := 44100
const PPQ := 96
const BPM := 120.0
const FRAMES_PER_BEAT := 22050
const SINE_1K := 100
const SINE_5K := 101
const SINE_60 := 102
const SINE_LOUD := 103

var _failed := 0


func _initialize() -> void:
	_make_sines()
	_test_catalog()
	_test_routing()
	_test_meter()
	_test_filter()
	_test_eq()
	_test_delay()
	_test_reverb()
	_test_sidechain()
	_test_vocoder()
	_test_distortion()
	_test_limiter()
	_test_chorus()
	_test_flanger_phaser()
	_test_bitcrusher()
	_test_trancegate()
	_test_effect_state_kept()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


# ------------------------------------------------------------
# 補助
# ------------------------------------------------------------

func _sine_path(p_name: String) -> String:
	return "res://tests/out/%s.wav" % p_name


func _make_sines() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://tests/out"))
	for spec in [["sine_1k", 1000.0, 0.5], ["sine_5k", 5000.0, 0.5], ["sine_60", 60.0, 0.5], ["sine_loud", 1000.0, 1.0]]:
		var f := PackedVector2Array()
		f.resize(RATE * 3)
		for i in f.size():
			var v: float = spec[2] * sin(TAU * spec[1] * i / RATE)
			f[i] = Vector2(v, v)
		TestUtil.save_wav(f, RATE, _sine_path(spec[0]))


func _new_engine() -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_tempo(BPM)
	e.set_ppq(PPQ)
	TestUtil.load_kit(e)
	e.load_sample(SINE_1K, _sine_path("sine_1k"), 60, false)
	e.load_sample(SINE_5K, _sine_path("sine_5k"), 60, false)
	e.load_sample(SINE_60, _sine_path("sine_60"), 60, false)
	e.load_sample(SINE_LOUD, _sine_path("sine_loud"), 60, false)
	return e


## sample を tick 0 から 4 拍ぶん、track に鳴らして frames 描画する
func _render_note(e: SfxEngineStream, sample: int, track: int, frames: int, extra := []) -> PackedVector2Array:
	var events := [{"tick": 0, "length": PPQ * 4, "sample": sample, "track": track, "velocity": 1.0}]
	events.append_array(extra)
	e.set_sequence(events)
	e.transport_play()
	return e.render_offline(frames, RATE)


func _rms(f: PackedVector2Array, from: int, to: int, ch := 0) -> float:
	var s := 0.0
	to = mini(to, f.size())
	for i in range(from, to):
		var v: float = f[i].x if ch == 0 else f[i].y
		s += v * v
	return sqrt(s / maxf(1.0, to - from))


func _peak(f: PackedVector2Array, from := 0, to := -1) -> float:
	var p := 0.0
	if to < 0:
		to = f.size()
	for i in range(from, to):
		p = maxf(p, maxf(absf(f[i].x), absf(f[i].y)))
	return p


func _db(p_ratio: float) -> float:
	return 20.0 * log(maxf(p_ratio, 1e-9)) / log(10.0)


func _fx(id: int, type: String, params := {}, enabled := true) -> Dictionary:
	return {"id": id, "type": type, "enabled": enabled, "params": params}


# ------------------------------------------------------------
# テスト
# ------------------------------------------------------------

func _test_catalog() -> void:
	print("[catalog]")
	var e := _new_engine()
	var types := []
	for d in e.get_effect_catalog():
		types.append(d.type)
		_check(not (d.params as Array).is_empty(), "%s にパラメータがある" % d.type)
	for t in ["filter", "eq", "delay", "reverb", "compressor", "distortion", "limiter", "chorus", "flanger", "phaser", "bitcrusher", "trancegate", "vocoder"]:
		_check(types.has(t), "カタログに %s" % t)
	_check(e.get_mixer_track_count() == 33, "トラック数 33（マスター＋32）")


func _test_routing() -> void:
	print("[routing] トラックの音量・ミュート・パン・マスター")
	var e := _new_engine()
	var base := _rms(_render_note(e, SINE_1K, 3, RATE / 2), 2000, RATE / 2)
	_check(base > 0.3, "トラック 3 へ送った音が出る (rms %.3f)" % base)

	e = _new_engine()
	e.set_track_params(3, 0.5, 0.0, false)
	var half := _rms(_render_note(e, SINE_1K, 3, RATE / 2), 2000, RATE / 2)
	_check(absf(half / base - 0.5) < 0.02, "音量 0.5 で半分 (比 %.3f)" % (half / base))

	e = _new_engine()
	e.set_track_params(3, 1.0, 0.0, true)
	var muted := _rms(_render_note(e, SINE_1K, 3, RATE / 2), 2000, RATE / 2)
	_check(muted < 1e-6, "ミュートで無音 (rms %.6f)" % muted)

	e = _new_engine()
	e.set_track_params(3, 1.0, 0.0, true)
	var other := _rms(_render_note(e, SINE_1K, 4, RATE / 2), 2000, RATE / 2)
	_check(absf(other - base) < 0.01, "別トラック（4）はミュートの影響を受けない")

	e = _new_engine()
	e.set_track_params(3, 1.0, -1.0, false)
	var f := _render_note(e, SINE_1K, 3, RATE / 2)
	_check(_rms(f, 2000, RATE / 2, 1) < 1e-6 and _rms(f, 2000, RATE / 2, 0) > 0.3, "パン左いっぱいで右が無音")

	e = _new_engine()
	e.set_track_params(0, 0.25, 0.0, false)
	var master := _rms(_render_note(e, SINE_1K, 3, RATE / 2), 2000, RATE / 2)
	_check(absf(master / base - 0.25) < 0.02, "マスター音量 0.25 がインサートの後にかかる (比 %.3f)" % (master / base))

	e = _new_engine()
	_render_note(e, SINE_1K, 3, RATE / 2)
	e.set_track_params(3, 0.0, 0.0, false)
	var f3 := e.render_offline(512, RATE)
	_check(_peak(f3, 0, 8) > 0.05 and _peak(f3, 300, 512) < 1e-6, "音量の変更は 1 ブロックかけてなめらかに 0 へ（クリック防止）")



func _test_meter() -> void:
	print("[meter]")
	var e := _new_engine()
	e.get_track_peak(3)
	_render_note(e, SINE_1K, 3, RATE / 4)
	var pk3: Vector2 = e.get_track_peak(3)
	var pk0: Vector2 = e.get_track_peak(0)
	_check(absf(pk3.x - 0.5) < 0.02 and absf(pk3.y - 0.5) < 0.02, "トラック 3 のピーク 0.5 (%s)" % pk3)
	_check(absf(pk0.x - 0.5) < 0.02, "マスターのピーク 0.5 (%s)" % pk0)
	_check(e.get_track_peak(3) == Vector2.ZERO, "読むとリセットされる")
	_check(e.get_track_peak(5) == Vector2.ZERO, "使っていないトラックは 0")


func _test_filter() -> void:
	print("[filter]")
	var e := _new_engine()
	var dry := _rms(_render_note(e, SINE_5K, 1, RATE / 2), RATE / 4, RATE / 2)
	e = _new_engine()
	e.set_track_effects(1, [_fx(1, "filter", {"mode": 0, "cutoff": 300.0, "resonance": 0.0})])
	var lp := _rms(_render_note(e, SINE_5K, 1, RATE / 2), RATE / 4, RATE / 2)
	_check(_db(lp / dry) < -20.0, "ローパス 300Hz で 5kHz が %.1f dB" % _db(lp / dry))

	e = _new_engine()
	e.set_track_effects(1, [_fx(1, "filter", {"mode": 1, "cutoff": 2000.0, "resonance": 0.0})])
	var hp := _rms(_render_note(e, SINE_60, 1, RATE / 2), RATE / 4, RATE / 2)
	var dry60 := 0.5 / sqrt(2.0)
	_check(_db(hp / dry60) < -30.0, "ハイパス 2kHz で 60Hz が %.1f dB" % _db(hp / dry60))

	e = _new_engine()
	e.set_track_effects(1, [_fx(1, "filter", {"mode": 0, "cutoff": 300.0}, false)])
	var bypass := _rms(_render_note(e, SINE_5K, 1, RATE / 2), RATE / 4, RATE / 2)
	_check(absf(bypass - dry) < 0.005, "無効にしたエフェクトは素通し")

	e = _new_engine()
	e.set_track_effects(1, [_fx(7, "filter", {"mode": 0, "cutoff": 20000.0})])
	_render_note(e, SINE_5K, 1, RATE / 4)
	e.set_effect_param(7, "cutoff", 300.0)
	var f := e.render_offline(RATE / 2, RATE)
	_check(_db(_rms(f, RATE / 4, RATE / 2) / dry) < -20.0, "再生中に set_effect_param で周波数を下げられる")


func _test_eq() -> void:
	print("[eq]")
	var e := _new_engine()
	e.set_track_effects(1, [_fx(1, "eq", {"low": -24.0})])
	var low := _rms(_render_note(e, SINE_60, 1, RATE / 2), RATE / 4, RATE / 2)
	var dry := 0.5 / sqrt(2.0)
	_check(_db(low / dry) < -15.0, "低域 -24dB で 60Hz が %.1f dB" % _db(low / dry))
	e = _new_engine()
	e.set_track_effects(1, [_fx(1, "eq", {"low": -24.0})])
	var k := _rms(_render_note(e, SINE_5K, 1, RATE / 2), RATE / 4, RATE / 2)
	_check(absf(_db(k / dry)) < 1.0, "5kHz はほぼそのまま (%.2f dB)" % _db(k / dry))


func _test_delay() -> void:
	print("[delay]")
	var e := _new_engine()
	e.set_track_effects(2, [_fx(1, "delay", {"time": 0.5, "feedback": 0.0, "wet": 1.0, "pingpong": 0})])
	e.set_sequence([{"tick": 0, "sample": 6, "track": 2}]) # rim
	e.transport_play()
	var f := e.render_offline(FRAMES_PER_BEAT * 2, RATE)
	var onsets := TestUtil.detect_onsets(f, 1e-3, 2000)
	print("    onsets: ", onsets)
	_check(onsets.size() == 2, "原音と 1 回のやまびこ (%d)" % onsets.size())
	if onsets.size() == 2:
		_check(absi(onsets[1] - onsets[0] - FRAMES_PER_BEAT / 2) <= 2, "やまびこは 0.5 拍後 (%d フレーム)" % (onsets[1] - onsets[0]))

	e = _new_engine()
	e.set_track_effects(2, [_fx(1, "delay", {"time": 0.5, "feedback": 0.0, "wet": 1.0, "pingpong": 1})])
	e.set_sequence([{"tick": 0, "sample": 6, "track": 2}])
	e.transport_play()
	f = e.render_offline(FRAMES_PER_BEAT * 2, RATE)
	var echo_from := FRAMES_PER_BEAT / 2 - 50
	var echo_to := FRAMES_PER_BEAT / 2 + 2000
	_check(_rms(f, echo_from, echo_to, 0) > 10.0 * _rms(f, echo_from, echo_to, 1) + 1e-6, "ピンポンの 1 回目は左だけ")


func _test_reverb() -> void:
	print("[reverb]")
	var e := _new_engine()
	e.set_sequence([{"tick": 0, "sample": 6, "track": 2}])
	e.transport_play()
	var dry := _rms(e.render_offline(RATE, RATE), RATE / 2, RATE)
	e = _new_engine()
	e.set_track_effects(2, [_fx(1, "reverb", {"wet": 0.5})])
	e.set_sequence([{"tick": 0, "sample": 6, "track": 2}])
	e.transport_play()
	var f := e.render_offline(RATE, RATE)
	var tail := _rms(f, RATE / 2, RATE)
	_check(dry < 1e-5 and tail > 1e-3, "リバーブの残響が 0.5 秒後も残る (dry %.6f / wet %.5f)" % [dry, tail])
	_check(_rms(f, 0, RATE, 0) != _rms(f, 0, RATE, 1), "左右で違う残響（ステレオ）")


func _test_sidechain() -> void:
	print("[sidechain] トラック 1 のキックでトラック 2 のサインを押し下げる")
	var e := _new_engine()
	e.set_track_params(1, 1.0, 0.0, true) # キックは音を出さずにキーとしてだけ使う
	e.set_track_effects(2, [_fx(1, "compressor", {"threshold": -30.0, "ratio": 20.0, "attack": 1.0, "release": 100.0, "sidechain": 1})])
	var kick := {"tick": PPQ, "sample": 0, "track": 1, "velocity": 1.0}
	var f := _render_note(e, SINE_1K, 2, FRAMES_PER_BEAT * 2, [kick])
	var before := _rms(f, FRAMES_PER_BEAT - 4000, FRAMES_PER_BEAT)
	var during := _rms(f, FRAMES_PER_BEAT + 500, FRAMES_PER_BEAT + 2500)
	var after := _rms(f, FRAMES_PER_BEAT * 2 - 3000, FRAMES_PER_BEAT * 2)
	print("    before %.3f during %.3f after %.3f" % [before, during, after])
	_check(_db(during / before) < -10.0, "キックの間は %.1f dB 下がる" % _db(during / before))
	_check(after > during * 2.0, "キックが終わると戻ってくる")
	_check(absf(before - 0.5 / sqrt(2.0)) < 0.01, "キックが鳴る前は元の音量")


## p_hz の成分の大きさ
func _tone(f: PackedVector2Array, from: int, to: int, p_hz: float) -> float:
	var re := 0.0
	var im := 0.0
	for i in range(from, to):
		re += f[i].x * cos(TAU * p_hz * i / RATE)
		im += f[i].x * sin(TAU * p_hz * i / RATE)
	return 2.0 * sqrt(re * re + im * im) / (to - from)


func _test_vocoder() -> void:
	print("[vocoder] トラック 1 の声の帯域だけ、トラック 2 のノコギリ波が鳴る")
	# 声の代わり: 前半 0.5 秒は 500Hz、後半 0.5 秒は 2000Hz のあたりだけ、その後は小さな雑音だけ
	var v := PackedVector2Array()
	for i in RATE * 2:
		var t := float(i) / RATE
		var s := 0.4 * sin(TAU * (500.0 if t < 0.5 else 2000.0) * t) if t < 1.0 else randf_range(-0.003, 0.003)
		v.append(Vector2(s, s))
	TestUtil.save_wav(v, RATE, ProjectSettings.globalize_path("res://tests/out/voc_voice.wav"))
	var render := func(p_params: Dictionary, p_voice := true) -> PackedVector2Array:
		var e := _new_engine()
		e.load_sample(200, "res://tests/out/voc_voice.wav", 60, true)
		e.set_synth(201, SynthCatalog.preset_params("Vocoder Synth"))
		e.set_track_params(1, 1.0, 0.0, true) # 元の声は消す
		e.set_track_effects(2, [_fx(1, "vocoder", p_params)])
		var ev := [{"tick": 0, "length": PPQ * 4, "sample": 201, "key": 45, "track": 2, "velocity": 1.0}] # A2 = 110Hz
		if p_voice:
			ev.append({"tick": 0, "length": PPQ * 4, "sample": 200, "track": 1, "velocity": 1.0})
		e.set_sequence(ev)
		e.transport_play()
		return e.render_offline(RATE * 2, RATE)
	var band := func(f: PackedVector2Array, from: int, p_harm: int) -> float: # 110Hz の倍音のうち、その高さのもの
		return _tone(f, from, from + RATE / 4, 110.0 * p_harm)
	var f: PackedVector2Array = render.call({"voice": 1})
	var a := RATE / 8
	var b := RATE * 5 / 8
	var low := [band.call(f, a, 5), band.call(f, b, 5)]
	var high := [band.call(f, a, 18), band.call(f, b, 18)]
	print("    550Hz %.4f → %.4f / 1980Hz %.4f → %.4f" % [low[0], low[1], high[0], high[1]])
	_check(low[0] > high[0] * 8.0 and high[1] > low[1] * 3.0 and low[0] > low[1] * 5.0 and high[1] > high[0] * 20.0, "声の高さの成分に合わせて、シンセの響きが移る")
	var loud := _db(_rms(f, a, b) / _rms(v, a, b))
	_check(absf(loud) < 6.0 and _peak(f, 0, RATE / 8) < _peak(f, RATE / 8, RATE) * 1.1, "音量は声とだいたい同じで、鳴り始めに跳ね上がらない (%+.1f dB / ピーク %.2f)" % [loud, _peak(f)])
	_check(_rms(f, int(RATE * 1.4), int(RATE * 1.9)) < 0.0005, "声が小さな雑音だけの間は、ゲートで黙る (%.6f)" % _rms(f, int(RATE * 1.4), int(RATE * 1.9)))
	var open: PackedVector2Array = render.call({"voice": 1, "gate": -70.0})
	_check(_rms(open, int(RATE * 1.4), int(RATE * 1.9)) > 0.0005, "ゲートを下げると、小さな音にも反応する")
	_check(_rms(render.call({"voice": 1}, false), 0, RATE) < 1e-5, "声が無ければ鳴らない")
	_check(_rms(render.call({"voice": 0}), a, b) > 0.05, "声のトラックを選ぶまでは素通し")
	var up: PackedVector2Array = render.call({"voice": 1, "formant": 12.0})
	_check(band.call(up, a, 9) > band.call(up, a, 5) * 3.0, "声質 +12: 響きが 1 オクターブ上へ（500 → 1000Hz）")
	var dry: PackedVector2Array = render.call({"voice": 1, "dry": 1.0})
	_check(_tone(dry, a, a + RATE / 4, 500.0) > 0.3 and _tone(f, a, a + RATE / 4, 500.0) < 0.1, "元の声を混ぜられる")
	for bands in 5:
		var g: PackedVector2Array = render.call({"voice": 1, "bands": bands, "response": 4.0, "consonant": 1.0})
		var r := _rms(g, a, b)
		_check(r > 0.03 and _peak(g) < 2.0, "帯域の数 %s で発散しない (rms %.3f)" % [["8", "12", "16", "24", "32"][bands], r])


func _test_distortion() -> void:
	print("[distortion]")
	var e := _new_engine()
	e.set_track_params(1, 0.5, 0.0, false)
	e.set_track_effects(1, [_fx(1, "distortion", {"drive": 24.0, "output": 0.0, "tone": 20000.0})])
	var f := _render_note(e, SINE_1K, 1, RATE / 2)
	var pk := _peak(f, RATE / 4, RATE / 2)
	var rms := _rms(f, RATE / 4, RATE / 2)
	# サインは波高率 1.414。強く歪ませると矩形波に近づき 1 に近くなる
	_check(pk / rms < 1.2, "歪んで矩形波に近づく（波高率 %.2f）" % (pk / rms))


func _test_limiter() -> void:
	print("[limiter]")
	var e := _new_engine()
	e.set_track_params(1, 2.0, 0.0, false)
	e.set_track_effects(0, [_fx(1, "limiter", {"ceiling": -6.0})])
	var f := _render_note(e, SINE_LOUD, 1, RATE / 2)
	var pk := _peak(f)
	_check(pk <= 0.5013, "ピークがシーリング -6dB 以下 (%.4f)" % pk)
	_check(_rms(f, RATE / 4, RATE / 2) > 0.3, "音は残っている")



## 窓ごとの RMS の最大 / 最小（揺れの大きさ）
func _rms_swing(f: PackedVector2Array, from: int, to: int, win: int) -> float:
	var lo := INF
	var hi := 0.0
	var i := from
	while i + win <= to:
		var r := _rms(f, i, i + win)
		lo = minf(lo, r)
		hi = maxf(hi, r)
		i += win
	return hi / maxf(lo, 1e-6)


func _test_chorus() -> void:
	print("[chorus]")
	var dry := _render_note(_new_engine(), SINE_1K, 1, RATE / 2)
	var e := _new_engine()
	e.set_track_effects(1, [_fx(1, "chorus", {"mix": 0.0})])
	var f0 := _render_note(e, SINE_1K, 1, RATE / 2)
	var same := true
	for i in range(1000, 5000):
		same = same and absf(f0[i].x - dry[i].x) < 1e-5
	_check(same, "ミックス 0 なら元の音のまま")
	e = _new_engine()
	e.set_track_effects(1, [_fx(1, "chorus", {"mix": 1.0, "depth": 1.0, "rate": 2.0, "width": 1.0})])
	var f := _render_note(e, SINE_1K, 1, RATE)
	var diff := 0.0
	for i in range(RATE / 4, RATE):
		diff += absf(f[i].x - f[i].y)
	_check(diff / (RATE * 0.75) > 0.02, "左右で違う音になる（広がる） (%.3f)" % (diff / (RATE * 0.75)))
	_check(_rms(f, RATE / 4, RATE) > 0.1 and _peak(f) < 1.0, "音量は保たれる (rms %.2f)" % _rms(f, RATE / 4, RATE))
	# 声のような広い帯域の音（ノコギリ波）でも、既定のミックスで音量がほとんど変わらない（前は -4dB 下がっていた）
	var saw := PackedVector2Array()
	saw.resize(RATE * 2)
	for i in saw.size():
		var v := 0.3 * (fmod(i * 220.0 / RATE, 1.0) * 2.0 - 1.0)
		saw[i] = Vector2(v, v)
	TestUtil.save_wav(saw, RATE, "res://tests/out/saw.wav")
	var e0 := _new_engine()
	e0.load_sample(110, "res://tests/out/saw.wav", 60, false)
	var dry_saw := _render_note(e0, 110, 1, RATE)
	var e1 := _new_engine()
	e1.load_sample(110, "res://tests/out/saw.wav", 60, false)
	e1.set_track_effects(1, [_fx(1, "chorus", {})])
	var wet_saw := _render_note(e1, 110, 1, RATE)
	var db := _db(_rms(wet_saw, RATE / 10, RATE) / _rms(dry_saw, RATE / 10, RATE))
	_check(absf(db) < 1.0, "広い帯域の音でも音量が保たれる (%+.1f dB)" % db)


func _test_flanger_phaser() -> void:
	print("[flanger / phaser]")
	var e := _new_engine()
	e.set_track_effects(1, [_fx(1, "flanger", {"rate": 2.0, "depth": 1.0, "feedback": 0.7, "mix": 0.5})])
	var f := _render_note(e, SINE_1K, 1, RATE)
	var sw := _rms_swing(f, RATE / 4, RATE, 512)
	_check(sw > 1.5, "フランジャー: 音量がうねる（%.1f 倍）" % sw)
	_check(_peak(f) < 2.0, "フランジャー: 発散しない (%.2f)" % _peak(f))
	e = _new_engine()
	e.set_track_effects(1, [_fx(1, "phaser", {"rate": 2.0, "depth": 1.0, "feedback": 0.6, "mix": 0.5, "stages": 1})])
	f = _render_note(e, SINE_1K, 1, RATE)
	sw = _rms_swing(f, RATE / 4, RATE, 512)
	_check(sw > 1.3, "フェイザー: 音量がうねる（%.1f 倍）" % sw)
	_check(_peak(f) < 2.0, "フェイザー: 発散しない (%.2f)" % _peak(f))


func _test_bitcrusher() -> void:
	print("[bitcrusher]")
	var e := _new_engine()
	e.set_track_effects(1, [_fx(1, "bitcrusher", {"bits": 2, "rate": 44100.0, "mix": 1.0})])
	var f := _render_note(e, SINE_LOUD, 1, RATE / 4)
	var levels := {}
	for i in range(1000, RATE / 4):
		levels[snappedf(f[i].x, 0.001)] = true
	_check(levels.size() <= 5, "2 ビットなら段階は 5 つ以下 (%d)" % levels.size())
	e = _new_engine()
	e.set_track_effects(1, [_fx(1, "bitcrusher", {"bits": 16, "rate": 1000.0, "mix": 1.0})])
	f = _render_note(e, SINE_1K, 1, RATE / 2)
	var changes := 0
	for i in range(1001, RATE / 2):
		if f[i].x != f[i - 1].x:
			changes += 1
	_check(changes <= 520 and changes > 100, "1000Hz に間引くと値の変わる回数が減る（0.5 秒で %d 回）" % changes)


func _test_trancegate() -> void:
	print("[trancegate]")
	var e := _new_engine()
	e.set_track_effects(1, [_fx(1, "trancegate", {"rate": 1, "duty": 0.5, "smooth": 0.5, "depth": 1.0})])
	var f := _render_note(e, SINE_1K, 1, FRAMES_PER_BEAT * 2)
	var eighth := FRAMES_PER_BEAT / 2
	_check(_rms(f, 500, eighth / 2 - 500) > 0.2, "8 分の前半は鳴る (%.3f)" % _rms(f, 500, eighth / 2 - 500))
	_check(_rms(f, eighth / 2 + 500, eighth - 500) < 0.005, "後半は止まる (%.4f)" % _rms(f, eighth / 2 + 500, eighth - 500))
	_check(_rms(f, eighth + 500, eighth * 3 / 2 - 500) > 0.2, "次の 8 分でまた鳴る（曲の拍に合う）")
	e = _new_engine()
	e.set_track_effects(1, [_fx(1, "trancegate", {"rate": 1, "duty": 0.5, "smooth": 0.5, "depth": 0.5})])
	f = _render_note(e, SINE_1K, 1, FRAMES_PER_BEAT)
	var ratio := _rms(f, eighth / 2 + 500, eighth - 500) / _rms(f, 500, eighth / 2 - 500)
	_check(absf(ratio - 0.5) < 0.05, "深さ 0.5 なら半分の音量 (%.2f)" % ratio)

func _test_effect_state_kept() -> void:
	print("[state] 同じ id で set_track_effects し直してもディレイの残りが続く")
	var e := _new_engine()
	var chain := [_fx(9, "delay", {"time": 1.0, "feedback": 0.0, "wet": 1.0, "pingpong": 0})]
	e.set_track_effects(2, chain)
	e.set_sequence([{"tick": 0, "sample": 6, "track": 2}])
	e.transport_play()
	e.render_offline(FRAMES_PER_BEAT / 2, RATE)
	chain[0].params["wet"] = 0.8
	e.set_track_effects(2, chain) # パラメータだけ変えて設定し直す
	var f := e.render_offline(FRAMES_PER_BEAT, RATE)
	var onsets := TestUtil.detect_onsets(f, 1e-3, 2000)
	_check(onsets.size() == 1 and absi(onsets[0] - FRAMES_PER_BEAT / 2) <= 2, "1 拍目のやまびこが残っている (%s)" % onsets)

	chain[0].id = 10 # 別のエフェクトに差し替えると、残りは消える
	e = _new_engine()
	e.set_track_effects(2, [_fx(9, "delay", {"time": 1.0, "feedback": 0.0, "wet": 1.0})])
	e.set_sequence([{"tick": 0, "sample": 6, "track": 2}])
	e.transport_play()
	e.render_offline(FRAMES_PER_BEAT / 2, RATE)
	e.set_track_effects(2, [_fx(10, "delay", {"time": 1.0, "feedback": 0.0, "wet": 1.0})])
	f = e.render_offline(FRAMES_PER_BEAT, RATE)
	_check(TestUtil.detect_onsets(f, 1e-3, 2000).is_empty(), "別 id に差し替えると作り直される")
