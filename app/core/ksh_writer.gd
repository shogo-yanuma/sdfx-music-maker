class_name KshWriter
extends RefCounted
## K-Shoot MANIA 形式（SDFX2 の譜面）の書き出し。UTF-8（BOM 付き）・改行 CRLF。
## フェーズ7ではヘッダと空の小節だけを作る（ノーツはフェーズ8で入れる）。

## ヘッダの並び（K-Shoot MANIA の新規作成と同じ順）
const HEADER_KEYS := ["title", "artist", "effect", "jacket", "illustrator", "difficulty", "level", "t", "m",
	"mvol", "o", "bg", "layer", "po", "plength", "pfiltergain", "filtertype", "chokkakuautovol", "chokkakuvol", "ver"]

const DEFAULTS := {
	"mvol": 75, "o": 0, "bg": "desert", "layer": "arrow", "po": 0, "plength": 15000,
	"pfiltergain": 50, "filtertype": "peak", "chokkakuautovol": 0, "chokkakuvol": 50, "ver": "160",
}

## 難易度 -> ファイル名の記号（SDFX2 の UserSongFiles と同じ）
const DIFFICULTY_SUFFIX := {"light": "lt", "challenge": "ch", "extended": "ex", "infinite": "in"}


## BPM の表記。整数なら小数点を付けない（SDFX2 の KSHFileWriter.format_bpm と同じ考え方）
static func format_bpm(p_bpm: float) -> String:
	if is_equal_approx(p_bpm, roundf(p_bpm)):
		return str(roundi(p_bpm))
	return String.num(p_bpm, 3).rstrip("0").rstrip(".")


## p_header に HEADER_KEYS の値（足りないものは DEFAULTS）、p_measures 小節分の空の譜面
static func build(p_header: Dictionary, p_measures: int, p_beats_per_bar := 4, p_beat_unit := 4) -> String:
	var lines := PackedStringArray()
	for k in HEADER_KEYS:
		var v = p_header.get(k, DEFAULTS.get(k, ""))
		lines.append("%s=%s" % [k, str(v)])
	lines.append("--")
	for m in maxi(1, p_measures):
		if m == 0:
			lines.append("beat=%d/%d" % [p_beats_per_bar, p_beat_unit])
		lines.append("0000|00|--")
		lines.append("--")
	return "\r\n".join(lines) + "\r\n"


static func save(p_path: String, p_text: String) -> Error:
	var f := FileAccess.open(p_path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(PackedByteArray([0xEF, 0xBB, 0xBF]))
	f.store_buffer(p_text.to_utf8_buffer())
	f.close()
	return OK


## 「曲名_難易度記号.ksh」。ファイル名に使えない文字は除く
static func chart_file_name(p_title: String, p_difficulty: String) -> String:
	return "%s_%s.ksh" % [SdfxExporter.safe_name(p_title, "chart"), DIFFICULTY_SUFFIX.get(p_difficulty, "ch")]
