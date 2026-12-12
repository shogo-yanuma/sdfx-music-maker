class_name PatternData
extends RefCounted
## パターン。全チャンネル分のノートをまとめて持つ（FL Studio と同じ考え方）。

var id := 0
var name := "Pattern 1"
var color := Color(0.45, 0.7, 0.45)
var length_bars := 1
var notes: Array[NoteData] = []
var loop_start := 0 ## PAT で繰り返す範囲（tick）。loop_end <= loop_start なら範囲なし（パターン全体）
var loop_end := 0


func length_ticks(p_project: SongProject) -> int:
	return length_bars * p_project.ticks_per_bar()


## パターンの長さに収まるループ範囲があるか（範囲を決めたあとで短くしたパターンでは、はみ出した分を除いて考える）
func has_loop(p_project: SongProject) -> bool:
	return mini(loop_end, length_ticks(p_project)) > loop_start


## PAT で繰り返し再生する範囲 [start, end)。ループ範囲が無ければパターン全体
func play_range(p_project: SongProject) -> Vector2i:
	var length := length_ticks(p_project)
	return Vector2i(loop_start, mini(loop_end, length)) if has_loop(p_project) else Vector2i(0, length)


func notes_for_channel(p_channel_id: int) -> Array[NoteData]:
	var out: Array[NoteData] = []
	for n in notes:
		if n.channel_id == p_channel_id:
			out.append(n)
	return out


func find_note(p_channel_id: int, p_tick: int, p_key := -1) -> NoteData:
	for n in notes:
		if n.channel_id == p_channel_id and n.tick == p_tick and (p_key < 0 or n.key == p_key):
			return n
	return null


func to_dict() -> Dictionary:
	var arr := []
	for n in notes:
		arr.append(n.to_dict())
	var d := {"id": id, "name": name, "color": color.to_html(false), "bars": length_bars, "notes": arr}
	if loop_end > loop_start:
		d["loop"] = [loop_start, loop_end]
	return d


static func from_dict(d: Dictionary) -> PatternData:
	var p := PatternData.new()
	p.id = int(d.get("id", 0))
	p.name = str(d.get("name", "Pattern"))
	p.color = Color.from_string(str(d.get("color", "73b373")), p.color)
	p.length_bars = maxi(1, int(d.get("bars", 1)))
	var lp: Array = d.get("loop", [0, 0])
	if lp.size() == 2:
		p.loop_start = maxi(0, int(lp[0]))
		p.loop_end = maxi(0, int(lp[1]))
	for nd in d.get("notes", []):
		p.notes.append(NoteData.from_dict(nd))
	return p
