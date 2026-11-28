class_name TestUtil
extends RefCounted
## テスト共通の小物（キット読み込み・WAV 保存・発音位置の検出）

const SETTINGS_PATH := "user://test_settings.cfg"


## テスト用の設定ファイルに切り替える（最近使ったプロジェクトなど、本物の設定を汚さないため）。
## autoload の _ready より後になる _run の先頭で呼ぶこと
static func isolate_settings() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS_PATH))
	AppSettings.use_storage(SETTINGS_PATH)


static func load_kit(engine: SfxEngineStream) -> bool:
	return KitBasic.load_into(engine)


static func save_wav(frames: PackedVector2Array, mix_rate: int, path: String) -> Error:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var bytes := PackedByteArray()
	bytes.resize(frames.size() * 4)
	for i in frames.size():
		bytes.encode_s16(i * 4, int(clampf(frames[i].x, -1.0, 1.0) * 32767.0))
		bytes.encode_s16(i * 4 + 2, int(clampf(frames[i].y, -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.stereo = true
	wav.mix_rate = mix_rate
	wav.data = bytes
	return wav.save_to_wav(path)


## 無音（|x| <= threshold）が min_gap フレーム以上続いた後に音が出た位置を返す
static func detect_onsets(frames: PackedVector2Array, threshold := 1.0e-4, min_gap := 64) -> PackedInt64Array:
	var onsets := PackedInt64Array()
	var silent := min_gap
	for i in frames.size():
		var a := maxf(absf(frames[i].x), absf(frames[i].y))
		if a > threshold:
			if silent >= min_gap:
				onsets.append(i)
			silent = 0
		else:
			silent += 1
	return onsets
