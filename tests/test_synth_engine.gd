extends SceneTree
## エンジンのシンセをオフライン描画で検証する（音程・ゲートとリリース・フィルター・ユニゾン・LFO・モノとグライド）。
## 実行: Godot --headless --path . -s res://tests/test_synth_engine.gd

const RATE := 44100
const PPQ := 96
const BPM := 120.0
const FRAMES_PER_BEAT := 22050
const ID := 5

var _failed := 0


func _initialize() -> void:
	_test_catalog()
	_test_pitch()
	_test_gate_release()
	_test_filter()
	_test_unison()
	_test_three_osc()
	_test_lfo_synced()
	_test_mono_glide()
	_test_live_param_and_replace()
	_test_preview_ends()
	_test_live_notes()
	_test_presets_sound()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


## サイン波 1 本・フィルター全開・サステイン 1 の素直な音色を基準にする
func _engine(params := {}) -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_tempo(BPM)
	e.set_ppq(PPQ)
	var p := {"osc1_wave": 3, "osc1_level": 1.0, "cutoff": 20000.0, "resonance": 0.0, "amp_attack": 0.1,
		"amp_sustain": 1.0, "amp_release": 50.0, "volume": 1.0, "spread": 0.0}
	p.merge(params, true)
	e.set_synth(ID, p)
	return e


func _play(e: SfxEngineStream, notes: Array, frames: int) -> PackedVector2Array:
	var events := []
	for n in notes:
		events.append({"tick": n[0], "length": n[1], "sample": ID, "key": n[2], "channel": 1})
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


## 区間の基本周波数（正方向のゼロ交差の数から）
func _freq(f: PackedVector2Array, from: int, to: int) -> float:
	var crossings := []
	for i in range(from + 1, mini(to, f.size())):
		if f[i - 1].x <= 0.0 and f[i].x > 0.0:
			crossings.append(i)
	if crossings.size() < 2:
		return 0.0
	return float(crossings.size() - 1) * RATE / float(crossings[-1] - crossings[0])


func _test_catalog() -> void:
	print("[catalog]")
	var e := SfxEngineStream.new()
	var cat: Array = e.get_synth_catalog()
	_check(cat.size() == 52, "パラメータ 52 個 (%d)" % cat.size())
	var names := cat.map(func(p: Dictionary) -> String: return p.name)
	_check(names.has("osc3_wave") and names.has("osc1_pan") and names.has("osc2_phase") and names.has("osc3_mode") and names.has("phase_mode") and names.has("osc2_detune"), "オシレーター 3・パン・位相・AM がある（前からの名前もそのまま）")
	var g3 := cat.filter(func(p: Dictionary) -> bool: return p.group == "オシレーター3")
	_check(g3.size() == 10 and g3.all(func(p: Dictionary) -> bool: return p.name != "osc3_level" or p.default == 0.0), "オシレーター 3 は既定で鳴らない（今の曲の音は変わらない）")
	var groups := {}
	for p in cat:
		groups[p.group] = true
	_check(groups.has("オシレーター1") and groups.has("LFO") and groups.has("アンプ EG"), "見出しごとにまとまっている %s" % str(groups.keys()))


func _test_pitch() -> void:
	print("[pitch]")
	var f := _play(_engine(), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	var hz := _freq(f, 2000, FRAMES_PER_BEAT)
	_check(absf(hz - 440.0) < 2.0, "A4 = 440Hz (%.1f)" % hz)
	f = _play(_engine({"osc1_octave": 1}), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	hz = _freq(f, 2000, FRAMES_PER_BEAT)
	_check(absf(hz - 880.0) < 4.0, "オクターブ +1 で 880Hz (%.1f)" % hz)
	f = _play(_engine({"osc1_semi": 7}), [[0, PPQ * 2, 60]], FRAMES_PER_BEAT)
	hz = _freq(f, 2000, FRAMES_PER_BEAT)
	_check(absf(hz - 392.0) < 2.0, "C4 + 7 半音 = G4 392Hz (%.1f)" % hz)


func _test_gate_release() -> void:
	print("[gate / release]")
	var e := _engine({"amp_release": 100.0})
	var f := _play(e, [[0, PPQ, 69]], FRAMES_PER_BEAT * 2)
	_check(_rms(f, FRAMES_PER_BEAT - 2000, FRAMES_PER_BEAT) > 0.5, "ゲート中はサステインの音量")
	var tail := _rms(f, FRAMES_PER_BEAT + 200, FRAMES_PER_BEAT + 1200)
	_check(tail > 0.05 and tail < 0.6, "離した直後はリリースで減衰中 (%.3f)" % tail)
	_check(_rms(f, FRAMES_PER_BEAT + 6000, FRAMES_PER_BEAT * 2) < 1e-3, "リリース後は無音")
	_check(e.get_active_voice_count() == 0, "声が解放される")


func _test_filter() -> void:
	print("[filter]")
	var open := _rms(_play(_engine({"osc1_wave": 0}), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT), 4000, FRAMES_PER_BEAT)
	var closed := _rms(_play(_engine({"osc1_wave": 0, "cutoff": 150.0}), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT), 4000, FRAMES_PER_BEAT)
	_check(closed < open * 0.3, "ローパス 150Hz で 440Hz のノコギリ波が小さくなる (%.3f → %.3f)" % [open, closed])
	var env := _play(_engine({"osc1_wave": 0, "cutoff": 150.0, "filter_env": 6.0, "fenv_decay": 200.0}), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	_check(_rms(env, 200, 1500) > _rms(env, 15000, FRAMES_PER_BEAT) * 2.0, "フィルター EG で鳴り始めだけ明るい")


func _test_unison() -> void:
	print("[unison]")
	var f := _play(_engine({"osc1_wave": 0, "osc1_unison": 7, "osc1_detune": 0.5, "spread": 1.0}), [[0, PPQ * 2, 57]], FRAMES_PER_BEAT)
	var diff := 0.0
	for i in range(4000, FRAMES_PER_BEAT):
		diff += absf(f[i].x - f[i].y)
	_check(diff / (FRAMES_PER_BEAT - 4000) > 0.05, "ユニゾン＋ステレオ幅で左右が違う (%.3f)" % (diff / (FRAMES_PER_BEAT - 4000)))
	f = _play(_engine({"osc1_wave": 0, "osc1_unison": 1, "spread": 1.0}), [[0, PPQ * 2, 57]], FRAMES_PER_BEAT)
	var same := true
	for i in range(4000, FRAMES_PER_BEAT):
		same = same and is_equal_approx(f[i].x, f[i].y)
	_check(same, "ユニゾン 1 ならモノラル")


## 区間を p_win ずつに分けた音量の、いちばん大きい所と小さい所の比
func _swing(f: PackedVector2Array, from: int, to: int, p_win: int) -> float:
	var lo := INF
	var hi := 0.0
	for a in range(from, to - p_win, p_win):
		var r := _rms(f, a, a + p_win)
		lo = minf(lo, r)
		hi = maxf(hi, r)
	return hi / maxf(lo, 1e-6)


func _test_three_osc() -> void:
	print("[3 osc] オシレーター 3・パン・位相・AM")
	var only3 := {"osc1_level": 0.0, "osc3_wave": 3, "osc3_level": 1.0, "osc3_octave": -1}
	var f := _play(_engine(only3), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	_check(absf(_freq(f, 2000, FRAMES_PER_BEAT) - 220.0) < 2.0, "オシレーター 3 だけでも鳴る（-1 oct で 220Hz）(%.1f)" % _freq(f, 2000, FRAMES_PER_BEAT))
	f = _play(_engine({"osc1_pan": -1.0}), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	_check(_rms(f, 2000, 20000, 0) > 0.3 and _rms(f, 2000, 20000, 1) < 0.001, "パンを左いっぱいにすると、右から鳴らない")
	f = _play(_engine({"osc1_pan": 0.5}), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	_check(_rms(f, 2000, 20000, 1) > _rms(f, 2000, 20000, 0) * 1.8, "パンを右寄りにすると、右が大きい")
	# 同じ高さのサインを 2 つ。位相を 180° ずらしてそろえると打ち消し合う
	var pair := {"osc2_wave": 3, "osc2_level": 0.4, "osc1_level": 0.4, "phase_mode": 1, "osc2_phase": 180.0} # 足して 1 を超えると丸められるので小さめに
	f = _play(_engine(pair), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	_check(_rms(f, 2000, 20000) < 0.01, "位相をそろえて 180° ずらすと打ち消し合う (%.4f)" % _rms(f, 2000, 20000))
	pair.osc2_phase = 0.0
	f = _play(_engine(pair), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	_check(absf(_rms(f, 2000, 20000) - 0.8 / sqrt(2.0)) < 0.02, "0° なら 2 倍の大きさで重なる (%.3f)" % _rms(f, 2000, 20000))
	var first := _play(_engine(pair), [[0, PPQ * 2, 69]], 3000)
	var again := _play(_engine(pair), [[0, PPQ * 2, 69]], 3000)
	_check(first[1500].is_equal_approx(again[1500]), "そろえると、毎回同じ波形で鳴り始める")
	# AM: オシレーター 3（低いサイン）で 1 の音量を揺らす。3 自体の音は出ない
	var plain := _play(_engine(), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	var am := {"osc3_wave": 3, "osc3_level": 1.0, "osc3_octave": -2, "osc3_semi": -12, "osc3_mode": 1} # A4 の 3 オクターブ下 = 55Hz で揺れる
	f = _play(_engine(am), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	_check(_swing(plain, 2000, 20000, 100) < 1.2 and _swing(f, 2000, 20000, 100) > 5.0, "AM で音量が大きく揺れる (%.1f 倍)" % _swing(f, 2000, 20000, 100))
	am.osc1_level = 0.0
	f = _play(_engine(am), [[0, PPQ * 2, 69]], FRAMES_PER_BEAT)
	_check(_rms(f, 2000, 20000) < 0.0001, "AM のときオシレーター 3 の音そのものは鳴らない")


func _test_lfo_synced() -> void:
	print("[lfo] 1/4（1 拍）で音量を揺らす。拍に同期")
	# サイン LFO: 0.25 拍で +1（音量 0）、0.75 拍で -1（音量 1）
	var f := _play(_engine({"lfo_volume": 1.0, "lfo_rate": 2, "lfo_wave": 0}), [[PPQ * 2, PPQ * 4, 69]], FRAMES_PER_BEAT * 4)
	var b := FRAMES_PER_BEAT
	var low := _rms(f, b * 2 + b / 4 - 300, b * 2 + b / 4 + 300)
	var high := _rms(f, b * 2 + b * 3 / 4 - 300, b * 2 + b * 3 / 4 + 300)
	_check(low < 0.05 and high > 0.5, "拍の 1/4 で小さく 3/4 で大きい (%.3f / %.3f)" % [low, high])
	var low2 := _rms(f, b * 3 + b / 4 - 300, b * 3 + b / 4 + 300)
	_check(low2 < 0.05, "次の拍でも同じ位置で小さい (%.3f)" % low2)


func _test_mono_glide() -> void:
	print("[mono / glide]")
	var e := _engine({"mono": 1, "glide": 60.0})
	var f := _play(e, [[0, PPQ * 2, 57], [PPQ, PPQ * 2, 69]], FRAMES_PER_BEAT * 2)
	_check(absf(_freq(f, 3000, FRAMES_PER_BEAT - 500) - 220.0) < 2.0, "最初は A3 220Hz")
	var mid := _freq(f, FRAMES_PER_BEAT + 100, FRAMES_PER_BEAT + 1500)
	_check(mid > 225.0 and mid < 430.0, "グライド中は途中の高さ (%.1f)" % mid)
	_check(absf(_freq(f, FRAMES_PER_BEAT + 12000, FRAMES_PER_BEAT * 2) - 440.0) < 3.0, "最後は A4 440Hz")
	_check(e.get_active_voice_count() == 1, "モノなので声は 1 つ (%d)" % e.get_active_voice_count())
	var e2 := _engine({"mono": 0})
	_play(e2, [[0, PPQ * 2, 57], [PPQ, PPQ * 2, 69]], FRAMES_PER_BEAT * 2)
	_check(e2.get_active_voice_count() == 2, "ポリなら 2 つ")


func _test_live_param_and_replace() -> void:
	print("[live] 再生中のパラメータ変更・サンプルへの置き換え")
	var e := _engine()
	_play(e, [[0, PPQ * 8, 69]], 4000)
	e.set_synth_param(ID, "volume", 0.0)
	var f := e.render_offline(4000, RATE)
	_check(_rms(f, 1000, 4000) < 1e-4, "set_synth_param で音量 0")
	e.set_synth(ID, {"volume": 1.0})
	f = e.render_offline(4000, RATE)
	_check(_rms(f, 1000, 4000) > 0.5, "set_synth でまとめて設定し直せる")
	_check(e.load_sample(ID, "res://samples/kit_basic/kick.wav", 60, true), "同じ id をサンプルに置き換え")
	f = _play(e, [[0, 0, 60]], 4000)
	_check(_rms(f, 0, 4000) > 0.01, "置き換え後はサンプルが鳴る")


func _test_preview_ends() -> void:
	print("[preview] 長さ 0 の試聴も止まる")
	var e := _engine()
	e.preview_note(ID, 69, 1.0, 0)
	e.render_offline(RATE / 2, RATE)
	_check(e.get_active_voice_count() == 0, "0.3 秒＋リリースで止まる")


func _test_live_notes() -> void:
	print("[live] 鍵盤の演奏: 離すまで鳴り続ける")
	var e := _engine()
	e.live_note_on(ID, 69, 1.0, 0)
	e.live_note_on(ID, 72, 1.0, 0)
	var f := e.render_offline(RATE * 2, RATE)
	_check(e.get_active_voice_count() == 2 and _rms(f, RATE + RATE / 2, RATE * 2) > 0.1, "2 秒たっても鳴っている（2 音）")
	e.live_note_off(ID, 69)
	e.render_offline(RATE / 4, RATE)
	_check(e.get_active_voice_count() == 1, "離した音だけ止まる")
	e.live_note_off(ID, 72)
	f = e.render_offline(RATE / 4, RATE)
	_check(e.get_active_voice_count() == 0 and _rms(f, RATE / 8, RATE / 4) < 0.001, "もう 1 音も離すと止まる")
	# 別の音を離しても鳴り続ける
	e.live_note_on(ID, 60, 1.0, 0)
	e.live_note_off(ID, 61)
	e.live_note_off(ID + 1, 60)
	e.render_offline(RATE, RATE)
	_check(e.get_active_voice_count() == 1, "違う音・違うチャンネルの note_off では止まらない")
	e.all_notes_off()
	e.render_offline(RATE / 4, RATE)
	_check(e.get_active_voice_count() == 0, "all_notes_off で止まる")


func _test_presets_sound() -> void:
	print("[presets] どのプリセットも鳴り、発散しない")
	for name in SynthCatalog.preset_names():
		var e := SfxEngineStream.new()
		e.set_tempo(BPM)
		e.set_ppq(PPQ)
		e.set_synth(ID, SynthCatalog.preset_params(name))
		e.set_sequence([{"tick": 0, "length": PPQ * 2, "sample": ID, "key": 48, "channel": 1}])
		e.transport_play()
		var f := e.render_offline(RATE, RATE)
		var pk := 0.0
		var bad := false
		for v in f:
			if is_nan(v.x) or is_nan(v.y):
				bad = true
				break
			pk = maxf(pk, maxf(absf(v.x), absf(v.y)))
		var r := _rms(f, 0, RATE)
		_check(not bad and r > 0.003 and pk < 1.5, "%s (rms %.3f, peak %.2f)" % [name, r, pk])
