class_name TempoReport
extends RefCounted
## 書き出した音声に添える「テンポの切り替え表」（テキスト）。譜面づくりなどで、BPM が変わる位置と時刻を調べる用。
## 時刻は書き出した音声の頭（曲の 1 小節目の頭）= 0 秒。書き出しは常に曲の頭から描くので、そのまま合う。
##
##   # コメント行（曲名・拍子など）
##   小節:拍:tick<TAB>拍<TAB>秒<TAB>ミリ秒<TAB>BPM
##   1:1:00       0     0.000   0      128
##   5:1:00       16    7.500   7500   200

const SUFFIX := "_tempo.txt"


## 音声ファイルの隣に置く表のパス（song.ogg → song_tempo.txt）
static func path_for(p_audio_path: String) -> String:
	return p_audio_path.get_basename() + SUFFIX


## 表の行: [{position, tick, beat, seconds, bpm}]。先頭は曲の頭（最初のテンポ）
static func rows(p_project: SongProject) -> Array:
	var map := p_project.tempo_map()
	var r := [_row(p_project, map, 0, p_project.bpm)]
	for c in p_project.tempo_changes:
		r.append(_row(p_project, map, int(c.tick), float(c.bpm)))
	return r


static func _row(p_project: SongProject, p_map: TempoMap, p_tick: int, p_bpm: float) -> Dictionary:
	return {
		"position": p_project.format_position(p_tick),
		"tick": p_tick,
		"beat": float(p_tick) / p_project.ticks_per_beat(),
		"seconds": p_map.seconds_at(p_tick),
		"bpm": p_bpm,
	}


static func text(p_project: SongProject, p_audio_name := "") -> String:
	var lines := PackedStringArray()
	lines.append("# SDFX Music Maker テンポの切り替え表")
	lines.append("# 曲: %s" % p_project.title)
	if not p_audio_name.is_empty():
		lines.append("# 音声: %s（曲の頭 = 0 秒）" % p_audio_name)
	lines.append("# 拍子: %d/%d  PPQ（4 分音符あたりの tick）: %d" % [p_project.beats_per_bar, p_project.beat_unit, p_project.ppq])
	lines.append("# 各行の位置から、その BPM に一瞬で切り替わる。拍は曲の頭から数えた拍（0 始まり）")
	lines.append("")
	lines.append("\t".join(["小節:拍:tick", "拍", "秒", "ミリ秒", "BPM"]))
	for row in rows(p_project):
		lines.append("\t".join([row.position, _num(row.beat, 3), "%.3f" % row.seconds, str(roundi(row.seconds * 1000.0)), _num(row.bpm, 2)]))
	var end := p_project.song_length_ticks()
	lines.append("")
	lines.append("# 曲の終わり（最後のクリップの小節の終わり）: %s = %.3f 秒（この後に残響が続く）" % [p_project.format_position(end), p_project.tempo_map().seconds_at(end)])
	return "\n".join(lines) + "\n"


## 整数なら小数点を付けない（16.0 → "16"、87.5 → "87.5"）
static func _num(p_value: float, p_digits: int) -> String:
	var v := snappedf(p_value, pow(10.0, -p_digits))
	return str(roundi(v)) if is_equal_approx(v, roundf(v)) else String.num(v, p_digits)


## @return {ok, error, path}
static func write(p_project: SongProject, p_audio_path: String) -> Dictionary:
	var path := path_for(p_audio_path)
	var r := {"ok": false, "error": "", "path": path}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		r.error = "テンポの切り替え表を保存できませんでした（%s）: %s" % [error_string(FileAccess.get_open_error()), path]
		return r
	f.store_string(text(p_project, p_audio_path.get_file()))
	f.close()
	r.ok = true
	return r
