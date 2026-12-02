class_name UiUtil
extends RefCounted
## UI の小物


## ポップアップメニューをマウスの位置に出す（サブウィンドウ埋め込み時はビューポート座標）
static func popup_at_mouse(p_menu: PopupMenu, p_from: Control) -> void:
	var pos := Vector2i(p_from.get_viewport().get_mouse_position())
	if not p_from.get_viewport().gui_embed_subwindows:
		pos += p_from.get_window().position
	p_menu.reset_size()
	p_menu.popup(Rect2i(pos, Vector2i.ZERO))


## メニューを開いている間、マウスが乗っている項目が変わるたびに p_on_hover(id) を呼ぶ（項目から外れたら -1）。
## PopupMenu の id_focused はキーボードの ↑↓ で移ったときしか来ないため、開いている間だけ毎フレーム確かめる。
static func on_menu_hover(p_menu: PopupMenu, p_on_hover: Callable) -> void:
	var state := {"last": -2}
	var poll := func() -> void:
		var idx := p_menu.get_focused_item()
		if idx == state.last:
			return
		state.last = idx
		var valid := idx >= 0 and not p_menu.is_item_separator(idx) and not p_menu.is_item_disabled(idx)
		p_on_hover.call(p_menu.get_item_id(idx) if valid else -1)
	p_menu.about_to_popup.connect(func() -> void:
		state.last = -2
		if not p_menu.get_tree().process_frame.is_connected(poll):
			p_menu.get_tree().process_frame.connect(poll))
	p_menu.popup_hide.connect(func() -> void:
		if p_menu.get_tree().process_frame.is_connected(poll):
			p_menu.get_tree().process_frame.disconnect(poll))
