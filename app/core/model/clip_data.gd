class_name ClipData
extends RefCounted
## プレイリスト上に置いたクリップ。パターンかオートメーションのどちらか（automation_id > 0 ならオートメーション）。

var track := 0
var start_tick := 0
var pattern_id := 0
var length_ticks := 0 # 0 ならパターン（オートメーション）の長さを使う
var automation_id := 0


static func create(p_track: int, p_start_tick: int, p_pattern_id: int, p_length_ticks := 0) -> ClipData:
	var c := ClipData.new()
	c.track = p_track
	c.start_tick = p_start_tick
	c.pattern_id = p_pattern_id
	c.length_ticks = p_length_ticks
	return c


func is_automation() -> bool:
	return automation_id > 0


## 同じ内容の別のクリップ
func copy() -> ClipData:
	var c := create(track, start_tick, pattern_id, length_ticks)
	c.automation_id = automation_id
	return c


func effective_length(p_project: SongProject) -> int:
	if length_ticks > 0:
		return length_ticks
	if automation_id > 0:
		var a := p_project.find_automation(automation_id)
		return a.length_ticks if a and a.length_ticks > 0 else p_project.ticks_per_bar()
	var pat := p_project.find_pattern(pattern_id)
	return pat.length_ticks(p_project) if pat else p_project.ticks_per_bar()


func to_dict() -> Dictionary:
	var d := {"track": track, "start": start_tick, "pattern": pattern_id, "len": length_ticks}
	if automation_id > 0:
		d["auto"] = automation_id
	return d


static func from_dict(d: Dictionary) -> ClipData:
	var c := create(int(d.get("track", 0)), int(d.get("start", 0)), int(d.get("pattern", 0)), int(d.get("len", 0)))
	c.automation_id = int(d.get("auto", 0))
	return c
