class_name NoteData
extends RefCounted
## パターン内の 1 ノート。tick はパターン先頭からの位置。

var channel_id := 0
var tick := 0
var length := 24
var key := 60
var velocity := 0.8
var reverse := false ## このノートだけ逆再生（サンプル・チョップの断片。シンセでは無視）


static func create(p_channel_id: int, p_tick: int, p_length: int, p_key := 60, p_velocity := 0.8) -> NoteData:
	var n := NoteData.new()
	n.channel_id = p_channel_id
	n.tick = p_tick
	n.length = p_length
	n.key = p_key
	n.velocity = p_velocity
	return n


## 同じ内容の写し（位置・チャンネルは変えられる）
func copy(p_tick := -1, p_channel_id := -1) -> NoteData:
	var n := create(channel_id if p_channel_id < 0 else p_channel_id, tick if p_tick < 0 else p_tick, length, key, velocity)
	n.reverse = reverse
	return n


func end_tick() -> int:
	return tick + length


func to_dict() -> Dictionary:
	var d := {"ch": channel_id, "t": tick, "len": length, "key": key, "vel": snappedf(velocity, 0.001)}
	if reverse:
		d["rev"] = true
	return d


static func from_dict(d: Dictionary) -> NoteData:
	var n := create(int(d.get("ch", 0)), int(d.get("t", 0)), int(d.get("len", 24)), int(d.get("key", 60)), float(d.get("vel", 0.8)))
	n.reverse = bool(d.get("rev", false))
	return n
