extends SceneTree
## 追加音源: FLAC の読み込み（エンジン）、音源の置き場所の読み替え、zip からの展開・取り消し・失敗・削除、
## 「音源の追加」画面とブラウザの「＋ 音源を追加...」。ダウンロード（ネットワーク）そのものは試さない
## （手元で作った zip を install_from_zips で入れる。中身は GitHub のアーカイブと同じ形）。
## 出力・展開先は tests/out/sound_packs（本物の user://sound_packs は触らない）。
## 実行: Godot --headless --path . -s res://tests/test_sound_packs.gd

const FIXTURE := "res://tests/fixtures/sine_440_660.flac" ## tools/make_test_flac.py が作る。左 440Hz・右 660Hz、振幅 0.5
const OUT := "res://tests/out/sound_packs/"

var _failed := 0
var main: Control
var pm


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
	SoundPacks.remove_tree(OUT)
	DirAccess.make_dir_recursive_absolute(OUT)
	# 本物の音源の置き場所は使わない（開発用の samples も「無い」ことにする）
	SoundPacks.user_root = OUT + "packs/"
	SoundPacks.dev_root = OUT + "no_dev_samples/"

	_test_flac()
	_test_paths()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	await process_frame
	await _test_install()
	await _test_fail_and_cancel()
	await _test_dialog_and_browser()
	_test_uninstall()

	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _test_flac() -> void:
	print("[flac] エンジンで FLAC を読む")
	var eng = ClassDB.instantiate("SfxEngineStream")
	_check(eng.load_sample(1, FIXTURE, 60, true), "FLAC を読み込める")
	var info: Dictionary = eng.get_sample_info(FIXTURE)
	_check(int(info.get("frames", 0)) == 8820 and is_equal_approx(float(info.get("rate", 0.0)), 44100.0) and int(info.get("channels", 0)) == 2,
		"長さ・サンプルレート・チャンネル数 (%s)" % [info])
	# 波形の表示（左右を混ぜた山）がどの区間にもある
	var peaks: PackedFloat32Array = eng.get_waveform(FIXTURE, 0.0, 1.0, 10)
	var ok := peaks.size() > 0
	for v in peaks:
		ok = ok and absf(v) > 0.4 and absf(v) <= 0.5
	_check(ok, "波形の表示ができる %s" % [peaks])
	# 鳴らした音: 左右の振幅が 0.5、0 をまたぐ回数から周波数が左 440Hz・右 660Hz（左右が入れ替わっていない）
	eng.preview_note(1, 60, 1.0, 0)
	var buf: PackedVector2Array = eng.render_offline(4410, 44100.0)
	var pl := 0.0
	var pr := 0.0
	var zl := 0
	var zr := 0
	for i in range(1, buf.size()):
		pl = maxf(pl, absf(buf[i].x))
		pr = maxf(pr, absf(buf[i].y))
		if buf[i - 1].x < 0.0 and buf[i].x >= 0.0:
			zl += 1
		if buf[i - 1].y < 0.0 and buf[i].y >= 0.0:
			zr += 1
	_check(absf(pl - 0.5) < 0.02 and absf(pr - 0.5) < 0.02, "鳴らすと左右とも元の振幅 (L %.3f / R %.3f)" % [pl, pr])
	# 0.1 秒で、負から正へ 440Hz は 44 回、660Hz は 66 回またぐ
	_check(absi(zl - 44) <= 1 and absi(zr - 66) <= 1, "左 440Hz・右 660Hz（負から正へまたぐ回数 L %d / R %d）" % [zl, zr])
	var bad := FileAccess.open(OUT + "broken.flac", FileAccess.WRITE)
	bad.store_buffer("fLaC0000".to_ascii_buffer())
	bad.close()
	_check(not eng.load_sample(2, OUT + "broken.flac", 60, true), "壊れた FLAC は読み込まない")


func _test_paths() -> void:
	print("[paths] 置き場所の読み替え")
	_check(SoundPacks.strip_top("VSCO-2-CE-1.1.0/Brass/a.wav") == "Brass/a.wav" and SoundPacks.strip_top("README") == "", "zip の先頭のフォルダを外す")
	_check(SoundPacks.should_extract("samples/a.flac", ["small"]) and not SoundPacks.should_extract("samples/small/a.flac", ["small"])
		and not SoundPacks.should_extract("samples/", []), "展開しないもの（軽量版・フォルダ）")
	_check(SoundPacks.status("freepats") == "none" and SoundPacks.dir_of("freepats") == "", "入れていなければ none")
	var p := "res://samples/freepats/guitar_clean/x.sfz"
	_check(SoundPacks.resolve(p) == p, "入れていなければ読み替えない")
	_check(SoundPacks.resolve("res://samples/kit_basic/kick.wav") == "res://samples/kit_basic/kick.wav", "同梱サンプルは読み替えない")
	_check(SoundPacks.canonical(SoundPacks.user_root + "vsco2/a.sfz") == "res://samples/vsco2/a.sfz", "実際の場所 → 曲に保存する形")


## GitHub のアーカイブと同じ形の zip（先頭に「リポジトリ名-タグ/」）
func _make_zip(p_path: String, p_top: String, p_files: Dictionary) -> void:
	var z := ZIPPacker.new()
	z.open(p_path)
	for name in p_files:
		z.start_file(p_top + "/" + name)
		z.write_file(p_files[name])
		z.close_file()
	z.close()


func _fake_zips() -> Array:
	var flac := FileAccess.get_file_as_bytes(FIXTURE)
	var guitar_sfz := "<group> ampeg_release=1.1\n<region> lokey=40 hikey=80 pitch_keycenter=60 sample=samples/bridge/C4.flac\n".to_utf8_buffer()
	var small_sfz := "<region> sample=samples/bridge/small/C4.flac\n".to_utf8_buffer()
	_make_zip(OUT + "guitar.zip", "electric-guitar-FSBS-clean-2026-08-07", {
		"EGuitarFSBS-clean bridge 20260807.sfz": guitar_sfz,
		"EGuitarFSBS-clean bridge small 20260807.sfz": small_sfz,
		"samples/bridge/C4.flac": flac,
		"samples/bridge/small/C4.flac": flac,
		"picture.jpg": PackedByteArray([1, 2, 3]),
		"LICENSE.txt": "CC0".to_utf8_buffer(),
	})
	_make_zip(OUT + "bass.zip", "electric-bass-YR-2019-09-30", {
		"FingerBassYR 20190930.sfz": "<region> key=40 sample=samples/finger/E.flac\n".to_utf8_buffer(),
		"PickedBassYR 20190930.sfz": "<region> key=40 sample=samples/pick/E.flac\n".to_utf8_buffer(),
		"samples/finger/E.flac": flac,
		"samples/pick/E.flac": flac,
	})
	return [OUT + "guitar.zip", OUT + "bass.zip"]


func _install(p_installer, p_id: String, p_zips: Array) -> Array:
	var res := []
	var on_done := func(id: String, ok: bool, msg: String) -> void: res.append([id, ok, msg])
	p_installer.finished.connect(on_done)
	var started: bool = p_installer.install_from_zips(p_id, p_zips)
	var t0 := Time.get_ticks_msec()
	while started and res.is_empty() and Time.get_ticks_msec() - t0 < 10000:
		await process_frame
	p_installer.finished.disconnect(on_done)
	return res[0] if not res.is_empty() else [p_id, false, "時間切れ" if started else "始まらない"]


func _test_install() -> void:
	print("[install] zip から入れる")
	var dialog = main.sound_pack_dialog
	var r: Array = await _install(dialog.installer, "freepats", _fake_zips())
	_check(r[1], "入れ終わる (%s)" % r[2])
	_check(SoundPacks.status("freepats") == "installed", "入っている状態になる")
	var dir := SoundPacks.user_dir("freepats")
	_check(FileAccess.file_exists(dir.path_join("guitar_clean/samples/bridge/C4.flac")) and FileAccess.file_exists(dir.path_join("bass/samples/pick/E.flac")),
		"部品ごとのフォルダに、先頭のフォルダを外して展開する")
	_check(not DirAccess.dir_exists_absolute(dir.path_join("guitar_clean/samples/bridge/small")) and not FileAccess.file_exists(dir.path_join("guitar_clean/picture.jpg")),
		"軽量版と画像は展開しない")
	_check(not DirAccess.dir_exists_absolute(SoundPacks.user_root.path_join(".staging/freepats")), "作業用のフォルダは残らない")

	var cat := SfzInstrument.freepats_catalog()
	var names := cat.map(func(e: Array) -> String: return e[0])
	_check(names == ["エレキギター（クリーン）", "エレキベース（指弾き）", "エレキベース（ピック）"], "ブラウザの一覧（軽量版の SFZ は出さない） %s" % [names])
	var guitar: String = cat[0][1] if not cat.is_empty() else ""
	_check(guitar == "res://samples/freepats/guitar_clean/EGuitarFSBS-clean bridge 20260807.sfz", "曲に保存するパスは res://samples/... のまま (%s)" % guitar)
	_check(SoundPacks.resolve(guitar).begins_with(SoundPacks.user_root), "読むときはダウンロードした場所へ読み替える")
	_check(SoundPacks.resolve("res://samples/freepats/bass_pick/PickedBassYR 20190930.sfz") == dir.path_join("bass/PickedBassYR 20190930.sfz"),
		"取り込みスクリプトの音源（bass_pick）で作った曲でも、ダウンロードした音源（bass）で鳴る")
	_check(SoundPacks.resolve("res://samples/freepats/bass/nope.sfz") == "res://samples/freepats/bass/nope.sfz", "無い SFZ は読み替えない")
	var zones: Array = SfzInstrument.load_zones(guitar).zones
	_check(zones.size() == 1 and (zones[0].path as String).ends_with("C4.flac"), "SFZ と FLAC の区画を読める")

	# チャンネルにして鳴らす（書き出し）。音源を入れる前に作った曲でも、入れたら鳴る
	pm.new_project()
	var rack = main.find_children("*", "ChannelRack", true, false)[0]
	rack.add_channel_from_file(guitar)
	var ch: ChannelData = pm.project.channels[-1]
	_check(ch.name == "エレキギター（クリーン）" and ch.sample_path == guitar, "チャンネルの名前とパス (%s)" % ch.name)
	var notes: Array[NoteData] = [NoteData.create(ch.id, 0, pm.project.ppq, 60, 1.0)]
	pm.edit_notes("テスト", pm.current_pattern(), notes, [] as Array[NoteData])
	for c in pm.project.channels:
		if c != ch:
			pm.set_channel_muted(c, true)
	var e := SongRenderer.create_engine(pm.project)
	e.transport_play()
	var out := e.render_offline(SongRenderer.RATE, SongRenderer.RATE)
	var peak := 0.0
	for v in out:
		peak = maxf(peak, absf(v.x))
	_check(peak > 0.05, "ダウンロードした FLAC の音源が書き出しで鳴る (peak %.3f)" % peak)


func _test_fail_and_cancel() -> void:
	print("[fail] 失敗・取り消し")
	var inst = main.sound_pack_dialog.installer
	var broken := OUT + "broken.zip"
	var f := FileAccess.open(broken, FileAccess.WRITE)
	f.store_string("not a zip")
	f.close()
	var r: Array = await _install(inst, "freepats", [broken, broken])
	_check(not r[1] and (r[2] as String).contains("zip"), "壊れた zip は失敗として知らせる (%s)" % r[2])
	_check(SoundPacks.status("freepats") == "installed" and not SfzInstrument.freepats_catalog().is_empty(), "失敗しても、前に入れた音源はそのまま")
	_check(not inst.is_busy() and not DirAccess.dir_exists_absolute(SoundPacks.user_root.path_join(".staging/freepats")), "作りかけは消す")
	_check(not inst.install_from_zips("nope", []), "知らない音源は始めない")
	# 展開の途中で取り消す
	var res := []
	var on_done := func(id: String, ok: bool, msg: String) -> void: res.append([ok, msg])
	inst.finished.connect(on_done)
	inst.install_from_zips("freepats", _fake_zips())
	inst.cancel()
	var t0 := Time.get_ticks_msec()
	while res.is_empty() and Time.get_ticks_msec() - t0 < 10000:
		await process_frame
	inst.finished.disconnect(on_done)
	_check(not res.is_empty() and not res[0][0] and (res[0][1] as String).contains("取り消し"), "展開中に取り消せる %s" % [res])
	_check(SoundPacks.status("freepats") == "installed", "取り消しても、前に入れた音源はそのまま")


func _test_dialog_and_browser() -> void:
	print("[ui] 音源の追加の画面とブラウザ")
	_check(main.sample_browser.is_sample_file("a.FLAC") and main.sample_browser.is_sample_file("b.flac"), "ブラウザは FLAC も一覧に出す")
	var dialog = main.sound_pack_dialog
	main._on_menu(main.MenuId.SOUND_PACKS)
	await process_frame
	_check(dialog.visible, "ツール → 音源の追加 で開く")
	var vsco: Dictionary = dialog._rows["vsco2"]
	var fp: Dictionary = dialog._rows["freepats"]
	_check(vsco.download.visible and not vsco.remove.visible and vsco.status.text.contains("まだ"), "入れていない音源: ダウンロードのボタン")
	_check(not fp.download.visible and fp.remove.visible and fp.status.text.contains("入っています"), "入れた音源: 消すボタン")
	_check(not vsco.progress.visible and not vsco.cancel.visible, "作業中でなければ進み具合・取り消しは出さない")
	# 作業中の見た目（取り消しのボタン・ほかのダウンロードは押せない）
	dialog.installer.pack_id = "vsco2"
	dialog.refresh()
	_check(vsco.cancel.visible and vsco.progress.visible and fp.download.disabled, "作業中: 進み具合と取り消し")
	dialog._on_progress("vsco2", -1.0, "ダウンロード中 (1/1) 12.0MB")
	_check(vsco.progress.indeterminate and vsco.progress_label.text.contains("12.0MB"), "全体の大きさが分からないときは動くバー＋受け取った量")
	dialog._on_progress("vsco2", 0.5, "展開中 50%")
	_check(not vsco.progress.indeterminate and is_equal_approx(vsco.progress.value, 0.5), "割合が分かれば割合で")
	dialog.installer.pack_id = ""
	dialog._on_finished("vsco2", false, "つながりません")
	_check(vsco.progress_label.visible and vsco.progress_label.text.contains("つながりません"), "失敗の理由を出す")
	dialog.hide()

	# ブラウザ: 入れていない音源があると「＋ 音源を追加...」、押すと画面が開く
	var browser = main.sample_browser
	browser.refresh()
	var link: TreeItem = null
	var guitars := []
	var it: TreeItem = browser._tree.get_root()
	while it:
		var meta = it.get_metadata(0)
		if meta is Dictionary and meta.get("action") == "sound_packs":
			link = it
		if meta is String and (meta as String).begins_with(SfzInstrument.FREEPATS_DIR):
			guitars.append(it.get_text(0))
		it = it.get_next_in_tree()
	_check(link != null and link.get_text(0).contains("オーケストラ") and not link.get_text(0).contains("ギター"), "入れていない音源だけを案内する (%s)" % (link.get_text(0) if link else "なし"))
	_check(guitars.size() == 3, "ダウンロードしたギター・ベースがブラウザに出る %s" % [guitars])
	if link:
		browser._tree.set_selected(link, 0)
		browser._on_item_clicked(Vector2.ZERO, MOUSE_BUTTON_LEFT)
		await process_frame
		_check(dialog.visible, "「＋ 音源を追加...」で画面が開く")
		dialog.hide()


func _test_uninstall() -> void:
	print("[uninstall] 消す")
	var changed := [false]
	main.sound_pack_dialog.packs_changed.connect(func() -> void: changed[0] = true)
	main.sound_pack_dialog.remove_pack("freepats")
	_check(SoundPacks.status("freepats") == "none" and not DirAccess.dir_exists_absolute(SoundPacks.user_dir("freepats")), "フォルダごと消える")
	_check(SfzInstrument.freepats_catalog().is_empty() and changed[0], "一覧から消え、ブラウザに知らせる")
	# 消した音源を使う曲を開くと案内が出る
	var names: PackedStringArray = main.missing_packs_for(pm.project)
	_check(names.size() == 1 and names[0] == "ギター・ベース（FreePats）", "入っていない音源を使う曲では、その音源を案内する %s" % [names])
	main._hint_missing_packs()
	_check(main._status.text.contains("音源の追加"), "ステータスに入れ方を出す (%s)" % main._status.text)
	SoundPacks.user_root = "user://sound_packs/"
	SoundPacks.dev_root = SoundPacks.RES_ROOT
