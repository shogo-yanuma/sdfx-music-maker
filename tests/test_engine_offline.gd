extends SceneTree
## 音声エンジンをオフライン描画して、発音タイミング・ループ・音程を検証する。
## 実行: Godot --headless --path . -s res://tests/test_engine_offline.gd

const RATE := 44100
const PPQ := 96
const BPM := 120.0
const FRAMES_PER_BEAT := 22050 # 120BPM / 44.1kHz

var _failed := 0


func _initialize() -> void:
	_test_timing_and_loop()
	_test_pitch()
	_test_release()
	_test_tempo_change_rate()
	_render_demo()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


func _new_engine() -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_tempo(BPM)
	e.set_ppq(PPQ)
	_check(TestUtil.load_kit(e), "kit loaded")
	return e


func _test_timing_and_loop() -> void:
	print("[timing / loop] 4つ打ち 2小節ループを 4小節分描画")
	var e := _new_engine()
	var events := []
	for beat in 8:
		events.append({"tick": beat * PPQ, "sample": 0, "velocity": 1.0})
	e.set_sequence(events)
	e.set_loop(0, 8 * PPQ, true)
	e.transport_play()
	var out := e.render_offline(FRAMES_PER_BEAT * 16 + 100, RATE)
	var onsets := TestUtil.detect_onsets(out)
	print("    onsets: ", onsets)
	_check(onsets.size() == 17, "17 回発音した（最後は描画末尾の余白分） (実際: %d)" % onsets.size())
	# kick.wav は先頭 1 サンプルが 0（フェードイン）なので、検出位置は理論値 +1
	var max_err := 0
	for i in onsets.size():
		max_err = maxi(max_err, absi(onsets[i] - (i * FRAMES_PER_BEAT + 1)))
	_check(max_err <= 1, "発音位置の最大誤差 %d フレーム (許容 1)" % max_err)


func _test_pitch() -> void:
	print("[pitch] pluck を C4 と C5 で鳴らし、長さが半分になるか")
	var e := _new_engine()
	e.preview_note(7, 60, 1.0, 0)
	var c4 := e.render_offline(RATE * 2, RATE)
	e.preview_note(7, 72, 1.0, 0)
	var c5 := e.render_offline(RATE * 2, RATE)
	var len4 := _sounding_length(c4)
	var len5 := _sounding_length(c5)
	var ratio := float(len4) / maxf(1.0, float(len5))
	_check(absf(ratio - 2.0) < 0.01, "C4/C5 の長さ比 %.3f (期待 2.0)" % ratio)

	print("[gate] pluck（one_shot=false）はノート長で止まるか")
	e.preview_note(7, 60, 1.0, PPQ / 2) # 8分音符 = 11025 フレーム + リリース 5ms
	var gated := e.render_offline(RATE * 2, RATE)
	var len_g := _sounding_length(gated)
	_check(absi(len_g - (11025 + 220)) <= 4, "ゲート後の長さ %d (期待 約 %d)" % [len_g, 11025 + 220])


func _test_release() -> void:
	print("[release] リリース 100ms の音源は、ノート終了から約 100ms で消える")
	var e := _new_engine()
	e.load_sample(20, "res://samples/kit_basic/pluck_c4.wav", 60, false, 0.1)
	e.preview_note(20, 60, 1.0, PPQ / 2) # 11025 フレーム
	var out := e.render_offline(RATE * 2, RATE)
	var len_r := _sounding_length(out)
	_check(absi(len_r - (11025 + 4410)) <= 4, "長さ %d (期待 約 %d)" % [len_r, 11025 + 4410])


func _test_tempo_change_rate() -> void:
	print("[tempo] 150BPM で拍の間隔が変わるか")
	var e := _new_engine()
	e.set_tempo(150.0)
	var events := []
	for beat in 4:
		events.append({"tick": beat * PPQ, "sample": 6})
	e.set_sequence(events)
	e.transport_play()
	var out := e.render_offline(RATE * 2, RATE)
	var onsets := TestUtil.detect_onsets(out)
	var expected := RATE * 60.0 / 150.0 # 17640
	var ok := onsets.size() == 4
	for i in range(1, onsets.size()):
		ok = ok and absf((onsets[i] - onsets[i - 1]) - expected) <= 1.0
	_check(ok, "4 回、間隔 %d フレームで発音 (検出: %s)" % [int(expected), str(onsets)])


func _render_demo() -> void:
	print("[demo] 4小節のビートを tests/out/phase0_demo.wav に書き出し")
	var e := _new_engine()
	var ev := []
	var step := PPQ / 4 # 16分
	for bar in 4:
		var base := bar * PPQ * 4
		for s in 16:
			var t := base + s * step
			if s in [0, 6, 8, 11]:
				ev.append({"tick": t, "sample": 0})
			if s in [4, 12]:
				ev.append({"tick": t, "sample": 1})
				ev.append({"tick": t, "sample": 2, "velocity": 0.5})
			if s % 2 == 0:
				ev.append({"tick": t, "sample": 3, "velocity": 0.6 if s % 4 == 0 else 0.35, "pan": 0.3})
			if s == 14:
				ev.append({"tick": t, "sample": 4, "velocity": 0.4, "pan": -0.3})
		# ベースっぽいフレーズ（pluck を 1〜2 オクターブ下げて使う）
		var roots := [36, 36, 41, 43]
		for s in [0, 3, 6, 10, 12]:
			ev.append({"tick": base + s * step, "length": step * 2, "sample": 7, "key": roots[bar] + (12 if s == 10 else 0), "velocity": 0.7})
	e.set_sequence(ev)
	e.transport_play()
	var frames := FRAMES_PER_BEAT * 16 + RATE
	var out := e.render_offline(frames, RATE)
	# 軽くゲインを落としてクリップを避ける
	for i in out.size():
		out[i] *= 0.6
	var err := TestUtil.save_wav(out, RATE, ProjectSettings.globalize_path("res://tests/out/phase0_demo.wav"))
	_check(err == OK, "WAV 書き出し")


func _sounding_length(frames: PackedVector2Array) -> int:
	var last := 0
	for i in frames.size():
		if maxf(absf(frames[i].x), absf(frames[i].y)) > 1.0e-6:
			last = i
	return last + 1
