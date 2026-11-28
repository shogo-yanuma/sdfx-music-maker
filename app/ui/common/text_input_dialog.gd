class_name TextInputDialog
extends ConfirmationDialog
## 1 行のテキストを入力してもらう汎用ダイアログ（名前の変更など）。

var _edit: LineEdit
var _callback: Callable


func _init() -> void:
	min_size = Vector2i(360, 0)
	_edit = LineEdit.new()
	_edit.select_all_on_focus = true
	add_child(_edit)
	register_text_enter(_edit)
	confirmed.connect(_accept)


## p_callback(text: String) は OK のときだけ呼ばれる
func ask(p_title: String, p_initial: String, p_callback: Callable) -> void:
	title = p_title
	_edit.text = p_initial
	_callback = p_callback
	popup_centered()
	_edit.grab_focus.call_deferred()


func _accept() -> void:
	hide()
	var text := _edit.text.strip_edges()
	if _callback.is_valid() and not text.is_empty():
		_callback.call(text)
	_callback = Callable()
