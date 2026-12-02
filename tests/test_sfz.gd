extends SceneTree
## SFZ（マルチサンプル楽器）: 解析（見出しの上書き・同じ行の opcode・音名・キースイッチ・リリーストリガー）、
## 同梱オーケストラ（VSCO 2 CE）とギター・ベース（FreePats。どちらも無い環境では飛ばす）の一覧・表示名、ブラウザからのチャンネル追加・再生・書き出し。
## 実行: Godot --headless --path . -s res://tests/test_sfz.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

var _failed := 0
var pm
var um
var engine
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
	_test_parser()
	_test_vsco_catalog()
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	engine = root.get_node("AudioEngine")
	await process_frame
	await _test_channel_and_playback()
	await _test_freepats()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


func _test_parser() -> void:
	print("[parser] SFZ の解析")
	var dir := ProjectSettings.globalize_path("res://tests/out/sfz")
	DirAccess.make_dir_recursive_absolute(dir.path_join("smp"))
	for n in ["a 1.wav", "b.wav", "c.wav", "rel.wav", "ks1.wav", "ks2.wav"]:
		var f := FileAccess.open(dir.path_join("smp").path_join(n), FileAccess.WRITE)
		f.store_string("x")
		f.close()
	var text := """<control> default_path=smp\\
<global> ampeg_release=0.8 volume=-3
// コメント
<group> lovel=0 hivel=63 seq_length=2
<region> sample=a 1.wav lokey=c3 hikey=e3 pitch_keycenter=d3 seq_position=1
<region> sample=b.wav key=70 volume=6 lorand=0.0 hirand=0.5 seq_position=2
<group> lovel=64 hivel=127 ampeg_release=0.2
<region>
sample=c.wav
lokey=0
hikey=127
pitch_keycenter=60
tune=-20
<region> sample=rel.wav trigger=release
<group> sw_default=36
<region> sample=ks1.wav sw_last=36
<region> sample=ks2.wav sw_last=37
<region> sample=missing.wav
"""
	var r := SfzInstrument.parse_text(text, dir)
	var z: Array = r.zones
	_check(z.size() == 4 and r.missing == 1, "区画 4 つ（リリーストリガー・既定でないキースイッチを除き、無いファイルを数える） (%d / missing %d)" % [z.size(), r.missing])
	if z.size() < 4:
		return
	_check(z[0].path.ends_with("smp/a 1.wav") and z[0].lokey == 48 and z[0].hikey == 52 and z[0].keycenter == 50, "空白を含む名前・default_path（\\）・音名 (c3 = 48)")
	_check(z[0].lovel == 0 and z[0].hivel == 63 and z[0].seq_length == 2 and z[0].seq_position == 1, "<group> の値を引き継ぐ")
	_check(z[0].volume == -3.0 and z[0].release == 0.8, "<global> の値を引き継ぐ")
	_check(z[1].volume == 6.0 and z[1].lokey == 70 and z[1].hikey == 70 and z[1].keycenter == 70 and z[1].hirand == 0.5, "key= と同じ行の lorand / hirand、region が上書き")
	_check(z[2].lovel == 64 and z[2].release == 0.2 and z[2].tune == -20.0 and z[2].seq_length == 1, "次の <group> では前の group の値を使わない")
	_check(z[3].path.ends_with("ks1.wav"), "キースイッチは既定（sw_default）の奏法だけ")
	var none := SfzInstrument.parse_text("<region> sample=nope.wav", dir)
	_check(none.zones.is_empty() and none.error.contains("見つかりません"), "サンプルが無いときの説明")
	_check(SfzInstrument._key("c#4", 0) == 61 and SfzInstrument._key("db4", 0) == 61 and SfzInstrument._key("a-1", 0) == 9, "音名（# / b / マイナスのオクターブ）")


func _has_vsco() -> bool:
	return DirAccess.dir_exists_absolute(SfzInstrument.VSCO_DIR) and not SfzInstrument.vsco_catalog().is_empty()


func _test_vsco_catalog() -> void:
	print("[vsco] 同梱オーケストラの一覧と表示名")
	_check(SfzInstrument.vsco_display_name("TrumpetSus.sfz") == "トランペット: ロングトーン", "表示名: トランペット")
	_check(SfzInstrument.vsco_display_name("SViolinVib-Quiet.sfz") == "バイオリン（ソロ）: ビブラート・弱奏", "表示名: バイオリン")
	_check(SfzInstrument.vsco_display_name("VSUpright1.sfz") == "アップライトピアノ 2", "表示名: ピアノ 2")
	if not _has_vsco():
		print("  （samples/vsco2 が無いので一覧の確認は飛ばします。tools/fetch_vsco2.sh で取得できます）")
		return
	var cat := SfzInstrument.vsco_catalog()
	var fams := cat.map(func(f: Array) -> String: return f[0])
	_check(fams == ["弦楽器", "金管楽器", "木管楽器", "鍵盤", "打楽器"], "系統ごとに並ぶ %s" % [fams])
	var count := 0
	var bad := []
	for o in SfzInstrument.vsco_flat():
		count += 1
		if o.path.get_basename().ends_with("-KS"):
			bad.append(o.path)
		var r := SfzInstrument.load_zones(o.path)
		if r.zones.is_empty() or r.missing > 0:
			bad.append(o.path)
	var brass: Array = cat[1][1]
	_check(brass[0][0] == "トランペット" and brass[0][1].any(func(a: Array) -> bool: return a[0] == "ロングトーン"), "系統 → 楽器 → 奏法の 3 段 (%s)" % brass[0][0])
	_check(count >= 60 and bad.is_empty(), "全部の楽器（%d 個）が読める（キースイッチ版は除く） %s" % [count, bad])


func _test_channel_and_playback() -> void:
	print("[channel] ブラウザからオーケストラのチャンネルを作って鳴らす")
	var browser = main.find_children("*", "SampleBrowser", true, false)[0]
	if not _has_vsco():
		print("  （samples/vsco2 が無いので飛ばします）")
		return
	# ブラウザに見出しと楽器が出る
	var found := []
	var it: TreeItem = browser._tree.get_root()
	while it:
		if it.get_text(0) == "オーケストラ（VSCO 2）" or it.get_text(0) == "トランペット":
			found.append(it.get_text(0))
		if it.get_metadata(0) is String and (it.get_metadata(0) as String).ends_with("TrumpetSus.sfz") and it.get_text(0) == "ロングトーン":
			found.append("ロングトーン")
		if it.get_metadata(0) is String and (it.get_metadata(0) as String).begins_with(SfzInstrument.VSCO_DIR + "/Brass"):
			found.append("RAW")
		if it != browser._tree.get_root() and it.get_text(0).strip_edges().is_empty():
			found.append("EMPTY:" + str(it.get_metadata(0)))
		if it.get_metadata(0) is String and (it.get_metadata(0) as String).ends_with("/Timpani.sfz"):
			found.append("ティンパニ=" + it.get_text(0))
		it = it.get_next_in_tree()
	_check(found.has("オーケストラ（VSCO 2）") and found.has("トランペット") and found.has("ロングトーン") and not found.has("RAW") and not found.any(func(x: String) -> bool: return x.begins_with("EMPTY")) and found.has("ティンパニ=通常"), "ブラウザ: 見出し → 楽器 → 奏法（元の WAV は出さない） %s" % [found])

	var path := SfzInstrument.VSCO_DIR.path_join("TrumpetSus.sfz")
	var rack = main.find_children("*", "ChannelRack", true, false)[0]
	var n_ch: int = pm.project.channels.size()
	rack.add_channel_from_file(path)
	_check(pm.project.channels.size() == n_ch + 1, "チャンネルラックに追加")
	var ch: ChannelData = pm.project.channels[n_ch]
	_check(ch.name == "トランペット: ロングトーン" and ch.sample_path == path, "名前は日本語の楽器名 (%s)" % ch.name)

	# 試聴（ブラウザのクリックと同じ）で声が出る
	engine.preview_file(path)
	var seen := false
	var t := 0.0
	while not seen and t < 2.0:
		await create_timer(0.02).timeout
		t += 0.02
		seen = engine.stream.get_active_voice_count() > 0
	_check(seen, "ブラウザの試聴で鳴る")

	# 書き出し（オフライン描画）で、低い音と高い音で別の録音が鳴る
	var pat: PatternData = pm.current_pattern()
	var notes: Array[NoteData] = [NoteData.create(ch.id, 0, pm.project.ppq, 58, 0.9), NoteData.create(ch.id, pm.project.ppq * 2, pm.project.ppq, 82, 0.9)]
	pm.edit_notes("テスト", pat, notes, [] as Array[NoteData])
	for c in pm.project.channels:
		if c != ch:
			pm.set_channel_muted(c, true)
	var e := SongRenderer.create_engine(pm.project)
	e.transport_play()
	var out := e.render_offline(SongRenderer.RATE * 2, SongRenderer.RATE)
	var rms := func(from: int, to: int) -> float:
		var s := 0.0
		for k in range(from, to):
			s += out[k].x * out[k].x
		return sqrt(s / (to - from))
	var beat := int(SongRenderer.RATE * 60.0 / pm.project.bpm)
	_check(rms.call(2000, beat - 2000) > 0.01 and rms.call(beat * 2 + 2000, beat * 3 - 2000) > 0.01, "書き出しでトランペットが鳴る (%.3f / %.3f)" % [rms.call(2000, beat - 2000), rms.call(beat * 2 + 2000, beat * 3 - 2000)])

	# 保存して開き直しても SFZ のチャンネル
	var save := ProjectSettings.globalize_path("res://tests/out/sfz/song.sfxproj")
	pm.save_project(save)
	pm.new_project()
	_check(pm.open_project(save).is_empty(), "開き直せる")
	var again: ChannelData = pm.project.channels.filter(func(c: ChannelData) -> bool: return SfzInstrument.is_sfz(c.sample_path))[0]
	_check(again.sample_path == path, "SFZ のパスが保存される (%s)" % again.sample_path)

	# MCP の get_catalog に生楽器が出る
	var tools = root.get_node("McpServer").tools
	var cat: Dictionary = await tools.call_tool("get_catalog", {})
	_check((cat.orchestra as Array).any(func(o: Dictionary) -> bool: return o.name == "トランペット: ロングトーン" and o.path == path), "MCP の get_catalog に orchestra")
	_check(not (cat.samples as Array).any(func(s: String) -> bool: return s.begins_with(SfzInstrument.VSCO_DIR)), "samples には元の WAV を出さない")


func _test_freepats() -> void:
	print("[freepats] ギター・ベース（FreePats）")
	_check(SfzInstrument.freepats_display_name(SfzInstrument.FREEPATS_DIR + "/bass_pick/PickedBassYR 20190930.sfz") == "エレキベース（ピック）", "表示名: ベース（ピック）")
	var cat := SfzInstrument.freepats_catalog()
	if cat.is_empty():
		print("  （samples/freepats が無いので一覧の確認は飛ばします。tools/fetch_freepats.sh で取得できます）")
		return
	var names := cat.map(func(e: Array) -> String: return e[0])
	_check(names == ["エレキギター（クリーン）", "エレキベース（指弾き）", "エレキベース（ピック）"], "楽器の並び %s" % [names])
	var bad := []
	for e in cat:
		var r := SfzInstrument.load_zones(e[1])
		if r.zones.is_empty() or r.missing > 0:
			bad.append(e[1])
	_check(bad.is_empty(), "全部の SFZ が読める %s" % [bad])
	var gz: Array = SfzInstrument.load_zones(cat[0][1]).zones
	var soft := gz.filter(func(z: Dictionary) -> bool: return z.hivel <= 92)
	var rr := gz.filter(func(z: Dictionary) -> bool: return z.lorand > 0.0)
	_check(gz.size() == 120 and soft.size() == 44 and rr.size() == 90, "ギター: 120 区画・強さ 2 段階（11 の音域）・4 種類のランダム (%d / soft %d / rand %d)" % [gz.size(), soft.size(), rr.size()])
	var bz: Array = SfzInstrument.load_zones(cat[1][1]).zones
	_check(bz.any(func(z: Dictionary) -> bool: return z.lokey == 29 and z.hikey == 29 and z.keycenter == 29), "ベース: key= の区画")

	# ブラウザ: 見出しの下に楽器が並び、「同梱サンプル」には元の WAV を出さない
	var browser = main.find_children("*", "SampleBrowser", true, false)[0]
	browser.refresh()
	var found := []
	var it: TreeItem = browser._tree.get_root()
	while it:
		var meta = it.get_metadata(0)
		if it.get_text(0) == "ギター・ベース（FreePats）":
			found.append("見出し")
		if meta is String and (meta as String).begins_with(SfzInstrument.FREEPATS_DIR):
			found.append(it.get_text(0) if SfzInstrument.is_sfz(meta) else "RAW")
		it = it.get_next_in_tree()
	_check(found == ["見出し", "エレキギター（クリーン）", "エレキベース（指弾き）", "エレキベース（ピック）"], "ブラウザの並び（元の WAV は出さない） %s" % [found])

	# チャンネルにすると日本語の名前、書き出しで鳴る
	var rack = main.find_children("*", "ChannelRack", true, false)[0]
	pm.new_project()
	var n_ch: int = pm.project.channels.size()
	rack.add_channel_from_file(cat[0][1])
	var ch: ChannelData = pm.project.channels[n_ch]
	_check(ch.name == "エレキギター（クリーン）" and ch.sample_path == cat[0][1], "チャンネル名 (%s)" % ch.name)
	var notes: Array[NoteData] = [NoteData.create(ch.id, 0, pm.project.ppq, 52, 0.5), NoteData.create(ch.id, pm.project.ppq * 2, pm.project.ppq, 52, 1.0)]
	pm.edit_notes("テスト", pm.current_pattern(), notes, [] as Array[NoteData])
	for c in pm.project.channels:
		if c != ch:
			pm.set_channel_muted(c, true)
	var e := SongRenderer.create_engine(pm.project)
	e.transport_play()
	var out := e.render_offline(SongRenderer.RATE * 2, SongRenderer.RATE)
	var peak := 0.0
	for v in out:
		peak = maxf(peak, absf(v.x))
	_check(peak > 0.05, "書き出しでギターが鳴る (peak %.3f)" % peak)

	# MCP の get_catalog: orchestra に「ギター・ベース」、samples には元の WAV を出さない
	var tools = root.get_node("McpServer").tools
	var mc: Dictionary = await tools.call_tool("get_catalog", {})
	_check((mc.orchestra as Array).any(func(o: Dictionary) -> bool: return o.family == "ギター・ベース" and o.name == "エレキベース（ピック）"), "MCP の get_catalog にギター・ベース")
	_check(not (mc.samples as Array).any(func(x: String) -> bool: return x.begins_with(SfzInstrument.FREEPATS_DIR)), "samples には FreePats の WAV を出さない")
	pm.new_project()
