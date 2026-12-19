class_name AutomationTarget
extends RefCounted
## オートメーションの対象（何を動かすか）の扱い。target は Dictionary:
##   {kind: "mixer_volume" | "mixer_pan", track}
##   {kind: "effect", effect_id, param}
##   {kind: "synth", channel_id, param}
##   {kind: "channel_volume" | "channel_pitch", channel_id}
## 値はオートメーションの中では 0..1 で持ち、ここで実際の単位に直す。

const PITCH_RANGE := 24.0 ## チャンネルのピッチは ±24 半音


static func mixer_volume(p_track: int) -> Dictionary:
	return {"kind": "mixer_volume", "track": p_track}


static func mixer_pan(p_track: int) -> Dictionary:
	return {"kind": "mixer_pan", "track": p_track}


static func effect(p_effect_id: int, p_param: String) -> Dictionary:
	return {"kind": "effect", "effect_id": p_effect_id, "param": p_param}


static func synth(p_channel_id: int, p_param: String) -> Dictionary:
	return {"kind": "synth", "channel_id": p_channel_id, "param": p_param}


static func channel_volume(p_channel_id: int) -> Dictionary:
	return {"kind": "channel_volume", "channel_id": p_channel_id}


static func channel_pitch(p_channel_id: int) -> Dictionary:
	return {"kind": "channel_pitch", "channel_id": p_channel_id}


## 同じ対象かを比べるための文字列
static func key(p_target: Dictionary) -> String:
	return "%s:%d:%d:%d:%s" % [p_target.get("kind", ""), int(p_target.get("track", -1)), int(p_target.get("effect_id", -1)),
		int(p_target.get("channel_id", -1)), p_target.get("param", "")]


## 対象がまだプロジェクトにあるか（チャンネルやエフェクトを消すと無くなる）
static func exists(p_project: SongProject, p_target: Dictionary) -> bool:
	match p_target.get("kind", ""):
		"mixer_volume", "mixer_pan":
			var t := int(p_target.get("track", -1))
			return t >= 0 and t < SongProject.MIXER_TRACKS
		"effect":
			return not p_project.find_effect(int(p_target.get("effect_id", 0))).is_empty()
		"synth":
			var ch := p_project.find_channel(int(p_target.get("channel_id", 0)))
			return ch != null and ch.is_synth()
		"channel_volume", "channel_pitch":
			return p_project.find_channel(int(p_target.get("channel_id", 0))) != null
	return false


## パラメータの定義（カタログと同じ形）＋ map（エンジンでの対応: linear / log / gain）
static func info(p_project: SongProject, p_target: Dictionary) -> Dictionary:
	match p_target.get("kind", ""):
		"mixer_volume":
			return {"label": "音量", "min": 0.0, "max": MixerTrackData.MAX_GAIN, "default": 1.0, "unit": "gain", "map": "gain"}
		"mixer_pan":
			return {"label": "パン", "min": -1.0, "max": 1.0, "default": 0.0, "unit": "pan", "map": "linear"}
		"channel_volume":
			return {"label": "音量", "min": 0.0, "max": 1.25, "default": 0.8, "unit": "", "map": "linear"}
		"channel_pitch":
			return {"label": "ピッチ", "min": -PITCH_RANGE, "max": PITCH_RANGE, "default": 0.0, "unit": "半音", "map": "linear"}
		"effect":
			var found := p_project.find_effect(int(p_target.get("effect_id", 0)))
			if found.is_empty():
				return {}
			var e: EffectData = found[1]
			var pi := EffectCatalog.param_info(e.type, p_target.get("param", "")).duplicate()
			if not pi.is_empty():
				pi["map"] = "log" if pi.get("log", false) else "linear"
			return pi
		"synth":
			var pi := SynthCatalog.param_info(p_target.get("param", "")).duplicate()
			if not pi.is_empty():
				pi["map"] = "log" if pi.get("log", false) else "linear"
			return pi
	return {}


## 表示名（「ミキサー Snare: 音量」「Insert 7 フィルター: 周波数」「Lead: フィルター 周波数」など）
static func label(p_project: SongProject, p_target: Dictionary) -> String:
	if not exists(p_project, p_target):
		return "（対象がありません）"
	var pi := info(p_project, p_target)
	match p_target.get("kind", ""):
		"mixer_volume", "mixer_pan":
			var t := int(p_target.track)
			return "ミキサー %s: %s" % [p_project.mixer_track(t).display_name(t), pi.label]
		"effect":
			var found := p_project.find_effect(int(p_target.effect_id))
			var tr: int = found[0]
			var e: EffectData = found[1]
			return "%s %s: %s" % [p_project.mixer_track(tr).display_name(tr), EffectCatalog.label(e.type), pi.label]
		"synth":
			var ch := p_project.find_channel(int(p_target.channel_id))
			return "%s: %s %s" % [ch.name, pi.get("group", ""), pi.label]
		_:
			var ch := p_project.find_channel(int(p_target.channel_id))
			return "%s: %s" % [ch.name, pi.label]


## プロジェクトにあるオートメーションの対象（key の集合）。つまみの色分け用
static func automated_keys(p_project: SongProject) -> Dictionary:
	var out := {}
	for a in p_project.automations:
		out[key(a.target)] = true
	return out


## レーンの点 [tick, 値, tick, 値, ...] の p_tick での値（0..1）。エンジンの AutoLane::eval と同じ
static func eval_points(p_points: PackedFloat64Array, p_tick: float) -> float:
	var n := p_points.size() / 2
	if n == 0:
		return 0.0
	if p_tick <= p_points[0]:
		return p_points[1]
	if p_tick >= p_points[(n - 1) * 2]:
		return p_points[(n - 1) * 2 + 1]
	var lo := 0
	var hi := n - 1
	while hi - lo > 1: # p_tick を挟む 2 点を二分探索
		var mid := (lo + hi) / 2
		if p_points[mid * 2] <= p_tick:
			lo = mid
		else:
			hi = mid
	var t0 := p_points[lo * 2]
	var t1 := p_points[hi * 2]
	var f := (p_tick - t0) / (t1 - t0) if t1 > t0 else 1.0
	return lerpf(p_points[lo * 2 + 1], p_points[hi * 2 + 1], f)


static func norm_to_value(p_info: Dictionary, p_norm: float) -> float:
	if p_info.get("map", "") == "gain":
		return float(p_info.max) * pow(clampf(p_norm, 0.0, 1.0), 3.0)
	return EffectCatalog.norm_to_value(p_info, p_norm)


static func value_to_norm(p_info: Dictionary, p_value: float) -> float:
	if p_info.get("map", "") == "gain":
		return pow(clampf(p_value / float(p_info.max), 0.0, 1.0), 1.0 / 3.0)
	return EffectCatalog.value_to_norm(p_info, p_value)


static func format(p_info: Dictionary, p_norm: float) -> String:
	if p_info.is_empty():
		return ""
	var v := norm_to_value(p_info, p_norm)
	match p_info.get("unit", ""):
		"gain":
			return "-inf dB" if v <= 0.0001 else "%+.1f dB" % (20.0 * log(v) / log(10.0))
		"pan":
			return "C" if absf(v) < 0.005 else ("L%d" % roundi(-v * 100) if v < 0 else "R%d" % roundi(v * 100))
	return EffectCatalog.format_value(p_info, v)


## 今の（オートメーションをかけていない）値 0..1
static func current_norm(p_project: SongProject, p_target: Dictionary) -> float:
	var pi := info(p_project, p_target)
	if pi.is_empty():
		return 0.5
	var v := float(pi.get("default", 0.0))
	match p_target.get("kind", ""):
		"mixer_volume":
			v = p_project.mixer_track(int(p_target.track)).volume
		"mixer_pan":
			v = p_project.mixer_track(int(p_target.track)).pan
		"effect":
			var e: EffectData = p_project.find_effect(int(p_target.effect_id))[1]
			v = float(e.params.get(p_target.param, v))
		"synth":
			v = float(p_project.find_channel(int(p_target.channel_id)).synth.get(p_target.param, v))
		"channel_volume":
			v = p_project.find_channel(int(p_target.channel_id)).volume
		"channel_pitch":
			v = 0.0
	return value_to_norm(pi, v)


## エンジンの set_automation に渡すレーンの基本部分（点は呼び出し側で足す）
static func engine_lane(p_project: SongProject, p_target: Dictionary) -> Dictionary:
	var pi := info(p_project, p_target)
	var d := {"map": pi.get("map", "linear"), "min": float(pi.get("min", 0.0)), "max": float(pi.get("max", 1.0))}
	match p_target.get("kind", ""):
		"mixer_volume":
			d.merge({"target": "track_gain", "track": int(p_target.track)})
		"mixer_pan":
			d.merge({"target": "track_pan", "track": int(p_target.track)})
		"effect":
			d.merge({"target": "effect", "effect_id": int(p_target.effect_id), "param": p_target.param})
		"synth":
			d.merge({"target": "synth", "channel": int(p_target.channel_id), "param": p_target.param})
		"channel_volume":
			d.merge({"target": "channel_volume", "channel": int(p_target.channel_id)})
		"channel_pitch":
			d.merge({"target": "channel_pitch", "channel": int(p_target.channel_id)})
	return d
