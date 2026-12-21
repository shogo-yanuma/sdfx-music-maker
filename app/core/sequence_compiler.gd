class_name SequenceCompiler
extends RefCounted
## SongProject を音声エンジン（SfxEngineStream.set_sequence）用のイベント列に展開する。
## エンジン側のサンプル ID にはチャンネル ID をそのまま使う。


## パターンの長さで音を切るか（PC ごとの設定。PAT のループの切れ目で鳴っている音も止める）
static func cut_at_pattern_end() -> bool:
	return bool(AppSettings.get_value("playback", "cut_at_pattern_end", true))


## パターン 1 つだけを先頭から並べる（パターン再生モード）
static func compile_pattern(p_project: SongProject, p_pattern: PatternData) -> Array:
	var events := []
	if p_pattern == null:
		return events
	var limit := p_pattern.length_ticks(p_project)
	var channels := _channel_map(p_project)
	var cut := cut_at_pattern_end()
	for n in p_pattern.notes:
		if n.tick < limit:
			_append(events, channels, n, 0, {}, limit - n.tick if cut else -1)
	return events


## プレイリストのクリップをすべて展開する（ソング再生モード）。
## クリップをパターンより長く伸ばしたときは、パターンを繰り返して埋める（1 小節のパターンを 2 小節にすると 2 回鳴る）。
## チャンネルの音量をオートメーションで動かすチャンネルは、エンジン側で音量を掛けるので velocity に含めない
static func compile_song(p_project: SongProject) -> Array:
	var events := []
	var channels := _channel_map(p_project)
	var auto_volume := automated_volume_channels(p_project)
	for clip in p_project.clips:
		if clip.is_automation():
			continue
		var pat := p_project.find_pattern(clip.pattern_id)
		if pat == null or p_project.is_track_muted(clip.track):
			continue
		var clip_len := clip.effective_length(p_project)
		var pat_len := pat.length_ticks(p_project)
		var cut := cut_at_pattern_end()
		var offset := 0
		while offset < clip_len:
			var rep_end := mini(clip_len, offset + pat_len) # この繰り返しの終わり（クリップの先頭から）
			for n in pat.notes:
				if n.tick < pat_len and offset + n.tick < clip_len:
					_append(events, channels, n, clip.start_tick + offset, auto_volume, rep_end - offset - n.tick if cut else -1)
			offset += pat_len
	return events


## オートメーションのクリップを、対象ごとに 1 本のレーン（エンジンの set_automation 用）にまとめる。
## クリップの間は前のクリップの最後の値を保ち、次のクリップの頭で切り替わる。
## オートメーションより長く伸ばしたクリップは、曲線を繰り返す（ワブルなどの周期的な動き）
static func compile_automation(p_project: SongProject) -> Array:
	var by_key := {} # key -> [ [start, AutomationData, clip_len], ... ]
	var targets := {}
	for clip in p_project.clips:
		if not clip.is_automation() or p_project.is_track_muted(clip.track):
			continue
		var a := p_project.find_automation(clip.automation_id)
		if a == null or a.points.is_empty() or not AutomationTarget.exists(p_project, a.target):
			continue
		var k := AutomationTarget.key(a.target)
		if not by_key.has(k):
			by_key[k] = []
			targets[k] = a.target
		by_key[k].append([clip.start_tick, a, clip.effective_length(p_project)])
	var lanes := []
	for k in by_key:
		var segs: Array = by_key[k]
		segs.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
		var pts := PackedFloat64Array()
		var last_value := -1.0
		for seg in segs:
			var start: int = seg[0]
			var a: AutomationData = seg[1]
			var length: int = seg[2]
			if last_value >= 0.0:
				pts.append_array([start, last_value]) # ここまでは前の値を保つ
			var cp := a.clip_points(length, a.loop_length(p_project.ticks_per_bar()))
			for p in cp:
				pts.append_array([start + p.x, p.y])
			last_value = cp[cp.size() - 1].y
		var lane := AutomationTarget.engine_lane(p_project, targets[k])
		lane["points"] = pts
		lane["key"] = k # 画面で今の値を出すため（エンジンは見ない）
		lanes.append(lane)
	return lanes


## チャンネルの音量をオートメーションで動かしているチャンネル id の集合
static func automated_volume_channels(p_project: SongProject) -> Dictionary:
	var r := {}
	for clip in p_project.clips:
		if clip.is_automation() and not p_project.is_track_muted(clip.track):
			var a := p_project.find_automation(clip.automation_id)
			if a and a.target.get("kind", "") == "channel_volume":
				r[int(a.target.channel_id)] = true
	return r


## 鳴らすチャンネルだけを返す（チャンネル id -> 鳴らす ChannelData の配列。先頭が自分、続けて重ねたチャンネル）。
## ソロが 1 つでもあればソロのチャンネルだけ、なければミュート以外。
## 重ねたチャンネルは、元のチャンネルが鳴るなら、ミュートしていない限り鳴る（ソロにしていなくても）
static func _channel_map(p_project: SongProject) -> Dictionary:
	var any_solo := p_project.channels.any(func(c: ChannelData) -> bool: return c.solo)
	var m := {}
	for c in p_project.channels:
		if (c.solo if any_solo else not c.muted):
			var list: Array[ChannelData] = [c]
			list.append_array(p_project.layer_channels(c))
			m[c.id] = list
	return m


## p_max_length >= 0 なら、ノートの長さをそこまでに切る（パターンの終わりを越えない）。
## p_auto_volume: 音量をオートメーションで動かすチャンネル id（エンジン側で音量を掛けるので velocity に含めない）
static func _append(r_events: Array, p_channels: Dictionary, p_note: NoteData, p_offset: int, p_auto_volume := {}, p_max_length := -1) -> void:
	for ch: ChannelData in p_channels.get(p_note.channel_id, []):
		r_events.append({
			"tick": p_offset + p_note.tick,
			"length": mini(p_note.length, p_max_length) if p_max_length > 0 else p_note.length,
			"sample": ch.id,
			"key": p_note.key,
			"velocity": p_note.velocity * (1.0 if p_auto_volume.has(ch.id) else ch.volume),
			"note_velocity": p_note.velocity, # マルチサンプルの強さの層を選ぶ（チャンネル音量を含めない）
			"reverse": p_note.reverse,
			"pan": ch.pan,
			"channel": ch.id,
			"track": ch.mixer_track,
		})
