class_name AppSettings
extends RefCounted
## アプリの設定（プロジェクトではなく PC ごとのもの）。user://settings.cfg に保存する。

const DEFAULT_PATH := "user://settings.cfg"
const MAX_RECENT := 5

static var _path := DEFAULT_PATH
static var _cfg: ConfigFile


## 保存先を切り替える（テストで本物の設定を汚さないため）
static func use_storage(p_path: String) -> void:
	_path = p_path
	_cfg = null


static func _file() -> ConfigFile:
	if _cfg == null:
		_cfg = ConfigFile.new()
		_cfg.load(_path) # 無ければ空のまま
	return _cfg


static func get_value(p_section: String, p_key: String, p_default: Variant = null) -> Variant:
	return _file().get_value(p_section, p_key, p_default)


static func set_value(p_section: String, p_key: String, p_value: Variant) -> void:
	_file().set_value(p_section, p_key, p_value)
	_file().save(_path)


## ブラウザに追加したユーザーのフォルダ
static func browser_folders() -> PackedStringArray:
	return PackedStringArray(get_value("browser", "folders", PackedStringArray()))


static func set_browser_folders(p_folders: PackedStringArray) -> void:
	set_value("browser", "folders", p_folders)


## 最近使ったプロジェクト（新しい順、最大 MAX_RECENT 件）
static func recent_projects() -> PackedStringArray:
	return PackedStringArray(get_value("recent", "projects", PackedStringArray()))


## 先頭に追加する。同じファイルが既にあれば先頭へ移す（Windows なので大文字小文字は区別しない）
static func add_recent_project(p_path: String) -> void:
	var path := p_path.replace("\\", "/").simplify_path()
	var list := PackedStringArray([path])
	for p in recent_projects():
		if p.to_lower() != path.to_lower() and list.size() < MAX_RECENT:
			list.append(p)
	set_value("recent", "projects", list)


static func remove_recent_project(p_path: String) -> void:
	var list := PackedStringArray()
	for p in recent_projects():
		if p.to_lower() != p_path.to_lower():
			list.append(p)
	set_value("recent", "projects", list)


static func clear_recent_projects() -> void:
	set_value("recent", "projects", PackedStringArray())
