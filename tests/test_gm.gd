extends TestBase
## GM 音源（SoundFont）: エンジンの SF2 / SF3 の読み込みと鳴り方（音程・ループ・エンベロープ・パン・scaleTuning・
## プリセットの値の足し算・exclusiveClass・ドラムのワンショット）、チャンネル（追加・楽器の切り替え・Undo・保存）、
## メニュー・チャンネル設定・ピアノロールのドラム名・音源の追加（1 つのファイルの部品）・書き出し。
## SoundFont はテストの中で作る（tests/helpers/sf2_builder.gd）。本物の MuseScore General は使わない。
## 出力・音源の置き場所は tests/out/gm（本物の user://sound_packs は触らない）。
## 実行: Godot --headless --path . -s res://tests/test_gm.gd

const Sf2 := preload("res://tests/helpers/sf2_builder.gd")
const RATE := 44100
const PPQ := 96
const OUT := "res://tests/out/gm/"

var font_sf2 := ""
var font_sf3 := ""
var pm
var um


func _run() -> void:
	TestUtil.isolate_settings()
	SoundPacks.remove_tree(OUT)
	DirAccess.make_dir_recursive_absolute(OUT)
	SoundPacks.user_root = OUT + "packs/"
	SoundPacks.dev_root = OUT + "no_dev_samples/"
	var bytes2 := Sf2.build(_samples(), _presets(), false)
	var bytes3 := Sf2.build(_samples(), _presets(), true)
	font_sf2 = ProjectSettings.globalize_path(OUT + "test.sf2")
	font_sf3 = ProjectSettings.globalize_path(OUT + "test.sf3")
	Sf2.save(font_sf2, bytes2)
	Sf2.save(font_sf3, bytes3)
	_check(bytes3.size() < bytes2.size(), "SF3 は録音が圧縮されて小さい (%d < %d)" % [bytes3.size(), bytes2.size()])

	for path in [font_sf2, font_sf3]:
		print("== ", path.get_file())
		_test_presets(path)
		_test_pitch(path)
		_test_loop(path)
		_test_envelope(path)
		_test_pan_and_scale(path)
		_test_preset_gens(path)
		_test_drums(path)
	_test_bad_file()

	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	_test_catalog_without_pack()
	await _test_install()
	_test_channel()
	_test_save_load()
	await _test_ui()
	_test_midi()
	_test_export()


# ---- テスト用の SoundFont ----

func _samples() -> Array:
	return [
		# 441Hz は 100 フレームで 1 周するので、ループの継ぎ目がきれいにつながる
		{"name": "sine", "data": Sf2.sine(441.0, 1.0), "root": 69, "loop_start": 22050, "loop_end": 32050},
		{"name": "short", "data": Sf2.sine(441.0, 0.1), "root": 69, "loop_start": 0, "loop_end": 4400},
		{"name": "hit", "data": Sf2.sine(882.0, 0.3), "root": 60},
	]


func _presets() -> Array:
	var rel := {Sf2.G_RELEASE: Sf2.tc(0.05)}
	return [
		{"name": "Sine", "bank": 0, "program": 0, "zones": [{"sample": 0, "gens": rel}]},
		{"name": "Loop", "bank": 0, "program": 1, "zones": [{"sample": 1, "gens": {Sf2.G_MODES: 1, Sf2.G_RELEASE: Sf2.tc(0.1)}}]},
		# アタック 0.2 秒、ディケイ 0.5 秒（100 dB 下がるまで）、サステイン -20 dB
		{"name": "Env", "bank": 0, "program": 2, "zones": [{"sample": 0, "gens": {Sf2.G_ATTACK: Sf2.tc(0.2), Sf2.G_DECAY: Sf2.tc(0.5), Sf2.G_SUSTAIN: 200, Sf2.G_RELEASE: Sf2.tc(0.05)}}]},
		{"name": "Left", "bank": 0, "program": 3, "zones": [{"sample": 0, "gens": {Sf2.G_PAN: -500}}]},
		{"name": "Flat", "bank": 0, "program": 4, "zones": [{"sample": 0, "gens": {Sf2.G_SCALE: 0}}]},
		# プリセットの値は楽器の値に足す（音量 -100cB → 0.4 倍して 4dB 下げる、1 オクターブ上）
		{"name": "Shifted", "bank": 0, "program": 5, "gens": {Sf2.G_ATTENUATION: 100, Sf2.G_COARSE: 12}, "zones": [{"sample": 0, "gens": rel}]},
		{"name": "Kit", "bank": 128, "program": 0, "zones": [
			{"sample": 2, "lokey": 42, "hikey": 42, "gens": {Sf2.G_EXCLUSIVE: 1, Sf2.G_ROOT: 42}},
			{"sample": 0, "lokey": 46, "hikey": 46, "gens": {Sf2.G_EXCLUSIVE: 1}},
			{"sample": 2, "lokey": 36, "hikey": 36, "gens": {Sf2.G_ROOT: 36}},
		]},
	]


# ---- エンジン ----

func _engine(p_path: String, p_bank: int, p_program: int) -> SfxEngineStream:
	var e := SfxEngineStream.new()
	e.set_tempo(120.0)
	e.set_ppq(PPQ)
	var n := e.load_soundfont(1, p_path, p_bank, p_program)
	if n <= 0:
		_check(false, "読み込めない %d:%d" % [p_bank, p_program])
	return e


func _test_presets(p_path: String) -> void:
	var ps: Array = SfxEngineStream.soundfont_presets(p_path)
	_check(ps.size() == 7, "プリセットが 7 つ (%d)" % ps.size())
	_check(ps.size() == 7 and ps[0].name == "Sine" and ps[6].bank == 128 and ps[6].name == "Kit", "bank・program の順で、名前が読める")
	var e := SfxEngineStream.new()
	_check(e.load_soundfont(1, p_path, 0, 99) == 0, "無いプリセットは 0 区画")
	_check(e.load_soundfont(1, p_path, 128, 0) == 3, "ドラムセットは鍵盤ごとの 3 区画")


func _test_pitch(p_path: String) -> void:
	var e := _engine(p_path, 0, 0)
	e.preview_note(1, 69, 1.0, PPQ / 2)
	var a := e.render_offline(RATE / 4, RATE)
	e.render_offline(RATE, RATE)
	e.preview_note(1, 81, 1.0, PPQ / 2)
	var b := e.render_offline(RATE / 4, RATE)
	_check(absf(_freq(a, 0, a.size()) - 441.0) < 4.0, "元の鍵盤で元の高さ (%.1f Hz)" % _freq(a, 0, a.size()))
	_check(absf(_freq(b, 0, b.size()) - 882.0) < 8.0, "1 オクターブ上で倍の高さ (%.1f Hz)" % _freq(b, 0, b.size()))
	_check(absf(_peak(a, 0, a.size()) - 0.5) < 0.05, "音量は録音のまま (%.3f)" % _peak(a, 0, a.size()))


func _test_loop(p_path: String) -> void:
	# ループする 0.1 秒の録音を 1 秒押さえる → 押さえている間は鳴り続け、離すとリリース（0.1 秒）で消える
	var e := _engine(p_path, 0, 1)
	e.preview_note(1, 69, 1.0, PPQ * 2)
	var out := e.render_offline(RATE * 3 / 2, RATE)
	_check(_peak(out, int(RATE * 0.8), int(RATE * 0.95)) > 0.4, "ループで押さえている間は鳴る (%.3f)" % _peak(out, int(RATE * 0.8), int(RATE * 0.95)))
	_check(absf(_freq(out, int(RATE * 0.5), int(RATE * 0.9)) - 441.0) < 4.0, "ループしても高さが変わらない")
	_check(_peak(out, int(RATE * 1.15), out.size()) < 0.001, "離すとリリースで消える (%.4f)" % _peak(out, int(RATE * 1.15), out.size()))
	_check(_max_jump(out, int(RATE * 0.2), int(RATE * 0.9)) < 0.05, "ループの継ぎ目でプツッとしない (%.3f)" % _max_jump(out, int(RATE * 0.2), int(RATE * 0.9)))
	# ループしない録音は、押さえていても録音の終わりで止まる
	e = _engine(p_path, 0, 0)
	e.preview_note(1, 69, 1.0, PPQ * 4)
	out = e.render_offline(RATE * 3 / 2, RATE)
	_check(_peak(out, int(RATE * 1.05), out.size()) < 0.001, "ループしない録音は終わりで止まる")
	# 長さ 0（試聴）のループする音も 0.3 秒で離す（鳴りっぱなしにならない）
	e = _engine(p_path, 0, 1)
	e.preview_note(1, 69, 1.0, 0)
	out = e.render_offline(RATE, RATE)
	_check(_peak(out, int(RATE * 0.2), int(RATE * 0.28)) > 0.4 and _peak(out, int(RATE * 0.5), out.size()) < 0.001, "長さ 0 の試聴は 0.3 秒で離す")


func _test_envelope(p_path: String) -> void:
	var e := _engine(p_path, 0, 2)
	e.preview_note(1, 69, 1.0, PPQ) # 0.5 秒
	var out := e.render_offline(RATE, RATE)
	var early := _peak(out, int(RATE * 0.04), int(RATE * 0.06))
	var top := _peak(out, int(RATE * 0.19), int(RATE * 0.21))
	var sus := _peak(out, int(RATE * 0.4), int(RATE * 0.48))
	var after := _peak(out, int(RATE * 0.7), out.size())
	_check(early > 0.08 and early < 0.2, "アタックで立ち上がる途中 (%.3f)" % early)
	_check(top > 0.42, "アタックの終わりで最大 (%.3f)" % top)
	_check(absf(sus - 0.05) < 0.015, "ディケイの後はサステイン -20 dB (%.3f)" % sus)
	_check(after < 0.0005, "離すとリリースで消える (%.5f)" % after)


func _test_pan_and_scale(p_path: String) -> void:
	var e := _engine(p_path, 0, 3)
	e.preview_note(1, 69, 1.0, PPQ / 2)
	var out := e.render_offline(RATE / 4, RATE)
	var l := 0.0
	var r := 0.0
	for f in out:
		l = maxf(l, absf(f.x))
		r = maxf(r, absf(f.y))
	_check(l > 0.4 and r < 0.001, "パン -500 は左だけ (L %.3f R %.3f)" % [l, r])
	e = _engine(p_path, 0, 4)
	e.preview_note(1, 60, 1.0, PPQ / 2)
	var a := e.render_offline(RATE / 4, RATE)
	e.render_offline(RATE, RATE)
	e.preview_note(1, 72, 1.0, PPQ / 2)
	var b := e.render_offline(RATE / 4, RATE)
	_check(absf(_freq(a, 0, a.size()) - 441.0) < 4.0 and absf(_freq(b, 0, b.size()) - 441.0) < 4.0, "scaleTuning 0 はどの鍵盤も同じ高さ")


func _test_preset_gens(p_path: String) -> void:
	var e := _engine(p_path, 0, 5)
	e.preview_note(1, 69, 1.0, PPQ / 2)
	var out := e.render_offline(RATE / 4, RATE)
	var want := 0.5 * pow(10.0, -40.0 / 200.0)
	_check(absf(_freq(out, 0, out.size()) - 882.0) < 8.0, "プリセットの coarseTune を足す (%.1f Hz)" % _freq(out, 0, out.size()))
	_check(absf(_peak(out, 0, out.size()) - want) < 0.03, "プリセットの音量を足す (%.3f ≒ %.3f)" % [_peak(out, 0, out.size()), want])


func _test_drums(p_path: String) -> void:
	# ドラムセット（bank 128）はループしない音をワンショットにする: 短いノートでも最後まで鳴る
	var e := _engine(p_path, 128, 0)
	e.preview_note(1, 36, 1.0, 4)
	var out := e.render_offline(RATE / 2, RATE)
	_check(_peak(out, int(RATE * 0.2), int(RATE * 0.28)) > 0.4, "短いノートでも最後まで鳴る（ワンショット）")
	_check(absf(_freq(out, 0, int(RATE * 0.25)) - 882.0) < 8.0, "overridingRootKey で元の高さ (%.1f Hz)" % _freq(out, 0, int(RATE * 0.25)))
	# オープンハイハット（46）をクローズド（42）で止める（同じ exclusiveClass）。36 は止めない
	e = _engine(p_path, 128, 0)
	e.preview_note(1, 46, 1.0, PPQ * 4)
	e.render_offline(RATE / 10, RATE)
	e.preview_note(1, 42, 1.0, PPQ)
	out = e.render_offline(RATE, RATE)
	_check(_peak(out, int(RATE * 0.35), out.size()) < 0.001, "同じ組の音で前の音が止まる (%.4f)" % _peak(out, int(RATE * 0.35), out.size()))
	e = _engine(p_path, 128, 0)
	e.preview_note(1, 46, 1.0, PPQ * 4)
	e.render_offline(RATE / 10, RATE)
	e.preview_note(1, 36, 1.0, PPQ)
	out = e.render_offline(RATE, RATE)
	_check(_peak(out, int(RATE * 0.5), int(RATE * 0.8)) > 0.4, "別の組の音では止まらない")


func _test_bad_file() -> void:
	var bad := OUT + "bad.sf2"
	var f := FileAccess.open(bad, FileAccess.WRITE)
	f.store_string("RIFF....not a soundfont")
	f.close()
	_check(SfxEngineStream.soundfont_presets(bad).is_empty(), "壊れたファイルはプリセットなし")
	_check(SfxEngineStream.new().load_soundfont(1, bad, 0, 0) == 0, "壊れたファイルは読み込まない")


# ---- アプリ ----

func _test_catalog_without_pack() -> void:
	print("[catalog] 音源を入れていないとき")
	_check(not GmCatalog.is_available() and GmCatalog.presets().is_empty(), "入れていなければ使えない")
	var m := PopupMenu.new()
	GmMenu.fill(m, func(_b: int, _p: int) -> void: pass, func() -> void: pass, [])
	_check(m.item_count == 1 and m.get_item_id(0) == GmMenu.ID_INSTALL, "メニューは「GM 音源を入れる」だけ")
	m.free()
	_check(GmCatalog.NAMES.size() == 128 and GmCatalog.FAMILIES.size() == 16, "GM の 128 種類・16 の種類")
	_check(GmMenu.decode(GmMenu.id_of(0, 33)) == [0, 33] and GmMenu.decode(GmMenu.id_of(128, 25)) == [128, 25] and GmMenu.decode(5).is_empty(), "メニューの id の行き来")


func _test_install() -> void:
	print("[install] 1 つのファイルの部品（zip ではない）を入れる")
	var inst := SoundPackInstaller.new()
	root.add_child(inst)
	var done := {"ok": false, "called": false}
	inst.finished.connect(func(_id: String, ok: bool, _m: String) -> void:
		done.ok = ok
		done.called = true)
	_check(inst.install_from_zips(GmCatalog.PACK_ID, [font_sf3]), "入れ始める")
	await _wait_until(func() -> bool: return done.called)
	_check(done.ok, "入れられた")
	_check(FileAccess.file_exists(SoundPacks.user_dir(GmCatalog.PACK_ID).path_join(GmCatalog.FILE_NAME)), "そのままの名前で置かれる")
	_check(FileAccess.file_exists(font_sf3), "手元のファイルは消さない（写す）")
	_check(GmCatalog.is_available() and GmCatalog.presets().size() == 7, "入れると使える")
	_check(GmCatalog.drum_kits() == [[0, "スタンダード"]], "ドラムセットの一覧 %s" % [GmCatalog.drum_kits()])
	inst.queue_free()


func _test_channel() -> void:
	print("[channel] GM のチャンネル")
	var n0: int = pm.project.channels.size()
	var ch: ChannelData = pm.add_gm_channel(0, 1)
	_check(pm.project.channels.size() == n0 + 1 and ch.is_soundfont() and ch.sf_program == 1 and ch.name == GmCatalog.program_name(1), "追加できる (%s)" % ch.name)
	_check(not ch.has_sample_file() and not ch.is_gm_drums(), "サンプルの編集の対象ではない")
	var e := SfxEngineStream.new()
	_check(ChannelLoader.load(e, ch), "エンジンに読み込める")
	pm.set_gm_preset(ch, 128, 0)
	_check(ch.is_gm_drums() and ch.one_shot and ch.name == "ドラム: スタンダード", "楽器を変えると名前も変わる (%s)" % ch.name)
	um.undo()
	_check(ch.sf_bank == 0 and ch.sf_program == 1 and ch.name == GmCatalog.program_name(1), "Undo で戻る")
	pm.update_channel(ch, {"name": "My Bass"})
	pm.set_gm_preset(ch, 0, 2)
	_check(ch.name == "My Bass" and ch.sf_program == 2, "付けた名前は変えない")
	um.undo()
	um.undo()
	um.undo()
	_check(pm.project.channels.size() == n0, "追加も Undo で戻る")
	um.redo()
	_check(pm.project.channels.size() == n0 + 1, "Redo")


func _test_save_load() -> void:
	print("[save] 保存と読み込み")
	var ch: ChannelData = pm.add_gm_channel(128, 0)
	var d := ch.to_dict(ProjectSettings.globalize_path(OUT))
	_check(d.sample == GmCatalog.PATH and d.soundfont == {"bank": 128, "program": 0}, "res://samples/... と bank・program で保存 %s" % [d.soundfont])
	var back := ChannelData.from_dict(d, ProjectSettings.globalize_path(OUT))
	_check(back.is_gm_drums() and back.sf_program == 0, "読み込める")
	var plain := ChannelData.new()
	plain.sample_path = "res://samples/kit/kick.wav"
	_check(plain.to_dict("").soundfont == {}, "GM でないチャンネルには書かない")
	_check(Array(load("res://app/scenes/main/main.gd").missing_packs_for(pm.project)).is_empty(), "入れてあれば「音源が無い」と言わない")


func _test_ui() -> void:
	print("[ui] メニュー・チャンネル設定・ピアノロール")
	var m := PopupMenu.new()
	root.add_child(m)
	var picked := []
	GmMenu.fill(m, func(b: int, p: int) -> void: picked.append([b, p]), func() -> void: pass, [0, 1])
	# 16 の種類＋区切り＋ドラムセット
	_check(m.item_count == 18, "種類 16＋ドラムセット (%d)" % m.item_count)
	var piano: PopupMenu = m.get_item_submenu_node(0)
	_check(piano != null and piano.item_count == 6 and piano.is_item_checked(1), "SoundFont にある楽器だけ・今の楽器に印 (%d)" % (piano.item_count if piano else -1))
	piano.id_pressed.emit(GmMenu.id_of(0, 5))
	_check(picked == [[0, 5]], "選ぶと bank・program が届く")
	m.queue_free()

	var ch: ChannelData = pm.add_gm_channel(0, 0)
	var dlg = load("res://app/ui/channel_rack/channel_settings_dialog.gd").new()
	root.add_child(dlg)
	dlg.open(ch)
	await process_frame
	_check(dlg._gm_rows[1].visible and not dlg._sample_rows[1].visible, "GM のときは楽器の行を出し、サンプルの行を隠す")
	_check(dlg._gm_program.get_selected_id() == 0, "今の楽器を選んでいる")
	dlg._gm_family.select(GmCatalog.FAMILIES.size())
	dlg._gm_family.item_selected.emit(GmCatalog.FAMILIES.size())
	dlg._apply()
	_check(ch.is_gm_drums() and ch.name == "ドラム: スタンダード", "ドラムセットに変えられる (%s)" % ch.name)
	um.undo()
	_check(ch.sf_bank == 0 and ch.name == GmCatalog.program_name(0), "Undo")
	dlg.queue_free()
	_check(GmCatalog.drum_note_name(38) == "スネア" and GmCatalog.drum_note_name(20) == "", "ドラムの鍵盤の名前")

	# メニューの試聴: 別のスレッドで先読みしてから鳴らす。待っている間に移ったら最後のものだけ鳴らす
	var ae = root.get_node("AudioEngine")
	_check(SfxEngineStream.prepare_soundfont(SoundPacks.resolve(GmCatalog.PATH), 0, 2) == 1, "先読みできる")
	ae.preview_gm_soon(0, 0)
	ae.preview_gm_soon(0, 1)
	var done: bool = await _wait_until(func() -> bool: return ae._gm_want.is_empty() and ae._gm_thread == null, 5.0)
	_check(done, "試聴の先読みが終わる")
	_check(ae.stream.load_soundfont(ae.PREVIEW_GM_ID, SoundPacks.resolve(GmCatalog.PATH), 0, 1) == 1, "試聴の楽器が読み込める")
	ae.preview_gm_soon(0, 2)
	ae.cancel_gm_preview()
	await _wait_until(func() -> bool: return ae._gm_thread == null, 1.0)
	_check(ae._gm_want.is_empty(), "メニューを閉じたら鳴らさない")


func _test_midi() -> void:
	print("[midi] MIDI の楽器で鳴らす")
	var m := MidiFile.new()
	m.division = 96
	m.parts = [
		{"name": "Bass", "channel": 0, "program": 33, "notes": [{"tick": 0, "length": 96, "key": 40, "velocity": 0.8}]},
		{"name": "Drums", "channel": 9, "program": 25, "notes": [{"tick": 0, "length": 24, "key": 36, "velocity": 1.0}]},
	]
	var plan := MidiImporter.build(pm.project, m, {"name": "gm", "gm": true})
	var chs: Array = plan.channels
	_check(chs.size() == 2 and chs[0].is_soundfont() and chs[0].sf_bank == 0 and chs[0].sf_program == 33, "プログラム番号の楽器になる")
	_check(chs.size() == 2 and chs[1].is_gm_drums() and chs[1].sf_program == 0, "10 ch はドラムセット（SoundFont に無いセットはスタンダード）")
	plan = MidiImporter.build(pm.project, m, {"name": "synth"})
	_check(plan.channels[0].is_synth(), "選ばなければ今までどおりシンセ")
	var dlg = load("res://app/ui/midi/midi_import_dialog.gd").new()
	root.add_child(dlg)
	dlg.midi = m
	dlg.midi_name = "gm"
	dlg._target.select(dlg._target.get_item_index(dlg.TARGET_GM))
	dlg._refresh()
	_check(dlg.options().gm and dlg._parts.text.contains("GM「エレキベース（指弾き）」"), "ダイアログで選べて、行き先の楽器が出る")
	dlg.queue_free()


func _test_export() -> void:
	print("[export] 書き出しで GM の音が鳴る")
	var p := SongProject.new()
	var ch := ChannelData.new()
	ch.id = 1
	var v := GmCatalog.channel_values(0, 0)
	for k in v:
		ch.set(k, v[k])
	ch.volume = 1.0
	p.channels.append(ch)
	var pat := PatternData.new()
	pat.id = 2
	pat.notes.append(NoteData.create(1, 0, p.ppq, 69, 1.0))
	p.patterns.append(pat)
	p.clips.append(ClipData.create(0, 0, pat.id))
	var r := SongRenderer.new(p)
	while not r.step():
		pass
	_check(r.engine.peak(r.frames, 0, 4000) > 0.1, "書き出しの音 (peak %.3f)" % r.engine.peak(r.frames, 0, 4000))


# ---- 計算 ----

func _peak(p_buf: PackedVector2Array, p_from: int, p_to: int) -> float:
	var m := 0.0
	for i in range(maxi(p_from, 0), mini(p_to, p_buf.size())):
		m = maxf(m, absf(p_buf[i].x) + 0.0)
		m = maxf(m, absf(p_buf[i].y))
	return m


## 0 をまたぐ回数から求めた周波数
func _freq(p_buf: PackedVector2Array, p_from: int, p_to: int) -> float:
	var first := -1
	var last := -1
	var count := 0
	var ch := 0 if _peak_ch(p_buf, 0) > 0.0 else 1
	for i in range(maxi(p_from, 1), mini(p_to, p_buf.size())):
		var a: float = p_buf[i - 1][ch]
		var b: float = p_buf[i][ch]
		if a < 0.0 and b >= 0.0:
			if first < 0:
				first = i
			last = i
			count += 1
	if count < 2:
		return 0.0
	return float(count - 1) * RATE / float(last - first)


func _peak_ch(p_buf: PackedVector2Array, p_ch: int) -> float:
	var m := 0.0
	for f in p_buf:
		m = maxf(m, absf(f[p_ch]))
	return m


## 隣り合うフレームの差の最大（継ぎ目のプツッという音を見つける）
func _max_jump(p_buf: PackedVector2Array, p_from: int, p_to: int) -> float:
	var m := 0.0
	for i in range(maxi(p_from, 1), mini(p_to, p_buf.size())):
		m = maxf(m, absf(p_buf[i].x - p_buf[i - 1].x))
	return m
