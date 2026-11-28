extends SceneTree
## エンジンのオートメーション（再生中に値を動かす）をオフライン描画で検証する。
## 実行: Godot --headless --path . -s res://tests/test_automation_engine.gd

const RATE := 44100
const PPQ := 96
const BPM := 120.0
const B := 22050 # 1 拍のフレーム数
const SINE := 100
const SYN := 7

var _failed := 0


func _initialize() -> void:
	_make_sine()
	_test_track_gain()
	_test_track_pan()
	_test_effect_param()
	_test_synth_param()
	_test_channel_pitch()
	_test_channel_volume()
	_test_only_while_playing()
	_test_hold_and_missing_target()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


func _make_sine() -> void:
	var f := PackedVector2Array()
	f.resize(RATE * 4)
	for i in f.size():
		var v := 0.5 * sin(TAU * 440.0 * i / RATE)
		f[i] = Vector2(v, v)
	TestUtil.save_wav(f, RATE, "res://tests/out/auto_sine.wav")


func _engine() -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_tempo(BPM)
	e.set_ppq(PPQ)
	e.load_sample(SINE, "res://tests/out/auto_sine.wav", 69, false)
	e.set_synth(SYN, {"osc1_wave": 0, "osc1_level": 1.0, "cutoff": 20000.0, "amp_attack": 0.1, "amp_sustain": 1.0, "volume": 1.0, "spread": 0.0})
	return e


## sample を 4 拍鳴らす（track に送る）
func _play(e: SfxEngineStream, sample: int, track := 1, beats := 4, channel := 1) -> PackedVector2Array:
	e.set_sequence([{"tick": 0, "length": PPQ * beats, "sample": sample, "key": 69, "track": track, "channel": channel}])
	e.transport_play()
	return e.render_offline(B * beats, RATE)


func _lane(target: String, extra: Dictionary, points: Array) -> Dictionary:
	var d := {"target": target, "map": "linear", "min": 0.0, "max": 1.0, "points": PackedFloat64Array(points)}
	d.merge(extra, true)
	return d


func _rms(f: PackedVector2Array, from: int, to: int, ch := 0) -> float:
	var s := 0.0
	for i in range(from, mini(to, f.size())):
		var v: float = f[i].x if ch == 0 else f[i].y
		s += v * v
	return sqrt(s / maxf(1.0, mini(to, f.size()) - from))


func _freq(f: PackedVector2Array, from: int, to: int) -> float:
	var first := -1
	var last := -1
	var n := 0
	for i in range(from + 1, to):
		if f[i - 1].x <= 0.0 and f[i].x > 0.0:
			if first < 0:
				first = i
			last = i
			n += 1
	return 0.0 if n < 2 else float(n - 1) * RATE / float(last - first)


func _test_track_gain() -> void:
	print("[track gain] フェーダーを 4 拍で 1 → 0 に下げる（フェードアウト）")
	var e := _engine()
	e.set_automation([_lane("track_gain", {"track": 1, "map": "gain", "max": 1.0}, [0, 1.0, PPQ * 4, 0.0])])
	var f := _play(e, SINE)
	var a := _rms(f, 1000, 3000)
	var mid := _rms(f, B * 2 - 1000, B * 2 + 1000)
	var z := _rms(f, B * 4 - 2000, B * 4)
	print("    %.3f / %.3f / %.4f" % [a, mid, z])
	_check(a > 0.3, "最初はほぼそのまま")
	_check(absf(mid / a - 0.125) < 0.03, "真ん中はフェーダー位置 0.5 = 0.125 倍 (%.3f)" % (mid / a))
	_check(z < 0.01, "最後はほぼ無音")


func _test_track_pan() -> void:
	print("[track pan] パンを左いっぱいに")
	var e := _engine()
	e.set_automation([_lane("track_pan", {"track": 1, "min": -1.0, "max": 1.0}, [0, 0.0])])
	var f := _play(e, SINE, 1, 1)
	_check(_rms(f, 1000, B, 1) < 1e-4 and _rms(f, 1000, B, 0) > 0.3, "右が無音")


func _test_effect_param() -> void:
	print("[effect] フィルターの周波数を上げていく（ビルドアップ）")
	var e := _engine()
	e.set_track_effects(1, [{"id": 50, "type": "filter", "enabled": true, "params": {"mode": 0, "cutoff": 20000.0, "resonance": 0.0}}])
	e.set_automation([_lane("effect", {"effect_id": 50, "param": "cutoff", "map": "log", "min": 20.0, "max": 20000.0}, [0, 0.1, PPQ * 4, 1.0])])
	var f := _play(e, SYN)
	var lo := _rms(f, 2000, 6000)
	var hi := _rms(f, B * 4 - 4000, B * 4)
	_check(hi > lo * 3.0, "閉じた状態から開いていく (%.3f → %.3f)" % [lo, hi])


func _test_synth_param() -> void:
	print("[synth] シンセの音量を 0 → 1")
	var e := _engine()
	e.set_automation([_lane("synth", {"channel": SYN, "param": "volume"}, [0, 0.0, PPQ * 4, 1.0])])
	var f := _play(e, SYN)
	_check(_rms(f, 0, 2000) < 0.02 and _rms(f, B * 4 - 3000, B * 4) > 0.3, "だんだん大きくなる")


func _test_channel_pitch() -> void:
	print("[pitch] チャンネルのピッチを +12 半音（サンプラーとシンセ）")
	var e := _engine()
	e.set_automation([_lane("channel_pitch", {"channel": 1, "min": -24.0, "max": 24.0}, [0, 0.75])])
	var f := _play(e, SINE, 1, 1)
	var hz := _freq(f, 2000, B)
	_check(absf(hz - 880.0) < 4.0, "サンプラーが 880Hz (%.1f)" % hz)
	e = _engine()
	e.set_synth(SYN, {"osc1_wave": 3})
	e.set_automation([_lane("channel_pitch", {"channel": 5, "min": -24.0, "max": 24.0}, [0, 0.5, PPQ * 2, 0.5, PPQ * 2, 0.75])])
	f = _play(e, SYN, 1, 4, 5)
	_check(absf(_freq(f, 3000, B * 2 - 500) - 440.0) < 3.0, "シンセは前半 440Hz (%.1f)" % _freq(f, 3000, B * 2 - 500))
	_check(absf(_freq(f, B * 2 + 2000, B * 4 - 500) - 880.0) < 5.0, "後半は鳴っている途中の音も 880Hz (%.1f)" % _freq(f, B * 2 + 2000, B * 4 - 500))


func _test_channel_volume() -> void:
	print("[channel volume] 発音中の音にも効く")
	var e := _engine()
	e.set_automation([_lane("channel_volume", {"channel": 1, "max": 1.25}, [0, 0.8, PPQ * 2, 0.8, PPQ * 2, 0.0])])
	var f := _play(e, SINE)
	_check(_rms(f, 2000, B * 2 - 500) > 0.3, "前半は鳴る")
	_check(_rms(f, B * 2 + 500, B * 4) < 1e-4, "後半は 0")


func _test_only_while_playing() -> void:
	print("[stopped] 停止中の試聴にはオートメーションをかけない")
	var e := _engine()
	e.set_automation([_lane("channel_pitch", {"channel": 1, "min": -24.0, "max": 24.0}, [0, 0.75])])
	e.preview_note(SINE, 69, 1.0, PPQ * 2) # channel 0 なので元々対象外
	var f := e.render_offline(B, RATE)
	_check(absf(_freq(f, 2000, B) - 440.0) < 3.0, "試聴は元の高さ")


func _test_hold_and_missing_target() -> void:
	print("[hold] 点の外側は端の値を保つ・対象が無いレーンは無視")
	var e := _engine()
	e.set_automation([
		_lane("track_gain", {"track": 1, "map": "gain", "max": 1.0}, [PPQ * 2, 0.0, PPQ * 3, 1.0]),
		_lane("effect", {"effect_id": 9999, "param": "cutoff"}, [0, 0.0]),
		_lane("synth", {"channel": 12345, "param": "volume"}, [0, 0.0]),
	])
	var f := _play(e, SINE)
	_check(_rms(f, 1000, B * 2 - 500) < 1e-4, "最初の点より前は最初の値（0）")
	_check(_rms(f, B * 3 + 500, B * 4) > 0.3, "最後の点より後は最後の値（1）")
