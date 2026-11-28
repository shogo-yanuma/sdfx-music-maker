extends SceneTree
## Godot のオーディオ経路（AudioStreamPlayer → Master バス → AudioEffectRecord）を通して
## 4つ打ちを録音し、拍の間隔がずれないことを確かめる。書き出し経路の検証も兼ねる。
## 実行: Godot --headless --path . -s res://tests/test_engine_realtime.gd

const PPQ := 96
const BPM := 120.0
const SECONDS := 4.0

var _engine: SfxEngineStream
var _record: AudioEffectRecord
var _elapsed := 0.0
var _started := false
var _failed := 0


func _initialize() -> void:
	_record = AudioEffectRecord.new()
	AudioServer.add_bus_effect(0, _record)

	_engine = SfxEngineStream.new()
	_engine.set_tempo(BPM)
	_engine.set_ppq(PPQ)
	TestUtil.load_kit(_engine)
	var ev := []
	for beat in 8:
		ev.append({"tick": beat * PPQ, "sample": 0})
	_engine.set_sequence(ev)
	_engine.set_loop(0, 8 * PPQ, true)

	var player := AudioStreamPlayer.new()
	player.stream = _engine
	root.add_child(player)
	# _initialize の時点ではまだツリーに入っていないので、最初のフレームで再生を始める
	player.play.call_deferred()
	_start_transport.call_deferred()
	print("mix_rate=", AudioServer.get_mix_rate(), " driver=", AudioServer.get_driver_name() if AudioServer.has_method("get_driver_name") else "?")


func _start_transport() -> void:
	_record.set_recording_active(true)
	_engine.transport_play()
	_started = true


func _process(delta: float) -> bool:
	if not _started:
		return false
	_elapsed += delta
	if _elapsed < SECONDS:
		return false
	_engine.transport_stop()
	_record.set_recording_active(false)
	_verify(_record.get_recording())
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	return true # 終了


func _verify(rec: AudioStreamWAV) -> void:
	if rec == null:
		_failed += 1
		print("  FAIL 録音データが取れなかった")
		return
	var rate := rec.mix_rate
	var data := rec.data
	var frames := PackedVector2Array()
	var stride := 4 if rec.format == AudioStreamWAV.FORMAT_16_BITS else 2
	var n := data.size() / stride
	frames.resize(n)
	for i in n:
		if stride == 4:
			frames[i] = Vector2(data.decode_s16(i * 4) / 32768.0, data.decode_s16(i * 4 + 2) / 32768.0)
		else:
			frames[i] = Vector2(data.decode_s8(i * 2) / 128.0, data.decode_s8(i * 2 + 1) / 128.0)
	print("  recorded ", n, " frames @ ", rate, "Hz, format=", rec.format)
	var err := rec.save_to_wav(ProjectSettings.globalize_path("res://tests/out/phase0_realtime.wav"))
	print("  saved tests/out/phase0_realtime.wav: ", error_string(err))

	var onsets := TestUtil.detect_onsets(frames, 0.002)
	var expected := rate * 60.0 / BPM
	var max_dev := 0.0
	for i in range(1, onsets.size()):
		max_dev = maxf(max_dev, absf((onsets[i] - onsets[i - 1]) - expected))
	print("  onsets: ", onsets)
	if onsets.size() >= 6 and max_dev <= 2.0:
		print("  ok   %d 拍、間隔のずれ最大 %.1f フレーム" % [onsets.size(), max_dev])
	else:
		_failed += 1
		print("  FAIL %d 拍、間隔のずれ最大 %.1f フレーム (期待 %d)" % [onsets.size(), max_dev, int(expected)])
