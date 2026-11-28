class_name AppSettings
extends RefCounted
## アプリの設定（プロジェクトではなく PC ごとのもの）。user://settings.cfg に保存する。

const PATH := "user://settings.cfg"

static var _cfg: ConfigFile


static func _file() -> ConfigFile:
	if _cfg == null:
		_cfg = ConfigFile.new()
		_cfg.load(PATH) # 無ければ空のまま
	return _cfg


static func get_value(p_section: String, p_key: String, p_default: Variant = null) -> Variant:
	return _file().get_value(p_section, p_key, p_default)


static func set_value(p_section: String, p_key: String, p_value: Variant) -> void:
	_file().set_value(p_section, p_key, p_value)
	_file().save(PATH)


## ブラウザに追加したユーザーのフォルダ
static func browser_folders() -> PackedStringArray:
	return PackedStringArray(get_value("browser", "folders", PackedStringArray()))


static func set_browser_folders(p_folders: PackedStringArray) -> void:
	set_value("browser", "folders", p_folders)
