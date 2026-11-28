class_name MixerTrackData
extends RefCounted
## ミキサーの 1 トラック。index 0 がマスター、1.. がインサート。
## 音量は線形の倍率（1.0 = 0dB）。チャンネルは ChannelData.mixer_track でどのトラックへ送るかを決める。

const MAX_GAIN := 2.0 ## +6dB

var name := ""
var color := Color(0.5, 0.55, 0.6)
var volume := 1.0
var pan := 0.0
var muted := false
var solo := false
var effects: Array[EffectData] = []


static func default_name(p_index: int) -> String:
	return "Master" if p_index == 0 else "Insert %d" % p_index


## 既定の名前のままか（チャンネルを割り当てたときに名前を引き継ぐかの判定）
func has_default_name(p_index: int) -> bool:
	return name.is_empty() or name == default_name(p_index)


func display_name(p_index: int) -> String:
	return default_name(p_index) if name.is_empty() else name


func is_default(p_index: int) -> bool:
	return has_default_name(p_index) and volume == 1.0 and pan == 0.0 and not muted and not solo and effects.is_empty()


func find_effect(p_id: int) -> EffectData:
	for e in effects:
		if e.id == p_id:
			return e
	return null


func to_dict() -> Dictionary:
	var fx := []
	for e in effects:
		fx.append(e.to_dict())
	return {
		"name": name,
		"color": color.to_html(false),
		"volume": snappedf(volume, 0.0001),
		"pan": snappedf(pan, 0.001),
		"muted": muted,
		"solo": solo,
		"effects": fx,
	}


static func from_dict(d: Dictionary) -> MixerTrackData:
	var t := MixerTrackData.new()
	t.name = str(d.get("name", ""))
	t.color = Color.from_string(str(d.get("color", "")), t.color)
	t.volume = clampf(float(d.get("volume", 1.0)), 0.0, MAX_GAIN)
	t.pan = clampf(float(d.get("pan", 0.0)), -1.0, 1.0)
	t.muted = bool(d.get("muted", false))
	t.solo = bool(d.get("solo", false))
	for ed in d.get("effects", []):
		var e := EffectData.from_dict(ed)
		if EffectCatalog.has_type(e.type):
			t.effects.append(e)
	return t
