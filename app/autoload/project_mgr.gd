extends Node
## 編集中のプロジェクトを持ち、変更・保存・読み込みを一手に引き受ける。
##
## UI はモデルを直接書き換えず、必ずここの編集メソッドを通すこと。
## 編集メソッドは Undo の登録と project_changed の通知まで行う。

signal project_replaced ## 新規作成・読み込みでプロジェクトごと入れ替わった
signal project_changed(kind: StringName) ## KIND_* のどれが変わったか
signal dirty_changed(dirty: bool)
signal current_pattern_changed

const KIND_TEMPO := &"tempo"
const KIND_CHANNELS := &"channels"
const KIND_NOTES := &"notes"
const KIND_PATTERNS := &"patterns"
const KIND_CLIPS := &"clips"

var project: SongProject
var file_path := ""
var current_pattern_id := 0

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
	return ""


func save_project(p_path := "") -> Error:
	var path := p_path if not p_path.is_empty() else file_path
	if path.is_empty():
		return ERR_FILE_BAD_PATH
	if file_path.is_empty() or path != file_path:
		project.title = path.get_file().get_basename()
	var err := project.save_to_file(path)
	if err == OK:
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
	UndoMgr.clear()
	_saved_version = UndoMgr.get_version()
	project_replaced.emit()
	current_pattern_changed.emit()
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
	if p_id == current_pattern_id or project.find_pattern(p_id) == null:
		return
	current_pattern_id = p_id
	current_pattern_changed.emit()


## 空のパターンを追加して選択する
func add_pattern() -> PatternData:
	var pat := PatternData.new()
	pat.id = project.new_id()
	pat.name = "Pattern %d" % (project.patterns.size() + 1)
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

func set_channel_muted(p_channel: ChannelData, p_muted: bool) -> void:
	if p_channel.muted == p_muted:
		return
	UndoMgr.perform("ミュートの切り替え" if p_muted else "ミュートの解除",
		_apply_channel_prop.bind(p_channel, "muted", p_muted),
		_apply_channel_prop.bind(p_channel, "muted", p_channel.muted))


func set_channel_volume(p_channel: ChannelData, p_volume: float) -> void:
	# 名前にチャンネル名を含めるのは、別チャンネルの操作どうしが MERGE_ENDS でまとめられないようにするため
	UndoMgr.perform("音量の変更 (%s)" % p_channel.name,
		_apply_channel_prop.bind(p_channel, "volume", p_volume),
		_apply_channel_prop.bind(p_channel, "volume", p_channel.volume), UndoRedo.MERGE_ENDS)


func set_channel_pan(p_channel: ChannelData, p_pan: float) -> void:
	UndoMgr.perform("パンの変更 (%s)" % p_channel.name,
		_apply_channel_prop.bind(p_channel, "pan", p_pan),
		_apply_channel_prop.bind(p_channel, "pan", p_channel.pan), UndoRedo.MERGE_ENDS)


func _apply_channel_prop(p_channel: ChannelData, p_prop: StringName, p_value: Variant) -> void:
	p_channel.set(p_prop, p_value)
	project_changed.emit(KIND_CHANNELS)
