extends TestBase
## スマホ用の画面（app/scenes/mobile/mobile_main.tscn）の試作: ステップのタップ・なぞり・Undo、テンポ、パターン、ページ、再生

var main: Control
var pm
var um
var engine


func _run() -> void:
	TestUtil.isolate_settings()
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	engine = root.get_node("AudioEngine")
	main = load("res://app/scenes/mobile/mobile_main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	_test_layout()
	_test_steps()
	_test_bar()
	await _test_play()


func _test_layout() -> void:
	print("[layout] 画面の組み立て")
	var rows: Array = main.step_rows()
	_check(rows.size() == pm.project.channels.size() and rows.size() > 0, "チャンネルごとに 1 行 (%d)" % rows.size())
	_check(root.content_scale_factor >= 1.0, "指で押しやすい大きさに拡大する (×%.2f)" % root.content_scale_factor)
	var r = rows[0]
	var last: Rect2 = r.cell_rect(15)
	_check(r.size.x > 0 and absf(last.end.x - r.size.x) < 1.0 and r.cell_rect(0).size.x >= 24.0, "16 マスが幅いっぱいに並ぶ（1 マス %.0f）" % r.cell_rect(0).size.x)
	_check(main.pattern_label.text == pm.current_pattern().name and main.bpm_label.text == "♩=%d" % roundi(pm.project.bpm), "パターン名とテンポを出す")


func _test_steps() -> void:
	print("[steps] タップとなぞり")
	var row = _row_for("Clap")
	var pat: PatternData = pm.current_pattern()
	var step: int = pm.project.ticks_per_step()
	var before: int = pat.notes_for_channel(row.channel.id).size()
	_tap(row, 1)
	_check(pat.find_note(row.channel.id, step) != null, "空いたマスをタップすると置く")
	_tap(row, 1)
	_check(pat.find_note(row.channel.id, step) == null, "もう一度タップすると消す")
	um.undo()
	_check(pat.find_note(row.channel.id, step) != null, "Undo で戻る")
	um.undo()
	_check(pat.notes_for_channel(row.channel.id).size() == before, "置いた分も Undo できる")

	_press(row, 4, true)
	_drag(row, 5)
	_drag(row, 7)
	_press(row, 7, false)
	_check(range(4, 8).all(func(s: int) -> bool: return pat.find_note(row.channel.id, s * step) != null), "横になぞると続けて置く")
	um.undo()
	_check(pat.notes_for_channel(row.channel.id).size() == before, "なぞった分は 1 回の Undo で戻る")


func _test_bar() -> void:
	print("[bar] テンポ・パターン・ページ")
	var bpm: float = pm.project.bpm
	_button("+", 0).pressed.emit()
	_check(is_equal_approx(pm.project.bpm, bpm + 1) and main.bpm_label.text == "♩=%d" % roundi(bpm + 1), "+ でテンポを 1 上げる")
	_button("−", 0).pressed.emit()
	_check(is_equal_approx(pm.project.bpm, bpm), "− で 1 下げる")

	var first: PatternData = pm.current_pattern()
	var count: int = pm.project.patterns.size()
	_button("+", 1).pressed.emit()
	_check(pm.project.patterns.size() == count + 1 and pm.current_pattern() != first and main.pattern_label.text == pm.current_pattern().name, "+ でパターンを足して開く")
	_button("◀", 0).pressed.emit()
	_check(pm.current_pattern() == first, "◀ で前のパターン")
	_button("▶", 1).pressed.emit()
	_check(pm.current_pattern() != first, "▶ で次のパターン")
	_button("◀", 0).pressed.emit()

	_check(main.page_button.disabled, "1 小節のパターンはページを切り替えない")
	pm.set_pattern_length(first, 2)
	_check(not main.page_button.disabled, "2 小節にするとページを切り替えられる")
	main.page_button.pressed.emit()
	var row = _row_for("Kick")
	_check(main.page_button.text == "17-32" and row.page == 1, "17〜32 マス目を出す")
	_tap(row, 0)
	_check(first.find_note(row.channel.id, 16 * pm.project.ticks_per_step()) != null, "2 ページ目の先頭のマスは 17 マス目")
	um.undo()
	um.undo() # 長さ
	_check(main.page_button.disabled and row.page == 0, "1 小節に戻すと 1 ページ目に戻る")


func _test_play() -> void:
	print("[play] 再生")
	main.play_button.pressed.emit()
	_check(engine.is_playing() and main.play_button.text == "■", "▶ で再生し、■ に変わる")
	main.play_button.pressed.emit()
	_check(not engine.is_playing() and main.play_button.text == "▶", "■ で止める")
	await process_frame


# ------------------------------------------------------------

func _row_for(p_name: String):
	for r in main.step_rows():
		if r.channel.name == p_name:
			return r
	return null


## 上のバーで p_text のボタンの p_index 番目（同じ文字のボタンが複数あるため）
func _button(p_text: String, p_index: int) -> Button:
	var found := main.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text == p_text)
	return found[p_index]


func _press(p_row, p_cell: int, p_down: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = p_down
	ev.position = p_row.cell_rect(p_cell).get_center()
	p_row._gui_input(ev)


func _drag(p_row, p_cell: int) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = p_row.cell_rect(p_cell).get_center()
	p_row._gui_input(ev)


func _tap(p_row, p_cell: int) -> void:
	_press(p_row, p_cell, true)
	_press(p_row, p_cell, false)
