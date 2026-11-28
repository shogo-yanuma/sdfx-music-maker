class_name PatternData
extends RefCounted
## パターン。全チャンネル分のノートをまとめて持つ（FL Studio と同じ考え方）。

var id := 0
var name := "Pattern 1"
var color := Color(0.45, 0.7, 0.45)
var length_bars := 1
var notes: Array[NoteData] = []


func length_ticks(p_project: SongProject) -> int:
	return length_bars * p_project.ticks_per_bar()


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
	return {"id": id, "name": name, "color": color.to_html(false), "bars": length_bars, "notes": arr}


static func from_dict(d: Dictionary) -> PatternData:
	var p := PatternData.new()
	p.id = int(d.get("id", 0))
	p.name = str(d.get("name", "Pattern"))
	p.color = Color.from_string(str(d.get("color", "73b373")), p.color)
	p.length_bars = maxi(1, int(d.get("bars", 1)))
	for nd in d.get("notes", []):
		p.notes.append(NoteData.from_dict(nd))
	return p
