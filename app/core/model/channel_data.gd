class_name ChannelData
extends RefCounted
## チャンネルラックの 1 行（＝ 1 つの楽器）。サンプラーかシンセ。

const TYPE_SAMPLER := "sampler"
const TYPE_SYNTH := "synth"
const DEFAULT_RELEASE := 0.005
const MIN_STRETCH := 0.5
const MAX_STRETCH := 2.0
const SLICE_KEY := 60 ## チョップした断片の 1 つ目の鍵盤（C4）。2 つ目は C#4 …
## サンプルの編集（非破壊。元の WAV は変えない）の既定値。値を書き換えるときは丸ごと差し替える（slices は配列なので複製）
const EDIT_DEFAULTS := {"sample_start": 0.0, "sample_end": 1.0, "reverse": false, "fade_in": 0.0, "fade_out": 0.0, "gain_db": 0.0, "pitch": 0.0, "keep_length": false, "stretch": 1.0, "source_bpm": 0.0, "slices": [],
	"tune_on": false, "tune_key": 0, "tune_scale": "chromatic", "tune_speed": 0.0, "tune_mix": 1.0, "voice_notes": []}
## 音程補正（ケロケロ）の音階: 名前 -> [表示名, 主音からの半音]
const TUNE_SCALES := {
	"chromatic": ["すべての音", [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]],
	"major": ["メジャー", [0, 2, 4, 5, 7, 9, 11]],
	"minor": ["マイナー", [0, 2, 3, 5, 7, 8, 10]],
	"major_penta": ["メジャーペンタ（5 音）", [0, 2, 4, 7, 9]],
	"minor_penta": ["マイナーペンタ（5 音）", [0, 3, 5, 7, 10]],
}

## アルペジエーターの並び方（エンジンの ArpSettings::Mode と同じ順）
const ARP_MODES := ["上がる", "下がる", "上下", "弾いた順", "ランダム", "和音で刻む"]
## [表示名, 1 歩の拍]
const ARP_RATES := [["1/4", 1.0], ["1/8", 0.5], ["1/16", 0.25], ["1/32", 0.125], ["1/8 3連", 1.0 / 3.0], ["1/16 3連", 1.0 / 6.0]]
const ARP_DEFAULTS := {"arp_on": false, "arp_mode": 0, "arp_rate": 2, "arp_gate": 0.5, "arp_octaves": 1}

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
var sf_bank := 0 ## SoundFont（GM 音源。sample_path が .sf2 / .sf3）のプリセットの bank（128 はドラムセット）
var sf_program := 0 ## 同じく program（GM の楽器の番号 0..127）
var synth := {} ## シンセのとき: パラメータ名 -> 値（SynthCatalog）。書き換えるときは丸ごと差し替える（Undo のため）
# ---- サンプルの編集（サンプラーのとき） ----
var sample_start := 0.0 ## 切り取りの始まり（0..1。元の長さに対する位置）
var sample_end := 1.0
var reverse := false ## 逆再生（切り取った範囲を反転）
var fade_in := 0.0 ## ms
var fade_out := 0.0 ## ms
var gain_db := 0.0
var pitch := 0.0 ## 半音。keep_length でなければ早回し・遅回し（長さも変わる）
var keep_length := false ## ピッチを変えても長さを保つ
var stretch := 1.0 ## 音程を変えずに長さを伸び縮みさせる倍率（MIN_STRETCH..MAX_STRETCH）
var source_bpm := 0.0 ## 素材の BPM（「曲のテンポに合わせる」で決めた値。0 なら決めていない）。音には影響しない
var slices: Array = [] ## チョップ: [{start, end, reverse}]（0..1）。あれば SLICE_KEY から順に鍵盤に割り当てる

# ---- アルペジエーター（押さえた和音を、拍の刻みで 1 音ずつ鳴らす。どの楽器でも使える） ----
var arp_on := false
var arp_mode := 0 ## ARP_MODES の番号
var arp_rate := 2 ## ARP_RATES の番号（既定は 1/16）
var arp_gate := 0.5 ## 1 音の長さ（1 歩に対する割合 0.05..1）
var arp_octaves := 1 ## 1..4（2 なら 1 オクターブ上まで広げる）

## 重ねて鳴らすチャンネルの id（FL Studio の Layer）。このチャンネルのノート・鍵盤の演奏で、これらも同じ音を鳴らす。
## 音量・パン・ミキサーのトラック・アルペジエーターは重ねた先のものを使う。書き換えるときは丸ごと差し替える
var layers: Array = []

var tune_on := false ## 音程補正（ケロケロボイス）。声の音程を、音階の一番近い音に吸い付かせる
var tune_key := 0 ## 主音（0 = C … 11 = B）
var tune_scale := "chromatic" ## TUNE_SCALES の名前
var tune_speed := 0.0 ## ms。0 なら一瞬で吸い付く（ケロケロ）、大きいほど自然
var tune_mix := 1.0 ## 0..1。補正した声と元の声を混ぜる割合（1 なら補正した声だけ）
var voice_notes: Array = [] ## 歌の 1 音ずつの直し（VoiceNotes の形）。空なら直していない。書き換えるときは丸ごと差し替える


func is_synth() -> bool:
	return type == TYPE_SYNTH


## GM 音源（SoundFont のプリセット）のチャンネル
func is_soundfont() -> bool:
	return not is_synth() and GmCatalog.is_soundfont(sample_path)


func is_gm_drums() -> bool:
	return is_soundfont() and sf_bank == GmCatalog.DRUM_BANK


## 1 つの録音（WAV / FLAC）を鳴らすチャンネル（サンプルの編集・ボコーダーの声に使える）
func has_sample_file() -> bool:
	return not is_synth() and not sample_path.is_empty() and not SfzInstrument.is_sfz(sample_path) and not is_soundfont()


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


## 音程補正で使う音（bit 0 = C … bit 11 = B）
func tune_scale_mask() -> int:
	var mask := 0
	for i in TUNE_SCALES[tune_scale][1]:
		mask |= 1 << ((tune_key + int(i)) % 12)
	return mask


## エンジンの set_arp に渡す形
func arp_options() -> Dictionary:
	return {"on": arp_on, "mode": arp_mode, "beats": ARP_RATES[clampi(arp_rate, 0, ARP_RATES.size() - 1)][1], "gate": arp_gate, "octaves": arp_octaves}


func arp_values() -> Dictionary:
	var d := {}
	for k in ARP_DEFAULTS:
		d[k] = get(k)
	return d


## 元の長さに対する、鳴らしたときの長さの倍率（ピッチの早回しと「長さ」を合わせたもの）
func length_factor() -> float:
	return stretch if keep_length else stretch / pow(2.0, pitch / 12.0)


## エンジンの load_sample_edit に渡す形
func edit_options() -> Dictionary:
	var kept_pitch := pitch if keep_length else 0.0
	return {"start": sample_start, "end": sample_end, "reverse": reverse, "fade_in": fade_in, "fade_out": fade_out,
		"gain": gain_db, "tune": 0.0 if keep_length else pitch, "root_key": root_key, "one_shot": one_shot, "release": release,
		"slices": slices, "slice_key": SLICE_KEY,
		"autotune": {"scale_mask": tune_scale_mask(), "speed": tune_speed, "mix": tune_mix} if tune_on else {},
		"notes": voice_notes if VoiceNotes.is_edited(voice_notes) else [],
		"warp": {"semitones": kept_pitch, "stretch": stretch} if kept_pitch != 0.0 or stretch != 1.0 else {}}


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
		"arp": _arp_dict(),
		"layers": layers.duplicate(),
		"soundfont": {"bank": sf_bank, "program": sf_program} if is_soundfont() else {},
	}


func _arp_dict() -> Dictionary:
	var d := arp_values()
	if d == ARP_DEFAULTS:
		return {}
	d["arp_gate"] = snappedf(arp_gate, 0.001)
	return d


func _edit_dict() -> Dictionary:
	var d := edit_values()
	for k in ["sample_start", "sample_end", "fade_in", "fade_out", "gain_db", "pitch", "stretch", "source_bpm", "tune_speed", "tune_mix"]:
		d[k] = snappedf(d[k], 0.00001)
	var sl := []
	for s in slices:
		sl.append({"start": snappedf(float(s.start), 0.00001), "end": snappedf(float(s.end), 0.00001), "reverse": bool(s.get("reverse", false))})
	d["slices"] = sl
	d["voice_notes"] = voice_notes.map(func(n: Dictionary) -> Dictionary:
		return {"start": snappedf(n.start, 0.000001), "end": snappedf(n.end, 0.000001), "to_start": snappedf(n.to_start, 0.000001), "to_end": snappedf(n.to_end, 0.000001),
			"key": snappedf(n.key, 0.001), "shift": snappedf(n.shift, 0.001)})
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
	var arp = d.get("arp", {})
	if typeof(arp) == TYPE_DICTIONARY:
		c.arp_on = bool(arp.get("arp_on", false))
		c.arp_mode = clampi(int(arp.get("arp_mode", 0)), 0, ARP_MODES.size() - 1)
		c.arp_rate = clampi(int(arp.get("arp_rate", 2)), 0, ARP_RATES.size() - 1)
		c.arp_gate = clampf(float(arp.get("arp_gate", 0.5)), 0.05, 1.0)
		c.arp_octaves = clampi(int(arp.get("arp_octaves", 1)), 1, 4)
	var sf = d.get("soundfont", {})
	if typeof(sf) == TYPE_DICTIONARY:
		c.sf_bank = clampi(int(sf.get("bank", 0)), 0, 128)
		c.sf_program = clampi(int(sf.get("program", 0)), 0, 127)
	var ly = d.get("layers", [])
	if typeof(ly) == TYPE_ARRAY:
		for v in ly:
			if (typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT) and not c.layers.has(int(v)) and int(v) != c.id:
				c.layers.append(int(v))
	var ed = d.get("edit", {})
	if typeof(ed) == TYPE_DICTIONARY:
		c.sample_start = clampf(float(ed.get("sample_start", 0.0)), 0.0, 1.0)
		c.sample_end = clampf(float(ed.get("sample_end", 1.0)), 0.0, 1.0)
		c.reverse = bool(ed.get("reverse", false))
		c.fade_in = maxf(0.0, float(ed.get("fade_in", 0.0)))
		c.fade_out = maxf(0.0, float(ed.get("fade_out", 0.0)))
		c.gain_db = float(ed.get("gain_db", 0.0))
		c.pitch = float(ed.get("pitch", 0.0))
		c.keep_length = bool(ed.get("keep_length", false))
		c.stretch = clampf(float(ed.get("stretch", 1.0)), MIN_STRETCH, MAX_STRETCH)
		c.source_bpm = maxf(0.0, float(ed.get("source_bpm", 0.0)))
		var sl := []
		for s in ed.get("slices", []):
			if typeof(s) == TYPE_DICTIONARY:
				sl.append({"start": clampf(float(s.get("start", 0.0)), 0.0, 1.0), "end": clampf(float(s.get("end", 1.0)), 0.0, 1.0), "reverse": bool(s.get("reverse", false))})
		c.slices = sl
		c.voice_notes = VoiceNotes.sanitize(ed.get("voice_notes", []))
		c.tune_on = bool(ed.get("tune_on", false))
		c.tune_key = posmod(int(ed.get("tune_key", 0)), 12)
		var scale := str(ed.get("tune_scale", "chromatic"))
		c.tune_scale = scale if TUNE_SCALES.has(scale) else "chromatic"
		c.tune_speed = maxf(0.0, float(ed.get("tune_speed", 0.0)))
		c.tune_mix = clampf(float(ed.get("tune_mix", 1.0)), 0.0, 1.0)
	return c
