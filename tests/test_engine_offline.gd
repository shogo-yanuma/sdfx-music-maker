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
	_test_live_sample()
	_test_metronome()
	_test_multisample()
	_test_cut_at_loop()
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



func _test_live_sample() -> void:
	print("[live] サンプルの鍵盤演奏: one_shot=false は離した時点から、one_shot は最後まで")
	var e := _new_engine()
	e.load_sample(20, "res://samples/kit_basic/pluck_c4.wav", 60, false, 0.1)
	e.live_note_on(20, 60, 1.0, 0)
	e.render_offline(RATE / 4, RATE)
	e.live_note_off(20, 60)
	var out := e.render_offline(RATE, RATE)
	var len_r := _sounding_length(out)
	_check(len_r > 4000 and len_r < 4410 + 300, "離してからリリース 100ms で消える (%d)" % len_r)
	e.load_sample(21, "res://samples/kit_basic/kick.wav", 60, true)
	e.live_note_on(21, 60, 1.0, 0)
	e.live_note_off(21, 60)
	e.render_offline(256, RATE)
	_check(e.get_active_voice_count() == 1, "one_shot はすぐ離しても鳴り続ける")


## 区間の基本周波数（正方向のゼロ交差から）
func _freq(f: PackedVector2Array, from: int, to: int) -> float:
	var c := []
	for i in range(from + 1, mini(to, f.size())):
		if f[i - 1].x <= 0.0 and f[i].x > 0.0:
			c.append(i)
	return 0.0 if c.size() < 2 else float(c.size() - 1) * RATE / float(c[-1] - c[0])


func _test_metronome() -> void:
	print("[metronome] メトロノームとカウントイン")
	var e := SfxEngineStream.new()
	e.set_tempo(BPM)
	e.set_ppq(PPQ)
	e.set_meter(4, PPQ)
	e.set_sequence([])
	e.transport_play()
	var silent := e.render_offline(RATE, RATE)
	_check(TestUtil.detect_onsets(silent).is_empty(), "オフなら鳴らない")

	e = SfxEngineStream.new()
	e.set_tempo(BPM)
	e.set_ppq(PPQ)
	e.set_meter(4, PPQ)
	e.set_metronome(true)
	e.set_sequence([])
	e.transport_play()
	var out := e.render_offline(RATE * 2 + 100, RATE)
	var on := TestUtil.detect_onsets(out)
	var ok := on.size() == 5
	for i in on.size():
		ok = ok and absi(on[i] - i * FRAMES_PER_BEAT) <= 2
	_check(ok, "拍ごとに鳴る %s" % [on])
	_check(_freq(out, 0, 1000) > 1600.0 and _freq(out, FRAMES_PER_BEAT, FRAMES_PER_BEAT + 1000) < 1300.0, "小節の頭は高い音 (%.0f / %.0f Hz)" % [_freq(out, 0, 1000), _freq(out, FRAMES_PER_BEAT, FRAMES_PER_BEAT + 1000)])

	# カウントイン: 1 小節前から再生。メトロノームがオフでも、負の位置の間だけ鳴る
	e = SfxEngineStream.new()
	e.set_tempo(BPM)
	e.set_ppq(PPQ)
	e.set_meter(4, PPQ)
	TestUtil.load_kit(e)
	e.set_sequence([{"tick": 0, "sample": 1}])
	e.set_loop(0, PPQ * 4, true)
	e.transport_seek(-PPQ * 4)
	e.transport_play()
	out = e.render_offline(FRAMES_PER_BEAT * 6, RATE)
	on = TestUtil.detect_onsets(out)
	ok = on.size() == 5
	for i in mini(on.size(), 5):
		ok = ok and absi(on[i] - i * FRAMES_PER_BEAT) <= 2
	_check(ok, "4 回のクリックのあと、1 小節後に曲が始まる %s" % [on])
	_check(absf(e.get_position_tick() - PPQ * 2) < 1.0, "位置は 0 から数えて進む (%.1f)" % e.get_position_tick())


func _write_sine(p_name: String, p_hz: float, p_amp: float, p_sec := 1.0) -> String:
	var f := PackedVector2Array()
	f.resize(int(RATE * p_sec))
	for i in f.size():
		var v := p_amp * sin(TAU * p_hz * i / RATE)
		f[i] = Vector2(v, v)
	var path := "res://tests/out/ms_%s.wav" % p_name
	TestUtil.save_wav(f, RATE, path)
	return path


func _ms_rms(e: SfxEngineStream, key: int, note_vel := 0.8, frames := 4000) -> float:
	e.set_sequence([{"tick": 0, "length": PPQ, "sample": 30, "key": key, "velocity": 1.0, "note_velocity": note_vel}])
	e.transport_seek(0)
	e.transport_play()
	var out := e.render_offline(frames, RATE)
	e.transport_stop()
	var s := 0.0
	for k in range(500, frames):
		s += out[k].x * out[k].x
	return sqrt(s / (frames - 500))


func _test_multisample() -> void:
	print("[multisample] 音域・強さ・ラウンドロビンで録音を切り替える")
	var lo := _write_sine("lo", 220.0, 0.2)
	var hi := _write_sine("hi", 880.0, 0.6)
	var soft := _write_sine("soft", 440.0, 0.1)
	var hard := _write_sine("hard", 440.0, 0.5)
	var e := SfxEngineStream.new()
	e.set_tempo(BPM)
	e.set_ppq(PPQ)
	var n: int = e.load_multisample(30, [
		{"path": lo, "lokey": 0, "hikey": 62, "keycenter": 57},
		{"path": hi, "lokey": 63, "hikey": 80, "keycenter": 81},
		{"path": soft, "lokey": 81, "hikey": 127, "keycenter": 69, "lovel": 0, "hivel": 63},
		{"path": hard, "lokey": 81, "hikey": 127, "keycenter": 69, "lovel": 64, "hivel": 127},
		{"path": "res://tests/out/does_not_exist.wav", "lokey": 0, "hikey": 127},
	])
	_check(n == 4, "読めない録音は飛ばす (%d 区画)" % n)
	var r_lo := _ms_rms(e, 57)
	var r_hi := _ms_rms(e, 70)
	_check(absf(r_lo - 0.2 / sqrt(2.0)) < 0.01, "低い鍵盤は低い録音 (rms %.3f)" % r_lo)
	_check(absf(r_hi - 0.6 / sqrt(2.0)) < 0.02, "高い鍵盤は高い録音 (rms %.3f)" % r_hi)
	# 音の高さ: 220Hz の録音（keycenter 57）を 69 で鳴らすと 440Hz
	e.set_sequence([{"tick": 0, "length": PPQ * 2, "sample": 30, "key": 62, "velocity": 1.0}])
	e.transport_seek(0)
	e.transport_play()
	var out := e.render_offline(RATE / 2, RATE)
	e.transport_stop()
	var cross := 0
	for k in range(1, out.size()):
		if out[k - 1].x <= 0.0 and out[k].x > 0.0:
			cross += 1
	var hz := cross * 2.0
	var expect := 220.0 * pow(2.0, 5.0 / 12.0)
	_check(absf(hz - expect) < 6.0, "keycenter からずらした高さ（%.0f Hz、期待 %.0f）" % [hz, expect])
	var r_soft := _ms_rms(e, 90, 0.3)
	var r_hard := _ms_rms(e, 90, 0.9)
	_check(absf(r_soft - 0.1 / sqrt(2.0)) < 0.01 and absf(r_hard - 0.5 / sqrt(2.0)) < 0.02, "弱く弾くと弱い録音、強く弾くと強い録音 (%.3f / %.3f)" % [r_soft, r_hard])
	# 鍵盤の演奏: 音量はチャンネル音量込み（0.4）でも、層は素の強さ（0.9）で選ぶ
	e.live_note_on(30, 90, 0.4, 0, 0.9)
	var live := e.render_offline(4000, RATE)
	e.live_note_off(30, 90)
	e.render_offline(RATE / 2, RATE)
	var sl := 0.0
	for k in range(500, 4000):
		sl += live[k].x * live[k].x
	sl = sqrt(sl / 3500.0)
	_check(absf(sl - 0.4 * 0.5 / sqrt(2.0)) < 0.02, "live_note_on の層は layer_velocity で選ぶ（強い録音 × 音量 0.4: rms %.3f）" % sl)

	# ラウンドロビン（2 つを順番に）と音量（dB）
	var e2 := SfxEngineStream.new()
	e2.set_tempo(BPM)
	e2.set_ppq(PPQ)
	e2.load_multisample(30, [
		{"path": soft, "lokey": 0, "hikey": 127, "keycenter": 69, "seq_length": 2, "seq_position": 1},
		{"path": soft, "lokey": 0, "hikey": 127, "keycenter": 69, "seq_length": 2, "seq_position": 2, "volume": 6.0206},
	])
	var a := _ms_rms(e2, 69)
	var b := _ms_rms(e2, 69)
	var c := _ms_rms(e2, 69)
	_check(absf(b / a - 2.0) < 0.05 and absf(c - a) < 0.005, "交互に切り替わる・+6dB で 2 倍 (%.3f, %.3f, %.3f)" % [a, b, c])
	# ノートの終わりでリリースして止まる
	e2.set_sequence([{"tick": 0, "length": PPQ / 4, "sample": 30, "key": 69, "velocity": 1.0}])
	e2.load_multisample(30, [{"path": hard, "lokey": 0, "hikey": 127, "keycenter": 69, "release": 0.05}])
	e2.transport_seek(0)
	e2.transport_play()
	var tail := e2.render_offline(RATE / 2, RATE)
	var len_s := _sounding_length(tail)
	_check(absi(len_s - (5512 + 2205)) < 300, "ノートの長さ＋リリースで止まる (%d)" % len_s)


func _test_cut_at_loop() -> void:
	print("[cut] ループの切れ目で鳴っている音を止める")
	var path := _write_sine("long", 440.0, 0.5, 2.0)
	for cut in [false, true]:
		var e := SfxEngineStream.new()
		e.set_tempo(BPM)
		e.set_ppq(PPQ)
		e.load_sample(40, path, 60, true) # ワンショット（ノートの長さに関係なく最後まで）
		e.set_sequence([{"tick": PPQ / 2, "length": PPQ / 4, "sample": 40, "key": 60, "velocity": 1.0}])
		e.set_loop(0, PPQ, true, cut) # 1 拍のループ。音は半拍目から
		e.transport_play()
		var out := e.render_offline(FRAMES_PER_BEAT * 2, RATE)
		var s := 0.0
		for k in range(FRAMES_PER_BEAT + 400, FRAMES_PER_BEAT + FRAMES_PER_BEAT / 2 - 400):
			s += out[k].x * out[k].x
		var r := sqrt(s / (FRAMES_PER_BEAT / 2 - 800))
		if cut:
			_check(r < 0.001, "止める: ループの先頭に戻ったら、次の音までは無音 (%.4f)" % r)
		else:
			_check(r > 0.3, "止めない: 前の音が鳴り続ける (%.3f)" % r)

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
