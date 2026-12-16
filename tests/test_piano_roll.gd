extends SceneTree
## ピアノロールのマウス・キー操作 → モデル → Undo を確かめる。
## 実行: Godot --headless --path . -s res://tests/test_piano_roll.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

var _failed := 0
var pm
var um
var view
var main: Control


func _initialize() -> void:
	_run.call_deferred()


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


func _run() -> void:
	TestUtil.isolate_settings()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	await process_frame
	main._show_tab(1)
	await process_frame
	view = main.find_children("*", "PianoRollView", true, false)[0]
	view.size = Vector2(1200, 500)
	await process_frame

	var piano: ChannelData = pm.project.channels[5]
	pm.select_channel(piano.id)
	await process_frame
	view.snap_ticks = 24
	view.last_length = 48
	view.set_scroll(0, (127 - 72) * view.row_h - 100)

	_test_place_and_move(piano)
	_test_resize()
	_test_last_length(piano)
	_test_erase()
	_test_duplicate()
	_test_box_select_delete()
	await _test_long_press()
	_test_select_tool_clipboard()
	_test_transpose()
	_test_velocity_lane()
	_test_chord_audition()
	_test_key_light()
	_test_zoom()
	_test_channel_switch()
	await _test_loop(piano)

	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _pos(tick: float, key: int) -> Vector2:
	return Vector2(view.tick_to_x(tick) + 2, view.key_to_y(key) + view.row_h * 0.5)


func _btn(button: MouseButton, pressed: bool, pos: Vector2, shift := false, ctrl := false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = pos
	ev.shift_pressed = shift
	ev.command_or_control_autoremap = ctrl
	view._gui_input(ev)


func _move(pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	view._gui_input(ev)


func _key(code: Key, shift := false, ctrl := false) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	ev.shift_pressed = shift
	ev.command_or_control_autoremap = ctrl
	view._gui_input(ev)


func _notes() -> Array:
	return view.notes()


func _test_place_and_move(piano: ChannelData) -> void:
	print("[place/move] 置いてそのままドラッグ → 1 回の Undo")
	var before := _notes().size()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(30, 72)) # tick 30 → スナップで 24
	_check(_notes().size() == before + 1, "クリックでノートが置かれる")
	var n: NoteData = view.selection[0]
	_check(n.tick == 24 and n.key == 72 and n.length == 48 and n.channel_id == piano.id, "位置 24・C5・長さ 48 (tick=%d key=%d len=%d)" % [n.tick, n.key, n.length])
	_move(_pos(30 + 96, 74))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(30 + 96, 74))
	_check(n.tick == 120 and n.key == 74, "ドラッグで移動 (tick=%d key=%d)" % [n.tick, n.key])
	um.undo()
	_check(_notes().size() == before, "Undo 1 回で置く前に戻る")
	um.redo()
	_check(_notes().size() == before + 1 and _notes().any(func(x: NoteData) -> bool: return x.tick == 120 and x.key == 74), "Redo で移動後の位置に戻る")

	print("[move] 既存ノートの移動")
	n = _notes().filter(func(x: NoteData) -> bool: return x.tick == 120 and x.key == 74)[0]
	_btn(MOUSE_BUTTON_LEFT, true, _pos(122, 74))
	_move(_pos(122 + 48, 71))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(122 + 48, 71))
	_check(n.tick == 168 and n.key == 71, "移動 (tick=%d key=%d)" % [n.tick, n.key])
	um.undo()
	_check(n.tick == 120 and n.key == 74, "移動の Undo")
	_btn(MOUSE_BUTTON_LEFT, true, _pos(122, 74))
	_move(_pos(-500, 74))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(-500, 74))
	_check(n.tick == 0, "先頭より左へは行かない (tick=%d)" % n.tick)
	um.undo()


func _find(tick: int, key: int) -> NoteData:
	for x in _notes():
		if x.tick == tick and x.key == key:
			return x
	return null


func _test_resize() -> void:
	print("[resize] 右端のドラッグで長さ変更")
	var n := _find(120, 74)
	var right: float = view.tick_to_x(n.end_tick()) - 2
	var y: float = view.key_to_y(74) + 5
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(right, y))
	_move(Vector2(right + 24 * 3 * view.zoom_x, y))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(right + 24 * 3 * view.zoom_x, y))
	_check(n.length == 48 + 72 and n.tick == 120, "長さ 120 (len=%d)" % n.length)
	_check(view.last_length == 120, "次に置くノートの長さも 120 になる")
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(n.end_tick()) - 2, y))
	_move(Vector2(view.tick_to_x(n.tick) - 50, y))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(n.tick) - 50, y))
	_check(n.length == 24, "最短はスナップ幅 (len=%d)" % n.length)
	um.undo()
	um.undo()
	_check(n.length == 48, "Undo で元の長さ")
	view.last_length = 48


func _test_last_length(p_piano: ChannelData) -> void:
	print("[last length] 次に置くノートは、最後にさわったノートと同じ長さ")
	var pat: PatternData = pm.current_pattern()
	var keep: int = view.last_length
	var a := NoteData.create(p_piano.id, 0, 72, 70, 0.8)
	var b := NoteData.create(p_piano.id, 0, 36, 68, 0.8)
	pm.edit_notes("テスト", pat, [a, b] as Array[NoteData], [] as Array[NoteData])
	for e in [[a, 72], [b, 36]]:
		_btn(MOUSE_BUTTON_LEFT, true, _pos(10, e[0].key))
		_btn(MOUSE_BUTTON_LEFT, false, _pos(10, e[0].key))
		_check(e[0].length == e[1] and view.last_length == e[1], "クリックしただけで、その長さ (%d) を覚える" % e[1])
	_btn(MOUSE_BUTTON_LEFT, true, _pos(200, 70))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(200, 70))
	var placed := _find(192, 70)
	_check(placed != null and placed.length == 36, "置いたノートが同じ長さになる")
	var roll = main.find_children("*", "PianoRoll", true, false)[0]
	roll._apply_snap()
	_check(view.last_length == 36, "スナップを変えても、覚えた長さのまま")
	um.undo()
	um.undo()
	view.last_length = keep
	view.selection.clear()


func _test_erase() -> void:
	print("[erase] 右ドラッグで削除")
	var a := NoteData.create(view.channel().id, 0, 24, 60)
	var b := NoteData.create(view.channel().id, 48, 24, 60)
	var add: Array[NoteData] = [a, b]
	pm.edit_notes("t", view.pattern(), add, [] as Array[NoteData])
	var before := _notes().size()
	_btn(MOUSE_BUTTON_RIGHT, true, _pos(2, 60))
	_move(_pos(50, 60))
	_btn(MOUSE_BUTTON_RIGHT, false, _pos(50, 60))
	_check(_notes().size() == before - 2, "2 つ削除")
	um.undo()
	_check(_notes().size() == before, "Undo 1 回で両方戻る")


func _test_duplicate() -> void:
	print("[duplicate] Shift+ドラッグで複製")
	var n := _find(120, 74)
	var before := _notes().size()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(122, 74), true)
	_move(_pos(122 + 96, 74))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(122 + 96, 74))
	_check(_notes().size() == before + 1, "1 つ増える")
	_check(n.tick == 120 and _find(216, 74) != null, "元は残り、複製が 216 に")
	um.undo()
	_check(_notes().size() == before and _find(216, 74) == null, "Undo で複製が消える")


func _test_box_select_delete() -> void:
	print("[select] Ctrl+ドラッグで範囲選択 → Delete")
	var before := _notes().size()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(0, 62), false, true)
	_move(_pos(70, 58))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(70, 58), false, true)
	_check(view.selection.size() == 2, "C4 の 2 つが選択される (%d)" % view.selection.size())
	_key(KEY_DELETE)
	_check(_notes().size() == before - 2 and view.selection.is_empty(), "Delete で削除")
	um.undo()
	_check(_notes().size() == before, "Undo で戻る")
	_key(KEY_A, false, true)
	_check(view.selection.size() == _notes().size(), "Ctrl+A で全選択")
	_key(KEY_ESCAPE)
	_check(view.selection.is_empty(), "Esc で選択解除")



func _test_long_press() -> void:
	print("[long press] 描くツールで空きを長押し → その場だけ範囲選択")
	view.set_tool(view.Tool.DRAW)
	var before := _notes().size()
	var hist: int = um.get_version()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(0, 62))
	_check(_notes().size() == before + 1, "押した瞬間はいつも通りノートが置かれる")
	await create_timer(0.55).timeout
	_check(view._drag == view.Drag.SELECT_BOX and _notes().size() == before, "長押しで範囲選択に切り替わり、置いたノートは消える")
	_move(_pos(70, 58))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(70, 58))
	_check(view.selection.size() == 2 and _notes().size() == before, "囲んだ C4 の 2 つが選ばれる (%d)" % view.selection.size())
	_check(um.get_version() == hist, "Undo の履歴は増えない（置いて消したノートは残らない）")
	_check(view.tool == view.Tool.DRAW, "ツールは描くのまま（その場だけ）")
	# 短いクリック・すぐ動かすドラッグは今まで通り
	_btn(MOUSE_BUTTON_LEFT, true, _pos(0, 62))
	_move(_pos(48, 62))
	await create_timer(0.55).timeout
	_check(view._drag == view.Drag.MOVE, "すぐ動かせば長押しにならない（ノートを動かすドラッグ）")
	_btn(MOUSE_BUTTON_LEFT, false, _pos(48, 62))
	_check(_notes().size() == before + 1, "置いたノートが残る")
	um.undo()
	_check(_notes().size() == before, "Undo")

func _test_select_tool_clipboard() -> void:
	print("[select] 選択ツールの範囲選択・まとめて移動・切り取り・コピー・貼り付け・複製")
	var pat: PatternData = pm.current_pattern()
	var ch: ChannelData = view.channel()
	var made: Array[NoteData] = []
	for i in 4:
		made.append(NoteData.create(ch.id, i * 24, 24, 96 + i))
	pm.edit_notes("準備", pat, made, [] as Array[NoteData])
	view.set_scroll(0, (127 - 102) * view.row_h - 20)
	var count := _notes().size()

	# ツールバーの「選択」に切り替え
	var roll = main.find_children("*", "PianoRoll", true, false)[0]
	roll._tool_select.pressed.emit()
	_check(view.tool == view.Tool.SELECT and roll._tool_select.button_pressed, "ツールバーで選択ツールに")
	_check(roll._edit_buttons.copy.disabled, "選択が無いとコピーは押せない")

	# 空いた所から 4 つを囲む（ノートは増えない）
	var b := _pos(24 * 4 - 4, 95)
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(0) + 1, view.key_to_y(100) - 3))
	_move(b)
	_btn(MOUSE_BUTTON_LEFT, false, b)
	_check(_notes().size() == count, "選択ツールではノートを置かない")
	_check(view.selection.size() == 4 and made.all(func(n: NoteData) -> bool: return view.selection.has(n)), "ドラッグで囲んだ 4 つを選ぶ (%d)" % view.selection.size())
	_check(not roll._edit_buttons.copy.disabled, "選ぶとコピーが押せる")

	# まとめてドラッグで移動（1 回の Undo）
	_btn(MOUSE_BUTTON_LEFT, true, _pos(26, 97))
	_move(_pos(26 + 96, 99))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(26 + 96, 99))
	_check(made[0].tick == 96 and made[0].key == 98 and made[3].tick == 168 and made[3].key == 101, "まとめて移動 (tick %d key %d)" % [made[0].tick, made[0].key])
	um.undo()
	_check(made[0].tick == 0 and made[3].key == 99, "移動の Undo")

	# ←→ でずらす
	view.selection = made.duplicate()
	_key(KEY_RIGHT)
	_check(made[0].tick == 24, "→ でスナップ 1 つ分右へ")
	_key(KEY_LEFT, true)
	_check(made[0].tick == 0, "Shift+← は 0 より前に出ない")

	# コピー → ボタンで貼り付け（すぐ後ろ、続けると更に後ろ）
	view.selection = made.duplicate()
	_key(KEY_C, false, true)
	_check(view.clipboard.size() == 4 and not roll._edit_buttons.paste.disabled, "Ctrl+C でコピー")
	roll._edit_buttons.paste.pressed.emit()
	_check(_notes().size() == count + 4, "貼り付けで 4 つ増える")
	var pasted: Array = view.selection.duplicate()
	_check(pasted.size() == 4 and pasted.all(func(n: NoteData) -> bool: return n.tick >= 96 and n.tick < 192), "元のすぐ後ろ（96〜）に貼られ、貼ったものが選ばれる")
	roll._edit_buttons.paste.pressed.emit()
	_check(view.selection.all(func(n: NoteData) -> bool: return n.tick >= 192), "もう一度で更に後ろ（192〜）")
	um.undo()
	um.undo()
	_check(_notes().size() == count, "貼り付けの Undo")

	# マウスの位置へ Ctrl+V（ヘッドレスではマウス位置を作れないので paste(tick) で）
	view.paste(384)
	_check(view.selection.size() == 4 and view.selection[0].tick == 384 and view.selection[0].key == 96, "指定位置に貼る")
	um.undo()

	# 別のチャンネルに貼る
	var other: ChannelData = pm.project.channels[0]
	pm.select_channel(other.id)
	view.paste(0)
	_check(view.selection.all(func(n: NoteData) -> bool: return n.channel_id == other.id), "別のチャンネルにも貼れる")
	um.undo()
	pm.select_channel(ch.id)

	# マウスを乗せるだけでキー操作が届く（チャンネルラックで選んだ直後でも Ctrl+V が効く）。入力中の欄からは奪わない
	var field := LineEdit.new()
	main.add_child(field)
	field.grab_focus()
	view.mouse_entered.emit()
	_check(field.has_focus() and not view.has_focus(), "文字を入力中なら、乗せてもフォーカスを奪わない")
	field.release_focus()
	view.mouse_entered.emit()
	_check(view.has_focus(), "マウスを乗せるとピアノロールにキー操作が届く")
	field.queue_free()

	# 切り取り → 同じ位置に貼り戻せる
	view.selection = made.duplicate()
	roll._edit_buttons.cut.pressed.emit()
	_check(_notes().size() == count - 4 and view.selection.is_empty(), "切り取りで消える")
	view.paste()
	_check(_notes().size() == count and view.selection[0].tick == 0, "切り取った直後の貼り付けは元の位置")
	um.undo()
	um.undo()
	_check(_notes().size() == count and made.all(func(n: NoteData) -> bool: return pat.notes.has(n)), "切り取りの Undo で元のノートが戻る")

	# 複製（Ctrl+D）
	view.selection = made.duplicate()
	_key(KEY_D, false, true)
	_check(_notes().size() == count + 4 and view.selection[0].tick == 96, "Ctrl+D ですぐ後ろに複製")
	um.undo()

	# 選択ツールでも、Shift+クリックで選択に追加
	view.selection = [made[0]] as Array[NoteData]
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(200), view.key_to_y(106)), true)
	_move(Vector2(view.tick_to_x(220), view.key_to_y(105)))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(220), view.key_to_y(105)))
	_check(view.selection.size() == 1 and view.selection[0] == made[0], "Shift+ドラッグの範囲選択は今の選択に足す")

	roll._edit_buttons.delete.pressed.emit()
	_check(_notes().size() == count - 1, "削除ボタン")
	um.undo()
	roll._tool_draw.pressed.emit()
	_check(view.tool == view.Tool.DRAW, "描くツールに戻す")
	pm.edit_notes("後片付け", pat, [] as Array[NoteData], made)


func _test_transpose() -> void:
	print("[transpose] ↑↓ で移調")
	var n := _find(120, 74)
	view.selection = [n] as Array[NoteData]
	_key(KEY_UP)
	_check(n.key == 75, "↑ で半音上")
	_key(KEY_DOWN, true)
	_check(n.key == 63, "Shift+↓ で 1 オクターブ下")
	um.undo()
	um.undo()
	_check(n.key == 74, "Undo 2 回で元の音")


func _test_velocity_lane() -> void:
	print("[velocity] ベロシティ欄のドラッグ")
	var n := _find(120, 74)
	view.selection.clear()
	var v0 := n.velocity
	var x: float = view.tick_to_x(120) + 1
	var y_low: float = view.size.y - 2 - (view.VEL_H - 10.0) * 0.25
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(x, y_low))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(x, y_low))
	_check(absf(n.velocity - 0.25) < 0.02, "25%% に (%.2f)" % n.velocity)
	um.undo()
	_check(is_equal_approx(n.velocity, v0), "Undo で元に戻る")


func _test_chord_audition() -> void:
	print("[chord] Alt+クリックで和音を試聴（編集はしない）")
	var ch: ChannelData = view.channel()
	var add: Array[NoteData] = []
	for k in [60, 64, 67]:
		add.append(NoteData.create(ch.id, 384, 96, k)) # 2 小節目の頭に C
	for k in [65, 69]:
		add.append(NoteData.create(ch.id, 480, 96, k)) # その次の拍に F
	pm.edit_notes("chords", view.pattern(), add, [] as Array[NoteData])
	var count := _notes().size()
	var version: int = um.get_version()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.alt_pressed = true
	ev.position = Vector2(view.tick_to_x(400), view.key_to_y(72))
	view._gui_input(ev)
	_check(view._chord_notes.size() == 3, "C の 3 音を検出 (%d)" % view._chord_notes.size())
	_move(Vector2(view.tick_to_x(500), view.key_to_y(72)))
	_check(view._chord_notes.size() == 2 and view._chord_notes.all(func(n: NoteData) -> bool: return n.key in [65, 69]), "ドラッグで F の 2 音に切り替わる")
	_move(Vector2(view.tick_to_x(700), view.key_to_y(72)))
	_check(view._chord_notes.is_empty(), "ノートの無い所では何も鳴らさない")
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(700), view.key_to_y(72)))
	_check(_notes().size() == count and um.get_version() == version, "ノートは増えず、Undo も積まない")
	_check(view._chord_notes.is_empty() and view._chord_tick < 0, "離すと試聴状態が解除される")
	um.undo()


func _test_key_light() -> void:
	print("[key light] 弾いている鍵盤の行が光る")
	var live = root.get_node("LiveInput")
	live.note_on("a", 60, 0.5)
	live.note_on("b", 64, 0.5)
	_check(view.is_key_lit(60) and view.is_key_lit(64) and not view.is_key_lit(62), "MIDI・PC キーボードの和音")
	live.note_off("a")
	_check(not view.is_key_lit(60) and view.is_key_lit(64), "離した鍵盤だけ消える")
	live.note_off("b")
	var y: float = view.key_to_y(72) + view.row_h * 0.5
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(10, y))
	_check(view.is_key_lit(72), "左の鍵盤のクリック")
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(10, y))
	_check(not range(128).any(view.is_key_lit), "離すと消える")


func _test_zoom() -> void:
	print("[zoom] Ctrl+ホイールでズーム（マウス位置を保つ）")
	view.set_scroll(300, view.scroll_y)
	var z0: float = view.zoom_x
	var p := Vector2(600, 200)
	var tick_before: float = view.x_to_tick(p.x)
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_WHEEL_UP
	ev.pressed = true
	ev.command_or_control_autoremap = true
	ev.position = p
	view._gui_input(ev)
	_check(view.zoom_x > z0, "拡大した (%.2f → %.2f)" % [z0, view.zoom_x])
	_check(absf(view.x_to_tick(p.x) - tick_before) < 1.0, "マウス位置の tick が保たれる")


func _test_channel_switch() -> void:
	print("[channel] チャンネルを切り替えると対象が変わる")
	view.selection = view.notes()
	var kick: ChannelData = pm.project.channels[0]
	pm.select_channel(kick.id)
	_check(view.selection.is_empty(), "選択が解除される")
	_check(view.notes().all(func(n: NoteData) -> bool: return n.channel_id == kick.id) and view.notes().size() == 4, "Kick のノート 4 つが対象")
	var roll = main.find_children("*", "PianoRoll", true, false)[0]
	var pick: OptionButton = roll._channel_pick
	var p: SongProject = pm.project
	_check(pick.item_count == p.channels.size() and pick.get_selected_id() == kick.id and pick.text.ends_with("Kick"), "一覧に全チャンネル、今のチャンネルが選ばれている (%s)" % pick.text)
	var piano_i := p.channels.size() - 1 # Piano（ノートがある）と、ノートの無いチャンネルの印
	_check(pick.get_item_text(0).begins_with("♪") and pick.get_item_text(4).begins_with(" "), "このパターンにノートがあるチャンネルに ♪ (%s / %s)" % [pick.get_item_text(0), pick.get_item_text(4)])
	pick.item_selected.emit(piano_i)
	_check(pm.selected_channel() == p.channels[piano_i] and view.notes().all(func(n: NoteData) -> bool: return n.channel_id == p.channels[piano_i].id), "一覧で選ぶと、そのチャンネルに切り替わる")
	var hat: ChannelData = p.channels[3]
	pm.update_channel(hat, {"name": "ハイハット"})
	_check(pick.get_item_text(3).ends_with("ハイハット"), "名前を変えると一覧も変わる")
	um.undo()
	pm.select_channel(kick.id)
	_check(pick.get_selected_id() == kick.id, "ほかの所で選んでも、一覧が追いかける")


## 条件が満たされるまで時間で待つ（ヘッドレスはフレームが速く回るため）
func _wait_until(p_cond: Callable, p_timeout := 5.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < p_timeout * 1000.0:
		if p_cond.call():
			return true
		await process_frame
	return p_cond.call()


func _test_loop(p_piano: ChannelData) -> void:
	print("[loop] ルーラーのドラッグ・選択したノートで、PAT のループ範囲を決める")
	var engine = root.get_node("AudioEngine")
	var live = root.get_node("LiveInput")
	var roll = main.find_children("*", "PianoRoll", true, false)[0]
	pm.select_channel(p_piano.id)
	pm.set_bpm(240.0)
	engine.set_metronome(false) # 起動時に読んだ、この PC の本当の設定がオンのことがある
	var pat: PatternData = pm.current_pattern()
	pm.set_pattern_length(pat, 2)
	pm.set_pattern_loop(pat, 0, 0) # 前のテストのドラッグがルーラーにかかっていることがある
	view.snap_ticks = 24
	view.set_scroll(0, view.scroll_y)
	var bar: int = pm.project.ticks_per_bar()
	_check(engine.loop_range() == Vector2i(0, bar * 2) and not view.has_loop() and roll._loop_clear.disabled, "はじめはパターン全体 %s" % [[engine.loop_range(), view.has_loop(), roll._loop_clear.disabled, engine.play_mode]])

	# ルーラー: さわったマスを全部含める
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(100), 10))
	_move(Vector2(view.tick_to_x(180), 10))
	_check(view._shown_loop() == Vector2i(96, 192), "ドラッグ中に範囲が見える %s" % view._shown_loop())
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(180), 10))
	_check(pat.loop_start == 96 and pat.loop_end == 192 and engine.loop_range() == Vector2i(96, 192), "範囲が決まり、エンジンにも届く")
	_check(not roll._loop_clear.disabled, "「ループ解除」が押せる")
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(300), 10))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(300), 10))
	_check(pat.loop_end == 192, "クリックだけでは変わらない")
	var copy := PatternData.from_dict(JSON.parse_string(JSON.stringify(pat.to_dict())))
	_check(copy.loop_start == 96 and copy.loop_end == 192, "保存して読み込める")

	# 再生: 範囲の頭から始まり、範囲の中だけを回る
	engine.play()
	await _wait_until(func() -> bool: return engine.stream.get_position_tick() >= 96.0, 1.0)
	_check(absf(engine.stream.get_position_tick() - 96.0) < 48.0, "範囲の頭から始まる (%.0f)" % engine.stream.get_position_tick())
	var seen := {"min": 1e9, "max": 0.0, "wraps": 0, "last": 0.0}
	await _wait_until(func() -> bool:
		var t: float = engine.stream.get_position_tick()
		if t < seen.last:
			seen.wraps += 1
		seen.last = t
		seen.min = minf(seen.min, t)
		seen.max = maxf(seen.max, t)
		return seen.wraps >= 3)
	_check(seen.wraps >= 3 and seen.min >= 95.0 and seen.max <= 193.0, "範囲の中だけを繰り返す %s" % seen)
	# 再生中に、今の位置より前の範囲に変える
	pm.set_pattern_loop(pat, 0, 48)
	await _wait_until(func() -> bool: return engine.stream.get_position_tick() < 49.0, 1.0)
	_check(engine.stream.get_position_tick() < 49.0, "再生中に範囲を変えると、すぐその範囲へ移る (%.0f)" % engine.stream.get_position_tick())
	engine.stop()
	um.undo()
	_check(pat.loop_start == 96 and pat.loop_end == 192, "Undo で前の範囲に戻る")

	# 録音: カウントインは範囲の 1 小節前から。その間だけクリックを鳴らす
	pm.set_pattern_loop(pat, bar, bar + 96)
	live.set_count_in(true)
	live.set_recording(true)
	engine.play()
	await _wait_until(func() -> bool: return engine.stream.get_position_tick() < bar - 100, 0.5)
	_check(engine._count_in_clicks and not engine.metronome and engine.stream.get_position_tick() < bar - 100, "カウントインは範囲の 1 小節前から (%.0f)" % engine.stream.get_position_tick())
	await _wait_until(func() -> bool: return not engine._count_in_clicks)
	_check(not engine._count_in_clicks and engine.stream.get_position_tick() >= bar, "範囲に入ったらクリックを止める")
	await _wait_until(func() -> bool: return engine.get_display_tick() > bar + 30, 2.0)
	var before: int = pat.notes.size()
	live.note_on("test", 64, 0.8)
	var t1 := Time.get_ticks_msec()
	await _wait_until(func() -> bool: return Time.get_ticks_msec() - t1 > 60)
	live.note_off("test")
	var rec: NoteData = pat.notes[-1]
	_check(pat.notes.size() == before + 1 and rec.tick >= bar and rec.tick < bar + 96 and rec.length <= 96, "録音したノートは範囲の中に入る (tick %d, 長さ %d)" % [rec.tick, rec.length])
	engine.stop()
	live.set_recording(false)
	um.undo()

	# 選択したノートから（拍の単位に広げる）
	var n := NoteData.create(p_piano.id, bar + 100, 60, 72, 0.8)
	pm.edit_notes("テスト", pat, [n] as Array[NoteData], [] as Array[NoteData])
	view.selection = [n] as Array[NoteData]
	_check(not roll._loop_button.disabled, "ノートを選ぶと「選択をループ」が押せる")
	roll._loop_button.pressed.emit()
	_check(pat.loop_start == bar + 96 and pat.loop_end == bar + 192, "選択したノートを含む拍がループ範囲になる (%d-%d)" % [pat.loop_start, pat.loop_end])
	# パターンを範囲より短くすると全体に戻り、長さを戻すと範囲も戻る
	pm.set_pattern_length(pat, 1)
	_check(engine.loop_range() == Vector2i(0, bar) and not view.has_loop(), "範囲より短くしたら全体を繰り返す")
	um.undo()
	_check(engine.loop_range() == Vector2i(bar + 96, bar + 192), "長さを戻すと範囲も戻る")
	# 右クリックで解除
	_btn(MOUSE_BUTTON_RIGHT, true, Vector2(view.tick_to_x(50), 10))
	_btn(MOUSE_BUTTON_RIGHT, false, Vector2(view.tick_to_x(50), 10))
	_check(not view.has_loop() and engine.loop_range() == Vector2i(0, bar * 2) and roll._loop_clear.disabled, "ルーラーの右クリックで解除")
