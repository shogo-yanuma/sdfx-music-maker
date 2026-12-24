class_name GmMenu
extends RefCounted
## 「GM 音源 ▶ 種類 ▶ 楽器」と「ドラムセット ▶」のメニュー（チャンネルの追加と、楽器の切り替えで使う）。
## 中身は開くたびに作り直す（「音源の追加」で入れた後にすぐ使えるように）。

const ID_BASE := 20000 ## 楽器: ID_BASE + program、ドラムセット: ID_BASE + DRUM_OFFSET + program
const DRUM_OFFSET := 1000
const ID_INSTALL := ID_BASE - 1 ## 入れていないとき: 「音源の追加」を開く


static func id_of(p_bank: int, p_program: int) -> int:
	return ID_BASE + (DRUM_OFFSET if p_bank == GmCatalog.DRUM_BANK else 0) + p_program


## メニューの id → [bank, program]（GM の項目でなければ空）
static func decode(p_id: int) -> Array:
	if p_id >= ID_BASE + DRUM_OFFSET and p_id < ID_BASE + DRUM_OFFSET + 128:
		return [GmCatalog.DRUM_BANK, p_id - ID_BASE - DRUM_OFFSET]
	if p_id >= ID_BASE and p_id < ID_BASE + 128:
		return [0, p_id - ID_BASE]
	return []


## p_menu に「GM 音源 ▶」を足す。選ばれたら p_on_pick(bank, program)、入れていなければ p_on_install()。
## p_current があれば（[bank, program] を返す Callable）その項目に印を付ける。
## p_on_hover があれば、楽器の項目にマウスが乗ったとき p_on_hover(bank, program)、外れたら p_on_hover(-1, -1)（試聴）
static func attach(p_menu: PopupMenu, p_label: String, p_on_pick: Callable, p_on_install: Callable, p_current := Callable(), p_on_hover := Callable()) -> PopupMenu:
	var root := PopupMenu.new()
	root.name = "GmMenu"
	p_menu.add_child(root)
	p_menu.add_submenu_node_item(p_label, root)
	root.add_item("…", -1) # 開くときに作る（SoundFont を読むのは使うときだけ）
	root.about_to_popup.connect(func() -> void:
		fill(root, p_on_pick, p_on_install, p_current.call() if p_current.is_valid() else [], p_on_hover))
	if p_on_hover.is_valid():
		root.popup_hide.connect(func() -> void: p_on_hover.call(-1, -1))
	return root


static func fill(p_root: PopupMenu, p_on_pick: Callable, p_on_install: Callable, p_current: Array, p_on_hover := Callable()) -> void:
	for c in p_root.get_children():
		p_root.remove_child(c)
		c.queue_free()
	p_root.clear()
	for c in p_root.get_signal_connection_list("id_pressed"):
		p_root.id_pressed.disconnect(c.callable)
	var on_id := func(id: int) -> void:
		if id == ID_INSTALL:
			p_on_install.call()
			return
		var bp := decode(id)
		if not bp.is_empty():
			p_on_pick.call(bp[0], bp[1])
	p_root.id_pressed.connect(on_id)
	if not GmCatalog.is_available():
		p_root.add_item("GM 音源を入れる（ツール → 音源の追加）...", ID_INSTALL)
		return
	var have := {}
	for p in GmCatalog.presets():
		if p.bank == 0:
			have[p.program] = true
	for f in GmCatalog.FAMILIES.size():
		var sub := PopupMenu.new()
		sub.id_pressed.connect(on_id)
		_hover(sub, p_on_hover)
		for i in 8:
			var program := f * 8 + i
			if not have.has(program):
				continue
			_add(sub, "%3d  %s" % [program + 1, GmCatalog.program_name(program)], id_of(0, program), p_current == [0, program])
		p_root.add_child(sub)
		p_root.add_submenu_node_item(GmCatalog.FAMILIES[f], sub)
	p_root.add_separator()
	var kits := PopupMenu.new()
	kits.id_pressed.connect(on_id)
	_hover(kits, p_on_hover)
	for k in GmCatalog.drum_kits():
		_add(kits, k[1], id_of(GmCatalog.DRUM_BANK, k[0]), p_current == [GmCatalog.DRUM_BANK, k[0]])
	p_root.add_child(kits)
	p_root.add_submenu_node_item("ドラムセット", kits)


static func _hover(p_menu: PopupMenu, p_on_hover: Callable) -> void:
	if not p_on_hover.is_valid():
		return
	UiUtil.on_menu_hover(p_menu, func(id: int) -> void:
		var bp := decode(id)
		if bp.is_empty():
			p_on_hover.call(-1, -1)
		else:
			p_on_hover.call(bp[0], bp[1]))


static func _add(p_menu: PopupMenu, p_text: String, p_id: int, p_checked: bool) -> void:
	if p_checked:
		p_menu.add_radio_check_item(p_text, p_id)
		p_menu.set_item_checked(p_menu.get_item_count() - 1, true)
	else:
		p_menu.add_item(p_text, p_id)
