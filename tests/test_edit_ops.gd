extends SceneTree
## ProjectMgr の編集操作（チャンネル・パターン・ベロシティ・ソロ）と Undo の検証。
## 実行: Godot --headless --path . -s res://tests/test_edit_ops.gd

var _failed := 0
var pm
var um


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
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	_test_add_remove_channel()
	_test_duplicate_move_channel()
	_test_update_channel()
	_test_solo()
	_test_patterns()
	_test_velocity()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _names() -> Array:
	return pm.project.channels.map(func(c: ChannelData) -> String: return c.name)


func _test_add_remove_channel() -> void:
	print("[channel] 追加・削除と Undo")
	pm.new_project()
	var n: int = pm.project.channels.size()
	var ch: ChannelData = pm.add_channel("Tom", "res://samples/kit_basic/tom.wav")
	_check(pm.project.channels.size() == n + 1 and pm.project.channels[-1] == ch, "末尾に追加")
	_check(pm.selected_channel_id == ch.id, "追加したチャンネルが選択される")
	um.undo()
	_check(pm.project.channels.size() == n and pm.selected_channel_id != ch.id, "Undo で消え、選択も戻る")
	um.redo()
	_check(pm.project.channels.size() == n + 1, "Redo で再び追加")

	var kick: ChannelData = pm.project.channels[0]
	var pat: PatternData = pm.current_pattern()
	var kick_notes := pat.notes_for_channel(kick.id).size()
	_check(kick_notes > 0, "Kick にノートがある (%d)" % kick_notes)
	pm.select_channel(kick.id)
	pm.remove_channel(kick)
	_check(pm.project.find_channel(kick.id) == null, "Kick を削除")
	_check(pat.notes_for_channel(kick.id).is_empty(), "Kick のノートも消える")
	_check(pm.selected_channel_id == pm.project.channels[0].id, "選択は隣のチャンネルへ")
	um.undo()
	_check(pm.project.channels[0] == kick, "Undo で同じ位置に戻る")
	_check(pat.notes_for_channel(kick.id).size() == kick_notes, "ノートも戻る")
	_check(pm.selected_channel_id == kick.id, "選択も戻る")


func _test_duplicate_move_channel() -> void:
	print("[channel] 複製・移動")
	pm.new_project()
	var snare: ChannelData = pm.project.channels[1]
	snare.pan = -0.5
	var copy: ChannelData = pm.duplicate_channel(snare)
	_check(pm.project.channels[2] == copy and copy.id != snare.id, "直後に複製され、別 ID")
	_check(is_equal_approx(copy.pan, -0.5) and copy.sample_path == snare.sample_path, "設定がコピーされる")
	_check(pm.current_pattern().notes_for_channel(copy.id).is_empty(), "ノートは複製しない")
	um.undo()
	_check(pm.project.find_channel(copy.id) == null, "複製の Undo")

	var before := _names()
	pm.move_channel(snare, -1)
	_check(_names()[0] == "Snare" and _names()[1] == "Kick", "上へ移動")
	pm.move_channel(snare, -1)
	_check(_names()[0] == "Snare", "先頭より上へは動かない")
	um.undo()
	_check(_names() == before, "移動の Undo")


func _test_update_channel() -> void:
	print("[channel] 設定変更・ノブのプレビュー → 確定")
	pm.new_project()
	var ch: ChannelData = pm.project.channels[0]
	pm.update_channel(ch, {"name": "BD", "root_key": 48, "one_shot": false}, "設定")
	_check(ch.name == "BD" and ch.root_key == 48 and not ch.one_shot, "まとめて変更")
	um.undo()
	_check(ch.name == "Kick" and ch.root_key == 60 and ch.one_shot, "1 回の Undo で全部戻る")

	var v0 := ch.volume
	pm.preview_channel_values(ch, {"volume": 0.3})
	pm.preview_channel_values(ch, {"volume": 0.2})
	pm.preview_channel_values(ch, {"volume": 0.1})
	_check(is_equal_approx(ch.volume, 0.1) and not um.has_undo(), "プレビュー中は Undo を積まない")
	pm.update_channel(ch, {"volume": 0.1}, "音量", {"volume": v0})
	_check(um.has_undo() and is_equal_approx(ch.volume, 0.1), "確定で Undo が 1 つ積まれる")
	um.undo()
	_check(is_equal_approx(ch.volume, v0), "Undo でドラッグ前の値に戻る")
	um.redo()
	_check(is_equal_approx(ch.volume, 0.1), "Redo で確定値")

	pm.update_channel(ch, {"volume": ch.volume}, "音量")
	um.undo()
	_check(is_equal_approx(ch.volume, v0), "値が変わらない変更は Undo を積まない")


func _test_solo() -> void:
	print("[solo] ソロとミュートのイベント展開")
	pm.new_project()
	var p: SongProject = pm.project
	var pat: PatternData = pm.current_pattern()
	var kick: ChannelData = p.channels[0]
	var hat: ChannelData = p.channels[3]
	pm.set_channel_solo(hat, true)
	var ev := SequenceCompiler.compile_pattern(p, pat)
	_check(ev.all(func(e: Dictionary) -> bool: return e.channel == hat.id) and ev.size() == pat.notes_for_channel(hat.id).size(), "ソロ中は Hat だけ")
	pm.set_channel_muted(hat, true)
	ev = SequenceCompiler.compile_pattern(p, pat)
	_check(ev.size() == pat.notes_for_channel(hat.id).size(), "ソロはミュートより優先")
	pm.set_channel_solo(hat, false)
	ev = SequenceCompiler.compile_pattern(p, pat)
	_check(not ev.any(func(e: Dictionary) -> bool: return e.channel == hat.id) and ev.any(func(e: Dictionary) -> bool: return e.channel == kick.id), "ソロ解除後はミュートが効く")


func _test_patterns() -> void:
	print("[pattern] 名前・長さ・複製・削除")
	pm.new_project()
	var p: SongProject = pm.project
	var pat: PatternData = pm.current_pattern()
	pm.rename_pattern(pat, "Intro")
	_check(pat.name == "Intro", "名前の変更")
	um.undo()
	_check(pat.name == "Pattern 1", "名前の Undo")

	var last_tick := pat.length_ticks(p) - p.ticks_per_step()
	pm.set_pattern_length(pat, 2)
	_check(pat.length_bars == 2 and pat.length_ticks(p) == p.ticks_per_bar() * 2, "2 小節に")
	var far := NoteData.create(p.channels[0].id, p.ticks_per_bar() + 0, 24)
	var none: Array[NoteData] = []
	var add: Array[NoteData] = [far]
	pm.edit_notes("far", pat, add, none)
	pm.set_pattern_length(pat, 1)
	var ev := SequenceCompiler.compile_pattern(p, pat)
	_check(pat.notes.has(far) and not ev.any(func(e: Dictionary) -> bool: return e.tick >= p.ticks_per_bar()), "短くしてもノートは残り、範囲外は鳴らない")
	_check(last_tick < pat.length_ticks(p), "範囲内のノートは鳴る")

	var copy: PatternData = pm.duplicate_pattern(pat)
	_check(p.patterns.size() == 2 and pm.current_pattern_id == copy.id, "複製して選択")
	_check(copy.notes.size() == pat.notes.size() and copy.notes[0] != pat.notes[0], "ノートは別オブジェクトでコピー")

	p.clips.append(ClipData.create(0, p.ticks_per_bar(), copy.id))
	var clips_before := p.clips.size()
	_check(pm.delete_pattern(copy), "複製したパターンを削除")
	_check(p.find_pattern(copy.id) == null and p.clips.size() == clips_before - 1, "そのパターンのクリップも消える")
	_check(pm.current_pattern_id == pat.id, "選択は残ったパターンへ")
	um.undo()
	_check(p.find_pattern(copy.id) != null and p.clips.size() == clips_before and pm.current_pattern_id == copy.id, "削除の Undo でクリップと選択も戻る")
	um.undo()
	um.undo()
	_check(p.patterns.size() == 1 and not pm.delete_pattern(p.patterns[0]), "最後の 1 つは消せない")


func _test_velocity() -> void:
	print("[velocity] 連続変更は 1 回の Undo")
	pm.new_project()
	var pat: PatternData = pm.current_pattern()
	var n: NoteData = pat.notes[0]
	var v0 := n.velocity
	for i in 4:
		pm.set_note_velocity(n, n.velocity - 0.1)
	_check(is_equal_approx(n.velocity, v0 - 0.4), "4 回下げた")
	pm.set_note_velocity(n, 5.0)
	_check(is_equal_approx(n.velocity, 1.0), "上限は 1.0")
	um.undo()
	_check(is_equal_approx(n.velocity, v0), "1 回の Undo で元に戻る")
