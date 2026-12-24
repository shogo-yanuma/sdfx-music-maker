class_name RecordDialog
extends AcceptDialog
## 「マイクで録音」。開いている間だけマイクを使う（入力の大きさを見るため）。
## ● で録音 → 試聴 → 「チャンネルに追加」で、曲のファイルと同じ場所の「録音」フォルダに WAV を保存してチャンネルにする。
## 曲を流しながら録ったときは、録った位置に並べる（今のパターンか、プレイリスト）。

signal save_requested ## 曲がまだ保存されていないときの「曲を保存...」
signal added(channel: ChannelData, placed: bool)

enum Backing { NONE, PATTERN, SONG }

const FOLDER := "録音"
const SILENT_WARN_SEC := 2.0
const SONG_TAIL_SEC := 0.5 ## 曲の終わりまで録ったら、この秒数だけ余分に録って止める
const PREVIEW_DIR := "user://recording_preview"

var input = MicInput.new() ## テストでは偽物に差し替える
var recorder := VoiceRecorder.new()
var backing := Backing.NONE

var _preview_dir := PREVIEW_DIR
var _preview_count := 0
var _take_backing := Backing.NONE # 録ったときの曲の流し方と、始めた位置・テンポ
var _take_start_tick := 0
var _active := false # マイクが動いているか
var _opened_at := 0.0
var _heard_anything := false
var _level := 0.0
var _clipped_until := 0.0
var _playing_take := false
var _range := Vector2.ZERO
var _range_key := []

var _device: OptionButton
var _meter: ProgressBar
var _meter_fill: StyleBoxFlat
var _message: Label
var _privacy: Button
var _save_row: Control
var _backing: OptionButton
var _count_in: CheckBox
var _record: Button
var _time: Label
var _view: TakeView
var _take_box: Control
var _play: Button
var _play_with: Button
var _normalize: CheckBox
var _offset_box: Control
var _offset: SpinBox
var _name: LineEdit
var _add: Button


func _init() -> void:
	title = "マイクで録音"
	ok_button_text = "閉じる"


func _ready() -> void:
	var v := VBoxContainer.new()
	v.custom_minimum_size = Vector2(680, 0)
	v.add_theme_constant_override("separation", 10)
	add_child(v)

	var dev := _row(v, "マイク")
	_device = OptionButton.new()
	_device.focus_mode = Control.FOCUS_NONE
	_device.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_device.clip_text = true
	_device.item_selected.connect(_on_device)
	dev.add_child(_device)
	var rescan := _button("一覧を更新", "マイクをつなぎ直したときに押す")
	rescan.pressed.connect(_fill_devices)
	dev.add_child(rescan)

	var level := _row(v, "入力")
	_meter = ProgressBar.new()
	_meter.show_percentage = false
	_meter.min_value = -60.0
	_meter.max_value = 0.0
	_meter.step = 0.1
	_meter.custom_minimum_size = Vector2(0, 16)
	_meter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_meter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_meter.tooltip_text = "いちばん大きい声で、右の端に届かないくらいがちょうどよい"
	_meter.add_theme_stylebox_override("background", AppTheme.flat(AppTheme.PANEL_DARK))
	_meter_fill = AppTheme.flat(AppTheme.PLAY)
	_meter.add_theme_stylebox_override("fill", _meter_fill)
	level.add_child(_meter)

	_message = Label.new()
	_message.add_theme_font_size_override("font_size", 12)
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.custom_minimum_size = Vector2(0, 34) # 文が変わっても画面が動かないように
	v.add_child(_message)
	_privacy = _button("Windows のマイクの設定を開く", "「デスクトップ アプリがマイクにアクセスできるようにする」をオンにする")
	_privacy.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_privacy.visible = false
	_privacy.pressed.connect(func() -> void: OS.shell_open("ms-settings:privacy-microphone"))
	v.add_child(_privacy)
	v.add_child(HSeparator.new())

	_save_row = HBoxContainer.new()
	v.add_child(_save_row)
	var need := Label.new()
	need.text = "録音は曲のファイルと同じ場所に保存します。先に曲を保存してください"
	need.add_theme_color_override("font_color", AppTheme.ACCENT)
	need.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_save_row.add_child(need)
	var save := _button("曲を保存...", "")
	save.pressed.connect(func() -> void: save_requested.emit())
	_save_row.add_child(save)

	var song := _row(v, "曲")
	_backing = OptionButton.new()
	_backing.focus_mode = Control.FOCUS_NONE
	_backing.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_backing.item_selected.connect(func(i: int) -> void: set_backing(i))
	song.add_child(_backing)
	_count_in = CheckBox.new()
	_count_in.text = "1 小節カウントしてから"
	_count_in.focus_mode = Control.FOCUS_NONE
	_count_in.button_pressed = true
	song.add_child(_count_in)

	var rec := HBoxContainer.new()
	rec.add_theme_constant_override("separation", 14)
	v.add_child(rec)
	_record = _button("", "")
	_record.custom_minimum_size = Vector2(150, 44)
	_record.add_theme_font_size_override("font_size", 18)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		_record.add_theme_color_override(c, AppTheme.RECORD)
	_record.pressed.connect(toggle_record)
	rec.add_child(_record)
	_time = Label.new()
	_time.add_theme_font_size_override("font_size", 18)
	rec.add_child(_time)

	_view = TakeView.new(recorder)
	v.add_child(_view)

	_take_box = VBoxContainer.new()
	_take_box.add_theme_constant_override("separation", 10)
	v.add_child(_take_box)
	var listen := HBoxContainer.new()
	listen.add_theme_constant_override("separation", 10)
	_take_box.add_child(listen)
	_play = _button("▶ 試聴", "録音だけを聴く")
	_play.pressed.connect(preview.bind(false))
	listen.add_child(_play)
	_play_with = _button("▶ 曲と合わせて試聴", "録ったときと同じ位置から、曲と一緒に聴く")
	_play_with.pressed.connect(preview.bind(true))
	listen.add_child(_play_with)
	var stop := _button("■ 止める", "")
	stop.pressed.connect(stop_preview)
	listen.add_child(stop)
	_normalize = CheckBox.new()
	_normalize.text = "音量をそろえる"
	_normalize.tooltip_text = "小さく録れた声を、ちょうどよい大きさまで上げる（いちばん大きいところを -1dB に）"
	_normalize.focus_mode = Control.FOCUS_NONE
	_normalize.button_pressed = true
	listen.add_child(_normalize)

	_offset_box = HBoxContainer.new()
	_offset_box.add_theme_constant_override("separation", 8)
	_take_box.add_child(_offset_box)
	var ol := Label.new()
	ol.text = "声のずれ補正"
	_offset_box.add_child(ol)
	_offset = SpinBox.new()
	_offset.min_value = -200
	_offset.max_value = 500
	_offset.step = 5
	_offset.suffix = "ms"
	_offset.value_changed.connect(func(ms: float) -> void:
		AppSettings.set_value("recording", "offset_ms", ms)
		_view.offset_ms = ms
		_view.queue_redraw())
	_offset_box.add_child(_offset)
	var oh := Label.new()
	oh.text = "声が曲より遅れて聞こえたら大きくする（一度合わせれば、次からも同じ値を使います）"
	oh.add_theme_font_size_override("font_size", 12)
	oh.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_offset_box.add_child(oh)

	var nr := _row(_take_box, "名前")
	_name = LineEdit.new()
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nr.add_child(_name)
	_add = _button("", "「録音」フォルダに保存して、サンプルのチャンネルにする")
	_add.pressed.connect(add_to_project)
	nr.add_child(_add)

	about_to_popup.connect(_on_open)
	visibility_changed.connect(func() -> void:
		if not visible:
			_on_close())
	AudioEngine.transport_changed.connect(func(playing: bool) -> void:
		if not playing and recorder.recording and _take_backing != Backing.NONE:
			stop_record())
	set_process(false)


static func _button(p_text: String, p_tip: String) -> Button:
	var b := Button.new()
	b.text = p_text
	b.tooltip_text = p_tip
	b.focus_mode = Control.FOCUS_NONE
	return b


static func _row(p_parent: Control, p_label: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	p_parent.add_child(h)
	var l := Label.new()
	l.text = p_label
	l.custom_minimum_size = Vector2(44, 0)
	h.add_child(l)
	return h


# ------------------------------------------------------------
# マイク
# ------------------------------------------------------------

func _on_open() -> void:
	_fill_devices()
	_fill_backing()
	_offset.set_value_no_signal(float(AppSettings.get_value("recording", "offset_ms", 0.0)))
	_view.offset_ms = _offset.value
	_start_input()
	set_process(true)
	_refresh()


func _on_close() -> void:
	stop_record()
	stop_preview()
	if _active:
		input.stop()
		_active = false
	set_process(false)


func _start_input() -> void:
	_active = input.start() == OK
	_opened_at = _now()
	_heard_anything = false
	_level = 0.0


func _fill_devices() -> void:
	if recorder.recording:
		return
	var list: PackedStringArray = input.devices()
	var saved := str(AppSettings.get_value("recording", "device", MicInput.DEFAULT_DEVICE))
	_device.clear()
	for d in list:
		_device.add_item("PC の既定のマイク" if d == MicInput.DEFAULT_DEVICE else d)
		_device.set_item_metadata(_device.item_count - 1, d)
	var i := maxi(0, list.find(saved)) # 前に選んだマイクがつながっていなければ既定のもの
	if not list.is_empty():
		_device.select(i)
		input.select_device(list[i])


func _on_device(p_index: int) -> void:
	var d := str(_device.get_item_metadata(p_index))
	AppSettings.set_value("recording", "device", d)
	input.select_device(d)
	if not _active:
		_start_input()
	_opened_at = _now()
	_heard_anything = false


static func _now() -> float:
	return Time.get_ticks_usec() * 0.000001


func _process(_delta: float) -> void:
	var now := _now()
	if _active:
		var f: PackedVector2Array = input.read()
		var pk := AudioEngine.stream.peak(f, 0, f.size())
		_heard_anything = _heard_anything or pk > 0.0
		if pk >= 0.995:
			_clipped_until = now + 2.0
		_level = maxf(pk, _level * exp(-_delta * 6.0))
		if recorder.recording:
			var song := NAN
			# ループして頭に戻ると位置が巻き戻るので、比べるのは 1 周目だけ
			if _take_backing != Backing.NONE and AudioEngine.is_playing() \
					and recorder.seconds() < _count_in_seconds() + AudioEngine.seconds_to_loop_end() - 0.1:
				song = AudioEngine.heard_seconds()
			recorder.push(f, now, song)
			_view.queue_redraw()
			if recorder.seconds() >= VoiceRecorder.MAX_SECONDS:
				stop_record()
			elif _take_backing == Backing.SONG and recorder.seconds() > _count_in_seconds() + AudioEngine.seconds_to_loop_end() + SONG_TAIL_SEC:
				stop_record() # 曲が終わって頭に戻ったら、そこまで
	_meter.value = maxf(-60.0, linear_to_db(maxf(_level, 0.0001)))
	_meter_fill.bg_color = AppTheme.RECORD if now < _clipped_until else AppTheme.PLAY
	_update_message(now)
	_update_time()
	_save_row.visible = ProjectMgr.file_path.is_empty()
	_record.disabled = not recorder.recording and (_save_row.visible or not _active)


func _update_message(p_now: float) -> void:
	var blocked := not _active or (not _heard_anything and p_now - _opened_at > SILENT_WARN_SEC)
	_privacy.visible = blocked and OS.has_feature("windows")
	var warn := true
	if not _active:
		_message.text = "マイクを使えませんでした。つながっているか、Windows の設定でマイクの使用が許可されているかを確かめて、マイクを選び直してください。"
	elif blocked:
		_message.text = "マイクから音が届いていません。別のマイクを選ぶか、ミュートや Windows の設定（マイクの使用の許可）を確かめてください。"
	elif p_now < _clipped_until:
		_message.text = "音が割れています。マイクから少し離れるか、Windows の設定でマイクの音量を下げてください。"
	elif backing != Backing.NONE:
		warn = false
		_message.text = "曲がマイクに入らないよう、ヘッドホンで聴きながら録ってください。"
	else:
		warn = false
		_message.text = "声を出して、入力のバーが動くのを確かめてから録音してください。"
	_message.add_theme_color_override("font_color", AppTheme.SOLO if warn else AppTheme.TEXT_DIM)


func _update_time() -> void:
	var beats := AudioEngine.count_in_beats_left() if recorder.recording else 0
	if beats > 0:
		_time.text = "カウント %d" % beats
	elif recorder.recording or recorder.has_take():
		var s := recorder.seconds()
		if recorder.recording:
			s = maxf(0.0, s - _count_in_seconds())
		else:
			var r := _used_range()
			s = r.y - r.x
		_time.text = "%s%d:%04.1f" % ["録音中 " if recorder.recording else "録音 ", int(s / 60.0), fmod(s, 60.0)]
	else:
		_time.text = ""


# ------------------------------------------------------------
# 録音
# ------------------------------------------------------------

func _fill_backing() -> void:
	var p := ProjectMgr.project
	var pat := ProjectMgr.current_pattern()
	_backing.clear()
	_backing.add_item("流さない（声だけ録る）", Backing.NONE)
	_backing.add_item("今のパターン「%s」をくり返し流す" % (pat.name if pat else ""), Backing.PATTERN)
	_backing.add_item("プレイリストの曲を %d 小節目から流す" % (AudioEngine.song_start_tick / p.ticks_per_bar() + 1), Backing.SONG)
	_backing.set_item_tooltip(2, "始める位置は、プレイリストの上のルーラーをクリックして決める")
	_backing.select(backing)
	_count_in.disabled = backing == Backing.NONE


func set_backing(p_backing: int) -> void:
	backing = p_backing as Backing
	_backing.select(p_backing)
	_count_in.disabled = backing == Backing.NONE


func _count_in_seconds() -> float:
	if _take_backing == Backing.NONE or not _count_in.button_pressed:
		return 0.0
	var start := _take_start_tick
	return AudioEngine.tempo_map().seconds_between(start - ProjectMgr.project.ticks_per_bar(), start)


func toggle_record() -> void:
	if recorder.recording:
		stop_record()
	else:
		start_record()


func start_record() -> void:
	if recorder.recording or not _active or ProjectMgr.file_path.is_empty():
		return
	stop_preview()
	AudioEngine.stop()
	input.read() # 溜まっていた分は捨てる
	_take_backing = backing
	recorder.begin(input.rate())
	if backing != Backing.NONE:
		_set_play_mode(backing)
		_take_start_tick = _start_tick()
		AudioEngine.play(_count_in.button_pressed)
	_refresh()


func stop_record() -> void:
	if not recorder.recording:
		return
	if _active:
		recorder.push(input.read(), _now())
	recorder.finish()
	_range_key = []
	if _take_backing != Backing.NONE:
		AudioEngine.stop()
	if recorder.has_take():
		_name.text = _default_name()
	_refresh()


func _set_play_mode(p_backing: Backing) -> void:
	AudioEngine.set_play_mode(AudioEngine.PlayMode.SONG if p_backing == Backing.SONG else AudioEngine.PlayMode.PATTERN)


func _start_tick() -> int:
	return AudioEngine.song_start_tick if _take_backing == Backing.SONG else ProjectMgr.current_pattern().play_range(ProjectMgr.project).x


func _default_name() -> String:
	var n := 1
	var dir := folder()
	while FileAccess.file_exists(dir.path_join("録音 %d.wav" % n)):
		n += 1
	return "録音 %d" % n


## 録音を保存するフォルダ（曲のファイルと同じ場所の「録音」）
static func folder() -> String:
	return ProjectMgr.file_path.get_base_dir().path_join(FOLDER)


func _refresh() -> void:
	var rec := recorder.recording
	var synced := _take_backing != Backing.NONE and recorder.lead >= 0.0
	_record.text = "■ 停止" if rec else ("● 録り直す" if recorder.has_take() else "● 録音")
	_record.tooltip_text = "" if rec or not recorder.has_take() else "今の録音は消えます（残すなら、先に「チャンネルに追加」）"
	_take_box.visible = recorder.has_take()
	_play_with.visible = synced
	_offset_box.visible = synced
	_add.text = "チャンネルに追加" if not synced else ("今のパターンに追加" if _take_backing == Backing.PATTERN else "プレイリストに追加")
	_device.disabled = rec
	_backing.disabled = rec
	_count_in.disabled = rec or backing == Backing.NONE
	_view.queue_redraw()
	reset_size()


# ------------------------------------------------------------
# 試聴・追加
# ------------------------------------------------------------

## 使う範囲（秒）。毎フレーム表示に使うので、録音かずれ補正が変わったときだけ計算する
func _used_range() -> Vector2:
	var key := [recorder.frames.size(), _offset.value]
	if key != _range_key:
		_range_key = key
		_range = recorder.use_range(_offset.value)
	return _range


## 使う範囲を、チャンネルの切り取り（0..1）にする
func _edit_values() -> Dictionary:
	var r := _used_range()
	var total := recorder.seconds()
	return {"sample_start": r.x / total, "sample_end": clampf(r.y / total, 0.0, 1.0),
		"keep_length": true} # 声はピッチを変えても長さを保つほうが使いやすい


func preview(p_with_song: bool) -> void:
	if not recorder.has_take():
		return
	stop_preview()
	AudioEngine.stop()
	# 同じ名前で上書きすると、エンジンが前の音を使い続けることがあるので、毎回違う名前にする
	DirAccess.make_dir_recursive_absolute(_preview_dir)
	_preview_count += 1
	var path := _preview_dir.path_join("take_%d.wav" % _preview_count)
	if not _write(path):
		return
	var ch := ChannelData.new()
	ch.sample_path = path
	var v := _edit_values()
	for k in v:
		ch.set(k, v[k])
	if p_with_song:
		_set_play_mode(_take_backing)
		AudioEngine.play()
	AudioEngine.preview_take(ch)
	_playing_take = true
	DirAccess.remove_absolute(path) # 読み込んだあとは要らない


func stop_preview() -> void:
	if not _playing_take:
		return
	_playing_take = false
	AudioEngine.stop()
	AudioEngine.stop_preview()


func _write(p_path: String) -> bool:
	var f := FileAccess.open(p_path, FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_buffer(recorder.to_wav(_normalize.button_pressed, _offset.value))
	f.close()
	return ok


func add_to_project() -> ChannelData:
	if not recorder.has_take() or ProjectMgr.file_path.is_empty():
		return null
	stop_preview()
	var dir := folder()
	DirAccess.make_dir_recursive_absolute(dir)
	var label := _name.text.strip_edges()
	if label.is_empty():
		label = _default_name()
	var path := VoiceRecorder.free_path(dir, label)
	if not _write(path):
		OS.alert("録音を保存できませんでした:\n%s" % path, title)
		return null
	var values := _edit_values()
	var synced := _take_backing != Backing.NONE and recorder.lead >= 0.0
	var ch: ChannelData
	if synced:
		var p := ProjectMgr.project
		var secs := (float(values.sample_end) - float(values.sample_start)) * recorder.seconds()
		var map := p.tempo_map() if _take_backing == Backing.SONG else TempoMap.new(p.bpm, p.ppq)
		var length := ceili(map.tick_after(_take_start_tick, secs) - _take_start_tick)
		if _take_backing == Backing.PATTERN:
			# パターンをくり返したとき、前の周の声と重ならないように、ループの終わりで止める
			length = mini(length, ProjectMgr.current_pattern().play_range(p).y - _take_start_tick)
		values["one_shot"] = false
		ch = ProjectMgr.add_recording(label, path, values, _take_backing == Backing.SONG, _take_start_tick, length)
	else:
		ch = ProjectMgr.add_channel(label, path, -1, values)
	recorder.clear()
	_refresh()
	added.emit(ch, synced)
	return ch
