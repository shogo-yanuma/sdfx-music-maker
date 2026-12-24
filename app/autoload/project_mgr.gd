extends Node
## 編集中のプロジェクトを持ち、変更・保存・読み込みを一手に引き受ける。
##
## UI はモデルを直接書き換えず、必ずここの編集メソッドを通すこと。
## 編集メソッドは Undo の登録と project_changed の通知まで行う。

signal project_replaced ## 新規作成・読み込みでプロジェクトごと入れ替わった
signal project_changed(kind: StringName) ## KIND_* のどれが変わったか
signal dirty_changed(dirty: bool)
signal current_pattern_changed
signal selected_channel_changed
signal selected_mixer_track_changed
signal selected_automation_changed
signal playlist_brush_changed ## プレイリストに置くもの（パターン／オートメーション）が変わった
## つまみなどから新しいオートメーションを作った（画面はオートメーションの編集を開く）
signal automation_created(automation: AutomationData)
## エフェクトのつまみをドラッグ中（Undo 未登録）に値が変わった。AudioEngine がすぐエンジンへ送る
signal effect_param_previewed(effect: EffectData, param: String, value: float)
signal effect_clipboard_changed ## エフェクトのコピー（貼り付けボタンの有効／無効用）
## シンセのつまみをドラッグ中（Undo 未登録）に値が変わった
signal synth_param_previewed(channel: ChannelData, param: String, value: float)

const KIND_TEMPO := &"tempo"
const KIND_CHANNELS := &"channels"
const KIND_NOTES := &"notes"
const KIND_PATTERNS := &"patterns"
const KIND_CLIPS := &"clips"
const KIND_SONG := &"song" ## ループ範囲・トラックのミュートなど、ソング全体の設定
const KIND_MIXER := &"mixer" ## ミキサートラックの音量・パン・ミュート・エフェクト
const KIND_AUTOMATION := &"automation" ## オートメーションの点・長さ・名前・追加と削除
const MAX_EFFECTS := 8 ## 1 トラックに挿せるエフェクトの数（エンジンの MAX_EFFECTS と同じ）

var project: SongProject
var file_path := ""
var current_pattern_id := 0
var selected_channel_id := 0
## コピーしたエフェクト（設定ごとの写し。id は貼り付けるときに振り直す）。プロジェクトをまたいでも残る
var effect_clipboard: Array[EffectData] = []
var selected_mixer_track := 0 ## ミキサーで選択中のトラック（右側にエフェクトを表示する）
var selected_automation_id := 0 ## 編集中のオートメーション
## プレイリストに置くもの（パターンかオートメーションの id）。パターンやオートメーションを選ぶと切り替わる
var playlist_brush_id := 0

var _saved_version := 0
var _was_dirty := false


func _ready() -> void:
	UndoMgr.history_changed.connect(_update_dirty)
	new_project()


# ------------------------------------------------------------
# プロジェクトの入れ替え・保存
# ------------------------------------------------------------

func new_project() -> void:
	_replace(SongProject.create_default(), "")


## 成功なら空文字、失敗ならエラーメッセージを返す
func open_project(p_path: String) -> String:
	var err := []
	var p := SongProject.load_from_file(p_path, err)
	if p == null:
		return err[0] if err.size() > 0 else "読み込みに失敗しました"
	_replace(p, p_path)
	AppSettings.add_recent_project(p_path)
	return ""


func save_project(p_path := "") -> Error:
	var path := p_path if not p_path.is_empty() else file_path
	if path.is_empty():
		return ERR_FILE_BAD_PATH
	if file_path.is_empty() or path != file_path:
		project.title = path.get_file().get_basename()
	var err := project.save_to_file(path)
	if err == OK:
		AppSettings.add_recent_project(path)
		file_path = path
		_saved_version = UndoMgr.get_version()
		_update_dirty()
	return err


func is_dirty() -> bool:
	return UndoMgr.get_version() != _saved_version


func display_name() -> String:
	return file_path.get_file() if not file_path.is_empty() else "%s.sfxproj" % project.title


func _replace(p_project: SongProject, p_path: String) -> void:
	project = p_project
	file_path = p_path
	current_pattern_id = project.patterns[0].id if project.patterns.size() > 0 else 0
	selected_channel_id = project.channels[0].id if project.channels.size() > 0 else 0
	selected_mixer_track = 0
	selected_automation_id = project.automations[0].id if project.automations.size() > 0 else 0
	playlist_brush_id = current_pattern_id
	UndoMgr.clear()
	_saved_version = UndoMgr.get_version()
	project_replaced.emit()
	current_pattern_changed.emit()
	selected_channel_changed.emit()
	selected_mixer_track_changed.emit()
	selected_automation_changed.emit()
	_update_dirty()


func _update_dirty() -> void:
	var d := is_dirty()
	if d != _was_dirty:
		_was_dirty = d
		dirty_changed.emit(d)


# ------------------------------------------------------------
# パターン
# ------------------------------------------------------------

func current_pattern() -> PatternData:
	return project.find_pattern(current_pattern_id)


func select_pattern(p_id: int) -> void:
	if project.find_pattern(p_id) == null:
		return
	if playlist_brush_id != p_id:
		playlist_brush_id = p_id
		playlist_brush_changed.emit()
	if p_id == current_pattern_id:
		return
	current_pattern_id = p_id
	current_pattern_changed.emit()


## 空のパターンを追加して選択する
func add_pattern() -> PatternData:
	var pat := PatternData.new()
	pat.id = project.new_id()
	pat.name = "Pattern %d" % (project.patterns.size() + 1)
	pat.color = AppTheme.CHANNEL_COLORS[(project.patterns.size() + 3) % AppTheme.CHANNEL_COLORS.size()]
	var prev_selected := current_pattern_id
	UndoMgr.perform("パターンの追加",
		func() -> void:
			project.patterns.append(pat)
			project_changed.emit(KIND_PATTERNS)
			select_pattern(pat.id),
		func() -> void:
			project.patterns.erase(pat)
			project_changed.emit(KIND_PATTERNS)
			select_pattern(prev_selected))
	return pat


# ------------------------------------------------------------
# テンポ
# ------------------------------------------------------------

func set_bpm(p_bpm: float) -> void:
	var old := project.bpm
	if is_equal_approx(old, p_bpm):
		return
	UndoMgr.perform("テンポの変更",
		_apply_bpm.bind(p_bpm), _apply_bpm.bind(old), UndoRedo.MERGE_ENDS)


func _apply_bpm(p_bpm: float) -> void:
	project.bpm = p_bpm
	project_changed.emit(KIND_TEMPO)


## 曲の途中のテンポの切り替えをまとめて差し替える（Undo 1 回分）。p_list は [{tick, bpm}]（並べ直し・重なりの整理はここで行う）。
## ドラッグのように preview_tempo_changes() で反映済みなら、変更前の一覧を p_old に渡す
func set_tempo_changes(p_list: Array, p_name := "テンポの切り替え", p_old: Variant = null) -> void:
	var new_list := SongProject.normalize_tempo_changes(p_list)
	var old: Array = (p_old as Array).duplicate(true) if p_old != null else project.tempo_changes.duplicate(true)
	if new_list == old:
		if p_old != null:
			_apply_tempo_changes(old)
		return
	UndoMgr.perform(p_name,
		_apply_tempo_changes.bind(new_list), _apply_tempo_changes.bind(old),
		UndoRedo.MERGE_DISABLE, p_old == null)


## Undo を登録せずに反映する（ドラッグ中）。最後に set_tempo_changes(..., p_old) で確定する
func preview_tempo_changes(p_list: Array) -> void:
	_apply_tempo_changes(SongProject.normalize_tempo_changes(p_list))


## p_tick にテンポの切り替えを置く（同じ位置にあれば BPM を変える）
func put_tempo_change(p_tick: int, p_bpm: float) -> void:
	var list := project.tempo_changes.filter(func(c: Dictionary) -> bool: return int(c.tick) != p_tick)
	list.append({"tick": p_tick, "bpm": p_bpm})
	set_tempo_changes(list, "テンポの切り替えを置く")


func remove_tempo_change(p_tick: int) -> void:
	set_tempo_changes(project.tempo_changes.filter(func(c: Dictionary) -> bool: return int(c.tick) != p_tick), "テンポの切り替えを消す")


func _apply_tempo_changes(p_list: Array) -> void:
	project.tempo_changes = p_list.duplicate(true)
	project_changed.emit(KIND_TEMPO)


# ------------------------------------------------------------
# ノート
# ------------------------------------------------------------

## ノートの追加・削除を 1 つの操作として登録する。
## p_already_applied=true なら、ドラッグ中に apply_notes_live() で反映済みとして Undo だけ登録する。
func edit_notes(p_name: String, p_pattern: PatternData, p_added: Array[NoteData], p_removed: Array[NoteData], p_already_applied := false) -> void:
	if p_added.is_empty() and p_removed.is_empty():
		return
	UndoMgr.perform(p_name,
		apply_notes_live.bind(p_pattern, p_added, p_removed),
		apply_notes_live.bind(p_pattern, p_removed, p_added),
		UndoRedo.MERGE_DISABLE, not p_already_applied)


## Undo を登録せずにノートを増減する。ドラッグ中のプレビュー用で、最後に edit_notes(..., true) で確定すること
func apply_notes_live(p_pattern: PatternData, p_add: Array[NoteData], p_remove: Array[NoteData]) -> void:
	for n in p_remove:
		p_pattern.notes.erase(n)
	for n in p_add:
		if not p_pattern.notes.has(n):
			p_pattern.notes.append(n)
	project_changed.emit(KIND_NOTES)


# ------------------------------------------------------------
# チャンネル
# ------------------------------------------------------------

## 選択中のチャンネル（ピアノロールで編集する対象。FL Studio の緑のランプ）
func selected_channel() -> ChannelData:
	return project.find_channel(selected_channel_id)


func select_channel(p_id: int) -> void:
	if p_id == selected_channel_id:
		return
	selected_channel_id = p_id
	selected_channel_changed.emit()


## チャンネルのプロパティをまとめて変更する（Undo 1 回分）。
## ノブのドラッグのように preview_channel_values() で反映済みの場合は、変更前の値を p_old に渡す。
func update_channel(p_channel: ChannelData, p_values: Dictionary, p_name := "チャンネルの変更", p_old := {}) -> void:
	var already := not p_old.is_empty()
	var old := p_old.duplicate()
	if not already:
		for k in p_values:
			old[k] = p_channel.get(k)
	if old == p_values:
		return
	UndoMgr.perform("%s (%s)" % [p_name, p_channel.name],
		_apply_channel_values.bind(p_channel, p_values),
		_apply_channel_values.bind(p_channel, old),
		UndoRedo.MERGE_DISABLE, not already)


## サンプルを差し替える（Undo 1 回分。ノートはそのまま）。samples.cfg の設定を入れ直し、前の音の切り取り・チョップは外す。
## シンセのチャンネルならサンプラーに変わる。p_new_name が空でなければ名前も変える
func replace_sample(p_channel: ChannelData, p_path: String, p_new_name := "") -> void:
	var values := SampleInfo.lookup(p_path)
	values["sample_path"] = p_path
	values["type"] = ChannelData.TYPE_SAMPLER
	values.merge(ChannelData.EDIT_DEFAULTS.duplicate(true), true)
	if not p_new_name.is_empty():
		values["name"] = p_new_name
	update_channel(p_channel, values, "サンプルの差し替え")


## GM 音源のチャンネルを追加する（bank 128 はドラムセット）
func add_gm_channel(p_bank: int, p_program: int, p_index := -1) -> ChannelData:
	var v := GmCatalog.channel_values(p_bank, p_program)
	return add_channel(GmCatalog.preset_name(p_bank, p_program), v.sample_path, p_index, v)


## GM 音源の楽器を変える（ノートはそのまま）。チャンネル名が楽器の名前のままなら、名前も合わせる
func set_gm_preset(p_channel: ChannelData, p_bank: int, p_program: int) -> void:
	var v := GmCatalog.channel_values(p_bank, p_program)
	if not p_channel.is_soundfont() or p_channel.name == GmCatalog.preset_name(p_channel.sf_bank, p_channel.sf_program):
		v["name"] = GmCatalog.preset_name(p_bank, p_program)
	update_channel(p_channel, v, "GM の楽器の変更")


## Undo を登録せずに反映する（ドラッグ中のプレビュー用）。最後に update_channel(..., p_old) で確定すること
func preview_channel_values(p_channel: ChannelData, p_values: Dictionary) -> void:
	_apply_channel_values(p_channel, p_values)


func set_channel_muted(p_channel: ChannelData, p_muted: bool) -> void:
	update_channel(p_channel, {"muted": p_muted}, "ミュート" if p_muted else "ミュート解除")


func set_channel_solo(p_channel: ChannelData, p_solo: bool) -> void:
	update_channel(p_channel, {"solo": p_solo}, "ソロ" if p_solo else "ソロ解除")


func _apply_channel_values(p_channel: ChannelData, p_values: Dictionary) -> void:
	for k in p_values:
		p_channel.set(k, p_values[k])
	project_changed.emit(KIND_CHANNELS)


## サンプラーのチャンネルを追加して選択する。p_index < 0 なら末尾。
## 原音の鍵盤などはサンプルの samples.cfg（SampleInfo）から読み、p_values で上書きできる
func add_channel(p_name: String, p_sample_path: String, p_index := -1, p_values := {}) -> ChannelData:
	var ch := ChannelData.new()
	ch.id = project.new_id()
	ch.name = p_name
	ch.sample_path = p_sample_path
	var info := SampleInfo.lookup(p_sample_path)
	info.merge(p_values, true)
	for k in info:
		ch.set(k, info[k])
	ch.color = AppTheme.CHANNEL_COLORS[project.channels.size() % AppTheme.CHANNEL_COLORS.size()]
	var index := p_index if p_index >= 0 else project.channels.size()
	var prev_selected := selected_channel_id
	UndoMgr.perform("チャンネルの追加 (%s)" % p_name,
		func() -> void:
			_insert_channel(ch, index)
			select_channel(ch.id),
		func() -> void:
			_erase_channel(ch)
			select_channel(prev_selected))
	return ch


## チャンネルを削除する。全パターンからそのチャンネルのノートも消える（Undo で戻る）
func remove_channel(p_channel: ChannelData) -> void:
	var index := project.channels.find(p_channel)
	if index < 0:
		return
	var removed := {} # PatternData -> Array[NoteData]
	for pat in project.patterns:
		var notes := pat.notes_for_channel(p_channel.id)
		if not notes.is_empty():
			removed[pat] = notes
	var prev_selected := selected_channel_id
	UndoMgr.perform("チャンネルの削除 (%s)" % p_channel.name,
		func() -> void:
			for pat in removed:
				for n in removed[pat]:
					pat.notes.erase(n)
			_erase_channel(p_channel)
			if selected_channel_id == p_channel.id:
				var next: ChannelData = project.channels[mini(index, project.channels.size() - 1)] if project.channels.size() > 0 else null
				select_channel(next.id if next else 0)
			project_changed.emit(KIND_NOTES),
		func() -> void:
			_insert_channel(p_channel, index)
			for pat in removed:
				pat.notes.append_array(removed[pat])
			select_channel(prev_selected)
			project_changed.emit(KIND_NOTES))


## 設定だけを複製する（ノートは複製しない。FL Studio の Clone と同じ）
func duplicate_channel(p_channel: ChannelData) -> ChannelData:
	var copy := ChannelData.from_dict(p_channel.to_dict(""), "")
	copy.id = project.new_id()
	copy.name = p_channel.name + " (2)"
	var index := project.channels.find(p_channel) + 1
	var prev_selected := selected_channel_id
	UndoMgr.perform("チャンネルの複製 (%s)" % p_channel.name,
		func() -> void:
			_insert_channel(copy, index)
			select_channel(copy.id),
		func() -> void:
			_erase_channel(copy)
			select_channel(prev_selected))
	return copy


func move_channel(p_channel: ChannelData, p_delta: int) -> void:
	var from := project.channels.find(p_channel)
	var to := clampi(from + p_delta, 0, project.channels.size() - 1)
	if from < 0 or from == to:
		return
	UndoMgr.perform("チャンネルの移動 (%s)" % p_channel.name,
		_move_channel_raw.bind(p_channel, to), _move_channel_raw.bind(p_channel, from))


func _insert_channel(p_channel: ChannelData, p_index: int) -> void:
	project.channels.insert(clampi(p_index, 0, project.channels.size()), p_channel)
	project_changed.emit(KIND_CHANNELS)


func _erase_channel(p_channel: ChannelData) -> void:
	project.channels.erase(p_channel)
	project_changed.emit(KIND_CHANNELS)


func _move_channel_raw(p_channel: ChannelData, p_index: int) -> void:
	project.channels.erase(p_channel)
	project.channels.insert(p_index, p_channel)
	project_changed.emit(KIND_CHANNELS)


# ------------------------------------------------------------
# パターンの編集
# ------------------------------------------------------------

func rename_pattern(p_pattern: PatternData, p_name: String) -> void:
	if p_name.is_empty() or p_name == p_pattern.name:
		return
	UndoMgr.perform("パターン名の変更",
		_apply_pattern_values.bind(p_pattern, {"name": p_name}),
		_apply_pattern_values.bind(p_pattern, {"name": p_pattern.name}))


## パターンの色（プレイリストのクリップもこの色で描く）
func set_pattern_color(p_pattern: PatternData, p_color: Color) -> void:
	if p_pattern.color == p_color:
		return
	UndoMgr.perform("パターンの色 (%s)" % p_pattern.name,
		_apply_pattern_values.bind(p_pattern, {"color": p_color}),
		_apply_pattern_values.bind(p_pattern, {"color": p_pattern.color}))


## パターンを一覧の p_index に動かす（一覧・パターンの選択の並び順だけが変わる）
func move_pattern(p_pattern: PatternData, p_index: int) -> void:
	var from := project.patterns.find(p_pattern)
	var to := clampi(p_index, 0, project.patterns.size() - 1)
	if from < 0 or from == to:
		return
	var apply := func(p_to: int) -> void:
		project.patterns.erase(p_pattern)
		project.patterns.insert(p_to, p_pattern)
		project_changed.emit(KIND_PATTERNS)
	UndoMgr.perform("パターンの並べ替え (%s)" % p_pattern.name, apply.bind(to), apply.bind(from))


## パターンの長さ（小節）。範囲外になったノートは消さずに残す（鳴らないだけで、長さを戻せば復活する）
func set_pattern_length(p_pattern: PatternData, p_bars: int) -> void:
	p_bars = clampi(p_bars, 1, 64)
	if p_bars == p_pattern.length_bars:
		return
	UndoMgr.perform("パターンの長さ (%s)" % p_pattern.name,
		_apply_pattern_values.bind(p_pattern, {"length_bars": p_bars}),
		_apply_pattern_values.bind(p_pattern, {"length_bars": p_pattern.length_bars}), UndoRedo.MERGE_ENDS)


## PAT で繰り返す範囲（パターンの中の tick）。p_end <= p_start で解除。短すぎる範囲（32 分音符未満）は無視する
func set_pattern_loop(p_pattern: PatternData, p_start: int, p_end: int) -> void:
	if p_end <= p_start:
		p_start = 0
		p_end = 0
	else:
		p_start = maxi(0, p_start)
		p_end = mini(p_end, p_pattern.length_ticks(project))
		if p_end - p_start < project.ticks_per_beat() / 8:
			return
	if p_start == p_pattern.loop_start and p_end == p_pattern.loop_end:
		return
	UndoMgr.perform(("パターンのループ範囲 (%s)" if p_end > p_start else "パターンのループ範囲の解除 (%s)") % p_pattern.name,
		_apply_pattern_values.bind(p_pattern, {"loop_start": p_start, "loop_end": p_end}),
		_apply_pattern_values.bind(p_pattern, {"loop_start": p_pattern.loop_start, "loop_end": p_pattern.loop_end}))


func duplicate_pattern(p_pattern: PatternData) -> PatternData:
	var copy := PatternData.from_dict(p_pattern.to_dict())
	copy.id = project.new_id()
	copy.name = p_pattern.name + " (2)"
	var index := project.patterns.find(p_pattern) + 1
	var prev_selected := current_pattern_id
	UndoMgr.perform("パターンの複製 (%s)" % p_pattern.name,
		func() -> void:
			project.patterns.insert(index, copy)
			project_changed.emit(KIND_PATTERNS)
			select_pattern(copy.id),
		func() -> void:
			project.patterns.erase(copy)
			project_changed.emit(KIND_PATTERNS)
			select_pattern(prev_selected))
	return copy


## パターンを削除する。プレイリスト上のそのパターンのクリップも消える。最後の 1 つは消せない
func delete_pattern(p_pattern: PatternData) -> bool:
	var index := project.patterns.find(p_pattern)
	if index < 0 or project.patterns.size() <= 1:
		return false
	var clips: Array[ClipData] = []
	for c in project.clips:
		if c.pattern_id == p_pattern.id:
			clips.append(c)
	var prev_selected := current_pattern_id
	UndoMgr.perform("パターンの削除 (%s)" % p_pattern.name,
		func() -> void:
			project.patterns.erase(p_pattern)
			for c in clips:
				project.clips.erase(c)
			if current_pattern_id == p_pattern.id:
				select_pattern(project.patterns[mini(index, project.patterns.size() - 1)].id)
			project_changed.emit(KIND_PATTERNS)
			project_changed.emit(KIND_CLIPS),
		func() -> void:
			project.patterns.insert(index, p_pattern)
			project.clips.append_array(clips)
			select_pattern(prev_selected)
			project_changed.emit(KIND_PATTERNS)
			project_changed.emit(KIND_CLIPS))
	return true


func _apply_pattern_values(p_pattern: PatternData, p_values: Dictionary) -> void:
	for k in p_values:
		p_pattern.set(k, p_values[k])
	project_changed.emit(KIND_PATTERNS)


# ------------------------------------------------------------
# ベロシティ
# ------------------------------------------------------------

## 同じチャンネルへの連続したベロシティ変更は 1 回の Undo にまとまる
func set_note_velocity(p_note: NoteData, p_velocity: float) -> void:
	p_velocity = clampf(p_velocity, 0.0, 1.0)
	if is_equal_approx(p_velocity, p_note.velocity):
		return
	var ch := project.find_channel(p_note.channel_id)
	UndoMgr.perform("ベロシティ (%s)" % (ch.name if ch else "?"),
		_apply_velocity.bind(p_note, p_velocity),
		_apply_velocity.bind(p_note, p_note.velocity), UndoRedo.MERGE_ENDS)


func _apply_velocity(p_note: NoteData, p_velocity: float) -> void:
	p_note.velocity = p_velocity
	project_changed.emit(KIND_NOTES)


# ------------------------------------------------------------
# ノートの移動・長さ・音程（ピアノロール）
# ------------------------------------------------------------

## ノートの状態（Undo 用のスナップショット）
static func note_state(p_note: NoteData) -> Dictionary:
	return {"tick": p_note.tick, "key": p_note.key, "length": p_note.length, "velocity": p_note.velocity, "reverse": p_note.reverse}


## ノートの逆再生をまとめて設定する（1 回の Undo）
func set_notes_reverse(p_notes: Array[NoteData], p_reverse: bool) -> void:
	var targets: Array[NoteData] = []
	for n in p_notes:
		if n.reverse != p_reverse:
			targets.append(n)
	if targets.is_empty():
		return
	var old := targets.map(note_state)
	for n in targets:
		n.reverse = p_reverse
	commit_note_states("ノートの逆再生" if p_reverse else "ノートの逆再生を解除", targets, old, targets.map(note_state))
	notify_notes_changed()


## ドラッグ中にノートを直接書き換えたあと、画面と音に反映させる（Undo は積まない）
func notify_notes_changed() -> void:
	project_changed.emit(KIND_NOTES)


## ドラッグで書き換え済みのノートを 1 回の Undo として確定する。p_old / p_new は note_state() の配列
func commit_note_states(p_name: String, p_notes: Array[NoteData], p_old: Array, p_new: Array, p_already_applied := true) -> void:
	if p_notes.is_empty() or p_old == p_new:
		return
	UndoMgr.perform(p_name,
		_apply_note_states.bind(p_notes, p_new),
		_apply_note_states.bind(p_notes, p_old),
		UndoRedo.MERGE_DISABLE, not p_already_applied)


func _apply_note_states(p_notes: Array[NoteData], p_states: Array) -> void:
	for i in p_notes.size():
		var st: Dictionary = p_states[i]
		var n := p_notes[i]
		n.tick = st.tick
		n.key = st.key
		n.length = st.length
		n.velocity = st.velocity
		n.reverse = st.get("reverse", n.reverse)
	project_changed.emit(KIND_NOTES)


# ------------------------------------------------------------
# プレイリスト（クリップ・ループ範囲・トラック）
# ------------------------------------------------------------

static func clip_state(p_clip: ClipData) -> Dictionary:
	return {"track": p_clip.track, "start_tick": p_clip.start_tick, "length_ticks": p_clip.length_ticks}


## クリップの追加・削除を 1 回の Undo にする。p_already_applied は apply_clips_live() で反映済みのとき
func edit_clips(p_name: String, p_added: Array[ClipData], p_removed: Array[ClipData], p_already_applied := false) -> void:
	if p_added.is_empty() and p_removed.is_empty():
		return
	UndoMgr.perform(p_name,
		apply_clips_live.bind(p_added, p_removed),
		apply_clips_live.bind(p_removed, p_added),
		UndoRedo.MERGE_DISABLE, not p_already_applied)


func apply_clips_live(p_add: Array[ClipData], p_remove: Array[ClipData]) -> void:
	for c in p_remove:
		project.clips.erase(c)
	for c in p_add:
		if not project.clips.has(c):
			project.clips.append(c)
		project.track_count = maxi(project.track_count, c.track + 1)
	project_changed.emit(KIND_CLIPS)


func notify_clips_changed() -> void:
	project_changed.emit(KIND_CLIPS)


## ドラッグで書き換え済みのクリップ（位置・トラック・長さ）を 1 回の Undo として確定する
func commit_clip_states(p_name: String, p_clips: Array[ClipData], p_old: Array, p_new: Array) -> void:
	if p_clips.is_empty() or p_old == p_new:
		return
	UndoMgr.perform(p_name,
		_apply_clip_states.bind(p_clips, p_new),
		_apply_clip_states.bind(p_clips, p_old),
		UndoRedo.MERGE_DISABLE, false)


func _apply_clip_states(p_clips: Array[ClipData], p_states: Array) -> void:
	for i in p_clips.size():
		var st: Dictionary = p_states[i]
		p_clips[i].track = st.track
		p_clips[i].start_tick = st.start_tick
		p_clips[i].length_ticks = st.length_ticks
	project_changed.emit(KIND_CLIPS)


## クリップを p_tick で分割する（p_clips のうち、そこにかかっているもの）。できたクリップを返す（分けられなければ空）
func split_clips(p_clips: Array, p_tick: int) -> Array[ClipData]:
	var plan := ClipTools.plan_split(project, p_clips, p_tick, project.new_id)
	_rearrange("クリップの分割", plan)
	return plan.added


## 同じトラックで横に並んだクリップを 1 つのパターンにまとめる。できなければ理由、できたら空文字
func join_clips(p_clips: Array) -> String:
	var plan := ClipTools.plan_join(project, p_clips, project.new_id)
	if not plan.error.is_empty():
		return plan.error
	_rearrange("クリップの結合", plan)
	return ""


## ClipTools の計画を 1 回の Undo で反映する。どのクリップからも使われなくなった元のパターンは外す
func _rearrange(p_name: String, p_plan: Dictionary) -> bool:
	var added_patterns: Array[PatternData] = p_plan.patterns
	var added: Array[ClipData] = p_plan.added
	var removed: Array[ClipData] = p_plan.removed
	if added.is_empty():
		return false
	var unused := {} # 外すパターン -> 元の並び順
	for c in removed:
		var pat := project.find_pattern(c.pattern_id)
		if pat and not unused.has(pat) and not project.clips.any(func(o: ClipData) -> bool: return o.pattern_id == pat.id and not removed.has(o)):
			unused[pat] = project.patterns.find(pat)
	var order := unused.keys()
	order.sort_custom(func(a: PatternData, b: PatternData) -> bool: return unused[a] < unused[b])
	var insert_at: int = unused[order[0]] if not order.is_empty() else project.patterns.size()
	var prev_pattern := current_pattern_id
	var changed := func() -> void:
		for k in [KIND_PATTERNS, KIND_CLIPS]:
			project_changed.emit(k)
	UndoMgr.perform(p_name,
		func() -> void:
			for c in removed:
				project.clips.erase(c)
			project.clips.append_array(added)
			for pat in order:
				project.patterns.erase(pat)
			# 新しいパターンは、元のパターンがあった所に並べる
			var at := mini(insert_at, project.patterns.size())
			for i in added_patterns.size():
				project.patterns.insert(at + i, added_patterns[i])
			changed.call()
			select_pattern(added_patterns[0].id),
		func() -> void:
			for pat in added_patterns:
				project.patterns.erase(pat)
			for pat in order:
				project.patterns.insert(unused[pat], pat)
			for c in added:
				project.clips.erase(c)
			project.clips.append_array(removed)
			changed.call()
			select_pattern(prev_pattern if project.find_pattern(prev_pattern) else project.patterns[0].id))
	return true


## ソングのループ範囲。p_end <= p_start で解除
func set_song_loop(p_start: int, p_end: int) -> void:
	if p_end <= p_start:
		p_start = 0
		p_end = 0
	if p_start == project.loop_start and p_end == project.loop_end:
		return
	UndoMgr.perform("ループ範囲" if p_end > p_start else "ループ範囲の解除",
		_apply_song_loop.bind(p_start, p_end), _apply_song_loop.bind(project.loop_start, project.loop_end))


func _apply_song_loop(p_start: int, p_end: int) -> void:
	project.loop_start = p_start
	project.loop_end = p_end
	project_changed.emit(KIND_SONG)


func set_track_muted(p_track: int, p_muted: bool) -> void:
	if project.is_track_muted(p_track) == p_muted:
		return
	UndoMgr.perform("トラック %d のミュート" % (p_track + 1) if p_muted else "トラック %d のミュート解除" % (p_track + 1),
		_apply_track_muted.bind(p_track, p_muted), _apply_track_muted.bind(p_track, not p_muted))


## プレイリストのトラックを p_count 本増やす（上限なし。クリップを下の行に置いても自動で増える）
func add_playlist_tracks(p_count := 1) -> void:
	var old := project.track_count
	var new := old + maxi(1, p_count)
	UndoMgr.perform("トラックの追加", _apply_track_count.bind(new), _apply_track_count.bind(old))


func _apply_track_count(p_count: int) -> void:
	project.track_count = p_count
	project_changed.emit(KIND_SONG)


## プレイリストのトラック名を変える（空にすると "Track n" に戻る）
func rename_playlist_track(p_track: int, p_name: String) -> void:
	p_name = p_name.strip_edges()
	var old: String = project.track_names.get(p_track, "")
	if p_name == old:
		return
	UndoMgr.perform("Track %d の名前の変更" % (p_track + 1),
		_apply_track_name.bind(p_track, p_name), _apply_track_name.bind(p_track, old))


func _apply_track_name(p_track: int, p_name: String) -> void:
	if p_name == "":
		project.track_names.erase(p_track)
	else:
		project.track_names[p_track] = p_name
	project_changed.emit(KIND_SONG)


## p_track の位置に空のトラックを挿入する（それより下は 1 つずつ下がる）
func insert_playlist_track(p_track: int) -> void:
	p_track = clampi(p_track, 0, project.track_count)
	_remap_tracks("トラックの挿入", func(t: int) -> int: return t + 1 if t >= p_track else t, project.track_count + 1)


## トラックを消す。そのトラックのクリップも消え、下のトラックが 1 つずつ上がる
func delete_playlist_track(p_track: int) -> void:
	if p_track < 0 or p_track >= project.track_count:
		return
	_remap_tracks("Track %d の削除" % (p_track + 1),
		func(t: int) -> int: return -1 if t == p_track else (t - 1 if t > p_track else t),
		maxi(1, project.track_count - 1))


## トラックを p_from から p_to へ動かす（間のトラックは 1 つずつずれる）
func move_playlist_track(p_from: int, p_to: int) -> void:
	p_to = clampi(p_to, 0, project.track_count - 1)
	if p_from == p_to or p_from < 0 or p_from >= project.track_count:
		return
	_remap_tracks("Track %d の移動" % (p_from + 1), func(t: int) -> int:
		if t == p_from:
			return p_to
		if p_from < p_to and t > p_from and t <= p_to:
			return t - 1
		if p_to < p_from and t >= p_to and t < p_from:
			return t + 1
		return t, project.track_count)


## トラック番号を付け替える（p_map: 旧番号 → 新番号。-1 はそのトラックごと消す）。1 回の Undo
func _remap_tracks(p_name: String, p_map: Callable, p_count: int) -> void:
	var clips: Array[ClipData] = []
	var tracks := {}
	for c in project.clips:
		var t: int = p_map.call(c.track)
		if t >= 0:
			clips.append(c)
			tracks[c] = t
	var muted: Array[int] = []
	for t in project.muted_tracks:
		var n: int = p_map.call(t)
		if n >= 0:
			muted.append(n)
	var names := {}
	for t in project.track_names:
		var n: int = p_map.call(t)
		if n >= 0:
			names[n] = project.track_names[t]
	var after := {"clips": clips, "tracks": tracks, "muted": muted, "names": names, "count": p_count}
	UndoMgr.perform(p_name, _apply_track_layout.bind(after), _apply_track_layout.bind(_track_layout()))


func _track_layout() -> Dictionary:
	var tracks := {}
	for c in project.clips:
		tracks[c] = c.track
	return {"clips": project.clips.duplicate(), "tracks": tracks, "muted": project.muted_tracks.duplicate(),
		"names": project.track_names.duplicate(), "count": project.track_count}


func _apply_track_layout(p_layout: Dictionary) -> void:
	project.clips = p_layout.clips.duplicate()
	for c in p_layout.tracks:
		c.track = p_layout.tracks[c]
	project.muted_tracks = p_layout.muted.duplicate()
	project.track_names = p_layout.names.duplicate()
	project.track_count = p_layout.count
	project_changed.emit(KIND_CLIPS)
	project_changed.emit(KIND_SONG)


func _apply_track_muted(p_track: int, p_muted: bool) -> void:
	if p_muted and not project.muted_tracks.has(p_track):
		project.muted_tracks.append(p_track)
	elif not p_muted:
		project.muted_tracks.erase(p_track)
	project_changed.emit(KIND_SONG)


# ------------------------------------------------------------
# ミキサー
# ------------------------------------------------------------

func select_mixer_track(p_index: int) -> void:
	p_index = clampi(p_index, 0, SongProject.MIXER_TRACKS - 1)
	if p_index == selected_mixer_track:
		return
	selected_mixer_track = p_index
	selected_mixer_track_changed.emit()


## ミキサートラックのプロパティ（volume, pan, muted, solo, name, color）をまとめて変更する（Undo 1 回分）。
## フェーダーのドラッグのように preview_mixer_values() で反映済みの場合は、変更前の値を p_old に渡す。
func update_mixer_track(p_index: int, p_values: Dictionary, p_name := "ミキサーの変更", p_old := {}) -> void:
	var t := project.mixer_track(p_index)
	var already := not p_old.is_empty()
	var old := p_old.duplicate()
	if not already:
		for k in p_values:
			old[k] = t.get(k)
	if old == p_values:
		return
	UndoMgr.perform("%s (%s)" % [p_name, t.display_name(p_index)],
		_apply_mixer_values.bind(p_index, p_values),
		_apply_mixer_values.bind(p_index, old),
		UndoRedo.MERGE_DISABLE, not already)


## Undo を登録せずに反映する（ドラッグ中のプレビュー用）。最後に update_mixer_track(..., p_old) で確定すること
func preview_mixer_values(p_index: int, p_values: Dictionary) -> void:
	_apply_mixer_values(p_index, p_values)


func _apply_mixer_values(p_index: int, p_values: Dictionary) -> void:
	var t := project.mixer_track(p_index)
	for k in p_values:
		t.set(k, p_values[k])
	project_changed.emit(KIND_MIXER)


func set_mixer_muted(p_index: int, p_muted: bool) -> void:
	update_mixer_track(p_index, {"muted": p_muted}, "ミュート" if p_muted else "ミュート解除")


func set_mixer_solo(p_index: int, p_solo: bool) -> void:
	update_mixer_track(p_index, {"solo": p_solo}, "ソロ" if p_solo else "ソロ解除")


func rename_mixer_track(p_index: int, p_name: String) -> void:
	var n := p_name.strip_edges()
	if n.is_empty():
		n = MixerTrackData.default_name(p_index)
	update_mixer_track(p_index, {"name": n}, "トラック名の変更")


## エフェクトを挿す。p_slot < 0 なら末尾。満杯なら null
func add_effect(p_track: int, p_type: String, p_slot := -1) -> EffectData:
	var t := project.mixer_track(p_track)
	if t.effects.size() >= MAX_EFFECTS or not EffectCatalog.has_type(p_type):
		return null
	var e := EffectData.create(project.new_id(), p_type)
	var slot := p_slot if p_slot >= 0 and p_slot <= t.effects.size() else t.effects.size()
	UndoMgr.perform("エフェクトの追加 (%s: %s)" % [t.display_name(p_track), EffectCatalog.label(p_type)],
		func() -> void:
			t.effects.insert(slot, e)
			project_changed.emit(KIND_MIXER),
		func() -> void:
			t.effects.erase(e)
			project_changed.emit(KIND_MIXER))
	return e


func remove_effect(p_track: int, p_effect: EffectData) -> void:
	var t := project.mixer_track(p_track)
	var slot := t.effects.find(p_effect)
	if slot < 0:
		return
	UndoMgr.perform("エフェクトの削除 (%s: %s)" % [t.display_name(p_track), EffectCatalog.label(p_effect.type)],
		func() -> void:
			t.effects.erase(p_effect)
			project_changed.emit(KIND_MIXER),
		func() -> void:
			t.effects.insert(slot, p_effect)
			project_changed.emit(KIND_MIXER))


func move_effect(p_track: int, p_effect: EffectData, p_delta: int) -> void:
	var t := project.mixer_track(p_track)
	var from := t.effects.find(p_effect)
	var to := from + p_delta
	if from < 0 or to < 0 or to >= t.effects.size():
		return
	var apply := func(p_index: int) -> void:
		t.effects.erase(p_effect)
		t.effects.insert(p_index, p_effect)
		project_changed.emit(KIND_MIXER)
	UndoMgr.perform("エフェクトの移動 (%s)" % EffectCatalog.label(p_effect.type), apply.bind(to), apply.bind(from))


func set_effect_enabled(p_effect: EffectData, p_enabled: bool) -> void:
	if p_effect.enabled == p_enabled:
		return
	var apply := func(p_on: bool) -> void:
		p_effect.enabled = p_on
		project_changed.emit(KIND_MIXER)
	UndoMgr.perform("%s の%s" % [EffectCatalog.label(p_effect.type), "有効化" if p_enabled else "無効化"],
		apply.bind(p_enabled), apply.bind(not p_enabled))


## エフェクトを設定ごとコピーする（並び順のまま）。Undo には積まない
func copy_effects(p_effects: Array) -> void:
	var list: Array[EffectData] = []
	for e in p_effects:
		list.append((e as EffectData).duplicate_with_id(0))
	if list.is_empty():
		return
	effect_clipboard = list
	effect_clipboard_changed.emit()


## コピーしたエフェクトを p_track の p_slot（-1 なら最後）に貼る。入りきらない分は貼らない。1 回の Undo
## @return 貼ったエフェクト
func paste_effects(p_track: int, p_slot := -1) -> Array[EffectData]:
	var t := project.mixer_track(p_track)
	var room := MAX_EFFECTS - t.effects.size()
	var added: Array[EffectData] = []
	for e in effect_clipboard:
		if added.size() >= room:
			break
		added.append(e.duplicate_with_id(project.new_id()))
	if added.is_empty():
		return added
	var slot := p_slot if p_slot >= 0 and p_slot <= t.effects.size() else t.effects.size()
	var label := EffectCatalog.label(added[0].type) if added.size() == 1 else "%d 個" % added.size()
	UndoMgr.perform("エフェクトの貼り付け (%s: %s)" % [t.display_name(p_track), label],
		func() -> void:
			for i in added.size():
				t.effects.insert(slot + i, added[i])
			project_changed.emit(KIND_MIXER),
		func() -> void:
			for e in added:
				t.effects.erase(e)
			project_changed.emit(KIND_MIXER))
	return added


## エフェクトのパラメータを変える。preview_effect_param() で反映済みなら変更前の値を p_old に渡す
func set_effect_param(p_effect: EffectData, p_param: String, p_value: float, p_old := NAN) -> void:
	var already := not is_nan(p_old)
	var old: float = p_old if already else float(p_effect.params.get(p_param, p_value))
	if old == p_value:
		return
	var label: String = EffectCatalog.param_info(p_effect.type, p_param).get("label", p_param)
	UndoMgr.perform("%s: %s" % [EffectCatalog.label(p_effect.type), label],
		_apply_effect_param.bind(p_effect, p_param, p_value),
		_apply_effect_param.bind(p_effect, p_param, old),
		UndoRedo.MERGE_DISABLE, not already)


## Undo を登録せずに反映する（つまみのドラッグ中）。最後に set_effect_param(..., p_old) で確定すること
func preview_effect_param(p_effect: EffectData, p_param: String, p_value: float) -> void:
	p_effect.params[p_param] = p_value
	effect_param_previewed.emit(p_effect, p_param, p_value)


func _apply_effect_param(p_effect: EffectData, p_param: String, p_value: float) -> void:
	p_effect.params[p_param] = p_value
	project_changed.emit(KIND_MIXER)


## チャンネルの出力先トラックを変える。トラックが既定の名前で、ほかにチャンネルが無ければ
## チャンネルの名前と色を引き継ぐ（FL Studio と同じ）。まとめて Undo 1 回分
func set_channel_mixer_track(p_channel: ChannelData, p_track: int) -> void:
	p_track = clampi(p_track, 0, SongProject.MIXER_TRACKS - 1)
	var old_track := p_channel.mixer_track
	if p_track == old_track:
		return
	var t := project.mixer_track(p_track)
	var rename := p_track > 0 and t.has_default_name(p_track) and project.channels_on_track(p_track).is_empty()
	var old_name := t.name
	var old_color := t.color
	var new_name := p_channel.name if rename else old_name
	var new_color := p_channel.color if rename else old_color
	UndoMgr.perform("ミキサートラックの割り当て (%s → %s)" % [p_channel.name, MixerTrackData.default_name(p_track)],
		func() -> void:
			t.name = new_name
			t.color = new_color
			p_channel.mixer_track = p_track
			project_changed.emit(KIND_MIXER)
			project_changed.emit(KIND_CHANNELS),
		func() -> void:
			t.name = old_name
			t.color = old_color
			p_channel.mixer_track = old_track
			project_changed.emit(KIND_MIXER)
			project_changed.emit(KIND_CHANNELS))


## チャンネルも何も割り当てられていない最初のインサート。無ければ -1
func free_mixer_track() -> int:
	for i in range(1, SongProject.MIXER_TRACKS):
		if project.channels_on_track(i).is_empty() and project.mixer_track(i).is_default(i):
			return i
	return -1


## 空いているインサートへ送る（FL Studio の Ctrl+L）。割り当てたトラック番号、空きが無ければ -1
func route_channel_to_free_track(p_channel: ChannelData) -> int:
	var i := free_mixer_track()
	if i > 0:
		set_channel_mixer_track(p_channel, i)
		select_mixer_track(i)
	return i


# ------------------------------------------------------------
# シンセ
# ------------------------------------------------------------

## シンセのチャンネルを追加して選択する。空いているミキサートラックがあれば、そこへ送る
func add_synth_channel(p_name: String, p_preset := SynthCatalog.DEFAULT_PRESET, p_index := -1) -> ChannelData:
	var ch := ChannelData.new()
	ch.id = project.new_id()
	ch.name = p_name
	ch.type = ChannelData.TYPE_SYNTH
	ch.one_shot = false
	ch.synth = SynthCatalog.preset_params(p_preset)
	ch.color = AppTheme.CHANNEL_COLORS[project.channels.size() % AppTheme.CHANNEL_COLORS.size()]
	var index := p_index if p_index >= 0 else project.channels.size()
	var prev_selected := selected_channel_id
	# 空いているインサートへ送り、名前と色を引き継がせる（追加と同じ Undo にまとめる）
	var track := free_mixer_track()
	var t: MixerTrackData = project.mixer_track(track) if track > 0 else null
	var old_name := t.name if t else ""
	var old_color := t.color if t else Color()
	UndoMgr.perform("シンセの追加 (%s)" % p_name,
		func() -> void:
			if t:
				ch.mixer_track = track
				t.name = ch.name
				t.color = ch.color
			_insert_channel(ch, index)
			project_changed.emit(KIND_MIXER)
			select_channel(ch.id),
		func() -> void:
			_erase_channel(ch)
			if t:
				t.name = old_name
				t.color = old_color
			project_changed.emit(KIND_MIXER)
			select_channel(prev_selected))
	return ch


## ボコーダーの一式を作る（1 回の Undo）: 声だけのミキサートラック（消音）、シンセのチャンネルと、そのトラックの「ボコーダー」、
## p_pattern の p_tick から p_length の和音。空いているミキサートラックが足りなければ null
func add_vocoder(p_voice: ChannelData, p_pattern: PatternData, p_tick: int, p_length: int, p_chord: PackedInt32Array, p_preset: String) -> ChannelData:
	var free: Array[int] = []
	for i in range(1, SongProject.MIXER_TRACKS):
		if project.channels_on_track(i).is_empty() and project.mixer_track(i).is_default(i):
			free.append(i)
	var old_track := p_voice.mixer_track
	var voice_track := old_track
	if old_track == 0 or project.channels_on_track(old_track).size() > 1: # ほかの音が混ざると、それにも反応してしまう
		voice_track = free.pop_front() if not free.is_empty() else -1
	if voice_track < 0 or free.is_empty():
		return null
	var synth_track: int = free[0]
	var ch := ChannelData.new()
	ch.id = project.new_id()
	ch.name = "ボコーダー"
	ch.type = ChannelData.TYPE_SYNTH
	ch.one_shot = false
	ch.synth = SynthCatalog.preset_params(p_preset)
	ch.color = AppTheme.CHANNEL_COLORS[project.channels.size() % AppTheme.CHANNEL_COLORS.size()]
	ch.mixer_track = synth_track
	var fx := EffectData.create(project.new_id(), "vocoder")
	fx.params["voice"] = float(voice_track)
	var notes: Array[NoteData] = []
	for k in p_chord:
		notes.append(NoteData.create(ch.id, p_tick, p_length, k, 0.8))
	var vt := project.mixer_track(voice_track)
	var st := project.mixer_track(synth_track)
	var old := {"v_name": vt.name, "v_color": vt.color, "v_muted": vt.muted, "s_name": st.name, "s_color": st.color}
	var prev_channel := selected_channel_id
	var prev_pattern := current_pattern_id
	var prev_mixer := selected_mixer_track
	var changed := func() -> void:
		for k in [KIND_MIXER, KIND_CHANNELS, KIND_NOTES]:
			project_changed.emit(k)
	UndoMgr.perform("ボコーダーを作る (%s)" % p_voice.name,
		func() -> void:
			if voice_track != old_track:
				p_voice.mixer_track = voice_track
				vt.name = p_voice.name
				vt.color = p_voice.color
			vt.muted = true
			st.name = ch.name
			st.color = ch.color
			st.effects.append(fx)
			project.channels.append(ch)
			p_pattern.notes.append_array(notes)
			changed.call()
			select_pattern(p_pattern.id)
			select_channel(ch.id)
			select_mixer_track(synth_track),
		func() -> void:
			for n in notes:
				p_pattern.notes.erase(n)
			project.channels.erase(ch)
			st.effects.erase(fx)
			st.name = old.s_name
			st.color = old.s_color
			vt.muted = old.v_muted
			vt.name = old.v_name
			vt.color = old.v_color
			p_voice.mixer_track = old_track
			changed.call()
			select_pattern(prev_pattern)
			select_channel(prev_channel)
			select_mixer_track(prev_mixer))
	return ch


## クリップが 1 つも無い、いちばん上のトラック（無ければ今の最後の次）
func _empty_playlist_track() -> int:
	var occupied := {}
	for c in project.clips:
		occupied[c.track] = true
	var t := 0
	while occupied.has(t):
		t += 1
	return t


## マイクで録った WAV をチャンネルにして、曲の中の録った位置に並べる（1 回の Undo）。
## p_song なら、新しいパターンにしてプレイリストの p_tick に置く。そうでなければ今のパターンの p_tick に置く。
## p_length は音の長さ（tick）。p_values はチャンネルの値（切り取りなど）
func add_recording(p_name: String, p_path: String, p_values: Dictionary, p_song: bool, p_tick: int, p_length: int) -> ChannelData:
	var ch := ChannelData.new()
	ch.id = project.new_id()
	ch.name = p_name
	ch.sample_path = p_path
	for k in p_values:
		ch.set(k, p_values[k])
	ch.color = AppTheme.CHANNEL_COLORS[project.channels.size() % AppTheme.CHANNEL_COLORS.size()]
	var note := NoteData.create(ch.id, 0 if p_song else p_tick, maxi(1, p_length), ch.root_key, 1.0)
	var prev_channel := selected_channel_id
	var prev_pattern := current_pattern_id
	var pat := current_pattern()
	var clip: ClipData
	if p_song:
		pat = PatternData.new()
		pat.id = project.new_id()
		pat.name = p_name
		pat.color = ch.color
		pat.length_bars = maxi(1, ceili(float(p_length) / project.ticks_per_bar()))
		pat.notes.append(note)
		clip = ClipData.create(_empty_playlist_track(), p_tick, pat.id)
	var old_track_count := project.track_count
	UndoMgr.perform("録音の追加 (%s)" % p_name,
		func() -> void:
			project.channels.append(ch)
			if p_song:
				project.patterns.append(pat)
				project.clips.append(clip)
				project.track_count = maxi(old_track_count, clip.track + 1)
			else:
				pat.notes.append(note)
			for k in [KIND_CHANNELS, KIND_PATTERNS, KIND_CLIPS, KIND_SONG, KIND_NOTES]:
				project_changed.emit(k)
			if p_song:
				select_pattern(pat.id)
			select_channel(ch.id),
		func() -> void:
			project.channels.erase(ch)
			if p_song:
				project.patterns.erase(pat)
				project.clips.erase(clip)
				project.track_count = old_track_count
			else:
				pat.notes.erase(note)
			for k in [KIND_CHANNELS, KIND_PATTERNS, KIND_CLIPS, KIND_SONG, KIND_NOTES]:
				project_changed.emit(k)
			select_pattern(prev_pattern)
			select_channel(prev_channel))
	return ch


## MidiImporter.build() で組み立てたものを 1 回の Undo で追加する。p_bpm > 0 なら曲のテンポも変える
## p_bpm > 0 なら曲のテンポも変える。p_tempo_changes（[{tick, bpm}]）を渡すと、曲の途中のテンポの切り替えも MIDI のものに差し替える
func import_midi(p_plan: Dictionary, p_bpm := 0.0, p_tempo_changes: Variant = null) -> void:
	var channels: Array[ChannelData] = p_plan.channels
	var patterns: Array[PatternData] = p_plan.patterns
	if patterns.is_empty():
		return
	# 新しいチャンネルを空いているインサートへ（足りなければマスター）
	var assign := {} # ChannelData -> トラック番号
	var used := {}
	for ch in channels:
		for i in range(1, SongProject.MIXER_TRACKS):
			if not used.has(i) and project.channels_on_track(i).is_empty() and project.mixer_track(i).is_default(i):
				assign[ch] = i
				used[i] = true
				break
	var old_tracks := {} # トラック番号 -> [name, color]
	for i in used:
		old_tracks[i] = [project.mixer_track(i).name, project.mixer_track(i).color]
	# プレイリスト: クリップが 1 つも無いトラックに並べる
	var clips: Array[ClipData] = []
	var pl_track := project.track_count
	if not p_plan.clips.is_empty():
		pl_track = _empty_playlist_track()
		for entry in p_plan.clips:
			var c := ClipData.create(pl_track, entry[0], entry[1].id)
			clips.append(c)
	var old_track_count := project.track_count
	var old_track_name: String = project.track_names.get(pl_track, "")
	var old_bpm := project.bpm
	var new_bpm := p_bpm if p_bpm > 0.0 else old_bpm
	var old_changes := project.tempo_changes.duplicate(true)
	var new_changes := SongProject.normalize_tempo_changes(p_tempo_changes) if p_tempo_changes != null else old_changes.duplicate(true)
	var prev_pattern := current_pattern_id
	var prev_channel := selected_channel_id
	UndoMgr.perform("MIDI の読み込み (%s)" % p_plan.name,
		func() -> void:
			for ch in channels:
				if assign.has(ch):
					var t := project.mixer_track(assign[ch])
					ch.mixer_track = assign[ch]
					t.name = ch.name
					t.color = ch.color
				project.channels.append(ch)
			project.patterns.append_array(patterns)
			project.clips.append_array(clips)
			if not clips.is_empty():
				project.track_count = maxi(project.track_count, pl_track + 1)
				if old_track_name == "":
					project.track_names[pl_track] = p_plan.name
			project.bpm = new_bpm
			project.tempo_changes = new_changes.duplicate(true)
			for k in [KIND_CHANNELS, KIND_MIXER, KIND_PATTERNS, KIND_CLIPS, KIND_SONG, KIND_TEMPO]:
				project_changed.emit(k)
			select_pattern(patterns[0].id)
			if not channels.is_empty():
				select_channel(channels[0].id),
		func() -> void:
			for ch in channels:
				project.channels.erase(ch)
			for i in old_tracks:
				project.mixer_track(i).name = old_tracks[i][0]
				project.mixer_track(i).color = old_tracks[i][1]
			for p in patterns:
				project.patterns.erase(p)
			for c in clips:
				project.clips.erase(c)
			project.track_count = old_track_count
			if old_track_name == "":
				project.track_names.erase(pl_track)
			project.bpm = old_bpm
			project.tempo_changes = old_changes.duplicate(true)
			for k in [KIND_CHANNELS, KIND_MIXER, KIND_PATTERNS, KIND_CLIPS, KIND_SONG, KIND_TEMPO]:
				project_changed.emit(k)
			select_pattern(prev_pattern)
			select_channel(prev_channel))


## Undo を登録せずにシンセのパラメータを反映する（つまみのドラッグ中）。最後に set_synth_param(..., p_old) で確定する
func preview_synth_param(p_channel: ChannelData, p_param: String, p_value: float) -> void:
	# 辞書は Undo の履歴からも参照されているので、その場で書き換えずに複製して差し替える
	var d := p_channel.synth.duplicate()
	d[p_param] = p_value
	p_channel.synth = d
	synth_param_previewed.emit(p_channel, p_param, p_value)


## シンセのパラメータを変える。preview_synth_param() で反映済みなら変更前の値を p_old に渡す
func set_synth_param(p_channel: ChannelData, p_param: String, p_value: float, p_old := NAN) -> void:
	var old_value: float = p_old if not is_nan(p_old) else float(p_channel.synth.get(p_param, p_value))
	var new_dict := p_channel.synth.duplicate()
	new_dict[p_param] = p_value
	var old_dict := p_channel.synth.duplicate()
	old_dict[p_param] = old_value
	if old_dict == new_dict:
		return
	var label: String = SynthCatalog.param_info(p_param).get("label", p_param)
	var group: String = SynthCatalog.param_info(p_param).get("group", "")
	var action := "%s %s" % [group, label]
	if is_nan(p_old):
		update_channel(p_channel, {"synth": new_dict}, action)
	else:
		update_channel(p_channel, {"synth": new_dict}, action, {"synth": old_dict})


func apply_synth_preset(p_channel: ChannelData, p_preset: String) -> void:
	update_channel(p_channel, {"synth": SynthCatalog.preset_params(p_preset)}, "プリセット「%s」" % p_preset)


# ------------------------------------------------------------
# 書き出し設定
# ------------------------------------------------------------

## SDFX への書き出し設定をプロジェクトに保存する（Undo できる。保存すると次回も同じ設定で開く）
# ------------------------------------------------------------
# オートメーション
# ------------------------------------------------------------

func selected_automation() -> AutomationData:
	return project.find_automation(selected_automation_id)


## 編集するオートメーションを選ぶ。プレイリストに置くものもこれになる
func select_automation(p_id: int) -> void:
	if playlist_brush_id != p_id and project.find_automation(p_id):
		playlist_brush_id = p_id
		playlist_brush_changed.emit()
	if p_id == selected_automation_id:
		return
	selected_automation_id = p_id
	selected_automation_changed.emit()


## 対象（AutomationTarget）のオートメーションを作り、プレイリストの空いているトラックの p_start_tick に置く。
## 今の値で平らな線（4 小節）から始める。まとめて Undo 1 回分
func create_automation(p_target: Dictionary, p_start_tick := 0) -> AutomationData:
	if not AutomationTarget.exists(project, p_target):
		return null
	var a := AutomationData.new()
	a.id = project.new_id()
	a.name = AutomationTarget.label(project, p_target)
	a.target = p_target.duplicate()
	a.color = AppTheme.CHANNEL_COLORS[(project.automations.size() + 5) % AppTheme.CHANNEL_COLORS.size()]
	a.length_ticks = project.ticks_per_bar() * AutomationData.DEFAULT_BARS
	var v := AutomationTarget.current_norm(project, p_target)
	a.points = PackedVector2Array([Vector2(0, v), Vector2(a.length_ticks, v)])
	# パターンのクリップが無い最初のトラック（下の方）に置く
	var used := {}
	for c in project.clips:
		used[c.track] = true
	var track := 0
	while used.has(track):
		track += 1
	var clip := ClipData.create(track, maxi(0, p_start_tick), 0)
	clip.automation_id = a.id
	var prev_selected := selected_automation_id
	var prev_brush := playlist_brush_id
	var old_track_count := project.track_count
	UndoMgr.perform("オートメーションの作成 (%s)" % a.name,
		func() -> void:
			project.automations.append(a)
			project.clips.append(clip)
			project.track_count = maxi(project.track_count, track + 1)
			project_changed.emit(KIND_AUTOMATION)
			project_changed.emit(KIND_CLIPS)
			select_automation(a.id),
		func() -> void:
			project.clips.erase(clip)
			project.automations.erase(a)
			project.track_count = old_track_count
			project_changed.emit(KIND_AUTOMATION)
			project_changed.emit(KIND_CLIPS)
			select_automation(prev_selected)
			playlist_brush_id = prev_brush)
	automation_created.emit(a)
	return a


## 点を差し替える（Undo 1 回分）。ドラッグで preview_automation_points() 済みなら変更前の点を p_old に渡す
func set_automation_points(p_auto: AutomationData, p_points: PackedVector2Array, p_old = null) -> void:
	var already := p_old != null
	var old: PackedVector2Array = (p_old if already else p_auto.points).duplicate()
	var new := AutomationData.sorted_points(p_points)
	if old == new:
		return
	UndoMgr.perform("オートメーションの編集 (%s)" % p_auto.name,
		_apply_automation_points.bind(p_auto, new),
		_apply_automation_points.bind(p_auto, old),
		UndoRedo.MERGE_DISABLE, not already)
	if already:
		_apply_automation_points(p_auto, new) # 並べ替えた結果にそろえる


## Undo を登録せずに反映する（点のドラッグ中）
func preview_automation_points(p_auto: AutomationData, p_points: PackedVector2Array) -> void:
	_apply_automation_points(p_auto, p_points)


func _apply_automation_points(p_auto: AutomationData, p_points: PackedVector2Array) -> void:
	p_auto.points = p_points.duplicate() # Packed 配列は参照渡しなので、履歴と共有しないよう複製する
	project_changed.emit(KIND_AUTOMATION)


func set_automation_length(p_auto: AutomationData, p_ticks: int) -> void:
	p_ticks = maxi(project.ticks_per_step(), p_ticks)
	if p_ticks == p_auto.length_ticks:
		return
	var apply := func(p_value: int) -> void:
		p_auto.length_ticks = p_value
		project_changed.emit(KIND_AUTOMATION)
		project_changed.emit(KIND_CLIPS)
	UndoMgr.perform("オートメーションの長さ (%s)" % p_auto.name, apply.bind(p_ticks), apply.bind(p_auto.length_ticks))


func rename_automation(p_auto: AutomationData, p_name: String) -> void:
	var n := p_name.strip_edges()
	if n.is_empty() or n == p_auto.name:
		return
	var apply := func(p_value: String) -> void:
		p_auto.name = p_value
		project_changed.emit(KIND_AUTOMATION)
	UndoMgr.perform("オートメーション名の変更", apply.bind(n), apply.bind(p_auto.name))


## オートメーションと、それを置いたクリップをすべて消す
func delete_automation(p_auto: AutomationData) -> void:
	var index := project.automations.find(p_auto)
	if index < 0:
		return
	var removed: Array[ClipData] = []
	for c in project.clips:
		if c.automation_id == p_auto.id:
			removed.append(c)
	var prev_selected := selected_automation_id
	UndoMgr.perform("オートメーションの削除 (%s)" % p_auto.name,
		func() -> void:
			for c in removed:
				project.clips.erase(c)
			project.automations.erase(p_auto)
			if selected_automation_id == p_auto.id:
				selected_automation_id = project.automations[0].id if project.automations.size() > 0 else 0
				selected_automation_changed.emit()
			if playlist_brush_id == p_auto.id:
				playlist_brush_id = current_pattern_id
			project_changed.emit(KIND_AUTOMATION)
			project_changed.emit(KIND_CLIPS),
		func() -> void:
			project.automations.insert(index, p_auto)
			for c in removed:
				project.clips.append(c)
			selected_automation_id = prev_selected
			selected_automation_changed.emit()
			project_changed.emit(KIND_AUTOMATION)
			project_changed.emit(KIND_CLIPS))
