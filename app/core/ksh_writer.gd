class_name KshWriter
extends RefCounted
## K-Shoot MANIA 形式（.ksh）の譜面の土台。書き出した OGG を参照し、曲の長さ分の空の小節と、テンポの切り替え（t=）を入れる。
## ノーツは入れない（譜面エディタで作る）。UTF-8（BOM 付き）・改行 CRLF。

## ヘッダの並び（K-Shoot MANIA の新規作成と同じ順）
const HEADER_KEYS := ["title", "artist", "effect", "jacket", "illustrator", "difficulty", "level", "t", "m",
	"mvol", "o", "bg", "layer", "po", "plength", "pfiltergain", "filtertype", "chokkakuautovol", "chokkakuvol", "ver"]

const DEFAULTS := {
	"artist": "", "effect": "", "jacket": "", "illustrator": "", "difficulty": "challenge", "level": 1,
	"mvol": 75, "o": 0, "bg": "desert", "layer": "arrow", "po": 0, "plength": 15000,
	"pfiltergain": 50, "filtertype": "peak", "chokkakuautovol": 0, "chokkakuvol": 50, "ver": "160",
}

const EMPTY_LINE := "0000|00|--"
const LINES_PER_WHOLE := 192 ## K-Shoot MANIA の 1 小節（4/4）の細かさの上限。テンポはこの単位にそろえる


## BPM の表記。整数なら小数点を付けない
static func format_bpm(p_bpm: float) -> String:
	if is_equal_approx(p_bpm, roundf(p_bpm)):
		return str(roundi(p_bpm))
	return String.num(p_bpm, 3).rstrip("0").rstrip(".")


## ヘッダの t=。途中で変わる曲は「最小-最大」
static func tempo_header(p_project: SongProject) -> String:
	var lo := p_project.bpm
	var hi := p_project.bpm
	for c in p_project.tempo_changes:
		lo = minf(lo, c.bpm)
		hi = maxf(hi, c.bpm)
	return format_bpm(lo) if is_equal_approx(lo, hi) else "%s-%s" % [format_bpm(lo), format_bpm(hi)]


## p_audio_name は m= に書く音声ファイル名（.ksh と同じフォルダに置く）
static func build(p_project: SongProject, p_audio_name: String) -> String:
	var header := DEFAULTS.duplicate()
	header["title"] = p_project.title
	header["t"] = tempo_header(p_project)
	header["m"] = p_audio_name
	var lines := PackedStringArray()
	for k in HEADER_KEYS:
		lines.append("%s=%s" % [k, str(header.get(k, ""))])
	lines.append("--")

	var bar := p_project.ticks_per_bar()
	# 1 行の最小の長さ（tick）: 4/4 の 1 小節 = 192 行になる細かさ
	var unit := maxi(1, roundi(float(p_project.ppq) * 4.0 / LINES_PER_WHOLE))
	var per_bar := maxi(1, bar / unit)
	# 小節ごとの切り替え: 小節番号 -> {行の位置（unit 単位）: bpm}（同じ行に丸まったら後のもの）
	var by_bar := {}
	var last_bar := 0
	for c in p_project.tempo_changes:
		var t := roundi(float(c.tick) / unit) * unit
		var b := t / bar
		if not by_bar.has(b):
			by_bar[b] = {}
		by_bar[b][(t % bar) / unit] = c.bpm
		last_bar = maxi(last_bar, b)
	var measures := maxi(maxi(1, p_project.song_length_ticks() / bar), last_bar + 1)

	for m in measures:
		var changes: Dictionary = by_bar.get(m, {})
		if m == 0:
			lines.append("beat=%d/%d" % [p_project.beats_per_bar, p_project.beat_unit])
			if not p_project.tempo_changes.is_empty() and not changes.has(0):
				lines.append("t=%s" % format_bpm(p_project.bpm))
		# 切り替えの位置が行の頭に来るよう、小節を等分する行の数
		var g := per_bar
		for pos in changes:
			g = _gcd(g, pos) if pos > 0 else g
		var n := per_bar / g
		for i in n:
			var pos := i * g
			if changes.has(pos):
				lines.append("t=%s" % format_bpm(changes[pos]))
			lines.append(EMPTY_LINE)
		lines.append("--")
	return "\r\n".join(lines) + "\r\n"


static func _gcd(a: int, b: int) -> int:
	while b != 0:
		var t := a % b
		a = b
		b = t
	return a


static func save(p_path: String, p_text: String) -> Error:
	var f := FileAccess.open(p_path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(PackedByteArray([0xEF, 0xBB, 0xBF]))
	f.store_buffer(p_text.to_utf8_buffer())
	f.close()
	return OK
