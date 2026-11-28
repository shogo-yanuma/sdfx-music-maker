extends Node
## Undo/Redo の履歴（Godot の UndoRedo の薄いラッパー）。
## 履歴の version は ProjectMgr が「保存済みかどうか」の判定に使う。

signal history_changed

var _ur := UndoRedo.new()


func _ready() -> void:
	_ur.max_steps = 500
	_ur.version_changed.connect(history_changed.emit)


func _exit_tree() -> void:
	# free() 時の version_changed が、既にツリーから外れた UI に届かないよう先に切る
	for c in _ur.version_changed.get_connections():
		_ur.version_changed.disconnect(c.callable)
	_ur.free()


## 1 つの操作を登録する。
## p_execute=false は、ドラッグ中に既に反映した変更をまとめて登録するときに使う。
## p_merge に UndoRedo.MERGE_ENDS を渡すと、同名の連続操作（BPM のドラッグなど）が 1 つにまとまる。
func perform(p_name: String, p_do: Callable, p_undo: Callable, p_merge := UndoRedo.MERGE_DISABLE, p_execute := true) -> void:
	_ur.create_action(p_name, p_merge)
	_ur.add_do_method(p_do)
	_ur.add_undo_method(p_undo)
	_ur.commit_action(p_execute)


## 取り消した操作の名前を返す（何もなければ空文字）
func undo() -> String:
	if not _ur.has_undo():
		return ""
	var name := _ur.get_current_action_name()
	_ur.undo()
	return name


func redo() -> String:
	if not _ur.has_redo():
		return ""
	_ur.redo()
	return _ur.get_current_action_name()


func has_undo() -> bool:
	return _ur.has_undo()


func has_redo() -> bool:
	return _ur.has_redo()


func clear() -> void:
	_ur.clear_history(false)
	history_changed.emit()


func get_version() -> int:
	return _ur.get_version()
