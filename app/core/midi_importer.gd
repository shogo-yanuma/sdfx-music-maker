class_name MidiImporter
extends RefCounted
## MIDI ファイルを、このプロジェクトのチャンネル・パターン・プレイリストのクリップに組み立てる（モデルはまだ変えない）。
## できたもの（plan）は ProjectMgr.import_midi() に渡して 1 回の Undo で追加する。
##
## - パートごとに新しいシンセのチャンネルを作る（音の高さと重なり方からプリセットを選ぶ）か、
##   MIDI の楽器（プログラム番号。10 ch はドラムセット）の GM 音源のチャンネルを作るか、選択中のチャンネルにまとめる
## - 曲を section_bars 小節ずつのパターンに分ける。中身が同じ区間は同じパターンを使い回す（何も無い区間は作らない）
## - プレイリストには、空いているトラックに区間の順に並べる

const SECTION_CHOICES := [4, 8, 16, 32, 64]
const GM_DRUM_CHANNEL := 9


## p_options: {name: String, target_channel_id: int (-1 = パートごとに新しいチャンネル), gm: bool (新しいチャンネルを GM 音源にする),
##   section_bars: int, place: bool}
static func build(p_project: SongProject, p_midi: MidiFile, p_options: Dictionary) -> Dictionary:
	var name: String = p_options.get("name", "MIDI")
	var target_id: int = p_options.get("target_channel_id", -1)
	var section_bars: int = clampi(int(p_options.get("section_bars", 8)), 1, 64)
	var gm: bool = p_options.get("gm", false)
	var scale := float(p_project.ppq) / float(p_midi.division)
	var bar := p_project.ticks_per_bar()

	# チャンネル（パートごと）
	var channels: Array[ChannelData] = []
	var part_channel := [] # パートの番号 -> チャンネル id
	for i in p_midi.parts.size():
		var part: Dictionary = p_midi.parts[i]
		if target_id >= 0:
			part_channel.append(target_id)
			continue
		var ch := ChannelData.new()
		ch.id = p_project.new_id()
		ch.name = part.name + (" (ドラム)" if part.channel == GM_DRUM_CHANNEL and not part.name.contains("ドラム") else "")
		if gm:
			var bp := gm_preset(part)
			var v := GmCatalog.channel_values(bp[0], bp[1])
			for k in v:
				ch.set(k, v[k])
		else:
			ch.type = ChannelData.TYPE_SYNTH
			ch.one_shot = false
			ch.synth = SynthCatalog.preset_params(guess_preset(part))
		ch.color = AppTheme.CHANNEL_COLORS[(p_project.channels.size() + i) % AppTheme.CHANNEL_COLORS.size()]
		channels.append(ch)
		part_channel.append(ch.id)

	# 曲全体のノート（プロジェクトの tick）
	var all := []
	for i in p_midi.parts.size():
		for n in p_midi.parts[i].notes:
			all.append({"ch": part_channel[i], "tick": roundi(n.tick * scale), "length": maxi(1, roundi(n.length * scale)),
				"key": n.key, "velocity": n.velocity})
	var end := 0
	for n in all:
		end = maxi(end, n.tick + n.length)
	var total_bars := maxi(1, ceili(float(end) / bar))

	# 区間ごとのパターン（同じ中身は使い回す）
	var patterns: Array[PatternData] = []
	var clips := [] # [[開始 tick, PatternData], ...]
	var by_signature := {}
	var color: Color = AppTheme.CHANNEL_COLORS[(p_project.patterns.size() + 3) % AppTheme.CHANNEL_COLORS.size()]
	var sections := ceili(float(total_bars) / section_bars)
	for s in sections:
		var bars := mini(section_bars, total_bars - s * section_bars)
		var from := s * section_bars * bar
		var to := from + bars * bar
		var notes: Array[NoteData] = []
		for n in all:
			if n.tick >= from and n.tick < to:
				notes.append(NoteData.create(n.ch, n.tick - from, mini(n.length, to - n.tick), n.key, n.velocity))
		if notes.is_empty():
			continue
		var sig := _signature(notes, bars)
		var pat: PatternData = by_signature.get(sig)
		if pat == null:
			pat = PatternData.new()
			pat.id = p_project.new_id()
			pat.name = "%s %d" % [name, patterns.size() + 1] if sections > 1 else name
			pat.color = color
			pat.length_bars = bars
			pat.notes = notes
			patterns.append(pat)
			by_signature[sig] = pat
		clips.append([from, pat])

	return {
		"name": name,
		"channels": channels,
		"patterns": patterns,
		"clips": clips if p_options.get("place", true) else [],
		"bars": total_bars,
		"notes": all.size(),
	}


## パートの GM 音源の [bank, program]（10 ch はドラムセット。SoundFont に無いドラムセットはスタンダード）
static func gm_preset(p_part: Dictionary) -> Array:
	var program := clampi(int(p_part.get("program", 0)), 0, 127)
	if p_part.channel == GM_DRUM_CHANNEL:
		for k in GmCatalog.drum_kits():
			if k[0] == program:
				return [GmCatalog.DRUM_BANK, program]
		return [GmCatalog.DRUM_BANK, 0]
	return [0, program]


## 音の高さと重なり方から、合いそうなシンセのプリセットを選ぶ
static func guess_preset(p_part: Dictionary) -> String:
	var notes: Array = p_part.notes
	if notes.is_empty():
		return SynthCatalog.DEFAULT_PRESET
	if p_part.channel == GM_DRUM_CHANNEL:
		return "Chip Square"
	var sum := 0.0
	for n in notes:
		sum += n.key
	var avg := sum / notes.size()
	# 同時に鳴っている音の最大数
	var events := []
	for n in notes:
		events.append([n.tick, 1])
		events.append([n.tick + n.length, -1])
	events.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var cur := 0
	var poly := 0
	for e in events:
		cur += e[1]
		poly = maxi(poly, cur)
	if avg < 48.0:
		return "Sub Bass" if poly <= 1 else "Reese Bass"
	if poly >= 3:
		return "Pad"
	if avg >= 60.0:
		return "Supersaw Lead"
	return "Pluck"


static func _signature(p_notes: Array[NoteData], p_bars: int) -> String:
	var parts := PackedStringArray([str(p_bars)])
	var arr := p_notes.duplicate()
	arr.sort_custom(func(a: NoteData, b: NoteData) -> bool:
		return a.tick < b.tick or (a.tick == b.tick and (a.key < b.key or (a.key == b.key and a.channel_id < b.channel_id))))
	for n in arr:
		parts.append("%d,%d,%d,%d,%.3f" % [n.channel_id, n.tick, n.length, n.key, n.velocity])
	return ";".join(parts)
