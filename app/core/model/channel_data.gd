class_name ChannelData
extends RefCounted
## チャンネルラックの 1 行（＝ 1 つの楽器）。サンプラーかシンセ。

const TYPE_SAMPLER := "sampler"
const TYPE_SYNTH := "synth"
const DEFAULT_RELEASE := 0.005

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


func is_synth() -> bool:
	return type == TYPE_SYNTH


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
	}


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
	return c
