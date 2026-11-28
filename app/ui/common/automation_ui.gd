class_name AutomationUi
extends RefCounted
## 画面からオートメーションを作るときの共通処理（右クリックメニューの「オートメーションを作る」）。


## 対象のオートメーションを作り、プレイリストの再生開始位置に置く（画面はオートメーションの編集を開く）
static func create(p_target: Dictionary) -> AutomationData:
	return ProjectMgr.create_automation(p_target, AudioEngine.song_start_tick)


## 右クリックで「オートメーションを作る」メニューを出す。p_owner はメニューを置くノード
static func popup_menu(p_owner: Control, p_target: Dictionary) -> void:
	var m := PopupMenu.new()
	m.add_item("オートメーションを作る", 0)
	m.id_pressed.connect(func(_id: int) -> void: create(p_target))
	m.popup_hide.connect(m.queue_free)
	p_owner.add_child(m)
	UiUtil.popup_at_mouse(m, p_owner)
