class_name NoteData
extends RefCounted
## パターン内の 1 ノート。tick はパターン先頭からの位置。

var channel_id := 0
var tick := 0
var length := 24
var key := 60
var velocity := 0.8


static func create(p_channel_id: int, p_tick: int, p_length: int, p_key := 60, p_velocity := 0.8) -> NoteData:
	var n := NoteData.new()
	n.channel_id = p_channel_id
	n.tick = p_tick
	n.length = p_length
	n.key = p_key
	n.velocity = p_velocity
	return n


func end_tick() -> int:
	return tick + length


func to_dict() -> Dictionary:
	return {"ch": channel_id, "t": tick, "len": length, "key": key, "vel": snappedf(velocity, 0.001)}


static func from_dict(d: Dictionary) -> NoteData:
	return create(int(d.get("ch", 0)), int(d.get("t", 0)), int(d.get("len", 24)), int(d.get("key", 60)), float(d.get("vel", 0.8)))
