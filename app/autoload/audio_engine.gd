extends Node
## 音声エンジン（SfxEngineStream）とトランスポートの管理。
## ProjectMgr の変更通知を受けて、サンプルの読み込みとシーケンスの再構築を自動で行う。

enum PlayMode { PATTERN, SONG } ## FL Studio の PAT / SONG

signal transport_changed(playing: bool)
signal play_mode_changed(mode: PlayMode)
signal song_start_changed(tick: int)
signal metronome_changed(on: bool)

const PREVIEW_SAMPLE_ID := 1_000_000 ## ブラウザでの試聴用
const PREVIEW_SYNTH_ID := 1_000_001 ## シンセのプリセットの試聴用（メニューで選んでいる間）
const PREVIEW_GM_ID := 1_000_002 ## GM 音源の楽器の試聴用（メニューで選んでいる間）
const SYNTH_PREVIEW_DELAY := 0.12 ## メニューの上をなぞっただけで次々鳴らないよう、止まってから鳴らすまでの秒数

var stream := SfxEngineStream.new()
var play_mode := PlayMode.PATTERN

var _player := AudioStreamPlayer.new()
var _playing := false
var _loaded := {} # channel_id -> 読み込んだときの設定（変化を検出するため）
var song_start_tick := 0 ## SONG モードで再生を始める位置（プレイリストのルーラーで指定）
var _play_started_msec := 0
var _loop_start := 0
var _loop_end := 0
var _preview_path := ""
## オートメーションが付いている対象（AutomationTarget.key の集合）が変わった
signal automation_targets_changed
## SONG の再生中、オートメーションで動いている今の値が変わった（止まったときも 1 回。live_values が空になる）
signal automation_live_changed
var automated_keys := {} ## AutomationTarget.key -> true
var live_values := {} ## AutomationTarget.key -> 今の値（実際の単位）。SONG の再生中だけ
var _live_lanes := [] # [[key, 点, パラメータの定義]]
var _arps := {} # チャンネル id -> エンジンに送ったアルペジエーターの設定
var _synth_preview_timer := Timer.new()
var _synth_preview_name := ""
var _automation_active := false
var metronome := false ## 再生中に拍ごとにクリックを鳴らす（書き出しには入らない）
var _count_in_ticks := 0 ## 今回の再生のカウントインの長さ（tick）。0 ならカウントインなし
var _count_in_clicks := false ## カウントインの間だけ、メトロノームがオフでもクリックを鳴らしている
var _count_in_seen := false ## カウントイン中の位置（範囲の手前）を一度見たか
var _fx_signatures := {} # トラック番号 -> エフェクトの並び（id と種類）。構造が変わったときだけエンジンへ送る


func _ready() -> void:
	# 音量・エフェクトはエンジン内のミキサーで処理する（書き出しと同じ音にするため）。
	# Godot の Bus には何も挿さない。
	_player.stream = stream
	_player.name = "EnginePlayer"
	add_child(_player)
	_player.play()
	_synth_preview_timer.one_shot = true
	_synth_preview_timer.timeout.connect(func() -> void: preview_synth_preset(_synth_preview_name))
	add_child(_synth_preview_timer)
	metronome = bool(AppSettings.get_value("transport", "metronome", false))
	stream.set_metronome(metronome)
	stream.set_metronome_volume(0.5)

	ProjectMgr.project_replaced.connect(_on_project_replaced)
	ProjectMgr.project_changed.connect(_on_project_changed)
	ProjectMgr.current_pattern_changed.connect(_rebuild_sequence)
	ProjectMgr.effect_param_previewed.connect(func(e: EffectData, p_name: String, v: float) -> void:
		stream.set_effect_param(e.id, p_name, v))
	ProjectMgr.synth_param_previewed.connect(func(ch: ChannelData, p_name: String, v: float) -> void:
		stream.set_synth_param(ch.id, p_name, v))
	_on_project_replaced()


# ------------------------------------------------------------
# トランスポート
# ------------------------------------------------------------

func is_playing() -> bool:
	return _playing


## p_count_in: 録音がオフでも 1 小節カウントしてから始める（マイクの録音用）
func play(p_count_in := false) -> void:
	if _playing:
		return
	# 録音のカウントイン: 1 小節前から再生する（負の位置の間はエンジンがクリックだけ鳴らす）
	_count_in_ticks = ProjectMgr.project.ticks_per_bar() if p_count_in or LiveInput.wants_count_in() else 0
	# 負の位置のクリックはエンジンが必ず鳴らす。ループ範囲の手前（0 以降）から始まるときは、その間だけメトロノームを鳴らす
	_count_in_clicks = _count_in_ticks > 0 and _start_tick() > 0
	_count_in_seen = false
	if _count_in_clicks:
		stream.set_metronome(true)
	stream.transport_seek(_start_tick() - _count_in_ticks)
	stream.transport_play()
	_play_started_msec = Time.get_ticks_msec()
	_playing = true
	transport_changed.emit(true)


func _process(_delta: float) -> void:
	_update_live_values()
	if not _count_in_clicks:
		return
	# 再生を始めた直後は、位置がまだ前回のまま（次のミックスで変わる）ことがある。一度手前にいるのを見てから、頭に着いたら止める
	if stream.get_position_tick() < _start_tick():
		_count_in_seen = true
	elif _count_in_seen:
		_end_count_in_clicks()


## 再生中のオートメーションの値を、聞こえている位置で求める（つまみの表示用。計算はエンジンと同じ）
func _update_live_values() -> void:
	if not (_playing and _automation_active and play_mode == PlayMode.SONG):
		if not live_values.is_empty():
			live_values = {}
			automation_live_changed.emit()
		return
	var tick := get_display_tick()
	var now := {}
	for l in _live_lanes:
		now[l[0]] = AutomationTarget.norm_to_value(l[2], AutomationTarget.eval_points(l[1], tick))
	live_values = now
	automation_live_changed.emit()


func _refresh_automated_keys() -> void:
	var keys := AutomationTarget.automated_keys(ProjectMgr.project)
	if keys != automated_keys:
		automated_keys = keys
		automation_targets_changed.emit()


func _end_count_in_clicks() -> void:
	_count_in_clicks = false
	stream.set_metronome(metronome)


## FL Studio と同じく、停止すると開始位置に戻る
func stop() -> void:
	if not _playing:
		return
	stream.transport_stop()
	if _count_in_clicks:
		_end_count_in_clicks()
	stream.transport_seek(_start_tick())
	_restore_automated_values()
	_playing = false
	transport_changed.emit(false)


## パターンの長さで音を止めるか（PC ごとの設定）
func set_cut_at_pattern_end(p_on: bool) -> void:
	AppSettings.set_value("playback", "cut_at_pattern_end", p_on)
	_rebuild_sequence()


func set_metronome(p_on: bool) -> void:
	if metronome == p_on:
		return
	metronome = p_on
	stream.set_metronome(p_on)
	AppSettings.set_value("transport", "metronome", p_on)
	metronome_changed.emit(p_on)


## カウントインの残りの拍数（聞こえている位置で。カウントイン中でなければ 0）
func count_in_beats_left() -> int:
	if not _playing or _count_in_ticks <= 0:
		return 0
	var t := _raw_display_tick() - _start_tick()
	if t >= 0.0 or t < -_count_in_ticks - 1:
		return 0
	return ceili(-t / ProjectMgr.project.ticks_per_beat())


func _raw_display_tick() -> float:
	return tempo_map().tick_after(stream.get_position_tick(), -AudioServer.get_output_latency())


## 今の再生のしかたでの tick と秒の行き来。SONG は曲の途中のテンポの切り替えを反映し、PAT は曲の最初のテンポだけ
func tempo_map() -> TempoMap:
	var p := ProjectMgr.project
	return p.tempo_map() if play_mode == PlayMode.SONG else TempoMap.new(p.bpm, p.ppq)


## いま聞こえている位置を、再生を始める位置から数えた秒（カウントイン中は負）。マイクの録音と曲の位置を合わせる用
func heard_seconds() -> float:
	var sec := tempo_map().seconds_between(_start_tick(), stream.get_position_tick())
	return sec + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency()


## 再生を始める位置からループの終わりまでの秒数
func seconds_to_loop_end() -> float:
	return tempo_map().seconds_between(_start_tick(), _loop_end)


func toggle_play() -> void:
	if _playing:
		stop()
	else:
		play()


func set_play_mode(p_mode: PlayMode) -> void:
	if p_mode == play_mode:
		return
	play_mode = p_mode
	_rebuild_sequence()
	if _playing:
		stream.transport_seek(_start_tick())
	play_mode_changed.emit(p_mode)


## 画面表示用の再生位置（tick）。出力レイテンシ分だけ戻して、聞こえている位置に合わせる
func get_display_tick() -> float:
	if not _playing:
		return 0.0
	var map := tempo_map()
	var t := map.tick_after(stream.get_position_tick(), -AudioServer.get_output_latency())
	# ループの先頭に戻った直後は、レイテンシ分だけループの終わり側を指す
	# （再生を始めた直後はまだ一周していないので、戻さずに 0 側へ丸める）
	var since_start := (Time.get_ticks_msec() - _play_started_msec) / 1000.0
	if _count_in_ticks > 0:
		# カウントイン中（とその直後）は開始位置に留め、ループの終わり側へ回さない
		var count_in_sec := map.seconds_between(_start_tick() - _count_in_ticks, _start_tick())
		if since_start < count_in_sec + AudioServer.get_output_latency() + 0.05:
			return maxf(float(_start_tick()), t)
	if since_start <= AudioServer.get_output_latency() + 0.05:
		return maxf(float(_start_tick()), t)
	# （ループの手前から再生しているとき = エンジンの位置もまだ手前のときは、そのまま）
	if t < _loop_start and _loop_end > _loop_start and stream.get_position_tick() >= _loop_start:
		# 先頭を過ぎた分の秒だけ、ループの終わりから戻す（テンポの切り替えがあっても合うように秒で数える）
		t = map.tick_after(_loop_end, map.seconds_between(_loop_start, stream.get_position_tick()) - AudioServer.get_output_latency())
	return maxf(0.0, t)


# ------------------------------------------------------------
# 試聴
# ------------------------------------------------------------

## p_length_ticks < 0 なら 8 分音符、p_velocity < 0 なら 1.0（チャンネル音量は常に掛かる）。重ねたチャンネルも一緒に鳴らす
func preview_channel(p_channel: ChannelData, p_key := 60, p_length_ticks := -1, p_velocity := -1.0, p_reverse := false) -> void:
	var length := p_length_ticks if p_length_ticks >= 0 else ProjectMgr.project.ppq / 2
	var vel := p_velocity if p_velocity >= 0.0 else 1.0
	for ch in ProjectMgr.project.sounding_channels(p_channel):
		stream.preview_note(ch.id, p_key, vel * ch.volume, length, ch.mixer_track, vel, p_reverse)


## シンセのプリセットを、チャンネルを作らずに 1 拍鳴らす（ベースは低い音で）
func preview_synth_preset(p_name: String) -> void:
	_synth_preview_timer.stop()
	if not SynthCatalog.preset_names().has(p_name):
		return
	stream.set_synth(PREVIEW_SYNTH_ID, SynthCatalog.preset_params(p_name))
	stream.preview_note(PREVIEW_SYNTH_ID, synth_preview_key(p_name), 0.8, ProjectMgr.project.ppq)


## メニューの項目にマウスが乗ったとき用。少し止まってから鳴らす（なぞっている途中の項目は鳴らさない）
func preview_synth_preset_soon(p_name: String) -> void:
	_synth_preview_name = p_name
	_synth_preview_timer.start(SYNTH_PREVIEW_DELAY)


## メニューを閉じた・プリセット以外の項目に移ったとき
func cancel_synth_preview() -> void:
	_synth_preview_timer.stop()


# ---- GM 音源の楽器の試聴（メニューの項目にマウスが乗ったとき）----
# 録音の展開は重い（ピアノで約 1 秒）ので、別のスレッドで先読みし、済んだら鳴らす。最近の数個はすぐ鳴る
var _gm_want := [] ## 鳴らしたい [bank, program]（空なら鳴らさない）
var _gm_thread: Thread
var _gm_timer: Timer


func preview_gm_soon(p_bank: int, p_program: int) -> void:
	if not GmCatalog.is_available():
		return
	if _gm_timer == null:
		_gm_timer = Timer.new()
		_gm_timer.one_shot = true
		_gm_timer.timeout.connect(_gm_start_prepare)
		add_child(_gm_timer)
	_gm_want = [p_bank, p_program]
	_gm_timer.start(SYNTH_PREVIEW_DELAY)


func cancel_gm_preview() -> void:
	_gm_want = []
	if _gm_timer:
		_gm_timer.stop()


## 先読み中なら、終わってから今の _gm_want を読む
func _gm_start_prepare() -> void:
	if _gm_want.is_empty() or (_gm_thread != null and _gm_thread.is_alive()):
		return
	if _gm_thread != null:
		_gm_thread.wait_to_finish()
	var want := _gm_want.duplicate()
	var path := SoundPacks.resolve(GmCatalog.PATH)
	_gm_thread = Thread.new()
	_gm_thread.start(func() -> void:
		SfxEngineStream.prepare_soundfont(path, want[0], want[1])
		_gm_prepared.call_deferred(want))


func _gm_prepared(p_bp: Array) -> void:
	if _gm_thread != null:
		_gm_thread.wait_to_finish()
		_gm_thread = null
	if _gm_want.is_empty():
		return
	if _gm_want != p_bp:
		_gm_start_prepare() # 待っている間に別の楽器に移った
		return
	_gm_want = []
	if stream.load_soundfont(PREVIEW_GM_ID, SoundPacks.resolve(GmCatalog.PATH), p_bp[0], p_bp[1]) > 0:
		stream.preview_note(PREVIEW_GM_ID, GmCatalog.preview_key(p_bp[0], p_bp[1]), 0.8, ProjectMgr.project.ppq)


func _exit_tree() -> void:
	if _gm_thread != null:
		_gm_thread.wait_to_finish()


static func synth_preview_key(p_name: String) -> int:
	return 36 if p_name.containsn("bass") else 60


func preview_file(p_path: String) -> void:
	if SfzInstrument.is_sfz(p_path):
		if p_path != _preview_path:
			if SfzInstrument.load_into(stream, PREVIEW_SAMPLE_ID, p_path) == 0:
				return
			_preview_path = p_path
		# 生楽器は 1 拍鳴らして離す（ロングトーンの録音は長いので）
		stream.preview_note(PREVIEW_SAMPLE_ID, SfzInstrument.preview_key(p_path), 0.8, ProjectMgr.project.ppq)
		return
	if p_path != _preview_path:
		if not stream.load_sample(PREVIEW_SAMPLE_ID, p_path, 60, true):
			return
		_preview_path = p_path
	stream.preview_note(PREVIEW_SAMPLE_ID, 60, 0.8)


## まだチャンネルにしていない録音を鳴らす。p_channel は音の設定だけを使う（プロジェクトには入れない）
func preview_take(p_channel: ChannelData) -> void:
	p_channel.id = PREVIEW_SAMPLE_ID
	_preview_path = "" # ブラウザの試聴が、読み込み済みだと思わないように
	if ChannelLoader.load(stream, p_channel):
		stream.preview_note(PREVIEW_SAMPLE_ID, p_channel.root_key, p_channel.volume)


## サンプルの一部（編集した後の音の 0..1）を 1 回だけ鳴らす。チョップ・逆再生・フェードは掛けない。鳴る長さ（秒）を返す。
## p_voice_notes を渡すと、まだ確定していない歌の直し（ドラッグの途中）で鳴らす
func preview_part(p_channel: ChannelData, p_from: float, p_to: float, p_voice_notes: Variant = null) -> float:
	var c := ChannelData.new()
	for k in ["sample_path", "root_key", "volume", "release"] + ChannelData.EDIT_DEFAULTS.keys():
		c.set(k, p_channel.get(k))
	if p_voice_notes != null:
		c.voice_notes = p_voice_notes
	c.one_shot = true
	c.slices = []
	c.reverse = false
	c.fade_in = 3.0 # 途中から鳴らしてもプツッといわないように
	c.fade_out = 3.0
	c.sample_start = p_from
	c.sample_end = p_to
	preview_take(c)
	return (p_to - p_from) * float(stream.get_sample_info(SoundPacks.resolve(c.sample_path)).get("seconds", 0.0)) * c.length_factor()


func stop_preview() -> void:
	stream.unload_sample(PREVIEW_SAMPLE_ID)
	_preview_path = ""


# ------------------------------------------------------------
# プロジェクトとの同期
# ------------------------------------------------------------

func _on_project_replaced() -> void:
	_refresh_automated_keys()
	stop()
	song_start_tick = 0
	for id in _loaded:
		stream.unload_sample(id)
	_loaded.clear()
	_arps.clear()
	stream.set_ppq(ProjectMgr.project.ppq)
	stream.set_tempo(ProjectMgr.project.bpm)
	_sync_meter()
	_fx_signatures.clear()
	_sync_samples()
	_sync_mixer()
	_rebuild_sequence()


func _on_project_changed(p_kind: StringName) -> void:
	_refresh_automated_keys()
	match p_kind:
		ProjectMgr.KIND_TEMPO:
			stream.set_tempo(ProjectMgr.project.bpm)
			_sync_tempo_map()
			_sync_meter()
		ProjectMgr.KIND_CHANNELS:
			_sync_samples()
			_rebuild_sequence()
		ProjectMgr.KIND_MIXER:
			_sync_mixer()
			_rebuild_automation() # エフェクトを足し直すと id が変わるので
		ProjectMgr.KIND_AUTOMATION:
			_rebuild_automation()
		_:
			_rebuild_sequence()


func _sync_meter() -> void:
	stream.set_meter(ProjectMgr.project.beats_per_bar, ProjectMgr.project.ticks_per_beat())


func _sync_samples() -> void:
	var alive := {}
	for ch in ProjectMgr.project.channels:
		alive[ch.id] = true
		if ch.is_synth():
			_arps[ch.id] = ch.arp_values()
			# 音色のオブジェクトはエンジン側で持ち続けるので、毎回まとめて値を送ってよい
			ChannelLoader.load(stream, ch)
			_loaded[ch.id] = ["synth"]
			continue
		var key := ChannelLoader.signature(ch)
		if _loaded.get(ch.id) == key:
			if _arps.get(ch.id) != ch.arp_values(): # アルペジエーターだけ変わった（音は読み直さない）
				stream.set_arp(ch.id, ch.arp_options())
				_arps[ch.id] = ch.arp_values()
			continue
		_arps[ch.id] = ch.arp_values()
		ChannelLoader.load(stream, ch)
		_loaded[ch.id] = key
	for id in _loaded.keys():
		if not alive.has(id):
			stream.unload_sample(id)
			_loaded.erase(id)


## サンプルを全部読み込み直す（音源を入れた・消したとき。パスは同じでも中身の場所が変わるため）
func reload_samples() -> void:
	for id in _loaded:
		stream.unload_sample(id)
	_loaded.clear()
	_arps.clear()
	_preview_path = ""
	_sync_samples()


## 再生中・停止中を問わず、SONG モードの開始位置を決める。再生中ならそこへ飛ぶ
func set_song_start(p_tick: int) -> void:
	song_start_tick = maxi(0, p_tick)
	if _playing and play_mode == PlayMode.SONG:
		stream.transport_seek(song_start_tick)
	song_start_changed.emit(song_start_tick)


func _start_tick() -> int:
	if play_mode == PlayMode.SONG:
		return song_start_tick
	var pat := ProjectMgr.current_pattern()
	return pat.play_range(ProjectMgr.project).x if pat else 0


## 現在のループ範囲 [start, end)（テスト・表示用）
func loop_range() -> Vector2i:
	return Vector2i(_loop_start, _loop_end)


func _rebuild_sequence() -> void:
	var p := ProjectMgr.project
	var events: Array
	if play_mode == PlayMode.SONG:
		events = SequenceCompiler.compile_song(p)
		if p.has_song_loop():
			_loop_start = p.loop_start
			_loop_end = p.loop_end
		else:
			_loop_start = 0
			_loop_end = p.song_length_ticks()
	else:
		var pat := ProjectMgr.current_pattern()
		events = SequenceCompiler.compile_pattern(p, pat)
		var r := pat.play_range(p) if pat else Vector2i(0, p.ticks_per_bar())
		_loop_start = r.x
		_loop_end = r.y
	stream.set_sequence(events)
	_sync_tempo_map()
	# PAT のループの切れ目で鳴っている音も止める（設定。SONG のループ範囲では止めない）
	stream.set_loop(_loop_start, _loop_end, true, play_mode == PlayMode.PATTERN and SequenceCompiler.cut_at_pattern_end())
	if _playing and play_mode == PlayMode.PATTERN:
		# 再生中にループ範囲やパターンの長さを変えて、範囲の外にいることになったら、範囲の頭へ飛ぶ
		# （終わりより後ろにいると、エンジンは折り返さずに進み続けるため）
		var pos := stream.get_position_tick()
		if pos >= _loop_end or (pos < _loop_start and _count_in_ticks == 0):
			_count_in_ticks = 0
			_play_started_msec = Time.get_ticks_msec()
			stream.transport_seek(_loop_start)
	_rebuild_automation()


## 曲の途中のテンポの切り替えは SONG だけ（PAT は曲の最初のテンポで回す）
func _sync_tempo_map() -> void:
	stream.set_tempo_map(tempo_map().to_engine())


## オートメーションは SONG モードの再生中だけかける（PAT モードではかけない）
func _rebuild_automation() -> void:
	var was_active := _automation_active
	if play_mode == PlayMode.SONG:
		var lanes := SequenceCompiler.compile_automation(ProjectMgr.project)
		stream.set_automation(lanes)
		_automation_active = not lanes.is_empty()
		_live_lanes = lanes.map(func(l: Dictionary) -> Array:
			var t: Dictionary = ProjectMgr.project.automations.filter(func(a: AutomationData) -> bool: return AutomationTarget.key(a.target) == l.key)[0].target
			return [l.key, l.points, AutomationTarget.info(ProjectMgr.project, t)])
	else:
		stream.set_automation([])
		_automation_active = false
		_live_lanes = []
	if was_active and not _automation_active:
		_restore_automated_values()


## オートメーションで動いた値（ミキサー・エフェクト・シンセ）を、プロジェクトの値に戻す
func _restore_automated_values() -> void:
	_sync_samples()
	_sync_mixer()


## ミキサートラックの音量・パン・ミュート（ソロを反映）とエフェクトをエンジンへ送る
func _sync_mixer() -> void:
	var p := ProjectMgr.project
	var any_solo := false
	for i in range(1, SongProject.MIXER_TRACKS):
		any_solo = any_solo or p.mixer_tracks[i].solo
	for i in SongProject.MIXER_TRACKS:
		var t := p.mixer_tracks[i]
		# ソロがあれば、ソロでないインサートを黙らせる（マスターは常に鳴らす）
		var muted := t.muted or (any_solo and i > 0 and not t.solo)
		stream.set_track_params(i, t.volume, t.pan, muted)
		var sig := []
		for e in t.effects:
			sig.append([e.id, e.type])
		if _fx_signatures.get(i) != sig:
			_fx_signatures[i] = sig
			var arr := []
			for e in t.effects:
				arr.append(e.to_engine())
			stream.set_track_effects(i, arr)
		else:
			for e in t.effects:
				stream.set_effect_enabled(e.id, e.enabled)
				for k in e.params:
					stream.set_effect_param(e.id, k, e.params[k])


## レベルメーター用。前回呼んでからのピーク（L, R）
func take_track_peak(p_index: int) -> Vector2:
	return stream.get_track_peak(p_index)
