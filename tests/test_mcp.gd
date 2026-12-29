extends TestBase
## MCP サーバー: JSON-RPC（initialize・tools/list・tools/call）と各ツール、HTTP（POST・Origin・GET）。
## 書き出し・保存は tests/out に。
## 実行: Godot --headless --path . -s res://tests/test_mcp.gd
## （autoload を参照する UI クラスは型注釈に書かない。CLAUDE.md 参照）

const TEST_PORT := 47899

var pm
var um
var engine
var mcp
var main: Control
var _id := 0


func _run() -> void:
	TestUtil.isolate_settings()
	# 音源の置き場所は tests/out に（本物の user://sound_packs に GM 音源があっても使わない）
	SoundPacks.remove_tree("res://tests/out/mcp_packs/")
	SoundPacks.user_root = "res://tests/out/mcp_packs/"
	main = load("res://app/scenes/main/main.tscn").instantiate()
	root.add_child(main)
	pm = root.get_node("ProjectMgr")
	um = root.get_node("UndoMgr")
	engine = root.get_node("AudioEngine")
	mcp = root.get_node("McpServer")
	await process_frame

	await _test_protocol()
	await _test_build_song()
	await _test_files()
	await _test_http()

	mcp.stop()


## GM 音源: 入れていないときはエラー、入れると追加・楽器の切り替え・一覧
func _test_gm() -> void:
	var cat := await _tool("get_catalog")
	_check(cat.gm.available == false and str(cat.gm.hint).contains("音源の追加"), "get_catalog: GM 音源を入れていなければ案内")
	var no := await _tool("add_channel", {"kind": "gm", "program": 0})
	_check(no.has("__error"), "入れていなければ add_channel はエラー")
	var dir := SoundPacks.user_dir(GmCatalog.PACK_ID)
	var Sf2 = load("res://tests/helpers/sf2_builder.gd")
	Sf2.save(dir.path_join(GmCatalog.FILE_NAME), Sf2.build([{"name": "s", "data": Sf2.sine(441.0, 0.3), "root": 69}],
		[{"name": "Piano", "bank": 0, "program": 0, "zones": [{"sample": 0}]}, {"name": "Kit", "bank": 128, "program": 0, "zones": [{"sample": 0}]}]))
	FileAccess.open(dir.path_join(SoundPacks.INSTALLED_MARK), FileAccess.WRITE).store_string("{}")
	cat = await _tool("get_catalog")
	_check(cat.gm.available == true and cat.gm.instruments.size() == 1 and cat.gm.drum_kits[0].name == "スタンダード" and cat.gm.drum_notes["38"] == "スネア", "get_catalog: GM の楽器・ドラムセット・ドラムの鍵盤")
	var gm := await _tool("add_channel", {"kind": "gm", "program": 0})
	var ch: ChannelData = pm.project.find_channel(int(gm.channel_id)) if not gm.has("__error") else null
	_check(ch != null and ch.is_soundfont() and ch.name == GmCatalog.program_name(0), "add_channel: GM 音源（名前は楽器の名前）")
	_check((await _tool("add_channel", {"kind": "gm", "program": 5})).has("__error"), "SoundFont に無い楽器はエラー")
	await _tool("update_channel", {"channel_id": ch.id, "gm": {"bank": 128, "program": 0}})
	_check(ch.is_gm_drums(), "update_channel: GM の楽器を変える")
	var proj := await _tool("get_project")
	var found: Array = proj.channels.filter(func(c: Dictionary) -> bool: return int(c.id) == ch.id)
	_check(found.size() == 1 and found[0].kind == "gm" and int(found[0].gm.bank) == 128 and found[0].gm.name == "ドラム: スタンダード", "get_project: GM のチャンネル")
	await _tool("remove_channel", {"channel_id": ch.id})


func _rpc(method: String, params := {}) -> Dictionary:
	_id += 1
	return await mcp.handle_message({"jsonrpc": "2.0", "id": _id, "method": method, "params": params})


## ツールを呼んで結果（JSON）を返す。失敗なら {"__error": 文}
func _tool(name: String, args := {}) -> Dictionary:
	var r: Dictionary = await _rpc("tools/call", {"name": name, "arguments": args})
	var text: String = r.result.content[0].text
	if r.result.isError:
		return {"__error": text}
	return JSON.parse_string(text)


func _test_protocol() -> void:
	print("[protocol] initialize / tools/list / 通知 / エラー")
	var init: Dictionary = await _rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}})
	_check(init.id == _id and init.result.protocolVersion == "2025-06-18", "対応している版をそのまま返す")
	_check(init.result.serverInfo.name == "sdfx-music-maker" and init.result.capabilities.has("tools"), "サーバー名とツールの能力")
	var odd: Dictionary = await _rpc("initialize", {"protocolVersion": "1999-01-01"})
	_check(odd.result.protocolVersion == mcp.SUPPORTED_VERSIONS[0], "知らない版なら最新を返す")
	_check(await mcp.handle_message({"jsonrpc": "2.0", "method": "notifications/initialized"}) == null, "通知には返事をしない")
	var list: Dictionary = await _rpc("tools/list")
	var names: Array = list.result.tools.map(func(t: Dictionary) -> String: return t.name)
	_check(names.size() >= 29 and names.has("add_notes") and names.has("create_automation") and names.has("export_audio") and not names.has("export_sdfx"), "ツールの一覧 (%d 個)" % names.size())
	_check(list.result.tools.all(func(t: Dictionary) -> bool: return t.inputSchema.type == "object" and t.description != ""), "どのツールにも説明と入力の形がある")
	var bad: Dictionary = await _rpc("nope")
	_check(bad.error.code == -32601, "知らないメソッドは -32601")
	var unknown := await _tool("no_such_tool")
	_check(unknown.has("__error"), "知らないツールは isError")
	var ping: Dictionary = await _rpc("ping")
	_check(ping.result.is_empty(), "ping")


func _test_build_song() -> void:
	print("[song] ツールで曲を組み立てる")
	var proj := await _tool("get_project")
	_check(proj.ppq == pm.project.ppq and proj.ticks_per_bar == pm.project.ticks_per_bar() and proj.channels.size() == pm.project.channels.size(), "get_project: 単位とチャンネル")
	var cat := await _tool("get_catalog")
	_check(cat.synth_presets.has("Wobble Bass") and cat.effects.any(func(e: Dictionary) -> bool: return e.type == "filter"), "get_catalog: プリセットとエフェクト")
	_check(cat.samples.any(func(s: String) -> bool: return s.ends_with("kick.wav")), "get_catalog: 同梱サンプル")

	var t := await _tool("set_tempo", {"bpm": 174})
	_check(is_equal_approx(pm.project.bpm, 174.0) and t.bpm == 174.0, "set_tempo")
	var bar_t: int = pm.project.ticks_per_bar()
	var tc := await _tool("set_tempo_changes", {"changes": [{"bar": 3, "bpm": 87}, {"tick": bar_t * 5, "bpm": 200}]})
	_check(pm.project.tempo_changes == [{"tick": bar_t * 2, "bpm": 87.0}, {"tick": bar_t * 5, "bpm": 200.0}] and tc.tempo_changes.size() == 2, "set_tempo_changes: 小節と tick で置く")
	var tc_proj := await _tool("get_project")
	_check(tc_proj.tempo_changes.size() == 2 and is_equal_approx(float(tc_proj.tempo_changes[0].bar), 3.0), "get_project: テンポの切り替え")
	var tc_bad := await _tool("set_tempo_changes", {"changes": [{"bar": 1, "bpm": 100}]})
	_check(tc_bad.has("__error") and pm.project.tempo_changes.size() == 2, "曲の頭は set_tempo で（エラー）")
	await _tool("set_tempo_changes", {"changes": []})
	_check(pm.project.tempo_changes.is_empty(), "空の配列で全部消す")

	var ch := await _tool("add_channel", {"kind": "synth", "name": "Wob", "preset": "Wobble Bass"})
	var wob: ChannelData = pm.project.find_channel(int(ch.channel_id))
	_check(wob != null and wob.is_synth() and wob.mixer_track > 0, "add_channel: シンセ（空いているインサートへ）")
	var bad_preset := await _tool("add_channel", {"kind": "synth", "name": "x", "preset": "存在しない"})
	_check(bad_preset.has("__error"), "知らないプリセットはエラー")
	var smp := await _tool("add_channel", {"kind": "sample", "name": "Kick2", "sample_path": "res://samples/kit_basic/kick.wav"})
	_check(pm.project.find_channel(int(smp.channel_id)) != null, "add_channel: サンプル")
	await _test_gm()
	var lay := await _tool("update_channel", {"channel_id": wob.id, "layers": [int(smp.channel_id)]})
	_check(wob.layers == [int(smp.channel_id)] and lay.layers.map(func(v) -> int: return int(v)) == [int(smp.channel_id)], "update_channel: 重ねるチャンネル")
	var bad_layer := await _tool("update_channel", {"channel_id": wob.id, "layers": [wob.id]})
	_check(bad_layer.has("__error") and wob.layers.size() == 1, "自分は重ねられない")
	await _tool("update_channel", {"channel_id": wob.id, "layers": []})
	var kick2: ChannelData = pm.project.find_channel(int(smp.channel_id))
	var kick2_vol := kick2.volume
	await _tool("update_channel", {"channel_id": kick2.id, "sample_path": "res://samples/analog_kit/909_kick.wav", "volume": 0.5})
	_check(kick2.sample_path == "res://samples/analog_kit/909_kick.wav" and kick2.name == "Kick2" and is_equal_approx(kick2.volume, 0.5), "update_channel: サンプルの差し替え（名前はそのまま）")
	var bad_sample := await _tool("update_channel", {"channel_id": kick2.id, "sample_path": "res://samples/none.wav"})
	_check(bad_sample.has("__error") and kick2.sample_path.ends_with("909_kick.wav"), "無いサンプルはエラー")
	um.undo()
	_check(kick2.sample_path.ends_with("909_kick.wav") and is_equal_approx(kick2.volume, kick2_vol), "Undo 1 回目は音量だけ戻る")
	um.undo()
	_check(kick2.sample_path == "res://samples/kit_basic/kick.wav", "Undo 2 回目でサンプルが戻る")

	var syn := await _tool("set_synth", {"channel_id": wob.id, "params": {"cutoff": 800.0, "nonsense": 1}})
	_check(is_equal_approx(wob.synth.cutoff, 800.0) and syn.unknown_params == ["nonsense"], "set_synth: パラメータと知らない名前の報告")

	var pat := await _tool("add_pattern", {"name": "Drop", "bars": 2})
	var drop: PatternData = pm.project.find_pattern(int(pat.pattern_id))
	_check(drop != null and drop.name == "Drop" and drop.length_bars == 2, "add_pattern")
	var notes := await _tool("add_notes", {"pattern_id": drop.id, "channel_id": wob.id, "notes": [
		{"step": 0, "length_steps": 4, "key": "E2"},
		{"tick": 96, "length": 48, "key": 43, "velocity": 1.0},
		{"step": 40, "key": "F#2"},
		{"step": 1, "key": "H9"},
		{"step": 2, "key": "E2", "reverse": true}]})
	_check(notes.added == 4 and notes.errors.size() == 1, "add_notes: 音名・MIDI 番号・step/tick・逆再生（読めない音名は報告）")
	_check(notes.has("warning"), "パターンの外のノートは警告 (%s)" % notes.get("warning", ""))
	var got := await _tool("get_notes", {"pattern_id": drop.id, "channel_id": wob.id})
	_check(got.notes.size() == 4 and got.notes[0].key == 40 and got.notes[0].length == 96 and got.notes[0].note == "E2", "get_notes")
	_check(got.notes.filter(func(x: Dictionary) -> bool: return x.reverse).size() == 1, "get_notes に逆再生")
	_check(um.undo().begins_with("AI: ノートの書き込み"), "書き込みは 1 回の Undo")
	um.redo()
	var rm := await _tool("remove_notes", {"pattern_id": drop.id, "channel_id": wob.id, "keys": ["F#2"]})
	_check(rm.removed == 1 and drop.notes_for_channel(wob.id).size() == 3, "remove_notes: 音で絞る")
	await _tool("add_notes", {"pattern_id": drop.id, "channel_id": wob.id, "notes": [{"step": 0, "key": 36}], "clear_existing": true})
	_check(drop.notes_for_channel(wob.id).size() == 1, "clear_existing で入れ替え")

	var clips := await _tool("add_clips", {"clips": [{"pattern_id": drop.id, "track": 3, "start_bar": 5, "length_bars": 4}, {"pattern_id": 99999, "track": 0}]})
	_check(clips.added == 1 and clips.errors.size() == 1, "add_clips（無いパターンは報告）")
	var c: ClipData = pm.project.clips.filter(func(x: ClipData) -> bool: return x.pattern_id == drop.id)[0]
	_check(c.track == 3 and c.start_tick == pm.project.ticks_per_bar() * 4 and c.length_ticks == pm.project.ticks_per_bar() * 4, "クリップの位置と長さ")
	var trk := await _tool("update_playlist_track", {"track": 3, "name": "Bass"})
	_check(pm.project.track_name(3) == "Bass" and trk.name == "Bass", "update_playlist_track")

	var mix := await _tool("update_mixer_track", {"track": wob.mixer_track, "volume": 0.5, "pan": -0.25})
	_check(is_equal_approx(pm.project.mixer_track(wob.mixer_track).volume, 0.5) and is_equal_approx(mix.pan, -0.25), "update_mixer_track")
	var fx := await _tool("add_effect", {"track": wob.mixer_track, "type": "filter", "params": {"cutoff": 1200}})
	var found: Array = pm.project.find_effect(int(fx.effect_id))
	_check(not found.is_empty() and is_equal_approx(found[1].params.cutoff, 1200.0), "add_effect とパラメータ")
	await _tool("set_effect", {"effect_id": fx.effect_id, "enabled": false})
	_check(not found[1].enabled, "set_effect: オフ")

	var auto := await _tool("create_automation", {"target": {"kind": "synth", "channel_id": wob.id, "param": "cutoff"},
		"points": [{"tick": 0, "value": 200}, {"tick": 48, "value": 4000}, {"tick": 96, "value": 200}],
		"length_ticks": 96, "track": 4, "start_bar": 5, "clip_length_bars": 2, "name": "Wobble"})
	var a: AutomationData = pm.project.find_automation(int(auto.automation_id))
	_check(a != null and a.name == "Wobble" and a.length_ticks == 96 and a.points.size() == 3, "create_automation")
	var info := AutomationTarget.info(pm.project, a.target)
	_check(absf(AutomationTarget.norm_to_value(info, a.points[1].y) - 4000.0) < 5.0, "値は実際の単位（Hz）から変換")
	_check(auto.clip.track == 4 and auto.clip.length_ticks == pm.project.ticks_per_bar() * 2, "クリップのトラックと長さ（曲線より長い → 繰り返す）")
	var lanes := SequenceCompiler.compile_automation(pm.project)
	_check(lanes.size() >= 1, "レーンになる")
	var bad_target := await _tool("create_automation", {"target": {"kind": "synth", "channel_id": 123456, "param": "cutoff"}, "points": [{"tick": 0, "value": 1}]})
	_check(bad_target.has("__error"), "無い対象はエラー")

	var tr := await _tool("transport", {"action": "play", "mode": "pattern", "pattern_id": drop.id})
	_check(engine.is_playing() and tr.pattern_id == drop.id and pm.current_pattern_id == drop.id, "transport: パターンを選んで再生")
	await _tool("transport", {"action": "stop"})
	_check(not engine.is_playing(), "transport: 停止")

	var u := await _tool("undo", {"steps": 2})
	_check(u.undone.size() == 2, "undo（2 回）")
	var r := await _tool("redo", {"steps": 2})
	_check(r.redone.size() == 2, "redo")

	var p2 := await _tool("get_project")
	_check(p2.playlist.clips.any(func(x: Dictionary) -> bool: return x.get("automation_id", -1) == a.id), "get_project にオートメーションのクリップ")
	_check(p2.mixer.any(func(m: Dictionary) -> bool: return m.track == wob.mixer_track and m.effects.size() == 1), "get_project にエフェクト")
	var up := await _tool("update_automation", {"automation_id": a.id, "length_ticks": 192, "name": "Wobble 2",
		"points": [{"tick": 0, "value": 300}, {"tick": 96, "value": 5000}, {"tick": 192, "value": 300}]})
	_check(a.length_ticks == 192 and a.name == "Wobble 2" and a.points.size() == 3 and up.length_ticks == 192, "update_automation: 長さ・名前・曲線")
	_check(absf(AutomationTarget.norm_to_value(info, a.points[1].y) - 5000.0) < 10.0 and a.points[1].x == 96.0, "update_automation: 値は実際の単位")
	var del := await _tool("delete_automation", {"automation_id": a.id})
	_check(del.removed == a.id and pm.project.find_automation(a.id) == null, "delete_automation")
	await _tool("remove_effect", {"effect_id": fx.effect_id})
	_check(pm.project.find_effect(int(fx.effect_id)).is_empty(), "remove_effect")
	var rc := await _tool("remove_clips", {"clips": [{"track": 3, "start_tick": c.start_tick}]})
	_check(rc.removed == 1, "remove_clips")
	await _tool("remove_channel", {"channel_id": smp.channel_id})
	_check(pm.project.find_channel(int(smp.channel_id)) == null, "remove_channel")


func _test_files() -> void:
	print("[files] 保存・書き出し・MIDI（tests/out）")
	var dir := ProjectSettings.globalize_path("res://tests/out/mcp")
	DirAccess.make_dir_recursive_absolute(dir)
	var no_path := await _tool("save_project")
	_check(no_path.has("__error"), "未保存のときは path が必要")
	var sv := await _tool("save_project", {"path": dir.path_join("mcp_song")})
	_check(str(sv.saved).ends_with("mcp_song.sfxproj") and FileAccess.file_exists(sv.saved), "save_project（拡張子を補う）")
	# 書き出しは短く: 1 小節だけのソングにする
	await _tool("remove_clips", {"all": true})
	await _tool("add_clips", {"clips": [{"pattern_id": pm.project.patterns[0].id, "track": 0, "start_bar": 1}]})
	var ex := await _tool("export_audio", {"path": dir.path_join("mcp.wav")})
	_check(FileAccess.file_exists(ex.path) and ex.seconds > 0.5, "export_audio: WAV (%s 秒)" % ex.get("seconds", 0))
	var eo := await _tool("export_audio", {"path": dir.path_join("mcp_noext"), "quality": 0.5})
	_check(str(eo.path).ends_with("mcp_noext.ogg") and FileAccess.file_exists(eo.path), "export_audio: 拡張子が無ければ OGG")
	_check(not ex.has("tempo_list") and not FileAccess.file_exists(dir.path_join("mcp_tempo.txt")), "テンポが一定なら表は書かない")
	await _tool("set_tempo_changes", {"changes": [{"bar": 1.5, "bpm": 90}]})
	var et := await _tool("export_audio", {"path": dir.path_join("mcp_soflan.ogg")})
	_check(str(et.get("tempo_list", "")).ends_with("mcp_soflan_tempo.txt") and FileAccess.get_file_as_string(et.tempo_list).contains("1:3:00"), "切り替えがあれば隣に表も書く")
	DirAccess.remove_absolute(dir.path_join("mcp_chart.ksh")) # 前回の実行の分（既にあると上書きしないため）
	var ek := await _tool("export_audio", {"path": dir.path_join("mcp_chart.ksh")})
	_check(str(ek.path).ends_with("mcp_chart.ogg") and str(ek.get("ksh", "")).ends_with("mcp_chart.ksh") and not ek.ksh_kept_existing and FileAccess.get_file_as_string(ek.ksh).contains("m=mcp_chart.ogg"), "export_audio: .ksh なら OGG と譜面の土台")
	var ek2 := await _tool("export_audio", {"path": dir.path_join("mcp_chart.ksh")})
	_check(ek2.ksh_kept_existing and str(ek2.get("warning", "")).contains("上書きしません"), "譜面が既にあれば上書きせず warning")
	await _tool("set_tempo_changes", {"changes": []})
	var em := await _tool("export_midi", {"path": dir.path_join("mcp_song")})
	var back := MidiFile.load_file(str(em.get("path", "")))
	_check(str(em.get("path", "")).ends_with("mcp_song.mid") and em.notes > 0 and back.error.is_empty() and back.note_count() == em.notes, "export_midi: 書いて読み直せる（%s ノート）" % em.get("notes", 0))
	var mid := await _tool("import_midi", {"path": dir.path_join("missing.mid")})
	_check(mid.has("__error"), "import_midi: 無いファイルはエラー")


func _test_http() -> void:
	print("[http] 127.0.0.1 の HTTP で受け付ける")
	_check(mcp.start(TEST_PORT) and mcp.is_running(), "起動 (%s)" % mcp.url())
	var body := JSON.stringify({"jsonrpc": "2.0", "id": 7, "method": "tools/list"})
	var res := await _http("POST", body)
	_check(res.status == 200 and res.json != null and res.json.id == 7 and res.json.result.tools.size() >= 25, "POST /mcp で tools/list (status %d)" % res.status)
	var call := JSON.stringify({"jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": {"name": "set_tempo", "arguments": {"bpm": 150}}})
	res = await _http("POST", call)
	_check(res.status == 200 and is_equal_approx(pm.project.bpm, 150.0), "HTTP 経由のツールで画面のプロジェクトが変わる")
	res = await _http("POST", JSON.stringify({"jsonrpc": "2.0", "method": "notifications/initialized"}))
	_check(res.status == 202 and res.body.is_empty(), "通知は 202")
	res = await _http("POST", body, "http://evil.example.com")
	_check(res.status == 403, "ほかのサイトの Origin は 403")
	res = await _http("POST", body, "http://localhost:3000")
	_check(res.status == 200, "localhost の Origin は通す")
	res = await _http("GET", "")
	_check(res.status == 405, "GET は 405（SSE は使わない）")
	res = await _http("POST", "{not json")
	_check(res.status == 400, "壊れた JSON は 400")
	mcp.stop()
	_check(not mcp.is_running(), "停止")


func _http(method: String, body: String, origin := "") -> Dictionary:
	var peer := StreamPeerTCP.new()
	peer.connect_to_host("127.0.0.1", TEST_PORT)
	var t := 0.0
	while peer.get_status() == StreamPeerTCP.STATUS_CONNECTING and t < 3.0:
		await process_frame
		peer.poll()
		t += 0.016
	var bytes := body.to_utf8_buffer()
	var req := "%s /mcp HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nContent-Type: application/json\r\nAccept: application/json, text/event-stream\r\nContent-Length: %d\r\n" % [method, TEST_PORT, bytes.size()]
	if origin != "":
		req += "Origin: %s\r\n" % origin
	req += "\r\n"
	var out := req.to_utf8_buffer()
	out.append_array(bytes)
	peer.put_data(out)
	var got := PackedByteArray()
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 5000:
		await process_frame
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
		var n := peer.get_available_bytes()
		if n > 0:
			got.append_array(peer.get_data(n)[1])
	var text := got.get_string_from_utf8()
	var sep := text.find("\r\n\r\n")
	var status := int(text.get_slice(" ", 1)) if text.begins_with("HTTP/1.1") else 0
	var resp_body := text.substr(sep + 4) if sep >= 0 else ""
	return {"status": status, "body": resp_body, "json": JSON.parse_string(resp_body) if resp_body != "" else null}
