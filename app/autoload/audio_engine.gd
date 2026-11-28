extends Node
## 音声エンジン（SfxEngineStream）とトランスポートの管理。
## ProjectMgr の変更通知を受けて、サンプルの読み込みとシーケンスの再構築を自動で行う。

enum PlayMode { PATTERN, SONG } ## FL Studio の PAT / SONG

signal transport_changed(playing: bool)
signal play_mode_changed(mode: PlayMode)

const PREVIEW_SAMPLE_ID := 1_000_000 ## ブラウザでの試聴用

var stream := SfxEngineStream.new()
var play_mode := PlayMode.PATTERN

var _player := AudioStreamPlayer.new()
var _playing := false
var _loaded := {} # channel_id -> 読み込んだときの設定（変化を検出するため）
var _loop_length := 0
var _preview_path := ""


func _ready() -> void:
	# ミキサー（フェーズ5）ができるまでの音割れ対策。マスターにリミッターを入れておく
	if AudioServer.get_bus_effect_count(0) == 0:
		var limiter := AudioEffectHardLimiter.new()
		limiter.ceiling_db = -0.3
		AudioServer.add_bus_effect(0, limiter)

	_player.stream = stream
	_player.name = "EnginePlayer"
	add_child(_player)
	_player.play()

	ProjectMgr.project_replaced.connect(_on_project_replaced)
	ProjectMgr.project_changed.connect(_on_project_changed)
	ProjectMgr.current_pattern_changed.connect(_rebuild_sequence)
	_on_project_replaced()


# ------------------------------------------------------------
# トランスポート
# ------------------------------------------------------------

func is_playing() -> bool:
	return _playing


func play() -> void:
	if _playing:
		return
	stream.transport_seek(0)
	stream.transport_play()
	_playing = true
	transport_changed.emit(true)


## FL Studio と同じく、停止すると先頭に戻る
func stop() -> void:
	if not _playing:
		return
	stream.transport_stop()
	stream.transport_seek(0)
	_playing = false
	transport_changed.emit(false)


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
		stream.transport_seek(0)
	play_mode_changed.emit(p_mode)


## 画面表示用の再生位置（tick）。出力レイテンシ分だけ戻して、聞こえている位置に合わせる
func get_display_tick() -> float:
	if not _playing:
		return 0.0
	var p := ProjectMgr.project
	var ticks_per_sec := p.bpm * p.ppq / 60.0
	var t := stream.get_position_tick() - AudioServer.get_output_latency() * ticks_per_sec
	if t < 0.0 and _loop_length > 0:
		t += _loop_length
	return maxf(0.0, t)


# ------------------------------------------------------------
# 試聴
# ------------------------------------------------------------

## p_length_ticks < 0 なら 8 分音符、p_velocity < 0 なら 1.0（チャンネル音量は常に掛かる）
func preview_channel(p_channel: ChannelData, p_key := 60, p_length_ticks := -1, p_velocity := -1.0) -> void:
	var length := p_length_ticks if p_length_ticks >= 0 else ProjectMgr.project.ppq / 2
	var vel := p_velocity if p_velocity >= 0.0 else 1.0
	stream.preview_note(p_channel.id, p_key, vel * p_channel.volume, length)


func preview_file(p_path: String) -> void:
	if p_path != _preview_path:
		if not stream.load_sample(PREVIEW_SAMPLE_ID, p_path, 60, true):
			return
		_preview_path = p_path
	stream.preview_note(PREVIEW_SAMPLE_ID, 60, 0.8)


# ------------------------------------------------------------
# プロジェクトとの同期
# ------------------------------------------------------------

func _on_project_replaced() -> void:
	stop()
	for id in _loaded:
		stream.unload_sample(id)
	_loaded.clear()
	stream.set_ppq(ProjectMgr.project.ppq)
	stream.set_tempo(ProjectMgr.project.bpm)
	_sync_samples()
	_rebuild_sequence()


func _on_project_changed(p_kind: StringName) -> void:
	match p_kind:
		ProjectMgr.KIND_TEMPO:
			stream.set_tempo(ProjectMgr.project.bpm)
		ProjectMgr.KIND_CHANNELS:
			_sync_samples()
			_rebuild_sequence()
		_:
			_rebuild_sequence()


func _sync_samples() -> void:
	var alive := {}
	for ch in ProjectMgr.project.channels:
		alive[ch.id] = true
		var key := [ch.sample_path, ch.root_key, ch.one_shot, ch.release]
		if _loaded.get(ch.id) == key:
			continue
		if ch.sample_path.is_empty() or not stream.load_sample(ch.id, ch.sample_path, ch.root_key, ch.one_shot, ch.release):
			stream.unload_sample(ch.id)
		_loaded[ch.id] = key
	for id in _loaded.keys():
		if not alive.has(id):
			stream.unload_sample(id)
			_loaded.erase(id)


func _rebuild_sequence() -> void:
	var p := ProjectMgr.project
	var events: Array
	if play_mode == PlayMode.SONG:
		events = SequenceCompiler.compile_song(p)
		_loop_length = p.song_length_ticks()
	else:
		var pat := ProjectMgr.current_pattern()
		events = SequenceCompiler.compile_pattern(p, pat)
		_loop_length = pat.length_ticks(p) if pat else p.ticks_per_bar()
	stream.set_sequence(events)
	stream.set_loop(0, _loop_length, true)
