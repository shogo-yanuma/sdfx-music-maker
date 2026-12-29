class_name McpTools
extends RefCounted
## MCP のツール（AI から呼ぶ操作）の定義と実行。編集はすべて ProjectMgr を通す（画面に反映され、Ctrl+Z で戻せる）。
## call_tool() は書き出しなど時間のかかるものがあるので await して使う。
## 戻り値は Dictionary（成功）か、{"error": "..."}（失敗）。

const NOTE_NAMES := {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}

var _tree: SceneTree


func _init(p_tree: SceneTree) -> void:
	_tree = p_tree


# ------------------------------------------------------------
# ツールの一覧（MCP の tools/list）
# ------------------------------------------------------------

func definitions() -> Array:
	var notes_schema := {"type": "array", "items": {"type": "object", "properties": {
		"tick": {"type": "integer", "description": "パターン先頭からの位置（tick）。step か tick のどちらか"},
		"step": {"type": "number", "description": "パターン先頭からの位置（16 分音符単位。0 始まり）"},
		"length": {"type": "integer", "description": "長さ（tick）"},
		"length_steps": {"type": "number", "description": "長さ（16 分音符単位）。length が無ければこちら。どちらも無ければ 1 ステップ"},
		"key": {"description": "音の高さ。MIDI 番号（60 = C4）か音名（\"C4\", \"F#3\", \"Bb2\"）"},
		"velocity": {"type": "number", "description": "0..1（既定 0.8）"},
		"reverse": {"type": "boolean", "description": "このノートだけ逆再生（サンプル・チョップの断片）"}}, "required": ["key"]}}
	return [
		_def("get_project", "開いている曲の全体（テンポ・拍子・tick の単位・チャンネル・パターン・プレイリスト・ミキサー・オートメーション）を返す。最初に呼んで id を確かめる", {}),
		_def("get_catalog", "使える部品の一覧: シンセのプリセットとパラメータ、エフェクトの種類とパラメータ、同梱サンプルのパス、GM 音源の楽器とドラムセット、オートメーションの対象の書き方", {}),
		_def("set_tempo", "曲の最初のテンポ（BPM）を変える（途中の切り替えは set_tempo_changes）", {"bpm": {"type": "number"}}, ["bpm"]),
		_def("set_tempo_changes", "曲の途中のテンポの切り替え（ソフラン）を丸ごと差し替える。各要素は位置（bar = 1 始まりの小節。1.5 なら 1 小節目の真ん中。または tick）と bpm。その位置から一瞬で切り替わる。空の配列で全部消す。SONG の再生と書き出しだけに効く",
			{"changes": {"type": "array", "items": {"type": "object", "properties": {"bar": {"type": "number"}, "tick": {"type": "integer"}, "bpm": {"type": "number"}}, "required": ["bpm"]}}}, ["changes"]),
		_def("add_channel", "チャンネル（楽器）を追加する。kind=synth はシンセ（preset で音色）、kind=sample はサンプル（sample_path は get_catalog の samples・orchestra（生楽器）か WAV / SFZ の絶対パス）、kind=gm は GM 音源（program = GM の楽器の番号 0..127。bank=128 ならドラムセットで program はセットの番号。get_catalog の gm）。シンセは空いているミキサートラックに自動で送られる。name を省くと楽器の名前",
			{"kind": {"type": "string", "enum": ["synth", "sample", "gm"]}, "name": {"type": "string"}, "preset": {"type": "string"}, "sample_path": {"type": "string"},
				"bank": {"type": "integer"}, "program": {"type": "integer"}}, ["kind"]),
		_def("update_channel", "チャンネルの名前・音量（0..1.25）・パン（-1..1）・ミュート・ミキサートラック（0 = マスター, 1..32）・重ねるチャンネル（layers: このチャンネルのノートで一緒に鳴らすチャンネル id の配列）を変える。sample_path でサンプルを差し替える（ノートはそのまま。get_catalog の samples・orchestra か WAV / SFZ の絶対パス。シンセのチャンネルはサンプラーに変わる）。gm（{bank, program}）で GM 音源の楽器に変える（ノートはそのまま）",
			{"channel_id": {"type": "integer"}, "name": {"type": "string"}, "volume": {"type": "number"}, "pan": {"type": "number"}, "muted": {"type": "boolean"}, "mixer_track": {"type": "integer"},
				"layers": {"type": "array", "items": {"type": "integer"}}, "sample_path": {"type": "string"},
				"gm": {"type": "object", "properties": {"bank": {"type": "integer"}, "program": {"type": "integer"}}}}, ["channel_id"]),
		_def("remove_channel", "チャンネルを消す（全パターンのそのチャンネルのノートも消える）", {"channel_id": {"type": "integer"}}, ["channel_id"]),
		_def("set_synth", "シンセのチャンネルの音色を変える。preset で丸ごと入れ替えてから、params（パラメータ名 → 値）を個別に変える",
			{"channel_id": {"type": "integer"}, "preset": {"type": "string"}, "params": {"type": "object"}}, ["channel_id"]),
		_def("add_pattern", "パターンを追加する（追加したパターンが選択される）", {"name": {"type": "string"}, "bars": {"type": "integer", "description": "1..64（既定 1）"}}),
		_def("update_pattern", "パターンの名前・長さ（小節）を変える", {"pattern_id": {"type": "integer"}, "name": {"type": "string"}, "bars": {"type": "integer"}}, ["pattern_id"]),
		_def("delete_pattern", "パターンを消す（プレイリストのそのクリップも消える）", {"pattern_id": {"type": "integer"}}, ["pattern_id"]),
		_def("get_notes", "パターンのノートを返す（channel_id を付けるとそのチャンネルだけ）", {"pattern_id": {"type": "integer"}, "channel_id": {"type": "integer"}}, ["pattern_id"]),
		_def("add_notes", "パターンにノートを書き込む（1 回の Undo）。clear_existing=true なら、そのチャンネルの既存のノートを消してから書く",
			{"pattern_id": {"type": "integer"}, "channel_id": {"type": "integer"}, "notes": notes_schema, "clear_existing": {"type": "boolean"}}, ["pattern_id", "channel_id", "notes"]),
		_def("remove_notes", "パターンのノートを消す。from_tick / to_tick（開始位置の範囲）と keys で絞れる。何も付けなければそのチャンネルの全部",
			{"pattern_id": {"type": "integer"}, "channel_id": {"type": "integer"}, "from_tick": {"type": "integer"}, "to_tick": {"type": "integer"}, "keys": {"type": "array", "items": {}}}, ["pattern_id", "channel_id"]),
		_def("add_clips", "プレイリストにクリップを置く（pattern_id か automation_id）。位置は start_bar（1 始まり）か start_tick。長さを伸ばすと中身を繰り返す",
			{"clips": {"type": "array", "items": {"type": "object", "properties": {
				"pattern_id": {"type": "integer"}, "automation_id": {"type": "integer"}, "track": {"type": "integer", "description": "プレイリストのトラック（0 始まり）"},
				"start_bar": {"type": "number"}, "start_tick": {"type": "integer"}, "length_bars": {"type": "number"}, "length_ticks": {"type": "integer"}}, "required": ["track"]}}}, ["clips"]),
		_def("remove_clips", "プレイリストのクリップを消す。clips に {track, start_tick} を並べるか、all=true で全部", {"clips": {"type": "array", "items": {"type": "object"}}, "all": {"type": "boolean"}}),
		_def("update_playlist_track", "プレイリストのトラックの名前・ミュートを変える", {"track": {"type": "integer"}, "name": {"type": "string"}, "muted": {"type": "boolean"}}, ["track"]),
		_def("update_mixer_track", "ミキサートラック（0 = マスター, 1..32）の名前・音量（倍率 0..2、1 = 0dB）・パン・ミュートを変える",
			{"track": {"type": "integer"}, "name": {"type": "string"}, "volume": {"type": "number"}, "pan": {"type": "number"}, "muted": {"type": "boolean"}}, ["track"]),
		_def("add_effect", "ミキサートラックにエフェクトを足す（type は get_catalog の effects）。params で値も設定できる",
			{"track": {"type": "integer"}, "type": {"type": "string"}, "params": {"type": "object"}}, ["track", "type"]),
		_def("set_effect", "エフェクトのパラメータ・オンオフを変える", {"effect_id": {"type": "integer"}, "params": {"type": "object"}, "enabled": {"type": "boolean"}}, ["effect_id"]),
		_def("remove_effect", "エフェクトを外す", {"effect_id": {"type": "integer"}}, ["effect_id"]),
		_def("create_automation", "オートメーション（再生中に値を動かす曲線）を作ってプレイリストに置く。target は get_catalog の automation_targets の形。points の value は実際の単位（Hz・半音・倍率など。normalized=true なら 0..1）。クリップを曲線より長くすると繰り返す（ワブルなど）",
			{"target": {"type": "object"}, "points": {"type": "array", "items": {"type": "object", "properties": {"tick": {"type": "integer"}, "value": {"type": "number"}}}},
			"normalized": {"type": "boolean"}, "length_ticks": {"type": "integer", "description": "曲線 1 回分の長さ（既定 4 小節）"},
			"track": {"type": "integer"}, "start_bar": {"type": "number"}, "clip_length_bars": {"type": "number", "description": "クリップの長さ（曲線より長いと繰り返す）"}, "name": {"type": "string"}}, ["target", "points"]),
		_def("update_automation", "既存のオートメーションの曲線・1 回分の長さ・名前を変える（周期を変えるときなど。クリップはそのまま）。points の value は実際の単位（normalized=true なら 0..1）",
			{"automation_id": {"type": "integer"}, "points": {"type": "array", "items": {"type": "object", "properties": {"tick": {"type": "integer"}, "value": {"type": "number"}}}},
			"normalized": {"type": "boolean"}, "length_ticks": {"type": "integer"}, "name": {"type": "string"}}, ["automation_id"]),
		_def("delete_automation", "オートメーションを消す（そのクリップも消える）", {"automation_id": {"type": "integer"}}, ["automation_id"]),
		_def("transport", "再生・停止。mode で PAT（pattern: 選択中のパターンをループ）/ SONG（song: プレイリスト全体）を切り替え、pattern_id で再生するパターンを選ぶ",
			{"action": {"type": "string", "enum": ["play", "stop"]}, "mode": {"type": "string", "enum": ["pattern", "song"]}, "pattern_id": {"type": "integer"}}, ["action"]),
		_def("undo", "直前の操作を取り消す（画面の Ctrl+Z と同じ）", {"steps": {"type": "integer"}}),
		_def("redo", "取り消した操作をやり直す", {"steps": {"type": "integer"}}),
		_def("save_project", "プロジェクトを保存する（path を省くと今のファイルに上書き。未保存なら path が必要）", {"path": {"type": "string"}}),
		_def("export_audio", "曲全体を OGG か WAV に書き出す（拡張子で決まる。無ければ .ogg）。.ksh なら OGG と、それを参照する K-Shoot MANIA 形式の譜面の土台（空の小節・テンポの切り替え）を書く（譜面が既にあれば上書きせず OGG だけ）。曲の途中でテンポが変わるなら、隣にテンポの切り替え表（<名前>_tempo.txt）も書く",
			{"path": {"type": "string"}, "quality": {"type": "number", "description": "OGG の品質 0..1（既定 0.6 ≒ 192kbps）"},
				"tempo_list": {"type": "boolean", "description": "テンポの切り替え表も書く（既定 true。テンポが一定の曲では書かない）"}}, ["path"]),
		_def("export_midi", "曲（SONG のプレイリストの並び）を標準 MIDI ファイル（フォーマット 1）に書き出す。チャンネルごとに 1 トラック、テンポの切り替えも書く。GM 音源のチャンネルは楽器番号、ドラムセットは 10 ch（拡張子が無ければ .mid）",
			{"path": {"type": "string"}}, ["path"]),
		_def("import_midi", "MIDI ファイルを読み込む（パートごとに新しいシンセ、section_bars 小節ごとのパターン、プレイリストへ並べる）",
			{"path": {"type": "string"}, "section_bars": {"type": "integer"}, "match_tempo": {"type": "boolean"}, "into_channel_id": {"type": "integer", "description": "付けるとそのチャンネルにまとめる"}}, ["path"]),
	]


func _def(p_name: String, p_desc: String, p_props: Dictionary, p_required := []) -> Dictionary:
	var schema := {"type": "object", "properties": p_props}
	if not p_required.is_empty():
		schema["required"] = p_required
	return {"name": p_name, "description": p_desc, "inputSchema": schema}


# ------------------------------------------------------------
# 実行
# ------------------------------------------------------------

func call_tool(p_name: String, p_args: Dictionary) -> Dictionary:
	if not has_method("_t_" + p_name):
		return {"error": "知らないツールです: %s" % p_name}
	return await call("_t_" + p_name, p_args)


func _project() -> SongProject:
	return ProjectMgr.project


func _channel(p_args: Dictionary, p_key := "channel_id") -> ChannelData:
	return _project().find_channel(int(p_args.get(p_key, -1)))


func _pattern(p_args: Dictionary) -> PatternData:
	return _project().find_pattern(int(p_args.get("pattern_id", -1)))


## 60 / "C4" / "F#3" / "Bb2" → MIDI 番号（読めなければ -1）
static func parse_key(p_value) -> int:
	if typeof(p_value) in [TYPE_INT, TYPE_FLOAT]:
		return clampi(int(p_value), 0, 127)
	var s := str(p_value).strip_edges()
	if s.is_valid_int():
		return clampi(s.to_int(), 0, 127)
	if s.is_empty() or not NOTE_NAMES.has(s[0].to_upper()):
		return -1
	var k: int = NOTE_NAMES[s[0].to_upper()]
	var i := 1
	while i < s.length() and s[i] in ["#", "b", "♯", "♭"]:
		k += 1 if s[i] in ["#", "♯"] else -1
		i += 1
	var oct := s.substr(i)
	if not oct.is_valid_int():
		return -1
	return clampi((oct.to_int() + 1) * 12 + k, 0, 127)


# ---- 読み取り ----

func _t_get_project(_a: Dictionary) -> Dictionary:
	var p := _project()
	var chans := []
	for c in p.channels:
		var d := {"id": c.id, "name": c.name, "kind": "synth" if c.is_synth() else "gm" if c.is_soundfont() else "sample", "volume": snappedf(c.volume, 0.001),
			"pan": snappedf(c.pan, 0.001), "muted": c.muted, "mixer_track": c.mixer_track, "layers": c.layers.duplicate()}
		if c.is_soundfont():
			d["gm"] = {"bank": c.sf_bank, "program": c.sf_program, "name": GmCatalog.preset_name(c.sf_bank, c.sf_program)}
		elif not c.is_synth():
			d["sample_path"] = c.sample_path
		chans.append(d)
	var pats := []
	for pat in p.patterns:
		var per := {}
		for n in pat.notes:
			per[str(n.channel_id)] = int(per.get(str(n.channel_id), 0)) + 1
		pats.append({"id": pat.id, "name": pat.name, "bars": pat.length_bars, "note_count_by_channel": per})
	var clips := []
	for c in p.clips:
		var d := {"track": c.track, "start_tick": c.start_tick, "start_bar": snappedf(float(c.start_tick) / p.ticks_per_bar() + 1.0, 0.001),
			"length_ticks": c.effective_length(p)}
		if c.is_automation():
			d["automation_id"] = c.automation_id
		else:
			d["pattern_id"] = c.pattern_id
		clips.append(d)
	clips.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x.track < y.track or (x.track == y.track and x.start_tick < y.start_tick))
	var tracks := []
	for t in p.track_count:
		if p.track_names.has(t) or p.is_track_muted(t):
			tracks.append({"track": t, "name": p.track_name(t), "muted": p.is_track_muted(t)})
	var mixer := []
	for i in SongProject.MIXER_TRACKS:
		var t := p.mixer_track(i)
		if i == 0 or not t.is_default(i) or not p.channels_on_track(i).is_empty():
			var fx := []
			for e in t.effects:
				fx.append({"id": e.id, "type": e.type, "enabled": e.enabled, "params": e.params})
			mixer.append({"track": i, "name": t.display_name(i), "volume": snappedf(t.volume, 0.001), "pan": snappedf(t.pan, 0.001), "muted": t.muted, "effects": fx})
	var autos := []
	for a in p.automations:
		autos.append({"id": a.id, "name": a.name, "target": a.target, "length_ticks": a.length_ticks, "point_count": a.points.size()})
	return {
		"file": ProjectMgr.display_name(), "bpm": p.bpm, "tempo_changes": _tempo_changes_info(p), "time_signature": [p.beats_per_bar, p.beat_unit],
		"ppq": p.ppq, "ticks_per_step": p.ticks_per_step(), "ticks_per_beat": p.ticks_per_beat(), "ticks_per_bar": p.ticks_per_bar(),
		"selected_channel_id": ProjectMgr.selected_channel_id, "selected_pattern_id": ProjectMgr.current_pattern_id,
		"channels": chans, "patterns": pats, "playlist": {"track_count": p.track_count, "named_or_muted_tracks": tracks, "clips": clips},
		"mixer": mixer, "automations": autos,
		"playing": AudioEngine.is_playing(), "play_mode": "song" if AudioEngine.play_mode == AudioEngine.PlayMode.SONG else "pattern",
	}


func _t_get_catalog(_a: Dictionary) -> Dictionary:
	var synth_params := []
	for pi in SynthCatalog.params():
		synth_params.append(_param_summary(pi))
	var effects := []
	for info in EffectCatalog.types():
		var ps := []
		for pi in info.params:
			ps.append(_param_summary(pi))
		effects.append({"type": info.type, "label": info.label, "params": ps})
	return {
		"synth_presets": SynthCatalog.preset_names(),
		"synth_params": synth_params,
		"effects": effects,
		"samples": _list_samples("res://samples").filter(func(s: String) -> bool: return not s.begins_with(SfzInstrument.VSCO_DIR) and not s.begins_with(SfzInstrument.FREEPATS_DIR)),
		"orchestra": _orchestra(),
		"gm": _gm_catalog(),
		"automation_targets": [
			{"kind": "mixer_volume", "track": "ミキサートラック番号", "value": "倍率 0..2（1 = 0dB）"},
			{"kind": "mixer_pan", "track": "ミキサートラック番号", "value": "-1..1"},
			{"kind": "effect", "effect_id": "エフェクト id", "param": "パラメータ名", "value": "そのパラメータの単位"},
			{"kind": "synth", "channel_id": "シンセのチャンネル id", "param": "パラメータ名", "value": "そのパラメータの単位"},
			{"kind": "channel_volume", "channel_id": "チャンネル id", "value": "0..1.25"},
			{"kind": "channel_pitch", "channel_id": "チャンネル id", "value": "半音 -24..24"},
		],
	}


## GM 音源（add_channel の kind=gm）。入れていなければ available=false
func _gm_catalog() -> Dictionary:
	if not GmCatalog.is_available():
		return {"available": false, "hint": "ユーザーがアプリの「ツール → 音源の追加」で GM 音源（MuseScore General）を入れると使えます"}
	var inst := []
	for p in GmCatalog.presets():
		if p.bank == 0:
			inst.append({"program": p.program, "family": GmCatalog.FAMILIES[GmCatalog.family_of(p.program)], "name": GmCatalog.program_name(p.program)})
	var kits := []
	for k in GmCatalog.drum_kits():
		kits.append({"bank": GmCatalog.DRUM_BANK, "program": k[0], "name": k[1]})
	var notes := {}
	for k in GmCatalog.DRUM_NOTES:
		notes[str(k)] = GmCatalog.DRUM_NOTES[k]
	return {"available": true, "instruments": inst, "drum_kits": kits, "drum_notes": notes}


func _gm_args(a: Dictionary) -> Variant:
	if not GmCatalog.is_available():
		return "GM 音源が入っていません（ユーザーに「ツール → 音源の追加」で入れてもらう）"
	var bank := int(a.get("bank", 0))
	var program := int(a.get("program", 0))
	if bank != 0 and bank != GmCatalog.DRUM_BANK:
		return "bank は 0（楽器）か 128（ドラムセット）です"
	for p in GmCatalog.presets():
		if p.bank == bank and p.program == program:
			return [bank, program]
	return "GM 音源にありません: bank %d, program %d（get_catalog の gm）" % [bank, program]


## 同梱の生楽器（オーケストラ・ギター・ベースのマルチサンプル）。add_channel の kind=sample, sample_path=path で使う
func _orchestra() -> Array:
	return SfzInstrument.instruments_flat()


func _param_summary(pi: Dictionary) -> Dictionary:
	var d := {"name": pi.name, "label": pi.label, "min": pi.min, "max": pi.max, "default": pi.default}
	if str(pi.get("unit", "")) != "":
		d["unit"] = pi.unit
	if not (pi.get("choices", []) as Array).is_empty():
		d["choices"] = pi.choices
	if str(pi.get("group", "")) != "":
		d["group"] = pi.group
	return d


func _list_samples(p_dir: String) -> Array:
	var out := []
	var d := DirAccess.open(p_dir)
	if d == null:
		return out
	for f in d.get_files():
		if f.get_extension().to_lower() == "wav":
			out.append(p_dir.path_join(f))
	for sub in d.get_directories():
		out.append_array(_list_samples(p_dir.path_join(sub)))
	return out


func _t_get_notes(a: Dictionary) -> Dictionary:
	var pat := _pattern(a)
	if pat == null:
		return {"error": "パターンがありません"}
	var cid := int(a.get("channel_id", -1))
	var out := []
	for n in pat.notes:
		if cid < 0 or n.channel_id == cid:
			out.append({"channel_id": n.channel_id, "tick": n.tick, "length": n.length, "key": n.key, "note": NoteUtil.key_name(n.key), "velocity": snappedf(n.velocity, 0.001), "reverse": n.reverse})
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x.tick < y.tick or (x.tick == y.tick and x.key < y.key))
	return {"pattern_id": pat.id, "bars": pat.length_bars, "length_ticks": pat.length_ticks(_project()), "notes": out}


# ---- 曲・チャンネル ----

func _tempo_changes_info(p: SongProject) -> Array:
	var map := p.tempo_map()
	return p.tempo_changes.map(func(c: Dictionary) -> Dictionary:
		return {"tick": c.tick, "bar": 1.0 + float(c.tick) / p.ticks_per_bar(), "position": p.format_position(c.tick), "bpm": c.bpm, "seconds": snappedf(map.seconds_at(c.tick), 0.001)})


func _t_set_tempo_changes(a: Dictionary) -> Dictionary:
	var p := _project()
	var list := []
	for c in a.get("changes", []):
		if typeof(c) != TYPE_DICTIONARY or not c.has("bpm"):
			return {"error": "changes の要素は {bar または tick, bpm} です"}
		var tick := int(c.tick) if c.has("tick") else roundi((float(c.get("bar", 1.0)) - 1.0) * p.ticks_per_bar())
		if tick <= 0:
			return {"error": "曲の頭（1 小節目の 1 拍目）のテンポは set_tempo で変えます: %s" % str(c)}
		list.append({"tick": tick, "bpm": clampf(float(c.bpm), 20.0, 400.0)})
	ProjectMgr.set_tempo_changes(list)
	return {"bpm": p.bpm, "tempo_changes": _tempo_changes_info(p), "song_seconds": snappedf(p.tempo_map().seconds_at(p.song_length_ticks()), 0.01)}


func _t_set_tempo(a: Dictionary) -> Dictionary:
	var bpm := clampf(float(a.get("bpm", 0)), 20.0, 400.0)
	ProjectMgr.set_bpm(bpm)
	return {"bpm": _project().bpm}


func _t_add_channel(a: Dictionary) -> Dictionary:
	var name := str(a.get("name", "Channel"))
	var ch: ChannelData
	if str(a.get("kind", "")) == "gm":
		var bp = _gm_args(a)
		if bp is String:
			return {"error": bp}
		ch = ProjectMgr.add_gm_channel(bp[0], bp[1])
		if a.has("name"):
			ProjectMgr.update_channel(ch, {"name": name})
	elif str(a.get("kind", "")) == "synth":
		var preset := str(a.get("preset", SynthCatalog.DEFAULT_PRESET))
		if not SynthCatalog.preset_names().has(preset):
			return {"error": "プリセットがありません: %s（get_catalog の synth_presets）" % preset}
		ch = ProjectMgr.add_synth_channel(name, preset)
	else:
		var path := str(a.get("sample_path", ""))
		if path.is_empty() or not FileAccess.file_exists(SoundPacks.resolve(path)):
			return {"error": "サンプルが見つかりません: %s" % path}
		ch = ProjectMgr.add_channel(name, path)
	return {"channel_id": ch.id, "name": ch.name, "mixer_track": ch.mixer_track}


func _t_update_channel(a: Dictionary) -> Dictionary:
	var ch := _channel(a)
	if ch == null:
		return {"error": "チャンネルがありません"}
	if a.has("sample_path"):
		var path := str(a.sample_path)
		if path.is_empty() or not FileAccess.file_exists(SoundPacks.resolve(path)):
			return {"error": "サンプルが見つかりません: %s" % path}
		ProjectMgr.replace_sample(ch, path)
	if a.get("gm") is Dictionary:
		var bp = _gm_args(a.gm)
		if bp is String:
			return {"error": bp}
		ProjectMgr.set_gm_preset(ch, bp[0], bp[1])
	var vals := {}
	if a.has("name"):
		vals["name"] = str(a.name)
	if a.has("volume"):
		vals["volume"] = clampf(float(a.volume), 0.0, 1.25)
	if a.has("pan"):
		vals["pan"] = clampf(float(a.pan), -1.0, 1.0)
	if a.get("layers") is Array:
		var ly := []
		for v in a.layers:
			var other := ProjectMgr.project.find_channel(int(v))
			if other == null or other == ch:
				return {"error": "重ねられないチャンネルです: %s" % str(v)}
			if not ly.has(other.id):
				ly.append(other.id)
		vals["layers"] = ly
	if not vals.is_empty():
		ProjectMgr.update_channel(ch, vals)
	if a.has("muted"):
		ProjectMgr.set_channel_muted(ch, bool(a.muted))
	if a.has("mixer_track"):
		ProjectMgr.set_channel_mixer_track(ch, clampi(int(a.mixer_track), 0, SongProject.MIXER_TRACKS - 1))
	return {"channel_id": ch.id, "name": ch.name, "volume": ch.volume, "pan": ch.pan, "muted": ch.muted, "mixer_track": ch.mixer_track, "layers": ch.layers.duplicate()}


func _t_remove_channel(a: Dictionary) -> Dictionary:
	var ch := _channel(a)
	if ch == null:
		return {"error": "チャンネルがありません"}
	ProjectMgr.remove_channel(ch)
	return {"removed": ch.id}


func _t_set_synth(a: Dictionary) -> Dictionary:
	var ch := _channel(a)
	if ch == null or not ch.is_synth():
		return {"error": "シンセのチャンネルではありません"}
	if a.has("preset"):
		if not SynthCatalog.preset_names().has(str(a.preset)):
			return {"error": "プリセットがありません: %s" % a.preset}
		ProjectMgr.apply_synth_preset(ch, str(a.preset))
	var unknown := []
	var params: Dictionary = a.get("params", {}) if typeof(a.get("params", {})) == TYPE_DICTIONARY else {}
	for k in params:
		if SynthCatalog.param_info(str(k)).is_empty():
			unknown.append(k)
			continue
		ProjectMgr.set_synth_param(ch, str(k), float(params[k]))
	var r := {"channel_id": ch.id, "synth": ch.synth}
	if not unknown.is_empty():
		r["unknown_params"] = unknown
	return r


# ---- パターン・ノート ----

func _t_add_pattern(a: Dictionary) -> Dictionary:
	var pat := ProjectMgr.add_pattern()
	if a.has("name"):
		ProjectMgr.rename_pattern(pat, str(a.name))
	if a.has("bars"):
		ProjectMgr.set_pattern_length(pat, clampi(int(a.bars), 1, 64))
	return {"pattern_id": pat.id, "name": pat.name, "bars": pat.length_bars}


func _t_update_pattern(a: Dictionary) -> Dictionary:
	var pat := _pattern(a)
	if pat == null:
		return {"error": "パターンがありません"}
	if a.has("name"):
		ProjectMgr.rename_pattern(pat, str(a.name))
	if a.has("bars"):
		ProjectMgr.set_pattern_length(pat, clampi(int(a.bars), 1, 64))
	return {"pattern_id": pat.id, "name": pat.name, "bars": pat.length_bars}


func _t_delete_pattern(a: Dictionary) -> Dictionary:
	var pat := _pattern(a)
	if pat == null:
		return {"error": "パターンがありません"}
	if not ProjectMgr.delete_pattern(pat):
		return {"error": "最後のパターンは消せません"}
	return {"removed": pat.id}


func _t_add_notes(a: Dictionary) -> Dictionary:
	var pat := _pattern(a)
	var ch := _channel(a)
	if pat == null or ch == null:
		return {"error": "パターンかチャンネルがありません"}
	var p := _project()
	var step := p.ticks_per_step()
	var added: Array[NoteData] = []
	var errors := []
	var list = a.get("notes", [])
	if typeof(list) != TYPE_ARRAY:
		return {"error": "notes は配列にしてください"}
	for i in list.size():
		var n = list[i]
		if typeof(n) != TYPE_DICTIONARY:
			errors.append("%d: オブジェクトではありません" % i)
			continue
		var key := parse_key(n.get("key", ""))
		if key < 0:
			errors.append("%d: 音の高さが読めません (%s)" % [i, n.get("key", "")])
			continue
		var tick: int = int(n.tick) if n.has("tick") else roundi(float(n.get("step", 0)) * step)
		var length: int = int(n.length) if n.has("length") else roundi(float(n.get("length_steps", 1)) * step)
		var nd := NoteData.create(ch.id, maxi(0, tick), maxi(1, length), key, clampf(float(n.get("velocity", 0.8)), 0.0, 1.0))
		nd.reverse = bool(n.get("reverse", false))
		added.append(nd)
	var removed: Array[NoteData] = []
	if bool(a.get("clear_existing", false)):
		removed = pat.notes_for_channel(ch.id)
	ProjectMgr.edit_notes("AI: ノートの書き込み（%s）" % ch.name, pat, added, removed)
	var beyond := added.filter(func(n: NoteData) -> bool: return n.tick >= pat.length_ticks(p)).size()
	var r := {"added": added.size(), "removed": removed.size(), "pattern_length_ticks": pat.length_ticks(p)}
	if beyond > 0:
		r["warning"] = "%d 個のノートがパターンの長さより後ろにあり、鳴りません（update_pattern で bars を伸ばしてください）" % beyond
	if not errors.is_empty():
		r["errors"] = errors
	return r


func _t_remove_notes(a: Dictionary) -> Dictionary:
	var pat := _pattern(a)
	var ch := _channel(a)
	if pat == null or ch == null:
		return {"error": "パターンかチャンネルがありません"}
	var from := int(a.get("from_tick", -1))
	var to := int(a.get("to_tick", -1))
	var keys := []
	for k in a.get("keys", []):
		keys.append(parse_key(k))
	var removed: Array[NoteData] = []
	for n in pat.notes_for_channel(ch.id):
		if from >= 0 and n.tick < from:
			continue
		if to >= 0 and n.tick >= to:
			continue
		if not keys.is_empty() and not keys.has(n.key):
			continue
		removed.append(n)
	if not removed.is_empty():
		ProjectMgr.edit_notes("AI: ノートの削除（%s）" % ch.name, pat, [] as Array[NoteData], removed)
	return {"removed": removed.size()}


# ---- プレイリスト ----

func _t_add_clips(a: Dictionary) -> Dictionary:
	var p := _project()
	var bar := p.ticks_per_bar()
	var added: Array[ClipData] = []
	var errors := []
	var list = a.get("clips", [])
	if typeof(list) != TYPE_ARRAY:
		return {"error": "clips は配列にしてください"}
	for i in list.size():
		var c = list[i]
		if typeof(c) != TYPE_DICTIONARY:
			continue
		var start: int = int(c.start_tick) if c.has("start_tick") else roundi((float(c.get("start_bar", 1)) - 1.0) * bar)
		var clip := ClipData.create(maxi(0, int(c.get("track", 0))), maxi(0, start), 0)
		if c.has("automation_id"):
			if p.find_automation(int(c.automation_id)) == null:
				errors.append("%d: オートメーションがありません" % i)
				continue
			clip.automation_id = int(c.automation_id)
		else:
			if p.find_pattern(int(c.get("pattern_id", -1))) == null:
				errors.append("%d: パターンがありません" % i)
				continue
			clip.pattern_id = int(c.pattern_id)
		if c.has("length_ticks"):
			clip.length_ticks = maxi(1, int(c.length_ticks))
		elif c.has("length_bars"):
			clip.length_ticks = maxi(1, roundi(float(c.length_bars) * bar))
		added.append(clip)
	if not added.is_empty():
		ProjectMgr.edit_clips("AI: クリップの配置", added, [] as Array[ClipData])
	var r := {"added": added.size()}
	if not errors.is_empty():
		r["errors"] = errors
	return r


func _t_remove_clips(a: Dictionary) -> Dictionary:
	var p := _project()
	var removed: Array[ClipData] = []
	if bool(a.get("all", false)):
		removed = p.clips.duplicate()
	else:
		for spec in a.get("clips", []):
			if typeof(spec) != TYPE_DICTIONARY:
				continue
			for c in p.clips:
				if c.track == int(spec.get("track", -1)) and c.start_tick == int(spec.get("start_tick", -1)) and not removed.has(c):
					removed.append(c)
	if not removed.is_empty():
		ProjectMgr.edit_clips("AI: クリップの削除", [] as Array[ClipData], removed)
	return {"removed": removed.size()}


func _t_update_playlist_track(a: Dictionary) -> Dictionary:
	var t := maxi(0, int(a.get("track", 0)))
	var p := _project()
	if t >= p.track_count:
		ProjectMgr.add_playlist_tracks(t + 1 - p.track_count)
	if a.has("name"):
		ProjectMgr.rename_playlist_track(t, str(a.name))
	if a.has("muted"):
		ProjectMgr.set_track_muted(t, bool(a.muted))
	return {"track": t, "name": p.track_name(t), "muted": p.is_track_muted(t)}


# ---- ミキサー・エフェクト ----

func _t_update_mixer_track(a: Dictionary) -> Dictionary:
	var i := int(a.get("track", -1))
	if i < 0 or i >= SongProject.MIXER_TRACKS:
		return {"error": "ミキサートラックは 0..%d" % (SongProject.MIXER_TRACKS - 1)}
	var vals := {}
	if a.has("volume"):
		vals["volume"] = clampf(float(a.volume), 0.0, MixerTrackData.MAX_GAIN)
	if a.has("pan"):
		vals["pan"] = clampf(float(a.pan), -1.0, 1.0)
	if not vals.is_empty():
		ProjectMgr.update_mixer_track(i, vals)
	if a.has("muted"):
		ProjectMgr.set_mixer_muted(i, bool(a.muted))
	if a.has("name") and i > 0:
		ProjectMgr.rename_mixer_track(i, str(a.name))
	var t := _project().mixer_track(i)
	return {"track": i, "name": t.display_name(i), "volume": t.volume, "pan": t.pan, "muted": t.muted}


func _t_add_effect(a: Dictionary) -> Dictionary:
	var i := int(a.get("track", -1))
	var type := str(a.get("type", ""))
	if i < 0 or i >= SongProject.MIXER_TRACKS:
		return {"error": "ミキサートラックは 0..%d" % (SongProject.MIXER_TRACKS - 1)}
	if not EffectCatalog.has_type(type):
		return {"error": "エフェクトの種類がありません: %s" % type}
	if _project().mixer_track(i).effects.size() >= ProjectMgr.MAX_EFFECTS:
		return {"error": "1 トラックのエフェクトは %d 個まで" % ProjectMgr.MAX_EFFECTS}
	var e := ProjectMgr.add_effect(i, type)
	var r := _apply_effect_params(e, a.get("params", {}))
	r["effect_id"] = e.id
	return r


func _apply_effect_params(e: EffectData, p_params) -> Dictionary:
	var unknown := []
	if typeof(p_params) == TYPE_DICTIONARY:
		for k in p_params:
			if EffectCatalog.param_info(e.type, str(k)).is_empty():
				unknown.append(k)
			else:
				ProjectMgr.set_effect_param(e, str(k), float(p_params[k]))
	var r := {"effect_id": e.id, "type": e.type, "enabled": e.enabled, "params": e.params}
	if not unknown.is_empty():
		r["unknown_params"] = unknown
	return r


func _t_set_effect(a: Dictionary) -> Dictionary:
	var found := _project().find_effect(int(a.get("effect_id", -1)))
	if found.is_empty():
		return {"error": "エフェクトがありません"}
	var e: EffectData = found[1]
	if a.has("enabled"):
		ProjectMgr.set_effect_enabled(e, bool(a.enabled))
	return _apply_effect_params(e, a.get("params", {}))


func _t_remove_effect(a: Dictionary) -> Dictionary:
	var found := _project().find_effect(int(a.get("effect_id", -1)))
	if found.is_empty():
		return {"error": "エフェクトがありません"}
	ProjectMgr.remove_effect(found[0], found[1])
	return {"removed": int(a.effect_id)}


# ---- オートメーション ----

func _t_create_automation(a: Dictionary) -> Dictionary:
	var p := _project()
	var target_in = a.get("target", {})
	if typeof(target_in) != TYPE_DICTIONARY:
		return {"error": "target はオブジェクトにしてください"}
	var target := {"kind": str(target_in.get("kind", ""))}
	for k in ["track", "effect_id", "channel_id"]:
		if target_in.has(k):
			target[k] = int(target_in[k])
	if target_in.has("param"):
		target["param"] = str(target_in.param)
	if not AutomationTarget.exists(p, target):
		return {"error": "対象がありません: %s（get_catalog の automation_targets）" % JSON.stringify(target)}
	var info := AutomationTarget.info(p, target)
	if info.is_empty():
		return {"error": "対象のパラメータがありません"}
	var pts := _automation_points(a, info)
	if pts.is_empty():
		return {"error": "points が空です"}
	var bar := p.ticks_per_bar()
	var start := roundi((float(a.get("start_bar", 1)) - 1.0) * bar)
	var auto := ProjectMgr.create_automation(target, maxi(0, start))
	if auto == null:
		return {"error": "作れませんでした"}
	var length := int(a.get("length_ticks", 0))
	if length <= 0:
		length = maxi(int(ceil(pts[pts.size() - 1].x / bar)) * bar, bar)
	ProjectMgr.set_automation_length(auto, length)
	ProjectMgr.set_automation_points(auto, pts)
	if a.has("name"):
		ProjectMgr.rename_automation(auto, str(a.name))
	# 置かれたクリップの位置・長さを指定に合わせる
	var clip: ClipData = null
	for c in p.clips:
		if c.automation_id == auto.id:
			clip = c
	if clip and (a.has("track") or a.has("clip_length_bars")):
		var old := ProjectMgr.clip_state(clip)
		if a.has("track"):
			clip.track = maxi(0, int(a.track))
			p.track_count = maxi(p.track_count, clip.track + 1)
		if a.has("clip_length_bars"):
			clip.length_ticks = maxi(1, roundi(float(a.clip_length_bars) * bar))
		ProjectMgr.commit_clip_states("AI: オートメーションのクリップ", [clip] as Array[ClipData], [old], [ProjectMgr.clip_state(clip)])
		ProjectMgr.notify_clips_changed()
	return {"automation_id": auto.id, "name": auto.name, "length_ticks": auto.length_ticks, "points": pts.size(),
		"clip": {"track": clip.track, "start_tick": clip.start_tick, "length_ticks": clip.effective_length(p)} if clip else null}


## points（実際の単位か 0..1）を 0..1 の点に直して並べる
func _automation_points(a: Dictionary, p_info: Dictionary) -> PackedVector2Array:
	var normalized := bool(a.get("normalized", false))
	var pts := PackedVector2Array()
	for pt in a.get("points", []):
		if typeof(pt) != TYPE_DICTIONARY:
			continue
		var v := float(pt.get("value", 0.0))
		pts.append(Vector2(maxf(0.0, float(pt.get("tick", 0))), clampf(v if normalized else AutomationTarget.value_to_norm(p_info, v), 0.0, 1.0)))
	return AutomationData.sorted_points(pts)


func _t_update_automation(a: Dictionary) -> Dictionary:
	var auto := _project().find_automation(int(a.get("automation_id", -1)))
	if auto == null:
		return {"error": "オートメーションがありません"}
	if a.has("length_ticks"):
		ProjectMgr.set_automation_length(auto, maxi(1, int(a.length_ticks)))
	if a.has("points"):
		var info := AutomationTarget.info(_project(), auto.target)
		if info.is_empty():
			return {"error": "対象がもうありません"}
		var pts := _automation_points(a, info)
		if pts.is_empty():
			return {"error": "points が空です"}
		ProjectMgr.set_automation_points(auto, pts)
	if a.has("name"):
		ProjectMgr.rename_automation(auto, str(a.name))
	return {"automation_id": auto.id, "name": auto.name, "length_ticks": auto.length_ticks, "points": auto.points.size()}


func _t_delete_automation(a: Dictionary) -> Dictionary:
	var auto := _project().find_automation(int(a.get("automation_id", -1)))
	if auto == null:
		return {"error": "オートメーションがありません"}
	ProjectMgr.delete_automation(auto)
	return {"removed": auto.id}


# ---- 再生・履歴・ファイル ----

func _t_transport(a: Dictionary) -> Dictionary:
	if a.has("pattern_id"):
		if _project().find_pattern(int(a.pattern_id)) == null:
			return {"error": "パターンがありません"}
		ProjectMgr.select_pattern(int(a.pattern_id))
	if a.has("mode"):
		AudioEngine.set_play_mode(AudioEngine.PlayMode.SONG if str(a.mode) == "song" else AudioEngine.PlayMode.PATTERN)
	match str(a.get("action", "")):
		"play":
			AudioEngine.play()
		"stop":
			AudioEngine.stop()
	return {"playing": AudioEngine.is_playing(), "mode": "song" if AudioEngine.play_mode == AudioEngine.PlayMode.SONG else "pattern",
		"pattern_id": ProjectMgr.current_pattern_id}


func _t_undo(a: Dictionary) -> Dictionary:
	var names := []
	for i in maxi(1, int(a.get("steps", 1))):
		var n := UndoMgr.undo()
		if n.is_empty():
			break
		names.append(n)
	return {"undone": names}


func _t_redo(a: Dictionary) -> Dictionary:
	var names := []
	for i in maxi(1, int(a.get("steps", 1))):
		if not UndoMgr.has_redo():
			break
		names.append(UndoMgr.redo())
	return {"redone": names}


func _t_save_project(a: Dictionary) -> Dictionary:
	var path := str(a.get("path", ""))
	if path.is_empty() and ProjectMgr.file_path.is_empty():
		return {"error": "まだ保存していないので path が必要です"}
	if not path.is_empty() and path.get_extension().to_lower() != "sfxproj":
		path += ".sfxproj"
	var err := ProjectMgr.save_project(path)
	if err != OK:
		return {"error": "保存できませんでした: %s" % error_string(err)}
	return {"saved": ProjectMgr.file_path}


func _render() -> SongRenderer:
	var renderer := SongRenderer.new(_project())
	while not renderer.step():
		await _tree.process_frame
	return renderer


func _t_export_audio(a: Dictionary) -> Dictionary:
	var path := str(a.get("path", ""))
	if path.is_empty():
		return {"error": "path が必要です"}
	path = AudioExporter.normalize_path(path)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var renderer: SongRenderer = await _render()
	var r := AudioExporter.write(path, renderer.frames, clampf(float(a.get("quality", AudioExporter.DEFAULT_QUALITY)), 0.0, 1.0), _project())
	if not r.ok:
		return {"error": r.error}
	var res := {"path": r.path, "seconds": snappedf(renderer.frames.size() / float(SongRenderer.RATE), 0.01)}
	if r.has("ksh"):
		res["ksh"] = r.ksh
		res["ksh_kept_existing"] = r.ksh_kept
		if r.ksh_kept:
			res["warning"] = r.warning
	if bool(a.get("tempo_list", true)) and not _project().tempo_changes.is_empty():
		var t := TempoReport.write(_project(), r.path)
		if not t.ok:
			return {"error": t.error}
		res["tempo_list"] = t.path
	return res


func _t_export_midi(a: Dictionary) -> Dictionary:
	var path := str(a.get("path", ""))
	if path.is_empty():
		return {"error": "path が必要です"}
	DirAccess.make_dir_recursive_absolute(MidiWriter.normalize_path(path).get_base_dir())
	var r := MidiWriter.write(_project(), path)
	if not r.ok:
		return {"error": r.error}
	return {"path": r.path, "tracks": r.tracks, "notes": r.notes}


func _t_import_midi(a: Dictionary) -> Dictionary:
	var path := str(a.get("path", ""))
	var m := MidiFile.load_file(path)
	if not m.error.is_empty():
		return {"error": m.error}
	var opts := {"name": path.get_file().get_basename(), "target_channel_id": int(a.get("into_channel_id", -1)),
		"section_bars": int(a.get("section_bars", 8)), "place": true}
	if opts.target_channel_id >= 0 and _project().find_channel(opts.target_channel_id) == null:
		return {"error": "チャンネルがありません"}
	var plan := MidiImporter.build(_project(), m, opts)
	if bool(a.get("match_tempo", true)):
		ProjectMgr.import_midi(plan, m.first_bpm(), m.tempo_changes(_project().ppq))
	else:
		ProjectMgr.import_midi(plan)
	return {"channels": plan.channels.map(func(c: ChannelData) -> int: return c.id), "patterns": plan.patterns.map(func(p: PatternData) -> int: return p.id),
		"clips": plan.clips.size(), "notes": plan.notes, "bars": plan.bars}
