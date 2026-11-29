class_name AudioExporter
extends RefCounted
## 描画した曲を音声ファイル（OGG Vorbis / WAV 16bit）にする。画面（ExportDialog）と MCP から使う。

const FORMATS := ["ogg", "wav"]
## [表示名, OGG の品質（libvorbis の 0..1）]
const QUALITIES := [["標準（約 160kbps）", 0.5], ["高音質（約 192kbps）", 0.6], ["最高（約 320kbps）", 0.9]]
const DEFAULT_QUALITY := 0.6
const INVALID_CHARS := ["\\", "/", ":", "*", "?", "\"", "<", ">", "|"]


## ファイル名に使える文字だけにする（空なら p_fallback）
static func safe_name(p_text: String, p_fallback := "song") -> String:
	var s := p_text.strip_edges()
	for c in INVALID_CHARS:
		s = s.replace(c, "")
	s = s.strip_edges().trim_suffix(".")
	return s if not s.is_empty() else p_fallback


## 拡張子が ogg / wav でなければ .ogg を付けたパス
static func normalize_path(p_path: String) -> String:
	var ext := p_path.get_extension().to_lower()
	return p_path if ext in FORMATS else p_path + ".ogg"


static func encode(p_frames: PackedVector2Array, p_format: String, p_quality := DEFAULT_QUALITY, p_rate := SongRenderer.RATE) -> PackedByteArray:
	var enc := SfxEngineStream.new()
	return enc.encode_ogg(p_frames, p_rate, p_quality) if p_format == "ogg" else enc.encode_wav16(p_frames, p_rate)


## 保存する。形式は拡張子で決まる（無ければ .ogg）。@return {ok, error, path, folder}
static func write(p_path: String, p_frames: PackedVector2Array, p_quality := DEFAULT_QUALITY) -> Dictionary:
	var path := normalize_path(p_path)
	var r := {"ok": false, "error": "", "path": path, "folder": path.get_base_dir()}
	if not DirAccess.dir_exists_absolute(path.get_base_dir()):
		r.error = "保存先のフォルダがありません: %s" % path.get_base_dir()
		return r
	var bytes := encode(p_frames, path.get_extension().to_lower(), p_quality)
	if bytes.is_empty():
		r.error = "エンコードに失敗しました"
		return r
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		r.error = "保存できませんでした（%s）: %s" % [error_string(FileAccess.get_open_error()), path]
		return r
	f.store_buffer(bytes)
	f.close()
	r.ok = true
	return r
