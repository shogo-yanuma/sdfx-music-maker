class_name MicInput
extends RefCounted
## PC のマイク（AudioServer の入力）。start() から stop() の間だけマイクを使う。
## project.godot の audio/driver/enable_input が必要。テストでは同じ形の偽物に差し替える（RecordDialog.input）。

const DEFAULT_DEVICE := "Default"
const SWITCH_DISCARD_MSEC := 500 ## マイクを切り替えた直後は、前のマイクの残りが混ざるので捨てる

var _discard_until := 0


func devices() -> PackedStringArray:
	return AudioServer.get_input_device_list()


func device() -> String:
	return AudioServer.input_device


func select_device(p_name: String) -> void:
	if p_name == AudioServer.input_device:
		return
	AudioServer.input_device = p_name # 実際の切り替えは、このあとオーディオのスレッドで行われる
	_discard_until = Time.get_ticks_msec() + SWITCH_DISCARD_MSEC


func start() -> Error:
	# 閉じている間に選んだマイクへの切り替えも、動き出してから行われる
	_discard_until = Time.get_ticks_msec() + SWITCH_DISCARD_MSEC
	return AudioServer.set_input_device_active(true)


func stop() -> void:
	AudioServer.set_input_device_active(false)


func rate() -> float:
	return AudioServer.get_input_mix_rate()


## 前回から届いた音
func read() -> PackedVector2Array:
	var n := AudioServer.get_input_frames_available()
	if n <= 0:
		return PackedVector2Array()
	var f := AudioServer.get_input_frames(n)
	return f if Time.get_ticks_msec() >= _discard_until else PackedVector2Array()
