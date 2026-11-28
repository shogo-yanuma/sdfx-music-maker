class_name SequenceCompiler
extends RefCounted
## SongProject を音声エンジン（SfxEngineStream.set_sequence）用のイベント列に展開する。
## エンジン側のサンプル ID にはチャンネル ID をそのまま使う。


## パターン 1 つだけを先頭から並べる（パターン再生モード）
static func compile_pattern(p_project: SongProject, p_pattern: PatternData) -> Array:
	var events := []
	if p_pattern == null:
		return events
	var limit := p_pattern.length_ticks(p_project)
	var channels := _channel_map(p_project)
	for n in p_pattern.notes:
		if n.tick < limit:
			_append(events, channels, n, 0)
	return events


## プレイリストのクリップをすべて展開する（ソング再生モード）
static func compile_song(p_project: SongProject) -> Array:
	var events := []
	var channels := _channel_map(p_project)
	for clip in p_project.clips:
		var pat := p_project.find_pattern(clip.pattern_id)
		if pat == null or p_project.is_track_muted(clip.track):
			continue
		var clip_len := clip.effective_length(p_project)
		for n in pat.notes:
			if n.tick < clip_len:
				_append(events, channels, n, clip.start_tick)
	return events


## 鳴らすチャンネルだけを返す。ソロが 1 つでもあればソロのチャンネルだけ、なければミュート以外
static func _channel_map(p_project: SongProject) -> Dictionary:
	var any_solo := p_project.channels.any(func(c: ChannelData) -> bool: return c.solo)
	var m := {}
	for c in p_project.channels:
		if (c.solo if any_solo else not c.muted):
			m[c.id] = c
	return m


static func _append(r_events: Array, p_channels: Dictionary, p_note: NoteData, p_offset: int) -> void:
	var ch: ChannelData = p_channels.get(p_note.channel_id)
	if ch == null:
		return
	r_events.append({
		"tick": p_offset + p_note.tick,
		"length": p_note.length,
		"sample": ch.id,
		"key": p_note.key,
		"velocity": p_note.velocity * ch.volume,
		"pan": ch.pan,
		"channel": ch.id,
		"track": ch.mixer_track,
	})
