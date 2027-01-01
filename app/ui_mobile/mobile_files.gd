class_name MobileFiles
extends RefCounted
## スマホ版の曲の置き場所。スマホはアプリごとにフォルダが分かれているので、user://songs/ にまとめて名前で選ぶ。
## テストでは songs_dir を tests/out に向ける。

const EXT := "sfxproj"

static var songs_dir := "user://songs/"
static var exports_dir := "user://exports/" ## 書き出した OGG / WAV / MIDI


## 書き出したファイルの一覧（新しいものから順）
static func exports() -> PackedStringArray:
	var dir := exports_dir.trim_suffix("/") + "/"
	var files: Array = []
	for f in DirAccess.get_files_at(dir):
		if f.get_extension().to_lower() in ["ogg", "wav", "mid"]:
			files.append(dir + f)
	files.sort_custom(func(a: String, b: String) -> bool:
		return FileAccess.get_modified_time(a) > FileAccess.get_modified_time(b))
	return PackedStringArray(files)


## 書き出し先のパス（名前に使えない文字は _ にする）
static func export_path(p_name: String, p_ext: String) -> String:
	DirAccess.make_dir_recursive_absolute(exports_dir)
	return exports_dir.trim_suffix("/") + "/" + AudioExporter.safe_name(p_name) + "." + p_ext


## 曲のファイルの一覧（新しく保存したものから順）
static func list() -> PackedStringArray:
	var dir := songs_dir.trim_suffix("/") + "/"
	var files: Array = []
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() == EXT:
			files.append(dir + f)
	files.sort_custom(func(a: String, b: String) -> bool:
		return FileAccess.get_modified_time(a) > FileAccess.get_modified_time(b))
	return PackedStringArray(files)


## 曲名からファイルのパス（ファイル名に使えない文字は _ にする）
static func path_for(p_name: String) -> String:
	var n := p_name.strip_edges()
	for c in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
		n = n.replace(c, "_")
	if n.is_empty():
		n = "無題"
	DirAccess.make_dir_recursive_absolute(songs_dir)
	return songs_dir.trim_suffix("/") + "/" + n + "." + EXT


## まだ使っていない曲名（「曲 1」「曲 2」…）
static func unused_name(p_base := "曲") -> String:
	var i := 1
	while FileAccess.file_exists(path_for("%s %d" % [p_base, i])):
		i += 1
	return "%s %d" % [p_base, i]
