class_name AudioExporter
extends RefCounted
## 描画した曲を音声ファイル（OGG Vorbis / WAV 16bit）にする。画面（ExportDialog）と MCP から使う。
## ksh は「OGG ＋ それを参照する譜面の土台（.ksh）」。譜面が既にあれば上書きせず、OGG だけ書き直す（作り込んだ譜面を消さない）。

const FORMATS := ["ogg", "wav", "ksh"]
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


## 拡張子が ogg / wav / ksh でなければ .ogg を付けたパス
static func normalize_path(p_path: String) -> String:
	var ext := p_path.get_extension().to_lower()
	return p_path if ext in FORMATS else p_path + ".ogg"


static func encode(p_frames: PackedVector2Array, p_format: String, p_quality := DEFAULT_QUALITY, p_rate := SongRenderer.RATE) -> PackedByteArray:
	var enc := SfxEngineStream.new()
	return enc.encode_wav16(p_frames, p_rate) if p_format == "wav" else enc.encode_ogg(p_frames, p_rate, p_quality)


## 実際に書く音声ファイルのパス（ksh なら同じ名前の .ogg）
static func audio_path_for(p_path: String) -> String:
	var path := normalize_path(p_path)
	return path.get_basename() + ".ogg" if path.get_extension().to_lower() == "ksh" else path


## 保存する。形式は拡張子で決まる（無ければ .ogg）。ksh なら p_project の譜面の土台も書く。
## @return {ok, error, path（音声）, folder}。ksh なら ksh（譜面のパス）と ksh_kept（既にあったので上書きしなかった）、warning も
static func write(p_path: String, p_frames: PackedVector2Array, p_quality := DEFAULT_QUALITY, p_project: SongProject = null) -> Dictionary:
	var is_ksh := normalize_path(p_path).get_extension().to_lower() == "ksh"
	var path := audio_path_for(p_path)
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
	if is_ksh:
		var ksh := path.get_basename() + ".ksh"
		r["ksh"] = ksh
		r["ksh_kept"] = FileAccess.file_exists(ksh)
		if r.ksh_kept:
			r["warning"] = "譜面 %s は既にあるので上書きしませんでした（OGG だけ書き直しました）。テンポや長さを変えて譜面を作り直すときは、.ksh を消してから書き出してください" % ksh.get_file()
		else:
			var err := KshWriter.save(ksh, KshWriter.build(p_project if p_project else SongProject.new(), path.get_file()))
			if err != OK:
				r.error = "譜面を保存できませんでした（%s）: %s" % [error_string(err), ksh]
				return r
	r.ok = true
	return r
