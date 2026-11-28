class_name ClipData
extends RefCounted
## プレイリスト上に置いたパターンのクリップ。

var track := 0
var start_tick := 0
var pattern_id := 0
var length_ticks := 0 # 0 ならパターンの長さを使う


static func create(p_track: int, p_start_tick: int, p_pattern_id: int, p_length_ticks := 0) -> ClipData:
	var c := ClipData.new()
	c.track = p_track
	c.start_tick = p_start_tick
	c.pattern_id = p_pattern_id
	c.length_ticks = p_length_ticks
	return c


func effective_length(p_project: SongProject) -> int:
	if length_ticks > 0:
		return length_ticks
	var pat := p_project.find_pattern(pattern_id)
	return pat.length_ticks(p_project) if pat else p_project.ticks_per_bar()


func to_dict() -> Dictionary:
	return {"track": track, "start": start_tick, "pattern": pattern_id, "len": length_ticks}


static func from_dict(d: Dictionary) -> ClipData:
	return create(int(d.get("track", 0)), int(d.get("start", 0)), int(d.get("pattern", 0)), int(d.get("len", 0)))
