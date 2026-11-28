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
