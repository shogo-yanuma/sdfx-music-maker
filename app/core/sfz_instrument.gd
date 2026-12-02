class_name SfzInstrument
extends RefCounted
## SFZ（マルチサンプル楽器の定義ファイル）を読んで、エンジンの load_multisample() に渡す区画の並びにする。
## 対応する opcode: sample / default_path / lokey / hikey / key / pitch_keycenter / lovel / hivel / volume / tune /
##   transpose / seq_length / seq_position / lorand / hirand / ampeg_release / sw_last + sw_default（キースイッチは既定の奏法だけ）/
##   trigger=release の区画は読まない。値の上書きは <global> → <master> → <group> → <region> の順（SFZ の決まり）。
## 同梱のオーケストラ音源（VSCO 2 CE、CC0）の表示名もここで作る。

const VSCO_DIR := "res://samples/vsco2"
const NOTE_INDEX := {"c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11}

static var _cache := {} # path -> {zones, error}


static func is_sfz(p_path: String) -> bool:
	return p_path.get_extension().to_lower() == "sfz"


## 区画の並び（キャッシュする）。{zones: Array[Dictionary], error: String}
static func load_zones(p_path: String) -> Dictionary:
	if _cache.has(p_path):
		return _cache[p_path]
	var r := parse_file(p_path)
	_cache[p_path] = r
	return r


static func clear_cache() -> void:
	_cache.clear()


## エンジンに読み込む。読めた区画の数（0 なら失敗）
static func load_into(p_engine: SfxEngineStream, p_id: int, p_path: String) -> int:
	var r := load_zones(p_path)
	if r.zones.is_empty():
		push_warning("SFZ を読めません: %s（%s）" % [p_path, r.error])
		return 0
	return p_engine.load_multisample(p_id, r.zones)


## 試聴に向いた鍵盤（区画の真ん中あたり）
static func preview_key(p_path: String) -> int:
	var zones: Array = load_zones(p_path).zones
	if zones.is_empty():
		return 60
	var keys := zones.map(func(z: Dictionary) -> int: return z.keycenter)
	keys.sort()
	var mid: int = keys[keys.size() / 2]
	# 60 が範囲に入っていれば 60（ピアノなど）
	for z in zones:
		if z.lokey <= 60 and 60 <= z.hikey:
			return 60
	return mid


static func parse_file(p_path: String) -> Dictionary:
	var f := FileAccess.open(p_path, FileAccess.READ)
	if f == null:
		return {"zones": [], "error": "ファイルを開けません"}
	return parse_text(f.get_as_text(), p_path.get_base_dir())


static func parse_text(p_text: String, p_base_dir: String) -> Dictionary:
	# 見出しごとの値（ラムダは変数を作った時点の値で捕まえるので、状態は辞書 1 つにまとめる）
	var st := {"control": {}, "global": {}, "master": {}, "group": {}, "region": {}, "section": ""}
	var regions := []
	var re_header := RegEx.create_from_string("<(\\w+)>")
	var re_op := RegEx.create_from_string("([A-Za-z0-9_]+)=")
	for raw_line in p_text.split("\n"):
		var line := raw_line
		var c := line.find("//")
		if c >= 0:
			line = line.substr(0, c)
		line = line.strip_edges()
		if line.is_empty():
			continue
		# 行の中に見出し（<region> など）と opcode が混ざっていてもよい
		var pos := 0
		while pos < line.length():
			var h := re_header.search(line, pos)
			var chunk_end := h.get_start() if h else line.length()
			var sec: String = st.section
			if st.has(sec) and sec != "section":
				_parse_ops(line.substr(pos, chunk_end - pos), re_op, st[sec])
			if h == null:
				break
			_flush_region(st, regions)
			sec = h.get_string(1).to_lower()
			st.section = sec
			match sec:
				"global":
					st.global = {}
				"master":
					st.master = {}
					st.group = {}
				"group":
					st.group = {}
				"region":
					st.region = {}
			pos = h.get_end()
	_flush_region(st, regions)
	var control: Dictionary = st.control

	var default_path := str(control.get("default_path", "")).replace("\\", "/")
	var zones := []
	var missing := 0
	for r in regions:
		if str(r.get("trigger", "attack")) == "release" or not r.has("sample"):
			continue
		if r.has("sw_last") and r.has("sw_default") and _key(r.sw_last, -1) != _key(r.sw_default, -1):
			continue # キースイッチは既定の奏法だけ
		var sample := (default_path + str(r.sample)).replace("\\", "/")
		var path := sample if sample.is_absolute_path() else p_base_dir.path_join(sample)
		if not FileAccess.file_exists(path):
			missing += 1
			continue
		var lokey := _key(r.get("lokey", r.get("key", 0)), 0)
		var hikey := _key(r.get("hikey", r.get("key", 127)), 127)
		var center := _key(r.get("pitch_keycenter", r.get("key", lokey)), 60)
		zones.append({
			"path": path,
			"lokey": lokey, "hikey": hikey,
			"lovel": int(r.get("lovel", 0)), "hivel": int(r.get("hivel", 127)),
			"keycenter": center - int(r.get("transpose", 0)),
			"volume": float(r.get("volume", 0.0)),
			"tune": float(r.get("tune", 0.0)),
			"seq_length": int(r.get("seq_length", 1)), "seq_position": int(r.get("seq_position", 1)),
			"lorand": float(r.get("lorand", 0.0)), "hirand": float(r.get("hirand", 1.0)),
			"release": float(r.get("ampeg_release", 0.3)),
		})
	var err := ""
	if zones.is_empty():
		err = "区画がありません" if missing == 0 else "サンプルが見つかりません（%d 個）" % missing
	return {"zones": zones, "error": err, "missing": missing}


static func _flush_region(st: Dictionary, r_regions: Array) -> void:
	if st.section == "region" and not (st.region as Dictionary).is_empty():
		var merged: Dictionary = st.global.duplicate()
		merged.merge(st.master, true)
		merged.merge(st.group, true)
		merged.merge(st.region, true)
		r_regions.append(merged)
		st.region = {}


## "lokey=56" / "sample=a b.wav lorand=0.5" のような並びを辞書に入れる（値は次の opcode の手前まで。空白を含めてよい）
static func _parse_ops(p_text: String, p_re: RegEx, r_target: Dictionary) -> void:
	var ms := p_re.search_all(p_text)
	for i in ms.size():
		var start := ms[i].get_end()
		var end := ms[i + 1].get_start() if i + 1 < ms.size() else p_text.length()
		r_target[ms[i].get_string(1).to_lower()] = p_text.substr(start, end - start).strip_edges()


## 数字か音名（c4 = 60、c#4, db4）
static func _key(p_value, p_default: int) -> int:
	var s := str(p_value).strip_edges().to_lower()
	if s.is_valid_int():
		return clampi(s.to_int(), 0, 127)
	if s.is_empty() or not NOTE_INDEX.has(s[0]):
		return p_default
	var k: int = NOTE_INDEX[s[0]]
	var i := 1
	if i < s.length() and s[i] in ["#", "b"]:
		k += 1 if s[i] == "#" else -1
		i += 1
	var oct := s.substr(i)
	return clampi((oct.to_int() + 1) * 12 + k, 0, 127) if oct.is_valid_int() else p_default


# ------------------------------------------------------------
# 同梱オーケストラ（VSCO 2 CE）の一覧と表示名
# ------------------------------------------------------------

const VSCO_FAMILIES := [
	["弦楽器", ["SViolin", "ViolinEns", "ViolaEns", "CelloEns", "Contrabass", "Harp"]],
	["金管楽器", ["Trumpet", "FHorn", "Trombone", "Tuba"]],
	["木管楽器", ["Piccolo", "Flute", "Oboe", "Clarinet", "Bassoon"]],
	["鍵盤", ["UprightPiano", "VSUpright", "Organ"]],
	["打楽器", ["Timpani", "Glockenspiel", "Xylophone", "Marimba", "TubularBells", "GM-StylePerc"]],
]
const VSCO_INSTRUMENTS := {
	"SViolin": "バイオリン（ソロ）", "ViolinEns": "バイオリン（合奏）", "ViolaEns": "ビオラ（合奏）", "CelloEns": "チェロ（合奏）",
	"Contrabass": "コントラバス", "Harp": "ハープ", "Trumpet": "トランペット", "FHorn": "ホルン", "Trombone": "トロンボーン",
	"Tuba": "チューバ", "Piccolo": "ピッコロ", "Flute": "フルート", "Oboe": "オーボエ", "Clarinet": "クラリネット",
	"Bassoon": "ファゴット", "UprightPiano": "アップライトピアノ", "VSUpright": "アップライトピアノ 2", "Organ": "パイプオルガン",
	"Timpani": "ティンパニ", "Glockenspiel": "グロッケン", "Xylophone": "シロフォン", "Marimba": "マリンバ",
	"TubularBells": "チューブラーベル", "GM-StylePerc": "オーケストラ打楽器（鍵盤ごとに別の楽器）",
}
## 奏法（長いものから当てる）
const VSCO_ARTICULATIONS := [
	["HarmonMuteSus", "ハーモンミュート"], ["StraightMuteSus", "ストレートミュート"], ["SusVib-Quiet", "ロングトーン・弱奏"],
	["Vib-Quiet", "ビブラート・弱奏"], ["SusVB-Quiet", "ロングトーン・弱奏"], ["SusVib", "ロングトーン（ビブラート）"],
	["SusVB", "ロングトーン（ビブラート）"], ["SusNV", "ロングトーン（ビブラートなし）"], ["ExpVib", "表情つきビブラート"],
	["LoudPedal", "強・ペダル"], ["QuietPedal", "弱・ペダル"], ["Rolls", "ロール"],
	["Sus", "ロングトーン"], ["Vib", "ビブラート"], ["Stac", "スタッカート"], ["Spic", "スピッカート"], ["Pizz", "ピチカート"],
	["Trem", "トレモロ"], ["Mute", "ミュート"], ["Loud", "強"], ["Quiet", "弱"],
]


## "TrumpetSus.sfz" → ["トランペット", "ロングトーン"]（奏法が無ければ空）
static func vsco_split(p_file: String) -> Array:
	var base := p_file.get_file().get_basename()
	var best := ""
	for k in VSCO_INSTRUMENTS:
		if base.begins_with(k) and k.length() > best.length():
			best = k
	if best.is_empty():
		return [base, ""]
	var rest := base.substr(best.length()).trim_prefix("1")
	var art := rest
	for a in VSCO_ARTICULATIONS:
		if rest == a[0]:
			art = a[1]
			break
	return [VSCO_INSTRUMENTS[best], art]


## "TrumpetSus.sfz" → "トランペット: ロングトーン"（チャンネル名）
static func vsco_display_name(p_file: String) -> String:
	var sp := vsco_split(p_file)
	return sp[0] + (": " + sp[1] if sp[1] != "" else "")


## 系統 → 楽器 → 奏法の一覧 [[系統名, [[楽器名, [[奏法名, パス], ...]], ...]], ...]（キースイッチ版の -KS は除く）
## 奏法が 1 つで名前も無い楽器（ハープなど）は [楽器名, [["", パス]]]
static func vsco_catalog() -> Array:
	var d := DirAccess.open(VSCO_DIR)
	if d == null:
		return []
	var files := Array(d.get_files()).filter(func(f: String) -> bool: return is_sfz(f) and not f.get_basename().ends_with("-KS"))
	var out := []
	var used := {}
	for fam in VSCO_FAMILIES + [["その他", [""]]]:
		var instruments := [] # [[楽器名, [[奏法, パス]]]]
		for prefix in fam[1]:
			for f in files:
				if used.has(f) or not f.begins_with(prefix):
					continue
				used[f] = true
				var sp := vsco_split(f)
				var target: Array = []
				for inst in instruments:
					if inst[0] == sp[0]:
						target = inst[1]
				if instruments.is_empty() or instruments.all(func(inst: Array) -> bool: return inst[0] != sp[0]):
					instruments.append([sp[0], target])
				target.append([sp[1], VSCO_DIR.path_join(f)])
		if not instruments.is_empty():
			out.append([fam[0], instruments])
	return out


## 一覧を平らにしたもの [{family, instrument, articulation, name, path}]
static func vsco_flat() -> Array:
	var out := []
	for fam in vsco_catalog():
		for inst in fam[1]:
			for art in inst[1]:
				out.append({"family": fam[0], "instrument": inst[0], "articulation": art[0],
					"name": inst[0] + (": " + art[0] if art[0] != "" else ""), "path": art[1]})
	return out


# ------------------------------------------------------------
# ギター・ベース（FreePats、CC0。tools/fetch_freepats.sh で取得）
# ------------------------------------------------------------

const FREEPATS_DIR := "res://samples/freepats"
## フォルダ名 → 表示名（並びもこの順）
const FREEPATS_NAMES := [
	["guitar_clean", "エレキギター（クリーン）"],
	["bass_finger", "エレキベース（指弾き）"],
	["bass_pick", "エレキベース（ピック）"],
]


## [[表示名, SFZ のパス], ...]（取得していなければ空。知らないフォルダはフォルダ名で後ろに並べる）
static func freepats_catalog() -> Array:
	var d := DirAccess.open(FREEPATS_DIR)
	if d == null:
		return []
	var dirs := Array(d.get_directories()).filter(func(n: String) -> bool: return not n.begins_with("."))
	var order := FREEPATS_NAMES.map(func(e: Array) -> String: return e[0])
	dirs.sort_custom(func(a: String, b: String) -> bool:
		var ia := order.find(a)
		var ib := order.find(b)
		ia = ia if ia >= 0 else 1000
		ib = ib if ib >= 0 else 1000
		return ia < ib if ia != ib else a < b)
	var out := []
	for dir in dirs:
		var sub := DirAccess.open(FREEPATS_DIR.path_join(dir))
		if sub == null:
			continue
		for f in sub.get_files():
			if is_sfz(f):
				out.append([freepats_display_name(FREEPATS_DIR.path_join(dir).path_join(f)), FREEPATS_DIR.path_join(dir).path_join(f)])
				break
	return out


## "res://samples/freepats/bass_pick/PickedBassYR 20190930.sfz" → "エレキベース（ピック）"
static func freepats_display_name(p_path: String) -> String:
	var dir := p_path.get_base_dir().get_file()
	for e in FREEPATS_NAMES:
		if e[0] == dir:
			return e[1]
	return dir


## 同梱の生楽器（オーケストラ＋ギター・ベース）を平らにしたもの [{family, name, path}]（MCP の get_catalog 用）
static func instruments_flat() -> Array:
	var out := vsco_flat().map(func(o: Dictionary) -> Dictionary: return {"family": o.family, "name": o.name, "path": o.path})
	for e in freepats_catalog():
		out.append({"family": "ギター・ベース", "name": e[0], "path": e[1]})
	return out


## 同梱の大きい外部音源のフォルダか（ブラウザの「同梱サンプル」には出さず、楽器ごとの見出しで出す）
static func is_bundled_instrument_dir(p_dir: String) -> bool:
	return p_dir == VSCO_DIR or p_dir == FREEPATS_DIR
