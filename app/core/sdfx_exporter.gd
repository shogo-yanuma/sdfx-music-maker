class_name SdfxExporter
extends RefCounted
## SDFX2 の曲フォルダ（<書き出し先>/<曲名>/ に .ogg ＋ .ksh ＋ ジャケット）を作る。
## 譜面（.ksh）が既にあれば上書きしない（音源だけ作り直せるように。譜面の作業を消さないため）。

const DIFFICULTIES := ["light", "challenge", "extended", "infinite"]
const DIFFICULTY_LABELS := {"light": "LIGHT", "challenge": "CHALLENGE", "extended": "EXTENDED", "infinite": "INFINITE"}
const INVALID_CHARS := "\\/:*?\"<>|"
const DEFAULT_QUALITY := 0.6 ## OGG の品質（約 192kbps）


## SDFX2 のユーザー曲フォルダ（%APPDATA%/Godot/app_userdata/SoundFreaX2/user_songs）。無ければ空
static func sdfx_user_songs_dir() -> String:
	var dir := OS.get_data_dir().path_join("Godot/app_userdata/SoundFreaX2/user_songs")
	return dir if DirAccess.dir_exists_absolute(dir) else ""


## ファイル名・フォルダ名に使えない文字を除く
static func safe_name(p_text: String, p_fallback := "song") -> String:
	var s := p_text.strip_edges()
	for c in INVALID_CHARS:
		s = s.replace(c, "")
	s = s.strip_edges().trim_suffix(".")
	return s if not s.is_empty() and s != "." and s != ".." else p_fallback


## プロジェクトに保存してある書き出し設定に、既定値を補ったもの
static func info_with_defaults(p_project: SongProject) -> Dictionary:
	var d := {
		"title": p_project.title, "artist": "", "effect": "", "illustrator": "",
		"difficulty": "challenge", "level": 1, "jacket": "", "dest_dir": "",
		"quality": DEFAULT_QUALITY, "wav": false,
	}
	d.merge(p_project.export_info, true)
	if str(d.dest_dir).is_empty():
		d.dest_dir = sdfx_user_songs_dir()
	return d


## 描画済みの音声を曲フォルダに書き出す。
## @return {ok, error, folder, ogg, wav, ksh, kept_chart}
static func write(p_project: SongProject, p_frames: PackedVector2Array, p_info: Dictionary, p_rate := SongRenderer.RATE) -> Dictionary:
	var r := {"ok": false, "error": "", "folder": "", "ogg": "", "wav": "", "ksh": "", "kept_chart": false}
	var dest: String = p_info.get("dest_dir", "")
	if dest.is_empty() or not DirAccess.dir_exists_absolute(dest):
		r.error = "書き出し先のフォルダがありません: %s" % dest
		return r
	var title: String = str(p_info.get("title", "")).strip_edges()
	var base := safe_name(title)
	var folder := dest.path_join(base)
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		r.error = "フォルダを作れませんでした: %s" % folder
		return r
	r.folder = folder

	var enc := SfxEngineStream.new()
	var ogg := enc.encode_ogg(p_frames, p_rate, float(p_info.get("quality", DEFAULT_QUALITY)))
	if ogg.is_empty():
		r.error = "OGG へのエンコードに失敗しました"
		return r
	var ogg_path := folder.path_join(base + ".ogg")
	var err := _save_bytes(ogg_path, ogg)
	if err != OK:
		r.error = "OGG を保存できませんでした（%s）: %s" % [error_string(err), ogg_path]
		return r
	r.ogg = ogg_path

	if p_info.get("wav", false):
		var wav_path := folder.path_join(base + ".wav")
		err = _save_bytes(wav_path, enc.encode_wav16(p_frames, p_rate))
		if err != OK:
			r.error = "WAV を保存できませんでした（%s）: %s" % [error_string(err), wav_path]
			return r
		r.wav = wav_path

	var jacket_name := ""
	var jacket: String = p_info.get("jacket", "")
	if not jacket.is_empty():
		if not FileAccess.file_exists(jacket):
			r.error = "ジャケット画像が見つかりません: %s" % jacket
			return r
		jacket_name = jacket.get_file()
		var jdest := folder.path_join(jacket_name)
		if jdest.simplify_path().to_lower() != jacket.simplify_path().to_lower():
			err = DirAccess.copy_absolute(jacket, jdest)
			if err != OK:
				r.error = "ジャケット画像をコピーできませんでした（%s）" % error_string(err)
				return r

	var difficulty: String = p_info.get("difficulty", "challenge")
	var ksh_path := folder.path_join(KshWriter.chart_file_name(title, difficulty))
	r.ksh = ksh_path
	if FileAccess.file_exists(ksh_path):
		r.kept_chart = true
	else:
		var bar_frames := p_project.ticks_per_bar() * 60.0 / (p_project.bpm * p_project.ppq) * p_rate
		var measures := ceili(p_frames.size() / bar_frames) + 1
		var header := {
			"title": title, "artist": p_info.get("artist", ""), "effect": p_info.get("effect", ""),
			"jacket": jacket_name, "illustrator": p_info.get("illustrator", ""),
			"difficulty": difficulty, "level": int(p_info.get("level", 1)),
			"t": KshWriter.format_bpm(p_project.bpm), "m": ogg_path.get_file(),
		}
		err = KshWriter.save(ksh_path, KshWriter.build(header, measures, p_project.beats_per_bar, p_project.beat_unit))
		if err != OK:
			r.error = "譜面を保存できませんでした（%s）: %s" % [error_string(err), ksh_path]
			return r
	r.ok = true
	return r


static func _save_bytes(p_path: String, p_bytes: PackedByteArray) -> Error:
	var f := FileAccess.open(p_path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(p_bytes)
	f.close()
	return OK
