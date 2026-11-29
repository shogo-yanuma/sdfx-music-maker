class_name ChannelData
extends RefCounted
## チャンネルラックの 1 行（＝ 1 つの楽器）。サンプラーかシンセ。

const TYPE_SAMPLER := "sampler"
const TYPE_SYNTH := "synth"
const DEFAULT_RELEASE := 0.005
const SLICE_KEY := 60 ## チョップした断片の 1 つ目の鍵盤（C4）。2 つ目は C#4 …
## サンプルの編集（非破壊。元の WAV は変えない）の既定値。値を書き換えるときは丸ごと差し替える（slices は配列なので複製）
const EDIT_DEFAULTS := {"sample_start": 0.0, "sample_end": 1.0, "reverse": false, "fade_in": 0.0, "fade_out": 0.0, "gain_db": 0.0, "pitch": 0.0, "slices": []}

var id := 0
var name := "Channel"
var type := TYPE_SAMPLER
var color := Color(0.55, 0.65, 0.8)
var sample_path := "" # res:// か絶対パス。保存時はプロジェクトからの相対パスにもなる
var root_key := 60
var one_shot := true
var release := DEFAULT_RELEASE # 秒。one_shot=false のとき、ノート終了後に消えるまでの時間
var volume := 0.8 # 0..1.25
var pan := 0.0 # -1..1
var muted := false
var solo := false
var mixer_track := 0
var synth := {} ## シンセのとき: パラメータ名 -> 値（SynthCatalog）。書き換えるときは丸ごと差し替える（Undo のため）
# ---- サンプルの編集（サンプラーのとき） ----
var sample_start := 0.0 ## 切り取りの始まり（0..1。元の長さに対する位置）
var sample_end := 1.0
var reverse := false ## 逆再生（切り取った範囲を反転）
var fade_in := 0.0 ## ms
var fade_out := 0.0 ## ms
var gain_db := 0.0
var pitch := 0.0 ## 半音（早回し・遅回し）
var slices: Array = [] ## チョップ: [{start, end, reverse}]（0..1）。あれば SLICE_KEY から順に鍵盤に割り当てる


func is_synth() -> bool:
	return type == TYPE_SYNTH


## サンプルの編集の値（EDIT_DEFAULTS と同じ形）
func edit_values() -> Dictionary:
	var d := {}
	for k in EDIT_DEFAULTS:
		d[k] = get(k)
	return d


func has_edits() -> bool:
	for k in EDIT_DEFAULTS:
		if get(k) != EDIT_DEFAULTS[k]:
			return true
	return false


func is_chopped() -> bool:
	return not slices.is_empty()


## エンジンの load_sample_edit に渡す形
func edit_options() -> Dictionary:
	return {"start": sample_start, "end": sample_end, "reverse": reverse, "fade_in": fade_in, "fade_out": fade_out,
		"gain": gain_db, "tune": pitch, "root_key": root_key, "one_shot": one_shot, "release": release,
		"slices": slices, "slice_key": SLICE_KEY}


func to_dict(p_project_dir: String) -> Dictionary:
	return {
		"id": id,
		"name": name,
		"type": type,
		"color": color.to_html(false),
		"sample": PathUtil.to_portable(sample_path, p_project_dir),
		"root_key": root_key,
		"one_shot": one_shot,
		"release": snappedf(release, 0.001),
		"volume": snappedf(volume, 0.001),
		"pan": snappedf(pan, 0.001),
		"muted": muted,
		"solo": solo,
		"mixer_track": mixer_track,
		"synth": _snapped_synth() if is_synth() else {},
		"edit": _edit_dict() if has_edits() else {},
	}


func _edit_dict() -> Dictionary:
	var d := edit_values()
	for k in ["sample_start", "sample_end", "fade_in", "fade_out", "gain_db", "pitch"]:
		d[k] = snappedf(d[k], 0.00001)
	var sl := []
	for s in slices:
		sl.append({"start": snappedf(float(s.start), 0.00001), "end": snappedf(float(s.end), 0.00001), "reverse": bool(s.get("reverse", false))})
	d["slices"] = sl
	return d


func _snapped_synth() -> Dictionary:
	var d := {}
	for k in synth:
		d[k] = snappedf(synth[k], 0.0001)
	return d


static func from_dict(d: Dictionary, p_project_dir: String) -> ChannelData:
	var c := ChannelData.new()
	c.id = int(d.get("id", 0))
	c.name = str(d.get("name", "Channel"))
	c.type = str(d.get("type", TYPE_SAMPLER))
	c.color = Color.from_string(str(d.get("color", "8ca6cc")), c.color)
	c.sample_path = PathUtil.resolve(str(d.get("sample", "")), p_project_dir)
	c.root_key = int(d.get("root_key", 60))
	c.one_shot = bool(d.get("one_shot", true))
	c.release = float(d.get("release", DEFAULT_RELEASE))
	c.volume = float(d.get("volume", 0.8))
	c.pan = float(d.get("pan", 0.0))
	c.muted = bool(d.get("muted", false))
	c.solo = bool(d.get("solo", false))
	c.mixer_track = int(d.get("mixer_track", 0))
	if c.is_synth():
		c.synth = SynthCatalog.sanitize(d.get("synth", {}))
	var ed = d.get("edit", {})
	if typeof(ed) == TYPE_DICTIONARY:
		c.sample_start = clampf(float(ed.get("sample_start", 0.0)), 0.0, 1.0)
		c.sample_end = clampf(float(ed.get("sample_end", 1.0)), 0.0, 1.0)
		c.reverse = bool(ed.get("reverse", false))
		c.fade_in = maxf(0.0, float(ed.get("fade_in", 0.0)))
		c.fade_out = maxf(0.0, float(ed.get("fade_out", 0.0)))
		c.gain_db = float(ed.get("gain_db", 0.0))
		c.pitch = float(ed.get("pitch", 0.0))
		var sl := []
		for s in ed.get("slices", []):
			if typeof(s) == TYPE_DICTIONARY:
				sl.append({"start": clampf(float(s.get("start", 0.0)), 0.0, 1.0), "end": clampf(float(s.get("end", 1.0)), 0.0, 1.0), "reverse": bool(s.get("reverse", false))})
		c.slices = sl
	return c
