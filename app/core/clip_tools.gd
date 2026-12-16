class_name ClipTools
extends RefCounted
## プレイリストのクリップの分割・結合の計算。結果は「足すパターン・クリップ／外すクリップ」の組で返し、
## 反映は ProjectMgr.rearrange_clips() が 1 回の Undo で行う（使われなくなった元のパターンもそこで外す）。
## 分けた前半・後半、結合した結果は、どれも新しいパターンになる（元のパターンをほかの場所で使っていても影響しない）。

const MAX_BARS := 64


## クリップで実際に鳴るノート（パターンの繰り返し・途中で切った分を反映。tick はクリップの頭から）
static func expand(p_project: SongProject, p_clip: ClipData) -> Array[NoteData]:
	var out: Array[NoteData] = []
	var pat := p_project.find_pattern(p_clip.pattern_id)
	if pat == null or p_clip.is_automation():
		return out
	var pat_len := pat.length_ticks(p_project)
	var clip_len := p_clip.effective_length(p_project)
	var offset := 0
	while offset < clip_len:
		for n in pat.notes:
			if n.tick < pat_len and offset + n.tick < clip_len:
				out.append(n.copy(offset + n.tick))
		offset += pat_len
	return out


## p_tick（曲の中の位置）で分けられるか
static func can_split(p_project: SongProject, p_clip: ClipData, p_tick: int) -> bool:
	return not p_clip.is_automation() and p_tick > p_clip.start_tick and p_tick < p_clip.start_tick + p_clip.effective_length(p_project)


## p_clips のうち p_tick にかかっているものを、そこで前後 2 つに分ける
static func plan_split(p_project: SongProject, p_clips: Array, p_tick: int, p_new_id: Callable) -> Dictionary:
	var plan := _empty_plan()
	for c: ClipData in p_clips:
		if not can_split(p_project, c, p_tick):
			continue
		var pat := p_project.find_pattern(c.pattern_id)
		var cut := p_tick - c.start_tick
		var all := expand(p_project, c)
		var parts := [
			[0, cut, all.filter(func(n: NoteData) -> bool: return n.tick < cut)],
			[cut, c.effective_length(p_project) - cut, all.filter(func(n: NoteData) -> bool: return n.tick >= cut)],
		]
		for i in parts.size():
			var from: int = parts[i][0]
			var length: int = parts[i][1]
			var notes: Array[NoteData] = []
			for n: NoteData in parts[i][2]:
				notes.append(n.copy(n.tick - from))
			var np := _new_pattern(p_project, p_new_id.call(), "%s-%d" % [pat.name, i + 1], pat.color, length, notes)
			plan.patterns.append(np)
			plan.added.append(ClipData.create(c.track, c.start_tick + from, np.id, _clip_length(p_project, np, length)))
		plan.removed.append(c)
	return plan


## 同じトラックで横に並んだクリップを、トラックごとに 1 つのパターンにまとめる（間の空きはそのまま休みになる）。
## まとめるものが無い・長すぎるときは error に理由を入れる
static func plan_join(p_project: SongProject, p_clips: Array, p_new_id: Callable) -> Dictionary:
	var plan := _empty_plan()
	var by_track := {}
	for c: ClipData in p_clips:
		if not c.is_automation():
			if not by_track.has(c.track):
				by_track[c.track] = []
			by_track[c.track].append(c)
	for track in by_track:
		var list: Array = by_track[track]
		if list.size() < 2:
			continue
		list.sort_custom(func(a: ClipData, b: ClipData) -> bool: return a.start_tick < b.start_tick)
		var start: int = list[0].start_tick
		var end := 0
		var notes: Array[NoteData] = []
		var names := []
		for c: ClipData in list:
			end = maxi(end, c.start_tick + c.effective_length(p_project))
			for n in expand(p_project, c):
				notes.append(n.copy(n.tick + c.start_tick - start))
			var name := p_project.find_pattern(c.pattern_id).name
			if not names.has(name):
				names.append(name)
		if end - start > MAX_BARS * p_project.ticks_per_bar():
			plan.error = "まとめると %d 小節を超えるので、結合できません" % MAX_BARS
			return plan
		notes.sort_custom(func(a: NoteData, b: NoteData) -> bool: return a.tick < b.tick)
		var label: String = "+".join(names) if names.size() <= 2 else "%s ほか %d" % [names[0], names.size() - 1]
		var first := p_project.find_pattern(list[0].pattern_id)
		var np := _new_pattern(p_project, p_new_id.call(), label, first.color, end - start, notes)
		plan.patterns.append(np)
		plan.added.append(ClipData.create(track, start, np.id, _clip_length(p_project, np, end - start)))
		plan.removed.append_array(list)
	if plan.added.is_empty() and plan.error.is_empty():
		plan.error = "同じトラックのクリップを 2 つ以上選んでください（Ctrl+ドラッグで範囲選択）"
	return plan


static func _empty_plan() -> Dictionary:
	return {"patterns": [] as Array[PatternData], "added": [] as Array[ClipData], "removed": [] as Array[ClipData], "error": ""}


static func _new_pattern(p_project: SongProject, p_id: int, p_name: String, p_color: Color, p_length: int, p_notes: Array[NoteData]) -> PatternData:
	var pat := PatternData.new()
	pat.id = p_id
	pat.name = p_name
	pat.color = p_color
	pat.length_bars = clampi(ceili(float(p_length) / p_project.ticks_per_bar()), 1, MAX_BARS)
	pat.notes = p_notes
	return pat


## パターンの長さちょうどなら 0（パターンに合わせる）、小節の途中で終わるならその長さ
static func _clip_length(p_project: SongProject, p_pattern: PatternData, p_length: int) -> int:
	return 0 if p_length == p_pattern.length_ticks(p_project) else p_length
