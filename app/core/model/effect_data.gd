class_name EffectData
extends RefCounted
## ミキサートラックに挿したエフェクト 1 つ。種類とパラメータの定義はエンジン側のカタログ
## （SfxEngineStream.get_effect_catalog / EffectCatalog）にあり、ここには値だけを持つ。

var id := 0 ## エンジン側でエフェクトの状態を保つための識別子（プロジェクト内で一意）
var type := ""
var enabled := true
var params := {} ## name -> float。カタログの既定値と違うものだけでなく、すべて持つ


static func create(p_id: int, p_type: String) -> EffectData:
	var e := EffectData.new()
	e.id = p_id
	e.type = p_type
	e.params = EffectCatalog.default_params(p_type)
	return e


func duplicate_with_id(p_id: int) -> EffectData:
	var e := EffectData.new()
	e.id = p_id
	e.type = type
	e.enabled = enabled
	e.params = params.duplicate()
	return e


## エンジンの set_track_effects に渡す形
func to_engine() -> Dictionary:
	return {"id": id, "type": type, "enabled": enabled, "params": params}


func to_dict() -> Dictionary:
	var ps := {}
	for k in params:
		ps[k] = snappedf(params[k], 0.0001)
	return {"id": id, "type": type, "enabled": enabled, "params": ps}


static func from_dict(d: Dictionary) -> EffectData:
	var e := EffectData.new()
	e.id = int(d.get("id", 0))
	e.type = str(d.get("type", ""))
	e.enabled = bool(d.get("enabled", true))
	e.params = EffectCatalog.default_params(e.type)
	var ps: Dictionary = d.get("params", {})
	for k in ps:
		e.params[str(k)] = float(ps[k])
	return e
