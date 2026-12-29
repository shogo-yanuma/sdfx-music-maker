extends TestBase
## プレイリストの操作 → モデル → Undo、ソングの開始位置・ループ範囲・トラックのミュートを確かめる。
## 実行: Godot --headless --path . -s res://tests/test_playlist.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

var pm
var um
var engine
var view
var main: Control
var bar := 384


func _run() -> void:
	TestUtil.isolate_settings()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	engine = root.get_node("AudioEngine")
	await process_frame
	view = main.find_children("*", "PlaylistView", true, false)[0]
	view.size = Vector2(1400, 400)
	view.snap_ticks = bar
	await process_frame

	_test_place_move()
	_test_resize()
	_test_duplicate_erase()
	_test_select_pattern_by_click()
	_test_pattern_order_color()
	_test_cut_at_pattern_end()
	_test_box_delete()
	_test_ruler()
	_test_track_mute()
	_test_add_track()
	_test_track_ops()
	_test_split_join()
	await _test_song_playback()
	_test_save_roundtrip()


func _pos(tick: float, track: int) -> Vector2:
	return Vector2(view.tick_to_x(tick) + 3, view.track_to_y(track) + view.TRACK_H * 0.6)


func _btn(button: MouseButton, pressed: bool, pos: Vector2, shift := false, ctrl := false) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = pos
	ev.shift_pressed = shift
	ev.command_or_control_autoremap = ctrl
	view._gui_input(ev)


func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	view._gui_input(ev)


func _move(pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	view._gui_input(ev)


func _clips() -> Array:
	return pm.project.clips


func _find(track: int, start: int) -> ClipData:
	for c in _clips():
		if c.track == track and c.start_tick == start:
			return c
	return null


func _test_place_move() -> void:
	print("[place/move] 置いてそのままドラッグ → 1 回の Undo")
	pm.new_project()
	var pat: PatternData = pm.current_pattern()
	var before := _clips().size()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 2 + 100, 1))
	_check(_clips().size() == before + 1, "クリックでクリップが置かれる")
	var c: ClipData = view.selection[0]
	_check(c.track == 1 and c.start_tick == bar * 2 and c.pattern_id == pat.id, "トラック 2・3 小節目・選択中のパターン")
	_move(_pos(bar * 4 + 100, 3))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 4 + 100, 3))
	_check(c.track == 3 and c.start_tick == bar * 4, "ドラッグで別トラックへ移動")
	um.undo()
	_check(_clips().size() == before, "Undo 1 回で置く前に戻る")
	um.redo()
	_check(_find(3, bar * 4) != null, "Redo で移動後の位置に戻る")

	c = _find(3, bar * 4)
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 4 + 10, 3))
	_move(_pos(bar * 1 + 10, 0))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 1 + 10, 0))
	_check(c.track == 0 and c.start_tick == bar, "既存クリップの移動")
	um.undo()
	_check(c.track == 3 and c.start_tick == bar * 4, "移動の Undo")
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 4 + 10, 3))
	_move(Vector2(-500, -500))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(-500, -500))
	_check(c.track == 0 and c.start_tick == 0, "先頭・最初のトラックより外へは出ない")
	um.undo()


func _test_resize() -> void:
	print("[resize] 右端のドラッグで長さ変更")
	var c := _find(3, bar * 4)
	_check(c.length_ticks == 0 and c.effective_length(pm.project) == bar, "最初はパターンの長さに追従（0）")
	var y: float = view.track_to_y(3) + 20
	var right: float = view.clip_rect(c).end.x - 2
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(right, y))
	_move(Vector2(right + bar * 2 * view.zoom_x, y))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(right + bar * 2 * view.zoom_x, y))
	_check(c.length_ticks == bar * 3, "3 小節に (%d)" % c.length_ticks)
	var ev := SequenceCompiler.compile_song(pm.project)
	var pat: PatternData = pm.project.find_pattern(c.pattern_id)
	var per_loop := pat.notes.filter(func(n: NoteData) -> bool: return n.tick < bar).size()
	var in_bar := func(events: Array, k: int) -> Array:
		return events.filter(func(e: Dictionary) -> bool: return e.tick >= bar * (4 + k) and e.tick < bar * (5 + k)).map(func(e: Dictionary) -> String: return "%d:%d" % [e.tick - bar * k, e.key])
	var short_ev: Array = []
	c.length_ticks = 0
	short_ev = SequenceCompiler.compile_song(pm.project)
	c.length_ticks = bar * 3
	_check(ev.size() - short_ev.size() == per_loop * 2, "3 小節に伸ばすとパターンが 3 回鳴る (+%d, 1 回 %d 音)" % [ev.size() - short_ev.size(), per_loop])
	var first: Array = in_bar.call(ev, 0)
	first.sort()
	var third: Array = in_bar.call(ev, 2)
	third.sort()
	_check(first == third, "3 小節目は 1 小節目と同じ（同じトラックの他のクリップが無い範囲）")
	# 1.5 小節: 2 回目は前半だけ
	c.length_ticks = bar * 3 / 2
	var half := SequenceCompiler.compile_song(pm.project)
	var first_half := pat.notes.filter(func(n: NoteData) -> bool: return n.tick < bar / 2).size()
	_check(half.size() - short_ev.size() == first_half, "1.5 小節なら 2 回目は前半だけ (+%d)" % (half.size() - short_ev.size()))
	c.length_ticks = bar * 3
	um.undo()
	_check(c.length_ticks == 0, "Undo で追従に戻る")


func _test_duplicate_erase() -> void:
	print("[duplicate/erase] Shift+ドラッグで複製、右ドラッグで削除")
	var before := _clips().size()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 4 + 10, 3), true)
	_move(_pos(bar * 6 + 10, 3))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 6 + 10, 3))
	_check(_clips().size() == before + 1 and _find(3, bar * 4) != null and _find(3, bar * 6) != null, "元を残して複製")
	_btn(MOUSE_BUTTON_RIGHT, true, _pos(bar * 4 + 10, 3))
	_move(_pos(bar * 6 + 10, 3))
	_btn(MOUSE_BUTTON_RIGHT, false, _pos(bar * 6 + 10, 3))
	_check(_find(3, bar * 4) == null and _find(3, bar * 6) == null, "右ドラッグで 2 つとも削除")
	um.undo()
	_check(_find(3, bar * 4) != null and _find(3, bar * 6) != null, "Undo 1 回で両方戻る")
	um.undo()
	_check(_clips().size() == before, "複製の Undo")


func _test_select_pattern_by_click() -> void:
	print("[pattern] クリップのクリックでパターンを選択、置くのは選択中のパターン")
	var p2: PatternData = pm.add_pattern()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 8 + 10, 2))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 8 + 10, 2))
	_check(_find(2, bar * 8).pattern_id == p2.id, "新しいパターンが置かれる")
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 4 + 10, 3))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 4 + 10, 3))
	_check(pm.current_pattern_id == pm.project.patterns[0].id, "Pattern 1 のクリップをクリック → Pattern 1 が選択される")


func _test_pattern_order_color() -> void:
	print("[pattern order] パターンの並べ替えと色")
	var pl = main.find_children("*", "Playlist", true, false)[0]
	var p: SongProject = pm.project
	var a: PatternData = pm.add_pattern()
	var b: PatternData = pm.add_pattern()
	var n := p.patterns.size()
	var buttons := func() -> Array:
		return pl._pattern_list.get_children().filter(func(c: Node) -> bool: return c is Button)
	# b（最後）を先頭のボタンの上半分に落とす → 先頭へ
	var first: Button = buttons.call()[0]
	var data = pl._pattern_drag_data(Vector2(5, 5), b, buttons.call()[n - 1])
	_check(pl._can_drop_pattern(Vector2(5, 2), data, first), "パターンのドラッグを受け付ける")
	_check(pl._drop_marker != null and pl._drop_marker.get_parent() == pl._pattern_list, "落とす位置に線が出る")
	pl._drop_pattern(Vector2(5, 2), data, first)
	_check(p.patterns[0] == b and p.patterns.size() == n, "ドラッグで先頭へ")
	_check(pl._drop_marker.get_parent() == null, "落としたら線は消える")
	_check((buttons.call()[0] as Button).text == b.name, "一覧の表示も並び替わる")
	um.undo()
	_check(p.patterns[n - 1] == b, "並べ替えの Undo")
	# a を自分より後ろ（b の下半分）へ
	var last: Button = buttons.call()[n - 1]
	data = pl._pattern_drag_data(Vector2.ZERO, a, buttons.call()[n - 2])
	pl._drop_pattern(Vector2(5, last.size.y - 1), data, last)
	_check(p.patterns[n - 1] == a and p.patterns[n - 2] == b, "後ろへ落とす（自分を抜いた位置で数える）")
	um.undo()
	# メニューの上へ／下へ
	pl._menu_pattern = b
	pl._on_pattern_menu(pl.PatternMenu.MOVE_UP)
	_check(p.patterns[n - 2] == b, "メニューの「上へ移動」")
	um.undo()
	# 色
	var old := b.color
	pl._on_pattern_menu(pl.PatternMenu.COLOR_BASE + 2)
	_check(b.color == AppTheme.CHANNEL_COLORS[2], "メニューの「色」")
	var btn: Button = buttons.call().filter(func(x: Button) -> bool: return x.text == b.name)[0]
	_check((btn.get_theme_stylebox("normal") as StyleBoxFlat).border_color == b.color, "一覧の色の帯も変わる")
	um.undo()
	_check(b.color == old, "色の Undo")
	# 保存しても並び順と色が残る
	pm.move_pattern(b, 0)
	pm.set_pattern_color(b, AppTheme.CHANNEL_COLORS[4])
	var re := SongProject.from_dict(JSON.parse_string(JSON.stringify(p.to_dict(""))))
	_check(re.patterns[0].id == b.id and Vector3(re.patterns[0].color.r - AppTheme.CHANNEL_COLORS[4].r, re.patterns[0].color.g - AppTheme.CHANNEL_COLORS[4].g, re.patterns[0].color.b - AppTheme.CHANNEL_COLORS[4].b).length() < 0.01, "保存しても並び順と色が残る")
	um.undo()
	um.undo()
	um.undo()
	um.undo()


func _test_cut_at_pattern_end() -> void:
	print("[cut] パターンの長さで音を止める")
	var p: SongProject = pm.project
	var pat: PatternData = p.patterns[0]
	var ch: ChannelData = p.channels[0]
	var n := NoteData.create(ch.id, bar - 24, 96, 60) # 終わりを 72 tick はみ出すノート
	pm.edit_notes("テスト", pat, [n] as Array[NoteData], [] as Array[NoteData])
	var find := func(evs: Array) -> Dictionary:
		for e in evs:
			if e.tick == bar - 24 and e.sample == ch.id:
				return e
		return {}
	var rack = main.find_children("*", "ChannelRack", true, false)[0]
	var box: CheckBox = rack.find_children("*", "CheckBox", true, false).filter(func(c: CheckBox) -> bool: return c.text == "長さで音を止める")[0]
	_check(box.button_pressed, "既定はオン")
	_check(find.call(SequenceCompiler.compile_pattern(p, pat)).length == 24, "はみ出したノートはパターンの終わりで切る")
	box.button_pressed = false
	_check(not SequenceCompiler.cut_at_pattern_end() and find.call(SequenceCompiler.compile_pattern(p, pat)).length == 96, "オフなら切らない")
	box.button_pressed = true
	# SONG でも、クリップの繰り返しの切れ目で切る
	var c := ClipData.create(9, bar * 20, pat.id)
	c.length_ticks = bar * 2
	pm.edit_clips("テスト", [c] as Array[ClipData], [] as Array[ClipData])
	var song := SequenceCompiler.compile_song(p)
	var first := song.filter(func(e: Dictionary) -> bool: return e.tick == bar * 20 + bar - 24 and e.sample == ch.id)
	_check(first.size() == 1 and first[0].length == 24, "SONG のクリップでも繰り返しの切れ目で切る")
	um.undo()
	um.undo()

func _test_box_delete() -> void:
	print("[select] Ctrl+ドラッグで範囲選択 → Delete")
	var before := _clips().size()
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 3, 2), false, true)
	_move(_pos(bar * 9, 3))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 9, 3), false, true)
	_check(view.selection.size() == 2, "2 つ選択 (%d)" % view.selection.size())
	var key := InputEventKey.new()
	key.keycode = KEY_DELETE
	key.pressed = true
	view._gui_input(key)
	_check(_clips().size() == before - 2, "Delete で削除")
	um.undo()
	_check(_clips().size() == before, "Undo で戻る")


func _test_ruler() -> void:
	print("[ruler] 開始位置とループ範囲")
	var y := 10.0
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(bar * 2 + 50), y))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(bar * 2 + 50), y))
	_check(engine.song_start_tick == bar * 2, "クリックで開始位置 = 3 小節目 (%d)" % engine.song_start_tick)
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(bar * 1 + 20), y))
	_move(Vector2(view.tick_to_x(bar * 5 - 20), y))
	_btn(MOUSE_BUTTON_LEFT, false, Vector2(view.tick_to_x(bar * 5 - 20), y))
	_check(pm.project.loop_start == bar and pm.project.loop_end == bar * 5, "ドラッグでループ範囲 2〜5 小節 (%d-%d)" % [pm.project.loop_start, pm.project.loop_end])

	engine.set_play_mode(engine.PlayMode.SONG)
	_check(engine.loop_range() == Vector2i(bar, bar * 5), "SONG モードのループ = 指定範囲")
	_btn(MOUSE_BUTTON_RIGHT, true, Vector2(view.tick_to_x(bar * 3), y))
	_btn(MOUSE_BUTTON_RIGHT, false, Vector2(view.tick_to_x(bar * 3), y))
	_check(not pm.project.has_song_loop(), "右クリックでループ範囲を解除")
	_check(engine.loop_range() == Vector2i(0, pm.project.song_length_ticks()), "解除すると曲全体をループ")
	um.undo()
	_check(pm.project.has_song_loop(), "解除の Undo")
	engine.set_play_mode(engine.PlayMode.PATTERN)
	_check(engine.loop_range() == Vector2i(0, bar), "PAT モードはパターンの長さ")


func _test_track_mute() -> void:
	print("[mute] トラックのミュート")
	var c := _find(3, bar * 4)
	var count_all := SequenceCompiler.compile_song(pm.project).size()
	var led: Rect2 = view._led_rect(3)
	_btn(MOUSE_BUTTON_LEFT, true, led.get_center())
	_btn(MOUSE_BUTTON_LEFT, false, led.get_center())
	_check(pm.project.is_track_muted(3), "● のクリックでミュート")
	var count_muted := SequenceCompiler.compile_song(pm.project).size()
	var notes_in_clip: int = pm.project.find_pattern(c.pattern_id).notes.size()
	_check(count_muted == count_all - notes_in_clip, "ミュートしたトラックのクリップは鳴らない (%d → %d)" % [count_all, count_muted])
	um.undo()
	_check(not pm.project.is_track_muted(3), "ミュートの Undo")


func _test_add_track() -> void:
	print("[tracks] トラックを 16 より増やす")
	var n: int = pm.project.track_count
	view.set_scroll(view.scroll_x, view.content_height())
	_check(view.visible_track_count() > n, "最後のトラックの下に追加の行が出る")
	var pos := Vector2(20, view.track_to_y(view.add_track_row()) + view.TRACK_H * 0.5)
	_btn(MOUSE_BUTTON_LEFT, true, pos)
	_btn(MOUSE_BUTTON_LEFT, false, pos)
	_check(pm.project.track_count == n + 1, "「＋ トラックを追加」のクリックで 1 本増える (%d)" % pm.project.track_count)
	um.undo()
	_check(pm.project.track_count == n, "トラックの追加の Undo")
	# 追加の行（いちばん下）にクリップを置いても増える
	var c := ClipData.create(n, 0, 0)
	c.pattern_id = pm.project.patterns[0].id
	pm.edit_clips("配置", [c] as Array[ClipData], [] as Array[ClipData])
	_check(pm.project.track_count == n + 1, "下の行にクリップを置くと増える")
	um.undo()
	_check(not pm.project.clips.has(c), "配置の Undo（空いたトラックは残る）")
	pm.project.track_count = n
	view.set_scroll(view.scroll_x, 0)


func _test_track_ops() -> void:
	print("[tracks] トラック名・並べ替え・挿入・削除")
	var p: SongProject = pm.project
	var pat_id: int = p.patterns[0].id
	var a := ClipData.create(10, 0, pat_id)
	var b := ClipData.create(11, 0, pat_id)
	var c := ClipData.create(12, 0, pat_id)
	pm.edit_clips("配置", [a, b, c] as Array[ClipData], [] as Array[ClipData])
	pm.set_track_muted(12, true)

	# 名前
	pm.rename_playlist_track(10, "メロディ")
	_check(p.track_name(10) == "メロディ" and p.track_name(11) == "Track 12", "名前を付ける／付けていないトラックは番号")
	pm.rename_playlist_track(10, "  ")
	_check(p.track_name(10) == "Track 11", "空にすると番号に戻る")
	um.undo()
	_check(p.track_name(10) == "メロディ", "名前の Undo")

	# ドラッグで Track 13（c・ミュート）を Track 11 の位置へ
	var from := Vector2(40, view.track_to_y(12) + view.TRACK_H * 0.5)
	var to := Vector2(40, view.track_to_y(10) + view.TRACK_H * 0.5)
	_btn(MOUSE_BUTTON_LEFT, true, from)
	_move(to)
	_btn(MOUSE_BUTTON_LEFT, false, to)
	_check(c.track == 10 and a.track == 11 and b.track == 12, "ドラッグで並べ替え（クリップも一緒に動く）")
	_check(p.is_track_muted(10) and not p.is_track_muted(12), "ミュートもトラックと一緒に動く")
	_check(p.track_name(11) == "メロディ", "名前もトラックと一緒に動く")
	um.undo()
	_check(a.track == 10 and b.track == 11 and c.track == 12 and p.is_track_muted(12) and p.track_name(10) == "メロディ", "並べ替えの Undo")
	um.redo()
	_check(c.track == 10 and a.track == 11, "並べ替えの Redo")
	um.undo()

	# メニュー: 上へ移動・挿入・削除
	view._open_track_menu(11)
	view._on_track_menu(view.TrackMenu.MOVE_UP)
	_check(b.track == 10 and a.track == 11, "メニューの「上へ移動」")
	um.undo()
	var n: int = p.track_count
	view._menu_track = 11
	view._on_track_menu(view.TrackMenu.INSERT_ABOVE)
	_check(p.track_count == n + 1 and a.track == 10 and b.track == 12 and c.track == 13 and p.is_track_muted(13), "上に挿入すると下がずれる")
	um.undo()
	_check(b.track == 11 and p.track_count == n, "挿入の Undo")
	view._menu_track = 10
	view._on_track_menu(view.TrackMenu.DELETE)
	_check(not p.clips.has(a) and b.track == 10 and c.track == 11 and p.is_track_muted(11), "削除でクリップも消え、下が上がる")
	_check(p.track_count == n - 1 and not p.track_names.has(10), "削除でトラック数と名前も減る")
	um.undo()
	_check(p.clips.has(a) and a.track == 10 and b.track == 11 and p.track_name(10) == "メロディ" and p.track_count == n, "削除の Undo")

	# 後片付け
	pm.edit_clips("削除", [] as Array[ClipData], [a, b, c] as Array[ClipData])
	pm.set_track_muted(12, false)
	pm.rename_playlist_track(10, "")


## 曲の中で鳴る音（位置・楽器・高さ・長さ・強さ）。分割・結合の前後で変わらないことを見る
func _song_sound(p: SongProject) -> Array:
	var out := SequenceCompiler.compile_song(p).map(func(e: Dictionary) -> String:
		return "%d/%d/%d/%d/%.3f" % [e.tick, e.sample, e.get("key", 60), e.get("length", 0), e.get("velocity", 1.0)])
	out.sort()
	return out


func _test_split_join() -> void:
	print("[split/join] クリップの分割と結合")
	var p: SongProject = pm.project
	var cut_was: bool = SequenceCompiler.cut_at_pattern_end()
	var rack = main.find_children("*", "ChannelRack", true, false)[0]
	var cut_box: CheckBox = rack.find_children("*", "CheckBox", true, false).filter(func(c: CheckBox) -> bool: return c.text == "長さで音を止める")[0]
	cut_box.button_pressed = false # 境目をまたぐ長い音も、元どおり鳴ることを見る
	var ch: ChannelData = p.channels[0]
	var pat := PatternData.new()
	pat.id = p.new_id()
	pat.name = "Verse"
	pat.length_bars = 2
	for t in [0, 96, 288, 400, 600, 700]:
		pat.notes.append(NoteData.create(ch.id, t, 48, 60 + t % 7, 0.5 + t / 2000.0))
	pat.notes.append(NoteData.create(ch.id, 330, 200, 70)) # 1 小節目の終わりをまたぐ長い音
	var other := PatternData.new()
	other.id = p.new_id()
	other.name = "Drop"
	other.notes.append(NoteData.create(ch.id, 48, 24, 50))
	p.patterns.append_array([pat, other])
	var a := ClipData.create(12, bar * 40, pat.id, bar * 3) # 2 小節のパターンを 3 小節（2 回目は途中まで）
	var b := ClipData.create(12, bar * 44, other.id) # 1 小節あけて
	var c := ClipData.create(13, bar * 40, pat.id) # 同じパターンを別の所でも使う
	pm.edit_clips("テスト", [a, b, c] as Array[ClipData], [] as Array[ClipData])
	var sound := _song_sound(p)
	var patterns := p.patterns.size()

	# 分割ツール: クリップをクリックした位置で分ける
	view.set_scroll(view.tick_to_x(bar * 40) + view.scroll_x - view.HEADER_W - 20, view.track_to_y(12) + view.scroll_y - view.TOP_H - 10)
	var bar_label := main.find_children("*", "Playlist", true, false)[0]
	bar_label._split.button_pressed = true
	_check(view.split_tool, "✂ で分割ツールになる")
	_btn(MOUSE_BUTTON_LEFT, true, _pos(bar * 41 + 10, 12))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 41 + 10, 12))
	var first := _find(12, bar * 40)
	var second := _find(12, bar * 41)
	_check(first and second and first.pattern_id != pat.id and second.effective_length(p) == bar * 2 and first.effective_length(p) == bar, "2 小節目の頭で、1 小節と 2 小節に分かれる")
	_check(view.selection.size() == 2 and not a in p.clips, "分けた 2 つが選ばれる")
	_check(p.find_pattern(pat.id) != null and p.patterns.size() == patterns + 2, "ほかで使っている元のパターンは残る")
	_check(p.find_pattern(first.pattern_id).name == "Verse-1" and p.find_pattern(second.pattern_id).name == "Verse-2" and pm.current_pattern_id == first.pattern_id, "名前は Verse-1 / Verse-2")
	_check(p.find_pattern(first.pattern_id).notes.any(func(n: NoteData) -> bool: return n.key == 70 and n.length == 200), "境目をまたぐ音は前半に、長さのまま残る")
	_check(_song_sound(p) == sound, "鳴る音は変わらない")
	_check(pm.project.find_pattern(second.pattern_id).length_bars == 2 and second.length_ticks == 0, "後半は繰り返しの途中までを、そのまま 1 つのパターンに")

	# 端では分けない・オートメーションでは知らせる
	var count := p.clips.size()
	view.split_at(first, bar * 40)
	_check(p.clips.size() == count and main._status.text.contains("端"), "クリップの端では分けず、知らせる")

	# 結合: 選んだ 3 つ（前半・後半・1 小節あけた Drop）
	view.split_tool = false
	_check(not bar_label._split.button_pressed, "Esc などでツールを戻すと、ボタンも戻る")
	view.selection = [first, second, b] as Array[ClipData]
	_check(not bar_label._join.disabled, "同じトラックで 2 つ以上選ぶと「結合」が押せる")
	bar_label._join.pressed.emit()
	var joined := _find(12, bar * 40)
	var jp: PatternData = p.find_pattern(joined.pattern_id) if joined else null
	_check(jp and p.clips.filter(func(x: ClipData) -> bool: return x.track == 12).size() == 1 and joined.effective_length(p) == bar * 5 and jp.length_bars == 5, "1 つの 5 小節のパターンになる")

	# 選択ツール: 空いた所のドラッグで範囲選択（クリップは置かない）
	view.selection = [] as Array[ClipData]
	bar_label._select.button_pressed = true
	_check(view.select_tool and not view.split_tool, "⬚ で選択ツールになる")
	var before := p.clips.size()
	_btn(MOUSE_BUTTON_LEFT, true, Vector2(view.tick_to_x(bar * 40) - 10, view.track_to_y(12) + 5)) # クリップの少し左の空いた所
	_move(_pos(bar * 40 + 10, 13))
	_btn(MOUSE_BUTTON_LEFT, false, _pos(bar * 40 + 10, 13))
	_check(p.clips.size() == before, "選択ツールでは空いた所を押してもクリップを置かない")
	_check(view.selection.size() == 2 and view.selection.has(joined) and view.selection.has(c), "ドラッグで囲んだ 2 つが選ばれる")
	view.split_tool = true
	_check(not view.select_tool and not bar_label._select.button_pressed, "分割ツールにすると選択ツールは外れ、ボタンも戻る")
	var live := root.get_node("LiveInput")
	var pc_kb: bool = live.pc_keyboard
	live.pc_keyboard = false # オンの間は文字キーが鍵盤になる
	_key(KEY_B)
	_check(view.select_tool and not view.split_tool, "B で選択ツール")
	_key(KEY_P)
	_check(not view.select_tool, "P で置くツールに戻る")
	_key(KEY_B)
	live.pc_keyboard = true
	_key(KEY_P)
	_check(view.select_tool, "PC キーボードの演奏中は P・B を鍵盤に使う")
	live.pc_keyboard = pc_kb
	view.select_tool = false
	_check(jp and jp.name == "Verse-1 ほか 2" and p.find_pattern(first.pattern_id) == null, "名前は「Verse-1 ほか 2」、使わなくなった分けたパターンは消える")
	_check(p.find_pattern(other.id) == null, "どこにも使っていない Drop も一覧から消える")
	_check(_song_sound(p) == sound, "結合しても鳴る音は変わらない")

	# Undo / Redo
	um.undo()
	_check(p.find_pattern(first.pattern_id) != null and p.find_pattern(other.id) != null and first in p.clips and b in p.clips and not joined in p.clips, "結合の Undo")
	um.undo()
	_check(a in p.clips and p.patterns.size() == patterns and _song_sound(p) == sound and p.patterns.find(other) == patterns - 1, "分割の Undo で元どおり（パターンの並びも）")
	um.redo()
	um.redo()
	_check(_song_sound(p) == sound and p.find_pattern(jp.id) != null, "Redo")

	# 結合できないとき
	view.selection = [c] as Array[ClipData]
	_check(bar_label._join.disabled, "1 つだけでは「結合」は押せない")
	view.join_selection()
	_check(main._status.text.contains("2 つ以上"), "押したら理由を知らせる")
	var far := ClipData.create(13, bar * 120, pat.id)
	pm.edit_clips("遠く", [far] as Array[ClipData], [] as Array[ClipData])
	view.selection = [c, far] as Array[ClipData]
	view.join_selection()
	_check(far in p.clips and main._status.text.contains("64"), "64 小節を超えるときは結合しない")

	# 保存して読み込んでも同じ音
	var back := SongProject.from_dict(JSON.parse_string(JSON.stringify(p.to_dict(""))), "")
	_check(_song_sound(back) == _song_sound(p), "保存して読み込める")
	for i in 5:
		um.undo()
	cut_box.button_pressed = cut_was


func _test_song_playback() -> void:
	print("[playback] SONG モードは開始位置から再生し、停止で開始位置に戻る")
	engine.set_song_start(bar * 2)
	engine.set_play_mode(engine.PlayMode.SONG)
	engine.play()
	# ヘッドレスの Dummy ドライバはミックスの進みが不規則なので、位置が動くまで（最大 3 秒）待つ
	await _wait_until(func() -> bool: return engine.stream.get_position_tick() > bar * 2)
	var pos: float = engine.stream.get_position_tick()
	_check(pos > bar * 2 and pos < bar * 5, "開始位置（3 小節目）から進んでいる (%.0f)" % pos)
	engine.stop()
	await _wait_until(func() -> bool: return absf(engine.stream.get_position_tick() - bar * 2) < 1.0)
	_check(absf(engine.stream.get_position_tick() - bar * 2) < 1.0, "停止で開始位置に戻る")
	engine.set_play_mode(engine.PlayMode.PATTERN)


func _test_save_roundtrip() -> void:
	print("[file] ループ範囲・ミュート・トラック数の保存")
	pm.set_track_muted(5, true)
	pm.rename_playlist_track(2, "ドラム")
	var dir := ProjectSettings.globalize_path("res://tests/out")
	var path := dir.path_join("playlist_test.sfxproj")
	pm.save_project(path)
	var saved := JSON.stringify(pm.project.to_dict(dir))
	pm.new_project()
	_check(pm.open_project(path).is_empty(), "開き直せる")
	var p: SongProject = pm.project
	_check(p.loop_start == bar and p.loop_end == bar * 5 and p.is_track_muted(5) and p.track_name(2) == "ドラム", "ループ範囲・ミュート・トラック名が復元される")
	_check(JSON.stringify(p.to_dict(dir)) == saved, "内容が一致")
	var old := SongProject.from_dict({"format": "sfxproj", "version": 1})
	_check(old.track_count == 16 and not old.has_song_loop() and old.muted_tracks.is_empty() and old.track_name(0) == "Track 1", "古いファイル（項目なし）は既定値")
