extends SceneTree
## データモデル・保存/読み込み・シーケンス展開・Undo/Redo の検証。
## 実行: Godot --headless --path . -s res://tests/test_project.gd

var _failed := 0


func _initialize() -> void:
	# autoload は _initialize の後に準備されるので、1 フレーム待ってから始める
	_run.call_deferred()


func _run() -> void:
	TestUtil.isolate_settings()
	_test_roundtrip()
	_test_portable_paths()
	_test_compiler()
	_test_undo_and_dirty()
	_test_save_and_open()
	_test_bad_files()
	_test_recent()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


func _test_roundtrip() -> void:
	print("[roundtrip] to_dict → JSON → from_dict で内容が変わらない")
	var p := SongProject.create_default()
	p.bpm = 143.5
	p.beats_per_bar = 3
	p.channels[1].muted = true
	p.channels[2].pan = -0.4
	var a := JSON.stringify(p.to_dict())
	var q := SongProject.from_dict(JSON.parse_string(a))
	var b := JSON.stringify(q.to_dict())
	_check(a == b, "往復後の JSON が一致")
	_check(q.next_id == p.next_id, "next_id が保たれる")


func _test_portable_paths() -> void:
	print("[paths] プロジェクトと同じフォルダ以下は相対パスで保存")
	_check(PathUtil.to_portable("C:/songs/a/kick.wav", "C:/songs/a") == "./kick.wav", "同じフォルダ → ./kick.wav")
	_check(PathUtil.to_portable("C:/other/kick.wav", "C:/songs/a") == "C:/other/kick.wav", "外のフォルダ → 絶対パスのまま")
	_check(PathUtil.to_portable("res://samples/kit_basic/kick.wav", "C:/songs/a") == "res://samples/kit_basic/kick.wav", "res:// はそのまま")
	_check(PathUtil.resolve("./x/kick.wav", "C:/songs/a") == "C:/songs/a/x/kick.wav", "相対パスの解決")


func _test_compiler() -> void:
	print("[compiler] パターン/ソングのイベント展開")
	var p := SongProject.create_default()
	var pat := p.patterns[0]
	var ev := SequenceCompiler.compile_pattern(p, pat)
	_check(ev.size() == pat.notes.size(), "パターン: ノート数 %d = イベント数 %d" % [pat.notes.size(), ev.size()])

	p.clips.append(ClipData.create(0, p.ticks_per_bar() * 2, pat.id))
	var song := SequenceCompiler.compile_song(p)
	_check(song.size() == pat.notes.size() * 2, "ソング: クリップ 2 つ分のイベント")
	var max_tick := 0
	for e in song:
		max_tick = maxi(max_tick, e.tick)
	_check(max_tick >= p.ticks_per_bar() * 2, "2 つ目のクリップは 3 小節目から")
	_check(p.song_length_ticks() == p.ticks_per_bar() * 3, "曲の長さ = 3 小節")

	p.channels[0].muted = true
	var muted := SequenceCompiler.compile_pattern(p, pat)
	_check(muted.size() == pat.notes.size() - pat.notes_for_channel(p.channels[0].id).size(), "ミュートしたチャンネルは出力しない")

	var short := ClipData.create(1, 0, pat.id, p.ticks_per_step() * 4)
	p.clips = [short] as Array[ClipData]
	p.channels[0].muted = false
	var cut := SequenceCompiler.compile_song(p)
	var all_inside := true
	for e in cut:
		all_inside = all_inside and e.tick < p.ticks_per_step() * 4
	_check(all_inside and cut.size() > 0, "クリップ長で切った範囲だけ出力する")


func _test_undo_and_dirty() -> void:
	print("[undo] ノート編集・BPM・ミュートの Undo/Redo と未保存フラグ")
	var pm = root.get_node("ProjectMgr")
	var um = root.get_node("UndoMgr")
	pm.new_project()
	_check(not pm.is_dirty(), "新規直後は未変更")
	var pat: PatternData = pm.current_pattern()
	var before := pat.notes.size()
	var ch: ChannelData = pm.project.channels[2]
	var added: Array[NoteData] = [NoteData.create(ch.id, 0, 24), NoteData.create(ch.id, 48, 24)]
	var none: Array[NoteData] = []
	pm.edit_notes("test add", pat, added, none)
	_check(pat.notes.size() == before + 2 and pm.is_dirty(), "追加で 2 ノート増え、未保存になる")
	um.undo()
	_check(pat.notes.size() == before and not pm.is_dirty(), "Undo で元に戻り、未保存も解除")
	um.redo()
	_check(pat.notes.size() == before + 2, "Redo で再び追加")

	# ドラッグ中に反映 → まとめて登録（execute=false）
	var live: Array[NoteData] = [NoteData.create(ch.id, 96, 24)]
	pm.apply_notes_live(pat, live, none)
	pm.edit_notes("test live", pat, live, none, true)
	_check(pat.notes.size() == before + 3, "ライブ反映したノートは二重に追加されない")
	um.undo()
	_check(pat.notes.size() == before + 2, "ライブ反映分も Undo できる")

	pm.set_bpm(130.0)
	pm.set_bpm(140.0)
	pm.set_bpm(150.0)
	_check(is_equal_approx(pm.project.bpm, 150.0), "BPM 変更")
	um.undo()
	_check(is_equal_approx(pm.project.bpm, 120.0), "連続した BPM 変更は 1 回の Undo で元に戻る")

	pm.set_channel_muted(ch, true)
	_check(ch.muted, "ミュート")
	um.undo()
	_check(not ch.muted, "ミュートの Undo")

	var count: int = pm.project.patterns.size()
	pm.add_pattern()
	_check(pm.project.patterns.size() == count + 1 and pm.current_pattern_id == pm.project.patterns[-1].id, "パターン追加で新しいパターンが選択される")
	um.undo()
	_check(pm.project.patterns.size() == count and pm.current_pattern_id == pm.project.patterns[0].id, "パターン追加の Undo で選択も戻る")


func _test_save_and_open() -> void:
	print("[file] 保存して開き直す")
	var pm = root.get_node("ProjectMgr")
	var dir := ProjectSettings.globalize_path("res://tests/out")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("roundtrip_test.sfxproj")
	pm.new_project()
	pm.set_bpm(133.0)
	var err: Error = pm.save_project(path)
	_check(err == OK, "保存: %s" % error_string(err))
	_check(not pm.is_dirty(), "保存後は未保存フラグが消える")
	_check(pm.project.title == "roundtrip_test", "タイトルがファイル名になる")
	var saved := JSON.stringify(pm.project.to_dict(dir))

	pm.new_project()
	var msg: String = pm.open_project(path)
	_check(msg.is_empty(), "読み込み %s" % msg)
	_check(is_equal_approx(pm.project.bpm, 133.0), "BPM が復元される")
	_check(JSON.stringify(pm.project.to_dict(dir)) == saved, "内容が一致")
	_check(not pm.is_dirty() and pm.file_path == path, "開いた直後は未変更・パスを保持")


func _test_bad_files() -> void:
	print("[file] 壊れたファイル・別形式")
	var dir := ProjectSettings.globalize_path("res://tests/out")
	var broken := dir.path_join("broken.sfxproj")
	var f := FileAccess.open(broken, FileAccess.WRITE)
	f.store_string("{ not json")
	f.close()
	var err := []
	_check(SongProject.load_from_file(broken, err) == null and err.size() == 1, "壊れた JSON はエラー: %s" % str(err))

	var other := dir.path_join("other.sfxproj")
	f = FileAccess.open(other, FileAccess.WRITE)
	f.store_string('{"hello": 1}')
	f.close()
	err = []
	_check(SongProject.load_from_file(other, err) == null and err.size() == 1, "別形式はエラー: %s" % str(err))


func _test_recent() -> void:
	print("[recent] 最近使ったプロジェクト")
	TestUtil.isolate_settings()
	var pm = root.get_node("ProjectMgr")
	var dir := ProjectSettings.globalize_path("res://tests/out/recent")
	DirAccess.make_dir_recursive_absolute(dir)
	_check(AppSettings.recent_projects().is_empty(), "最初は空")
	var paths := []
	for i in 7:
		var p := dir.path_join("song_%d.sfxproj" % i)
		pm.new_project()
		pm.save_project(p)
		paths.append(p)
	var list := AppSettings.recent_projects()
	_check(list.size() == 5, "最大 5 件 (%d)" % list.size())
	_check(list[0] == paths[6] and list[4] == paths[2], "新しい順")
	pm.open_project(paths[3])
	list = AppSettings.recent_projects()
	_check(list[0] == paths[3] and list.size() == 5 and Array(list).count(paths[3]) == 1, "開き直すと先頭に移り、重複しない")
	AppSettings.add_recent_project(paths[3].to_upper())
	_check(AppSettings.recent_projects().size() == 5, "大文字小文字が違うだけのパスは同じファイル扱い")
	AppSettings.remove_recent_project(paths[6])
	_check(not Array(AppSettings.recent_projects()).has(paths[6]), "一覧から外せる")
	AppSettings.use_storage(TestUtil.SETTINGS_PATH) # 読み直し
	_check(AppSettings.recent_projects().size() == 4, "ファイルに保存されていて、読み直しても残る")
	AppSettings.clear_recent_projects()
	_check(AppSettings.recent_projects().is_empty(), "履歴を消去")
