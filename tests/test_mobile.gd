extends TestBase

const Sf2 := preload("res://tests/helpers/sf2_builder.gd")
## スマホ用の画面（app/scenes/mobile/mobile_main.tscn）の試作: ステップのタップ・なぞり・Undo、テンポ、パターン、ページ、再生、
## 画面の切り替え、ピアノロール（置く・伸ばす・消す・動かす・長さ・表示の移動・2 本指・長さの単位・チャンネル）、メニューとファイル（保存・開く・新規・自動保存）

var main: Control
var pm
var um
var engine


func _run() -> void:
	TestUtil.isolate_settings()
	MobileFiles.songs_dir = "res://tests/out/mobile_songs/" # 本物の user://songs を触らない
	SoundPacks.user_root = "res://tests/out/mobile_no_packs/" # 本物の音源（GM など）が入っていても使わない
	MobileFiles.exports_dir = "res://tests/out/mobile_exports/"
	DirAccess.make_dir_recursive_absolute(MobileFiles.exports_dir)
	for f in DirAccess.get_files_at(MobileFiles.exports_dir):
		DirAccess.remove_absolute(MobileFiles.exports_dir + f)
	DirAccess.make_dir_recursive_absolute(MobileFiles.songs_dir)
	for f in DirAccess.get_files_at(MobileFiles.songs_dir):
		DirAccess.remove_absolute(MobileFiles.songs_dir + f)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	engine = root.get_node("AudioEngine")
	root.size = Vector2i(807, 392) # スマホの横向き（Pixel 3a の dp）。ヘッドレスの既定（64×64）だと部品が最小の幅で並ぶ
	main = load("res://app/scenes/mobile/mobile_main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	_test_layout()
	_test_steps()
	_test_bar()
	await _test_play()
	await _test_piano()
	await _test_files()
	await _test_channels()
	await _test_song()
	await _test_packs()
	await _test_export()
	await _test_channel_mix()
	await _test_synth_editor()


func _test_layout() -> void:
	print("[layout] 画面の組み立て")
	var rows: Array = main.step_rows()
	_check(rows.size() == pm.project.channels.size() and rows.size() > 0, "チャンネルごとに 1 行 (%d)" % rows.size())
	_check(root.content_scale_factor >= 1.0, "指で押しやすい大きさに拡大する (×%.2f)" % root.content_scale_factor)
	var r = rows[0]
	var last: Rect2 = r.cell_rect(15)
	_check(r.size.x > 0 and absf(last.end.x - r.size.x) < 1.0 and r.cell_rect(0).size.x >= 28.0, "16 マスが幅いっぱいに並ぶ（1 マス %.0f）" % r.cell_rect(0).size.x)
	_check(main.pattern_label.text.begins_with(pm.current_pattern().name) and main.bpm_label.text == "♩=%d" % roundi(pm.project.bpm), "パターン名とテンポを出す")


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
	_check(pm.project.patterns.size() == count + 1 and pm.current_pattern() != first and main.pattern_label.text.begins_with(pm.current_pattern().name), "+ でパターンを足して開く")
	var second: PatternData = pm.current_pattern()
	main.pattern_label.pressed.emit()
	var picker = _top_sheet()
	var items: Array = picker.body.get_children().filter(func(c: Node) -> bool: return c is Button)
	_check(picker.title_label.text == "パターンを選ぶ" and items.size() == pm.project.patterns.size() + 1 and items[1].text.begins_with("● "), "パターン名をタップすると一覧が開き、選んでいるものに印")
	items[0].pressed.emit()
	_check(pm.current_pattern() == first, "一覧から選ぶと、そのパターンになる")
	main.pattern_menu_button.pressed.emit()
	_check(_top_sheet().title_label.text.begins_with("パターン: ") and _top_sheet().find_button("名前の変更...") != null, "⋯ でパターンのメニュー（長さ・名前・複製・削除）")
	_top_sheet().close()
	var n_before: int = pm.project.patterns.size()
	main.open_pattern_picker().find_button("+ 新しいパターン").pressed.emit()
	_check(pm.project.patterns.size() == n_before + 1, "一覧の「+ 新しいパターン」でも足せる")
	um.undo()
	pm.select_pattern(first.id)
	_check(second in pm.project.patterns, "足したパターンは残っている")

	_check(main.page_button.disabled, "1 小節のパターンはページを切り替えない")
	var pmenu = main.open_pattern_menu()
	var two: Button = pmenu.body.find_children("*", "Button", true, false).filter(func(x: Button) -> bool: return x.text == "2 小節")[0]
	two.pressed.emit()
	_check(first.length_bars == 2 and main.pattern_label.text.contains("2 小節"), "パターン名をタップしたメニューで長さを 2 小節にする")
	_check(not main.page_button.disabled, "2 小節にするとページを切り替えられる")
	main.page_button.pressed.emit()
	var row = _row_for("Kick")
	_check(main.page_button.text == "17-32" and row.page == 1, "17〜32 マス目を出す")
	_tap(row, 0)
	_check(first.find_note(row.channel.id, 16 * pm.project.ticks_per_step()) != null, "2 ページ目の先頭のマスは 17 マス目")
	um.undo()
	um.undo() # 長さ
	_check(main.page_button.disabled and row.page == 0, "1 小節に戻すと 1 ページ目に戻る")
	main.open_pattern_menu().find_button("名前の変更...").pressed.emit()
	var rn = _top_sheet()
	rn.find_child("NameEdit", true, false).text = "Aメロ"
	rn.find_button("決定").pressed.emit()
	_check(first.name == "Aメロ" and main.pattern_label.text.begins_with("Aメロ"), "パターンの名前を変える")
	var pcount: int = pm.project.patterns.size()
	main.open_pattern_menu().find_button("複製").pressed.emit()
	_check(pm.project.patterns.size() == pcount + 1 and pm.current_pattern() != first, "パターンを複製して開く")
	main.open_pattern_menu().find_button("削除（元に戻せます）").pressed.emit()
	_check(pm.project.patterns.size() == pcount, "パターンを削除する")
	um.undo()
	um.undo()
	um.undo()
	pm.select_pattern(first.id)


func _test_play() -> void:
	print("[play] 再生")
	main.play_button.pressed.emit()
	_check(engine.is_playing() and main.play_button.text == "■", "▶ で再生し、■ に変わる")
	main.play_button.pressed.emit()
	_check(not engine.is_playing() and main.play_button.text == "▶", "■ で止める")
	await process_frame


func _test_piano() -> void:
	print("[piano] ピアノロール")
	main.screen_buttons[1].pressed.emit()
	await process_frame
	var piano = main.piano
	_check(main.screen == 1 and piano.is_visible_in_tree() and not main.rows.is_visible_in_tree(), "左の列でピアノロールに切り替わる")
	var piano_ch: ChannelData = pm.project.channels.filter(func(c: ChannelData) -> bool: return c.name == "Piano")[0]
	pm.select_channel(piano_ch.id)
	_check(main.channel_label.text.begins_with("Piano"), "選んだチャンネルの名前を出す")
	var picker = main.open_channel_picker()
	var items: Array = picker.body.get_children().filter(func(c: Node) -> bool: return c is Button)
	_check(items.size() == pm.project.channels.size() and items.any(func(b: Button) -> bool: return b.text == "● Piano"), "名前をタップすると一覧が開き、選んでいるものに印")
	items[1].pressed.emit()
	_check(pm.selected_channel() == pm.project.channels[1] and main.channel_label.text.begins_with(pm.project.channels[1].name), "一覧から選ぶと、そのチャンネルになる")
	pm.select_channel(piano_ch.id)
	var pat: PatternData = pm.current_pattern()
	var step: int = pm.project.ticks_per_step()
	piano.set_scroll(0, piano.key_to_y(72) + piano.scroll_y - 20) # C5 が上のほうに見えるように
	var count := func() -> int: return pat.notes_for_channel(piano_ch.id).size()
	var n0: int = count.call()

	# 鍵盤: 押すと横一列を光らせ、上下にドラッグすると表示が動く（✏ 書く のときも）
	var kp := Vector2(10, piano.key_to_y(67) + piano.ROW_H * 0.5)
	_pmouse(piano, true, kp)
	_check(piano.held_key == 67, "鍵盤を押すと、その音の横一列を光らせる")
	_pmouse(piano, false, kp)
	_check(piano.held_key == -1, "離すと消える")
	var ky: float = piano.scroll_y
	_pmouse(piano, true, kp)
	_pmove(piano, kp + Vector2(0, 60))
	_pmouse(piano, false, kp + Vector2(0, 60))
	_check(piano.scroll_y < ky and count.call() == n0 and piano.held_key == -1, "鍵盤を下へドラッグすると表示が上へ動き、ノートは置かない")
	piano.set_scroll(0, piano.key_to_y(72) + piano.scroll_y - 20)

	_ptap(piano, step * 2, 67)
	var placed: NoteData = _pnote(pat, piano_ch, step * 2, 67)
	_check(placed != null and placed.length == step, "空いた所をタップすると 1 ステップのノートを置く")
	_ptap(piano, step * 2, 67)
	_check(_pnote(pat, piano_ch, step * 2, 67) == null and count.call() == n0, "ノートをタップすると消す")
	um.undo()
	um.undo()
	_check(count.call() == n0, "Undo で戻る")

	_pmouse(piano, true, _ppos(piano, step * 4, 65))
	_pmove(piano, _ppos(piano, step * 8, 65))
	_pmouse(piano, false, _ppos(piano, step * 8, 65))
	var long: NoteData = _pnote(pat, piano_ch, step * 4, 65)
	_check(long != null and long.length == step * 4, "置いたまま横に動かすと長さを伸ばす (%s)" % (long.length if long else -1))
	_check(piano.last_length == step * 4, "次に置くノートは同じ長さ")

	_pmouse(piano, true, _ppos(piano, step * 5, 65))
	_pmove(piano, _ppos(piano, step * 7, 69))
	_pmouse(piano, false, _ppos(piano, step * 7, 69))
	_check(long.tick == step * 6 and long.key == 69 and long.length == step * 4, "ノートをドラッグすると動かす (tick %d・key %d)" % [long.tick, long.key])
	um.undo()
	_check(long.tick == step * 4 and long.key == 65, "動かしたのを Undo で戻す")

	var grip := Vector2(piano.note_rect(long).end.x - 4, piano.note_rect(long).get_center().y)
	_pmouse(piano, true, grip)
	_pmove(piano, grip + Vector2(piano.zoom_x * step * 2, 0))
	_pmouse(piano, false, grip + Vector2(piano.zoom_x * step * 2, 0))
	_check(long.tick == step * 4 and long.length == step * 6, "右端をつかむと長さを変える (%d)" % long.length)

	var before: int = count.call()
	var sx: float = piano.scroll_x
	var sy: float = piano.scroll_y
	main.pan_button.button_pressed = true
	_pmouse(piano, true, _ppos(piano, step * 10, 60))
	_pmove(piano, _ppos(piano, step * 10, 60) + Vector2(-40, 30))
	_pmouse(piano, false, _ppos(piano, step * 10, 60) + Vector2(-40, 30))
	_check(count.call() == before and (piano.scroll_x != sx or piano.scroll_y != sy), "✋ 動かす ではドラッグで表示が動き、ノートは置かない")
	main.draw_button.button_pressed = true
	_check(piano.mode == 0, "✏ 書く に戻す")

	# 2 本指: 1 本目で置きかけたノートは取り消し、表示を動かす
	var touch := func(i: int, down: bool, pos: Vector2) -> void:
		var t := InputEventScreenTouch.new()
		t.index = i
		t.pressed = down
		t.position = pos
		piano._gui_input(t)
	var p1 := _ppos(piano, step * 12, 60)
	touch.call(0, true, p1)
	_pmouse(piano, true, p1)
	_check(count.call() == before + 1, "1 本目の指で置きかける")
	touch.call(1, true, p1 + Vector2(120, 0))
	_check(count.call() == before, "2 本目の指が触れると、置きかけたノートを取り消す")
	sy = piano.scroll_y
	var drag := InputEventScreenDrag.new()
	drag.index = 1
	drag.position = p1 + Vector2(120, -40)
	drag.relative = Vector2(0, -40)
	piano._gui_input(drag)
	_check(piano.scroll_y != sy, "2 本指で表示が動く")
	_pmouse(piano, false, p1)
	touch.call(1, false, p1)
	touch.call(0, false, p1)
	_check(count.call() == before, "指を離してもノートは増えない")

	# 試聴の帯: 触った位置で鳴っている和音（選んでいるチャンネルのノート）を鳴らす
	var chord: Array[NoteData] = []
	for k in [60, 64, 67]:
		chord.append(NoteData.create(piano_ch.id, step * 16 - step * 4, step * 4, k))
	pm.edit_notes("和音", pat, chord, [] as Array[NoteData])
	var c0: int = count.call()
	var rx := func(t: int) -> Vector2: return Vector2(piano.tick_to_x(t) + 2, piano.RULER_H * 0.5)
	_pmouse(piano, true, rx.call(step * 13))
	_check(piano._chord_notes.size() == 3 and piano._chord_notes.all(func(n: NoteData) -> bool: return chord.has(n)), "帯を触ると、その位置の和音を鳴らす (%d 音)" % piano._chord_notes.size())
	_pmove(piano, rx.call(step * 4 + 1))
	_check(piano._chord_notes.has(long) and piano._chord_notes.size() == 1, "なぞると、その位置で鳴っている音に変わる")
	_pmouse(piano, false, rx.call(step * 4 + 1))
	_check(piano._chord_tick < 0 and piano._chord_notes.is_empty() and count.call() == c0, "離すと終わり、ノートは増えない")
	main.pan_button.button_pressed = true
	_pmouse(piano, true, rx.call(step * 13))
	_check(piano._chord_notes.size() == 3, "✋ 動かす のときも帯で聴ける")
	_pmouse(piano, false, rx.call(step * 13))
	main.draw_button.button_pressed = true

	# 選択: ✏ 書く をもう一度押すとオフ（✋ もオフ）になり、タップで選ぶ
	main.draw_button.button_pressed = false
	_check(piano.mode == 2 and not main.pan_button.button_pressed, "✏ 書く をもう一度押すとオフになり、選択になる")
	_check(main.piano_delete_button.disabled and main.piano_dup_button.disabled, "何も選んでいなければ削除・複製は押せない")
	var tap := func(t: int, k: int) -> void:
		_pmouse(piano, true, _ppos(piano, t, k))
		_pmouse(piano, false, _ppos(piano, t, k))
	tap.call(chord[0].tick, 60)
	_check(piano.selection == [chord[0]] and count.call() == c0 and not main.piano_delete_button.disabled, "ノートをタップすると選ぶ（消さない）")
	tap.call(chord[1].tick, 64)
	_check(piano.selection.size() == 2, "続けてタップすると複数選べる")
	tap.call(chord[0].tick, 60)
	_check(piano.selection == [chord[1]], "選んだノートをもう一度タップすると外す")
	tap.call(step * 30, 50)
	_check(piano.selection.is_empty(), "空いた所をタップすると選択を外す")
	_pmouse(piano, true, _ppos(piano, step * 11, 69))
	_pmove(piano, _ppos(piano, step * 13, 59))
	_pmouse(piano, false, _ppos(piano, step * 13, 59))
	_check(piano.selection.size() == 3 and chord.all(func(n: NoteData) -> bool: return piano.selection.has(n)), "空いた所をドラッグすると囲んで選ぶ (%d)" % piano.selection.size())
	_pmouse(piano, true, _ppos(piano, chord[0].tick, 60))
	_pmove(piano, _ppos(piano, chord[0].tick + step * 2, 61))
	_pmouse(piano, false, _ppos(piano, chord[0].tick + step * 2, 61))
	_check(chord[0].tick == step * 14 and chord[0].key == 61 and chord[2].key == 68 and chord[2].tick == step * 14, "選んだノートをまとめて動かす")
	um.undo()
	_check(chord[0].tick == step * 12 and chord[0].key == 60 and chord[2].key == 67, "まとめて動かしたのを Undo で戻す")
	main.piano_dup_button.pressed.emit()
	_check(count.call() == c0 + 3 and piano.selection.size() == 3 and piano.selection[0].tick == step * 16 and not chord.has(piano.selection[0]), "複製は選んだ範囲のすぐ後ろに置き、複製したほうを選ぶ")
	main.piano_delete_button.pressed.emit()
	_check(count.call() == c0 and piano.selection.is_empty(), "削除で選んだノートを消す")
	tap.call(chord[0].tick, 60)
	main.pan_button.button_pressed = true
	_check(piano.mode == 1 and not main.draw_button.button_pressed and piano.selection.is_empty(), "✋ 動かす をオンにすると ✏ はオフ、選択は外れる")
	main.draw_button.button_pressed = true
	_check(piano.mode == 0 and not main.pan_button.button_pressed, "✏ 書く に戻す")

	main.snap_button.pressed.emit()
	_check(piano.snap_ticks == step * 2 and main.snap_button.text == "1/8", "長さの単位を 1/8 にする")
	main.screen_buttons[0].pressed.emit()
	_check(main.screen == 0 and main.rows.is_visible_in_tree(), "ステップに戻る")


func _test_files() -> void:
	print("[files] メニューとファイル")
	pm.new_project()
	var s = main.open_menu()
	_check(s.find_button("保存") != null and s.find_button("開く...") != null and s.find_button("新規") != null, "≡ でメニュー（新規・開く・保存）")
	s.find_button("保存").pressed.emit()
	await process_frame
	var sa = _top_sheet()
	_check(sa != null and sa.title_label.text == "名前を付けて保存", "まだ保存していなければ名前を聞く")
	var edit: LineEdit = sa.find_child("NameEdit", true, false)
	edit.text = "テスト曲"
	sa.find_button("保存").pressed.emit()
	var path := MobileFiles.path_for("テスト曲")
	_check(FileAccess.file_exists(path) and pm.file_path == path and not pm.is_dirty(), "名前を付けて保存できる")

	var kick: ChannelData = pm.project.channels[0]
	var pat: PatternData = pm.current_pattern()
	_tap(_row_for(kick.name), 1)
	_check(pm.is_dirty(), "変更すると未保存になる")
	main.open_menu().find_button("新規").pressed.emit()
	_check(pm.file_path.is_empty() and FileAccess.file_exists(path), "保存先があれば、新規の前に黙って保存する")
	var ls = main.open_list()
	var b: Button = null
	for c in ls.body.get_children():
		if c is Button and c.text.begins_with("テスト曲"):
			b = c
	_check(b != null, "開く: 保存した曲が一覧に出る")
	b.pressed.emit()
	await process_frame
	var back: PatternData = pm.current_pattern()
	_check(pm.file_path == path and back.find_note(pm.project.channels[0].id, pm.project.ticks_per_step()) != null, "一覧から開くと、保存した変更も入っている")

	pm.new_project()
	await process_frame # 作り直した行の大きさが決まるまで待つ
	_tap(_row_for(pm.project.channels[0].name), 2)
	main.open_menu().find_button("新規").pressed.emit()
	var guard = _top_sheet()
	_check(guard != null and guard.title_label.text.contains("保存していない"), "保存先が無く未保存なら、確かめる")
	guard.find_button("保存しないで続ける").pressed.emit()
	await process_frame
	_check(not pm.is_dirty() and pm.current_pattern().find_note(pm.project.channels[0].id, 2 * pm.project.ticks_per_step()) == null, "保存しないで新規にできる")

	_tap(_row_for(pm.project.channels[0].name), 3)
	main.autosave()
	_check(FileAccess.file_exists(MobileFiles.path_for("曲 1")) and pm.file_path == MobileFiles.path_for("曲 1"), "自動保存: 名前が無ければ「曲 1」で保存する")
	pm.new_project()
	main.open_last()
	_check(pm.file_path == MobileFiles.path_for("曲 1"), "前回の曲（最近使ったもの）を開く")


func _test_channels() -> void:
	print("[channels] チャンネルの追加と編集")
	pm.new_project()
	await process_frame
	var n0: int = pm.project.channels.size()
	var s = main.open_add_channel()
	_check(s.find_button("シンセ（プリセットから）") != null and s.find_button("GM 音源（ピアノ・ギター・ドラムセットなど）").disabled, "追加のシート（GM 音源が無ければ押せない）")
	s.close()
	var syn = main.open_add_synth()
	var rows: Array = syn.body.get_children().filter(func(c: Node) -> bool: return c is HBoxContainer)
	var presets := SynthCatalog.preset_names()
	_check(rows.size() == presets.size(), "シンセのプリセットを全部並べる (%d)" % rows.size())
	rows[1].get_child(1).pressed.emit() # ▶ 試聴（シートは閉じない）
	_check(not syn.is_queued_for_deletion(), "▶ で試聴してもシートは閉じない")
	rows[1].get_child(0).pressed.emit()
	await process_frame
	var added: ChannelData = pm.selected_channel()
	_check(pm.project.channels.size() == n0 + 1 and added.is_synth() and main.step_rows().size() == n0 + 1, "選ぶとシンセのチャンネルを足して選ぶ (%s)" % added.name)
	um.undo()
	await process_frame
	_check(pm.project.channels.size() == n0, "Undo で消える")

	var root_sheet = main.open_add_sample(main.SAMPLES_ROOT)
	var folders: Array = root_sheet.body.get_children().filter(func(c: Node) -> bool: return c is Button and c.text.begins_with("📁 ")).map(func(b: Button) -> String: return b.text.trim_prefix("📁 "))
	_check(folders.has("kit_basic") and not folders.has("vsco2") and not folders.has("musescore_general"), "同梱サンプルのフォルダ（%s）" % ", ".join(folders))
	root_sheet.close()
	var kit = main.open_add_sample(main.SAMPLES_ROOT.path_join("kit_basic"))
	var krows: Array = kit.body.get_children().filter(func(c: Node) -> bool: return c is HBoxContainer)
	_check(krows.size() > 0 and kit.find_button("◀ 戻る") != null, "フォルダの中のサンプル (%d)" % krows.size())
	krows[0].get_child(0).pressed.emit()
	await process_frame
	var sample_ch: ChannelData = pm.selected_channel()
	_check(sample_ch.sample_path.begins_with("res://samples/kit_basic/") and pm.project.channels.size() == n0 + 1, "選ぶとサンプルのチャンネルを足す (%s)" % sample_ch.name)

	var m = main.open_channel_menu()
	m.find_button("名前の変更...").pressed.emit()
	var rn = _top_sheet()
	rn.find_child("NameEdit", true, false).text = "マイキック"
	rn.find_button("決定").pressed.emit()
	await process_frame
	_check(sample_ch.name == "マイキック" and main._name_buttons()[-1].text == "マイキック", "名前を変える")
	main.open_channel_menu().find_button("上へ移動").pressed.emit()
	_check(pm.project.channels.find(sample_ch) == n0 - 1, "上へ移動")
	main.open_channel_menu().find_button("複製").pressed.emit()
	_check(pm.project.channels.size() == n0 + 2, "複製")
	um.undo()
	pm.select_channel(sample_ch.id)
	main.open_channel_menu().find_button("削除（ノートも消えます・元に戻せます）").pressed.emit()
	_check(not pm.project.channels.has(sample_ch), "削除")
	um.undo()
	_check(pm.project.channels.has(sample_ch), "削除を Undo で戻す")


func _test_song() -> void:
	print("[song] ソング（プレイリスト）")
	pm.new_project()
	await process_frame
	main.screen_buttons[2].pressed.emit()
	await process_frame
	var pl = main.playlist
	var p: SongProject = pm.project
	var bar: int = p.ticks_per_bar()
	_check(main.screen == 2 and pl.is_visible_in_tree() and engine.play_mode == engine.PlayMode.SONG, "ソングに切り替えると、▶ は曲全体（SONG）を鳴らす")
	pl.set_scroll(0, 0)
	var pos := func(t: int, tr: int) -> Vector2: return Vector2(pl.tick_to_x(t) + 10, pl.track_to_y(tr) + pl.TRACK_H * 0.5)
	var find := func(t: int, tr: int) -> ClipData:
		for c in p.clips:
			if c.start_tick == t and c.track == tr:
				return c
		return null
	var n0: int = p.clips.size()
	_pmouse(pl, true, pos.call(bar * 2 + 30, 1))
	_pmouse(pl, false, pos.call(bar * 2 + 30, 1))
	var placed: ClipData = find.call(bar * 2, 1)
	_check(placed != null and placed.pattern_id == pm.current_pattern_id and p.clips.size() == n0 + 1, "空いた所をタップすると、選んでいるパターンを小節の頭に置く")
	_pmouse(pl, true, pos.call(bar * 2 + 30, 1))
	_pmouse(pl, false, pos.call(bar * 2 + 30, 1))
	_check(find.call(bar * 2, 1) == null, "クリップをタップすると消す")
	um.undo()
	_check(find.call(bar * 2, 1) == placed, "Undo で戻る")

	_pmouse(pl, true, pos.call(bar * 2 + 30, 1))
	_pmove(pl, pos.call(bar * 4 + 30, 2))
	_pmouse(pl, false, pos.call(bar * 4 + 30, 2))
	_check(placed.start_tick == bar * 4 and placed.track == 2, "ドラッグで動かす（ほかのトラックへも）")
	var grip := Vector2(pl.clip_rect(placed).end.x - 4, pl.clip_rect(placed).get_center().y)
	_pmouse(pl, true, grip)
	_pmove(pl, grip + Vector2(pl.zoom_x * bar * 2, 0))
	_pmouse(pl, false, grip + Vector2(pl.zoom_x * bar * 2, 0))
	_check(placed.effective_length(p) == bar * 3, "右端をつかむと長さを変える（繰り返して鳴る） (%d)" % placed.effective_length(p))
	um.undo()
	um.undo()
	_check(placed.start_tick == bar * 2 and placed.track == 1 and placed.effective_length(p) == bar, "長さと移動を Undo で戻す")

	_pmouse(pl, true, Vector2(pl.tick_to_x(bar * 3) + 5, pl.RULER_H * 0.5))
	_pmouse(pl, false, Vector2(pl.tick_to_x(bar * 3) + 5, pl.RULER_H * 0.5))
	_check(engine.song_start_tick == bar * 3, "上の帯を触ると、そこから再生する位置にする")
	engine.set_song_start(0)

	_pmouse(pl, true, Vector2(20, pl.track_to_y(0) + 10))
	_pmouse(pl, false, Vector2(20, pl.track_to_y(0) + 10))
	_check(p.is_track_muted(0), "トラック名をタップでミュート")
	um.undo()
	var tracks: int = p.track_count
	pl.set_scroll(0, 99999)
	_pmouse(pl, true, Vector2(20, pl.track_to_y(tracks) + 10))
	_pmouse(pl, false, Vector2(20, pl.track_to_y(tracks) + 10))
	_check(p.track_count == tracks + 1, "いちばん下の + でトラックを足す")
	um.undo()
	pl.set_scroll(0, 0)

	main.song_pan_button.button_pressed = true
	var count: int = p.clips.size()
	_pmouse(pl, true, pos.call(bar * 6, 0))
	_pmove(pl, pos.call(bar * 6, 0) + Vector2(-60, 0))
	_pmouse(pl, false, pos.call(bar * 6, 0) + Vector2(-60, 0))
	_check(p.clips.size() == count, "✋ 動かす では置かない")
	main.song_draw_button.button_pressed = true
	# 選択（✏ 置く をオフ）
	main.song_draw_button.button_pressed = false
	_check(pl.mode == 2, "✏ 置く をオフにすると選択")
	var first: ClipData = find.call(0, 0)
	_pmouse(pl, true, pos.call(bar * 2 + 30, 1))
	_pmouse(pl, false, pos.call(bar * 2 + 30, 1))
	_check(pl.selection == [placed] and p.clips.has(placed) and pm.current_pattern_id == placed.pattern_id and not main.song_delete_button.disabled, "クリップをタップすると選び（消さない）、そのパターンを開く")
	_pmouse(pl, true, pos.call(bar * 5, 3))
	_pmove(pl, pos.call(bar * 0, 0) + Vector2(10, 0))
	_pmouse(pl, false, pos.call(bar * 0, 0) + Vector2(10, 0))
	_check(pl.selection.size() == 2 and pl.selection.has(first) and pl.selection.has(placed), "囲んで選ぶ (%d)" % pl.selection.size())
	_pmouse(pl, true, pos.call(bar * 2 + 30, 1))
	_pmove(pl, pos.call(bar * 3 + 30, 2))
	_pmouse(pl, false, pos.call(bar * 3 + 30, 2))
	_check(first.start_tick == bar and first.track == 1 and placed.start_tick == bar * 3 and placed.track == 2, "選んだクリップをまとめて動かす")
	um.undo()
	_check(first.start_tick == 0 and placed.start_tick == bar * 2, "Undo で戻る")
	var c1: int = p.clips.size()
	main.song_dup_button.pressed.emit()
	_check(p.clips.size() == c1 + 2 and pl.selection.size() == 2 and find.call(bar * 3, 0) != null and find.call(bar * 5, 1) != null, "複製は選んだ範囲のすぐ後ろ")
	main.song_delete_button.pressed.emit()
	_check(p.clips.size() == c1 and pl.selection.is_empty(), "削除で選んだクリップを消す")
	main.song_draw_button.button_pressed = true

	main.song_snap_button.pressed.emit()
	_check(pl.snap_ticks == p.ticks_per_beat() and main.song_snap_button.text == "1 拍", "置く単位を 1 拍にする")
	main.song_snap_button.pressed.emit()

	main.play_button.pressed.emit()
	_check(engine.is_playing() and engine.play_mode == engine.PlayMode.SONG, "ソングで ▶ を押すと曲を再生する")
	main.play_button.pressed.emit()
	main.screen_buttons[0].pressed.emit()
	_check(engine.play_mode == engine.PlayMode.PATTERN, "ステップに戻すとパターンだけを鳴らす")
	await process_frame


func _test_packs() -> void:
	print("[packs] 音源の追加（GM 音源。ダウンロードの代わりにテストで作った SoundFont を入れる）")
	SoundPacks.uninstall(GmCatalog.PACK_ID)
	var font := ProjectSettings.globalize_path("res://tests/out/mobile_gm.sf2")
	Sf2.save(font, Sf2.build([{"name": "tone", "data": Sf2.sine(441.0, 0.3), "root": 69}], [
		{"name": "Piano", "bank": 0, "program": 0, "zones": [{"sample": 0, "gens": {}}]},
		{"name": "Kit", "bank": 128, "program": 0, "zones": [{"sample": 0, "lokey": 36, "hikey": 36, "gens": {}}]},
	]))
	var add = main.open_add_channel()
	_check(add.find_button("GM 音源（ピアノ・ギター・ドラムセットなど）").disabled and add.find_button("　↳ GM 音源をダウンロードする（約 40MB）...") != null, "GM 音源が無ければ、追加のシートからダウンロードへ進める")
	add.find_button("　↳ GM 音源をダウンロードする（約 40MB）...").pressed.emit()
	var sp = _top_sheet()
	var row: Dictionary = main._pack_rows.get(GmCatalog.PACK_ID, {})
	_check(sp != null and sp.title_label.text == "音源の追加" and not row.is_empty() and row.download.visible and not row.remove.visible and main._pack_rows.size() == 1, "音源の追加のシート（スマホ版は GM 音源だけ）")
	var done := {"ok": false}
	main.installer.finished.connect(func(_id: String, ok: bool, _m: String) -> void: done.ok = ok, CONNECT_ONE_SHOT)
	_check(main.installer.install_from_zips(GmCatalog.PACK_ID, [font]), "入れ始める")
	await _wait_until(func() -> bool: return not main.installer.is_busy())
	_check(done.ok and GmCatalog.is_available(), "入れると使える")
	_check(row.remove.visible and not row.download.visible and row.status.text == "入っています", "シートの表示が「入っています」になり、消すボタンが出る")
	sp.close()
	var gm = main.open_add_gm()
	_check(gm.find_button("ドラムセット") != null and gm.find_button(GmCatalog.FAMILIES[0]) != null, "GM 音源の系統を選べる")
	gm.close()
	var fam = main.open_add_gm_family(0)
	var rows: Array = fam.body.get_children().filter(func(c: Node) -> bool: return c is HBoxContainer)
	rows[0].get_child(0).pressed.emit()
	await process_frame
	var ch: ChannelData = pm.selected_channel()
	_check(ch.is_soundfont() and ch.sf_bank == 0 and ch.sf_program == 0, "GM の楽器のチャンネルを足せる (%s)" % ch.name)
	var kits = main.open_add_gm_drums()
	var krows: Array = kits.body.get_children().filter(func(c: Node) -> bool: return c is HBoxContainer)
	_check(krows.size() == 1, "入っているドラムセットを並べる")
	krows[0].get_child(0).pressed.emit()
	_check(pm.selected_channel().is_gm_drums(), "ドラムセットのチャンネルを足せる")

	main.open_sound_packs()
	main._confirm_remove_pack(GmCatalog.PACK_ID)
	_top_sheet().find_button("消す").pressed.emit()
	_check(not GmCatalog.is_available() and main._pack_rows[GmCatalog.PACK_ID].download.visible, "消すと使えなくなり、またダウンロードできる")
	_top_sheet().close()
	var about = main.open_about()
	var lic: TextEdit = about.find_child("LicenseText", true, false)
	_check(lic != null and lic.text.contains("MuseScore") and lic.text.contains("Godot Engine") and lic.text.contains("libvorbis"), "このアプリについて: ライセンスを見られる")
	about.close()


func _test_export() -> void:
	print("[export] 書き出し（OGG・WAV・MIDI）")
	pm.new_project()
	await process_frame
	var s = main.open_export()
	_check(s.find_child("Format_ogg", true, false).button_pressed and s.find_child("ExportList", true, false) != null, "書き出しのシート（既定は OGG）")
	s.find_child("Format_wav", true, false).button_pressed = true
	s.find_child("NameEdit", true, false).text = "テスト書き出し"
	s.find_child("ExportButton", true, false).pressed.emit()
	await process_frame
	await _wait_until(func() -> bool: return not main.exporting)
	await process_frame
	var wav := MobileFiles.export_path("テスト書き出し", "wav")
	_check(FileAccess.file_exists(wav) and FileAccess.get_file_as_bytes(wav).size() > 44100, "WAV に書き出す (%d バイト)" % FileAccess.get_file_as_bytes(wav).size())
	_check(s.find_child("Status", true, false).text.contains("書き出しました") and s.find_child("ExportList", true, false).get_children().any(func(b: Node) -> bool: return b is Button and b.text.begins_with("テスト書き出し.wav")), "書き出したファイルが一覧に出る")
	s.close()
	var r: Dictionary = await main.export_song("ogg", "テスト書き出し")
	_check(r.ok and r.path.ends_with(".ogg") and FileAccess.get_file_as_bytes(r.path).slice(0, 4).get_string_from_ascii() == "OggS", "OGG に書き出す")
	var m: Dictionary = await main.export_song("mid", "テスト書き出し")
	_check(m.ok and MidiFile.load_file(m.path).note_count() > 0, "MIDI に書き出す")
	_check(MobileFiles.exports().size() == 3, "書き出したファイルの一覧 (%d)" % MobileFiles.exports().size())
	pm.edit_clips("全部消す", [] as Array[ClipData], pm.project.clips.duplicate())
	var e: Dictionary = await main.export_song("ogg", "空")
	_check(not e.ok and e.error.contains("パターンを並べて"), "ソングが空なら書き出さずに知らせる")


func _test_channel_mix() -> void:
	print("[mix] チャンネルの音量・パン・ミュート・ソロ（スライダー）")
	pm.new_project()
	await process_frame
	var ch: ChannelData = pm.project.channels[0]
	pm.select_channel(ch.id)
	var s = main.open_channel_menu()
	await process_frame
	var vol = s.find_child("Volume", true, false)
	var bar: Control = vol.bar
	var row0 = main.rows.get_child(0)
	var press := func(x: float, down: bool, dbl := false) -> void:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.double_click = dbl
		ev.position = Vector2(x, bar.size.y * 0.5)
		bar.gui_input.emit(ev)
	var move := func(x: float) -> void:
		var ev := InputEventMouseMotion.new()
		ev.position = Vector2(x, bar.size.y * 0.5)
		bar.gui_input.emit(ev)
	var x_of := func(v: float) -> float: return 8.0 + (bar.size.x - 16.0) * v / 1.25
	var before: float = ch.volume
	press.call(x_of.call(0.5), true)
	move.call(x_of.call(0.25))
	_check(absf(ch.volume - 0.25) < 0.02 and vol.value_label.text == "%d%%" % roundi(vol.value * 100), "音量のスライダーをドラッグすると、その場で音量が変わる (%.2f)" % ch.volume)
	_check(main.rows.get_child(0) == row0, "ドラッグ中はステップの行を作り直さない")
	press.call(x_of.call(0.25), false)
	um.undo()
	_check(is_equal_approx(ch.volume, before), "離したところで 1 回の Undo")
	vol.nudge(1)
	_check(is_equal_approx(ch.volume, before + 0.05), "+ で少し上げる")
	press.call(x_of.call(1.0), true, true)
	_check(is_equal_approx(ch.volume, 0.8) and is_equal_approx(vol.value, 0.8), "ダブルタップで既定の値（80%）に戻す")
	var pan = s.find_child("Pan", true, false)
	pan.set_and_commit(-0.3)
	_check(is_equal_approx(ch.pan, -0.3) and pan.value_label.text == "L 30", "パン（L 30）")
	s.find_child("Toggle_muted", true, false).button_pressed = true
	_check(ch.muted and main.rows.get_child(0).get_node("Name").modulate.a < 1.0, "ミュートすると名前が暗くなる")
	s.find_child("Toggle_solo", true, false).button_pressed = true
	_check(ch.solo, "ソロ")
	s.close()
	um.undo()
	um.undo()
	_check(not ch.muted and not ch.solo, "ミュート・ソロも Undo できる")
	main.rows.get_child(0).get_node("Led").pressed.emit()
	_check(ch.muted, "行の左のランプをタップでミュート")
	main.rows.get_child(0).get_node("Led").pressed.emit()
	_check(not ch.muted, "もう一度タップで戻す")


func _test_synth_editor() -> void:
	print("[synth] シンセの音作り（全画面）")
	pm.new_project()
	await process_frame
	var ch: ChannelData = pm.add_synth_channel("Lead", "Supersaw Lead")
	await process_frame
	var menu = main.open_channel_menu()
	_check(menu.find_button("音を作る（シンセ）...") != null, "シンセのチャンネルのメニューに「音を作る」")
	menu.close()
	var kick: ChannelData = pm.project.channels[0]
	pm.select_channel(kick.id)
	_check(main.open_channel_menu().find_button("音を作る（シンセ）...") == null, "サンプルのチャンネルには出さない")
	_top_sheet().close()
	pm.select_channel(ch.id)
	var e = main.open_synth_editor()
	await process_frame
	_check(e != null and e.tab == 0 and e.title_label.text.contains("Lead") and e.preset_button.text.contains("Supersaw Lead"), "全画面で開き、かんたんのタブとプリセットの名前を出す")
	_check(e._sliders.size() == e.EASY.size(), "かんたん: まとめつまみ %d 個" % e._sliders.size())
	var cut = e._sliders["cutoff"]
	var old_cut: float = ch.synth.cutoff
	cut.set_and_commit(1000.0)
	_check(is_equal_approx(ch.synth.cutoff, 1000.0) and cut.value_label.text == "1.00 kHz", "明るさ（周波数）を変える（表示は kHz）")
	_check(e.preset_button.text.contains("カスタム"), "つまみを動かすとプリセットは「カスタム」")
	um.undo()
	_check(is_equal_approx(ch.synth.cutoff, old_cut) and is_equal_approx(cut.value, old_cut) and e.preset_button.text.contains("Supersaw Lead"), "Undo で戻り、スライダーも合わせる")
	var thick = e._sliders["_thickness"]
	thick.set_and_commit(0.0)
	_check(ch.synth.osc1_unison == 1.0 and ch.synth.osc2_unison == 1.0 and thick.value_label.text == "1 声", "厚み: 0 で 1 声（オシレーター 1・2）")
	um.undo()
	_check(ch.synth.osc1_unison > 1.0, "厚みも 1 回の Undo で戻る")

	e.tab_buttons[4].pressed.emit()
	_check(e.tab == 4 and e._choices.has("filter_mode") and e._sliders.has("cutoff") and not e.tab_buttons[0].button_pressed, "タブ「フィルター」: 種類のボタンとつまみ")
	var flow: HFlowContainer = e._choices["filter_mode"]
	(flow.get_child(1) as Button).pressed.emit()
	_check(ch.synth.filter_mode == 1.0 and (flow.get_child(1) as Button).button_pressed, "種類をボタンで選ぶ（ハイパス）")
	um.undo()
	_check(ch.synth.filter_mode == 0.0 and (flow.get_child(0) as Button).button_pressed, "Undo でボタンも戻る")

	e.apply_preset("Wobble Bass")
	_check(ch.synth == SynthCatalog.preset_params("Wobble Bass") and e.preset_button.text.contains("Wobble Bass"), "プリセットを選ぶ")
	um.undo()

	var live = root.get_node("LiveInput")
	var kb = e.keyboard
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = Vector2(kb._white_w() * 0.5, kb.size.y - 5)
	kb._gui_input(ev)
	_check(live.held_count() == 1 and kb._held.values() == [60], "鍵盤を押すと C4 が鳴る（押している間）")
	ev = ev.duplicate()
	ev.pressed = false
	kb._gui_input(ev)
	_check(live.held_count() == 0, "離すと止まる")

	e.close()
	await process_frame
	_check(main.find_children("*", "MobileSynthEditor", false, false).is_empty(), "◀ 戻る で閉じる")
	var e2 = main.open_synth_editor()
	pm.remove_channel(ch)
	await process_frame
	_check(not is_instance_valid(e2) or e2.is_queued_for_deletion(), "チャンネルを消すと閉じる")
	um.undo()


# ------------------------------------------------------------

func _top_sheet():
	var list := main.find_children("*", "MobileSheet", false, false).filter(func(n: Node) -> bool: return not n.is_queued_for_deletion())
	return list[-1] if not list.is_empty() else null


func _ppos(p_piano, p_tick: int, p_key: int) -> Vector2:
	return Vector2(p_piano.tick_to_x(p_tick) + 6, p_piano.key_to_y(p_key) + p_piano.ROW_H * 0.5)


func _pnote(p_pat: PatternData, p_ch: ChannelData, p_tick: int, p_key: int) -> NoteData:
	for n in p_pat.notes_for_channel(p_ch.id):
		if n.tick == p_tick and n.key == p_key:
			return n
	return null


func _pmouse(p_piano, p_down: bool, p_pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = p_down
	ev.position = p_pos
	p_piano._gui_input(ev)


func _pmove(p_piano, p_pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = p_pos
	ev.relative = p_pos - p_piano._press_pos
	p_piano._gui_input(ev)


func _ptap(p_piano, p_tick: int, p_key: int) -> void:
	_pmouse(p_piano, true, _ppos(p_piano, p_tick, p_key))
	_pmouse(p_piano, false, _ppos(p_piano, p_tick, p_key))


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
