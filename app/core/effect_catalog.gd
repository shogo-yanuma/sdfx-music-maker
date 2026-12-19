class_name EffectCatalog
extends RefCounted
## エフェクトの種類とパラメータの定義。正本は C++ エンジン（SfxEngineStream.get_effect_catalog）。
## 一度だけ問い合わせてキャッシュする。

static var _types: Array = []
static var _by_type: Dictionary = {}


static func _ensure() -> void:
	if not _types.is_empty():
		return
	var s := SfxEngineStream.new()
	_types = s.get_effect_catalog()
	for t in _types:
		_by_type[t.type] = t


## [{type, label, params: [{name, label, min, max, default, unit, steps, log, choices}]}]
static func types() -> Array:
	_ensure()
	return _types


static func has_type(p_type: String) -> bool:
	_ensure()
	return _by_type.has(p_type)


static func info(p_type: String) -> Dictionary:
	_ensure()
	return _by_type.get(p_type, {})


static func label(p_type: String) -> String:
	return info(p_type).get("label", p_type)


static func param_info(p_type: String, p_name: String) -> Dictionary:
	for pi in info(p_type).get("params", []):
		if pi.name == p_name:
			return pi
	return {}


static func default_params(p_type: String) -> Dictionary:
	var d := {}
	for pi in info(p_type).get("params", []):
		d[pi.name] = float(pi.default)
	return d


## 表示用の文字列（"2.0 kHz", "-6.0 dB", "ローパス" など）
static func format_value(p_info: Dictionary, p_value: float) -> String:
	var choices: PackedStringArray = p_info.get("choices", PackedStringArray())
	if not choices.is_empty():
		var i := clampi(roundi(p_value - float(p_info.min)), 0, choices.size() - 1)
		return choices[i]
	var unit: String = p_info.get("unit", "")
	match unit:
		"Hz":
			if p_value >= 1000.0:
				return "%.2f kHz" % (p_value / 1000.0)
			if p_value < 10.0:
				return "%.2f Hz" % p_value # LFO の速さ（0.25 Hz など）
			return "%d Hz" % roundi(p_value)
		"dB":
			return "%+.1f dB" % p_value
		"ms":
			return "%.1f ms" % p_value if p_value < 10.0 else "%d ms" % roundi(p_value)
		"拍":
			return "%.3f 拍" % p_value
		":1":
			return "%.1f:1" % p_value
		"oct":
			return "%+d oct" % roundi(p_value) if int(p_info.get("steps", 0)) > 1 else "%+.2f oct" % p_value
		"半音":
			return "%+d 半音" % roundi(p_value) if int(p_info.get("steps", 0)) > 1 else "%.1f 半音" % p_value
		"cent":
			return "%+d cent" % roundi(p_value)
		"声":
			return "%d 声" % roundi(p_value)
		"bit":
			return "%d bit" % roundi(p_value)
		"°":
			return "%d°" % roundi(p_value)
		"パン":
			return "中央" if absf(p_value) < 0.005 else ("左 %d" % roundi(-p_value * 100.0) if p_value < 0.0 else "右 %d" % roundi(p_value * 100.0))
		_:
			return "%d%%" % roundi(p_value * 100.0)


## つまみの位置 0..1 ⇔ 値（対数・離散値を考慮）
static func value_to_norm(p_info: Dictionary, p_value: float) -> float:
	var lo := float(p_info.min)
	var hi := float(p_info.max)
	if hi <= lo:
		return 0.0
	if p_info.get("log", false) and lo > 0.0:
		return clampf(log(p_value / lo) / log(hi / lo), 0.0, 1.0)
	return clampf((p_value - lo) / (hi - lo), 0.0, 1.0)


static func norm_to_value(p_info: Dictionary, p_norm: float) -> float:
	var lo := float(p_info.min)
	var hi := float(p_info.max)
	var n := clampf(p_norm, 0.0, 1.0)
	var v: float
	if p_info.get("log", false) and lo > 0.0:
		v = lo * pow(hi / lo, n)
	else:
		v = lo + (hi - lo) * n
	var steps := int(p_info.get("steps", 0))
	if steps > 1:
		var step := (hi - lo) / (steps - 1)
		v = lo + roundf((v - lo) / step) * step
	return v
