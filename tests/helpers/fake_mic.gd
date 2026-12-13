class_name FakeMic
extends RefCounted
## MicInput の偽物。本物の時間の進みに合わせて音を返す（start() から tone_from〜tone_to 秒の間だけ 440Hz）

var tone_from := 0.5
var tone_to := 1.0
var amp := 0.2
var start_error := OK
var started := 0
var stopped := 0
var selected := ""
var _t0 := 0.0
var _count := 0


func devices() -> PackedStringArray:
	return PackedStringArray(["Default", "Mic A"])


func device() -> String:
	return selected


func select_device(p_name: String) -> void:
	selected = p_name


func start() -> Error:
	started += 1
	restart()
	return start_error


func restart() -> void:
	_t0 = Time.get_ticks_usec() * 0.000001
	_count = 0


func stop() -> void:
	stopped += 1


func rate() -> float:
	return 44100.0


func read() -> PackedVector2Array:
	var f := PackedVector2Array()
	var n := int((Time.get_ticks_usec() * 0.000001 - _t0) * 44100.0) - _count
	if n <= 0:
		return f
	f.resize(n)
	for i in n:
		var t := float(_count + i) / 44100.0
		var v := amp * sin(TAU * 440.0 * t) if t >= tone_from and t < tone_to else 0.0005 * sin(t * 9000.0)
		f[i] = Vector2(v, v)
	_count += n
	return f
