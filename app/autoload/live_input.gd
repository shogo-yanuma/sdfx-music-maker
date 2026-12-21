extends Node
## 鍵盤での演奏と録音（MIDI キーボード・PC のキーボード）。
## 選択中のチャンネルを鳴らす。録音中（● 録音 が点いていて PAT で再生中）は、離した時点で現在のパターンにノートを書き込み、
## 停止したときに 1 回の Undo にまとめる。

signal recording_changed(on: bool)
signal settings_changed ## PC キーボード・オクターブ・スナップ・MIDI デバイスの変化
signal live_note(key: int, on: bool) ## 鍵盤が押された／離された（画面の鍵盤を光らせる用）

## PC キーボードの並び（physical_keycode → base_octave の C からの半音）。下の段が 1 オクターブ目、上の段が 2 オクターブ目
const PC_KEYS := {
	KEY_Z: 0, KEY_S: 1, KEY_X: 2, KEY_D: 3, KEY_C: 4, KEY_V: 5, KEY_G: 6, KEY_B: 7, KEY_H: 8, KEY_N: 9, KEY_J: 10, KEY_M: 11,
	KEY_COMMA: 12, KEY_L: 13, KEY_PERIOD: 14, KEY_SEMICOLON: 15, KEY_SLASH: 16,
	KEY_Q: 12, KEY_2: 13, KEY_W: 14, KEY_3: 15, KEY_E: 16, KEY_R: 17, KEY_5: 18, KEY_T: 19, KEY_6: 20, KEY_Y: 21, KEY_7: 22, KEY_U: 23,
	KEY_I: 24, KEY_9: 25, KEY_O: 26, KEY_0: 27, KEY_P: 28,
}
const PC_VELOCITY := 0.8
const MIN_OCTAVE := 0
const MAX_OCTAVE := 8

var recording := false
var pc_keyboard := false ## PC のキーボードで演奏する（オンの間は文字キーを鍵盤として使う）
var octave := 3 ## PC キーボードの下の段の Z が C3 (= MIDI 48)
var quantize := true ## 録音したノートの始まりと長さを 16 分音符に合わせる
var count_in := true ## 録音で再生を始める前に 1 小節カウントする
## 鍵盤の強さの感じ方（MIDI キーボード）。0: そのまま / 1: 強め / 2: とても強め（重い鍵盤向け）/ 3: いつも最大
var velocity_curve := 0
const VELOCITY_CURVES := ["そのまま", "強め（軽く弾いても大きめに鳴る）", "とても強め（鍵盤が重い・普段 50〜60 くらいのとき）", "いつも最大（強さを無視）"]
var last_midi_velocity := -1 ## 最後に受けた MIDI のベロシティ（0..127。表示用）
var midi_devices := PackedStringArray()
var _midi_opened := false # macOS で MIDI 入力を開いたか（rescan_midi を参照）

var _held := {} # 入力元（"midi:60" / "pc:90"）-> {channel_id, key, velocity, start}
var _take: Array[NoteData] = [] # この録音で書き込んだノート（停止で 1 回の Undo にする）
var _take_pattern: PatternData


func _ready() -> void:
	pc_keyboard = bool(AppSettings.get_value("input", "pc_keyboard", false))
	octave = clampi(int(AppSettings.get_value("input", "octave", 3)), MIN_OCTAVE, MAX_OCTAVE)
	quantize = bool(AppSettings.get_value("input", "quantize", true))
	count_in = bool(AppSettings.get_value("input", "count_in", true))
	velocity_curve = clampi(int(AppSettings.get_value("input", "velocity_curve", 0)), 0, VELOCITY_CURVES.size() - 1)
	AudioEngine.transport_changed.connect(func(playing: bool) -> void:
		if not playing:
			release_all()
			commit_take())
	ProjectMgr.current_pattern_changed.connect(commit_take)
	ProjectMgr.project_replaced.connect(func() -> void:
		release_all()
		_take.clear()
		_take_pattern = null)
	rescan_midi()


# ------------------------------------------------------------
# 設定
# ------------------------------------------------------------

func rescan_midi() -> void:
	# ヘッドレス（テスト）では本物の MIDI キーボードを開かない（演奏した音がテストに入ってしまう）
	if DisplayServer.get_name() == "headless":
		midi_devices = PackedStringArray()
		settings_changed.emit()
		return
	if OS.has_feature("macos"):
		# macOS の CoreMIDI ドライバは一度閉じると開き直せない（"MIDIDriverCoreMidi cannot be reopened" で失敗する）。
		# 開くのは最初の 1 回だけにして、以降は一覧を読み直すだけにする
		if not _midi_opened:
			OS.open_midi_inputs()
			_midi_opened = true
	else:
		OS.close_midi_inputs()
		OS.open_midi_inputs()
	midi_devices = OS.get_connected_midi_inputs()
	settings_changed.emit()


func set_recording(p_on: bool) -> void:
	if recording == p_on:
		return
	recording = p_on
	if not p_on:
		commit_take()
	recording_changed.emit(p_on)


func set_pc_keyboard(p_on: bool) -> void:
	if pc_keyboard == p_on:
		return
	if not p_on:
		release_all()
	pc_keyboard = p_on
	AppSettings.set_value("input", "pc_keyboard", p_on)
	settings_changed.emit()


func set_octave(p_octave: int) -> void:
	p_octave = clampi(p_octave, MIN_OCTAVE, MAX_OCTAVE)
	if p_octave == octave:
		return
	octave = p_octave
	AppSettings.set_value("input", "octave", p_octave)
	settings_changed.emit()


func set_velocity_curve(p_curve: int) -> void:
	velocity_curve = clampi(p_curve, 0, VELOCITY_CURVES.size() - 1)
	AppSettings.set_value("input", "velocity_curve", velocity_curve)
	settings_changed.emit()


## MIDI のベロシティ 0..1 に、強さの感じ方を当てる
func apply_velocity_curve(p_velocity: float) -> float:
	match velocity_curve:
		1:
			return sqrt(clampf(p_velocity, 0.0, 1.0)) # 64/127 → 0.71、32/127 → 0.5
		2:
			# 55/127 → 0.82、90/127 → 0.94。弱く弾いた音も残るよう、0 からの立ち上がりは急にする
			return pow(clampf(p_velocity, 0.0, 1.0), 0.25)
		3:
			return 1.0
	return clampf(p_velocity, 0.0, 1.0)


func set_count_in(p_on: bool) -> void:
	count_in = p_on
	AppSettings.set_value("input", "count_in", p_on)
	settings_changed.emit()


## 次の再生でカウントインするか（録音がオンで、PAT で再生するとき）
func wants_count_in() -> bool:
	return recording and count_in and AudioEngine.play_mode == AudioEngine.PlayMode.PATTERN


func set_quantize(p_on: bool) -> void:
	quantize = p_on
	AppSettings.set_value("input", "quantize", p_on)
	settings_changed.emit()


func pc_keyboard_range() -> String:
	var base := (octave + 1) * 12
	return "%s〜%s" % [NoteUtil.key_name(base), NoteUtil.key_name(base + 28)]


# ------------------------------------------------------------
# 入力
# ------------------------------------------------------------

func _input(event: InputEvent) -> void:
	var m := event as InputEventMIDI
	if m == null:
		return
	if m.message == MIDI_MESSAGE_NOTE_ON and m.velocity > 0:
		last_midi_velocity = m.velocity
		note_on("midi:%d" % m.pitch, m.pitch, apply_velocity_curve(m.velocity / 127.0))
	elif m.message == MIDI_MESSAGE_NOTE_OFF or m.message == MIDI_MESSAGE_NOTE_ON:
		note_off("midi:%d" % m.pitch)


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not pc_keyboard or k.echo:
		return
	if k.pressed and (k.ctrl_pressed or k.alt_pressed or k.meta_pressed):
		return
	if not PC_KEYS.has(k.physical_keycode):
		return
	var src := "pc:%d" % k.physical_keycode
	if k.pressed:
		note_on(src, (octave + 1) * 12 + PC_KEYS[k.physical_keycode], PC_VELOCITY)
	else:
		note_off(src)
	get_viewport().set_input_as_handled()


## 鍵盤を押した。p_source は同じ鍵盤の note_off と対応させるための名前
func note_on(p_source: String, p_key: int, p_velocity: float) -> void:
	var ch := ProjectMgr.selected_channel()
	if ch == null or p_key < 0 or p_key > 127:
		return
	if _held.has(p_source):
		note_off(p_source)
	# 音量にはチャンネル音量を掛けるが、生楽器の強さの層は素の強さで選ぶ（掛けると弱い録音ばかりになる）。
	# 重ねたチャンネルも一緒に鳴らす（録音するノートは選んでいるチャンネルの分だけ）
	var sounding: Array[int] = []
	var list: Array[ChannelData] = [ch]
	list.append_array(ProjectMgr.project.layer_channels(ch))
	for c in list:
		AudioEngine.stream.live_note_on(c.id, p_key, p_velocity * c.volume, c.mixer_track, p_velocity)
		sounding.append(c.id)
	_held[p_source] = {"channel_id": ch.id, "sounding": sounding, "key": p_key, "velocity": p_velocity, "start": _record_tick()}
	live_note.emit(p_key, true)


func note_off(p_source: String) -> void:
	if not _held.has(p_source):
		return
	var h: Dictionary = _held[p_source]
	_held.erase(p_source)
	for id in h.sounding:
		AudioEngine.stream.live_note_off(id, h.key)
	live_note.emit(h.key, false)
	if h.start >= 0 and _can_record():
		_record_note(h)


func release_all() -> void:
	for src in _held.keys():
		var h: Dictionary = _held[src]
		for id in h.sounding:
			AudioEngine.stream.live_note_off(id, h.key)
		live_note.emit(h.key, false)
	_held.clear()


func held_count() -> int:
	return _held.size()


# ------------------------------------------------------------
# 録音
# ------------------------------------------------------------

func _can_record() -> bool:
	return recording and AudioEngine.is_playing() and AudioEngine.play_mode == AudioEngine.PlayMode.PATTERN \
		and ProjectMgr.current_pattern() != null


## 今聞こえている位置（パターンの先頭からの tick）。録音できないときは -1
func _record_tick() -> float:
	if not _can_record():
		return -1.0
	var r := ProjectMgr.current_pattern().play_range(ProjectMgr.project)
	return r.x + fposmod(AudioEngine.get_display_tick() - r.x, r.y - r.x)


func _record_note(p_held: Dictionary) -> void:
	var p := ProjectMgr.project
	var pat := ProjectMgr.current_pattern()
	if p.find_channel(p_held.channel_id) == null:
		return
	if _take_pattern != pat:
		commit_take()
	var r := pat.play_range(p) # ループ範囲があれば、その中で回る
	var len := r.y - r.x
	var start: float = p_held.start
	var dur := fposmod(_record_tick() - start, len) # ループの先頭をまたいでも正しく
	var tick: int
	var length: int
	if quantize:
		var step := p.ticks_per_step()
		tick = roundi(start / step) * step
		length = maxi(step, roundi(dur / step) * step)
	else:
		tick = roundi(start)
		length = maxi(1, roundi(dur))
	if tick >= r.y:
		tick = maxi(r.x, tick - len)
	length = mini(length, len)
	var n := NoteData.create(p_held.channel_id, tick, length, p_held.key, p_held.velocity)
	ProjectMgr.apply_notes_live(pat, [n] as Array[NoteData], [] as Array[NoteData])
	_take.append(n)
	_take_pattern = pat


## 録音したノートを 1 回の Undo として登録する（停止・録音オフ・パターンの切り替えで呼ぶ）
func commit_take() -> void:
	if _take.is_empty() or _take_pattern == null:
		_take.clear()
		return
	ProjectMgr.edit_notes("録音（%d ノート）" % _take.size(), _take_pattern, _take.duplicate(), [] as Array[NoteData], true)
	_take.clear()
	_take_pattern = null
