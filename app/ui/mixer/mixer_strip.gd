class_name MixerStrip
extends Control
## ミキサーの 1 トラック分（縦長）。番号・ミュート LED・名前・パン・フェーダー・レベルメーターを描く。
## 値は ProjectMgr.project.mixer_track(index) を毎回読んで描くので、更新は queue_redraw() だけでよい。

signal rename_requested(index: int)
signal menu_requested(index: int)

const WIDTH := 68
const HEAD_H := 20
const NAME_H := 22
const PAN_Y := 46
const FADER_TOP := 88
const METER_DB_MIN := -60.0
const METER_DB_MAX := 6.0
const METER_FALL_DB_PER_SEC := 30.0

var index := 0
var _pan: Knob
var _level := Vector2(-INF, -INF) # 表示中のレベル（dB）
var _drag_fader := false
var _drag_start_volume := 0.0
var _drag_start_y := 0.0
var _drag_start_pos := 0.0


func _init(p_index: int) -> void:
	index = p_index
	custom_minimum_size = Vector2(WIDTH, 260)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	focus_mode = Control.FOCUS_NONE
	clip_contents = true


func _ready() -> void:
	_pan = Knob.new("パン", -1.0, 1.0, 0.0, true)
	_pan.name = "Pan"
	_pan.position = Vector2((WIDTH - 30) * 0.5, PAN_Y)
	_pan.size = Vector2(30, 30)
	_pan.format_value = func(v: float) -> String:
		return "C" if absf(v) < 0.005 else ("L%d" % roundi(-v * 100) if v < 0 else "R%d" % roundi(v * 100))
	_pan.value_changed.connect(func(v: float) -> void: ProjectMgr.preview_mixer_values(index, {"pan": v}))
	_pan.edit_committed.connect(func(old: float, new: float) -> void:
		ProjectMgr.update_mixer_track(index, {"pan": new}, "パン", {"pan": old}))
	_pan.automation_key = AutomationTarget.key(AutomationTarget.mixer_pan(index))
	add_child(_pan)
	AudioEngine.automation_targets_changed.connect(queue_redraw)
	AudioEngine.automation_live_changed.connect(func() -> void:
		if AudioEngine.live_values.has(_volume_key()) or _showing_live:
			queue_redraw())
	refresh()


var _showing_live := false # 前回の描画でオートメーションの音量を出していたか


func _volume_key() -> String:
	return AutomationTarget.key(AutomationTarget.mixer_volume(index))


## 描く音量: SONG の再生中にオートメーションで動いていれば、その値（ドラッグ中は自分の値）
func shown_volume() -> float:
	if not _drag_fader and AudioEngine.live_values.has(_volume_key()):
		return AudioEngine.live_values[_volume_key()]
	return track().volume


func track() -> MixerTrackData:
	return ProjectMgr.project.mixer_track(index)


func refresh() -> void:
	if _pan:
		_pan.set_value_no_signal(track().pan)
	var chans := []
	for c in ProjectMgr.project.channels_on_track(index):
		chans.append(c.name)
	tooltip_text = "%s\n送っているチャンネル: %s\nLED: ミュート（右クリックでソロ） / 名前をダブルクリック: 名前の変更 / 右クリック: メニュー\nフェーダー: ドラッグ（Ctrl で細かく）、ダブルクリックで 0dB" % [
		track().display_name(index), "、".join(chans) if not chans.is_empty() else "なし"]
	queue_redraw()


# ------------------------------------------------------------
# フェーダーの位置 ⇔ 音量（3 乗のカーブ。位置 0.79 付近が 0dB、上端が +6dB）
# ------------------------------------------------------------

static func gain_to_pos(p_gain: float) -> float:
	return pow(clampf(p_gain / MixerTrackData.MAX_GAIN, 0.0, 1.0), 1.0 / 3.0)


static func pos_to_gain(p_pos: float) -> float:
	return MixerTrackData.MAX_GAIN * pow(clampf(p_pos, 0.0, 1.0), 3.0)


static func gain_to_text(p_gain: float) -> String:
	if p_gain <= 0.0001:
		return "-inf dB"
	var db := snappedf(20.0 * log(p_gain) / log(10.0), 0.1)
	return "%+.1f dB" % (0.0 if absf(db) < 0.05 else db) # 計算の誤差で「-0.0」と出ないように


func _fader_rect() -> Rect2:
	return Rect2(8, FADER_TOP + 8, 20, size.y - FADER_TOP - 30)


func _meter_rect() -> Rect2:
	return Rect2(WIDTH - 26, FADER_TOP + 8, 16, size.y - FADER_TOP - 30)


func _led_rect() -> Rect2:
	return Rect2(WIDTH - 20, 4, 14, 12)


# ------------------------------------------------------------
# 描画
# ------------------------------------------------------------

func _process(p_delta: float) -> void:
	# 見えていないときはピークを読まない（読むとリセットされるため、ほかの読み手の邪魔をしない）
	if not is_visible_in_tree():
		return
	var pk: Vector2 = AudioEngine.take_track_peak(index)
	var changed := false
	for ch in 2:
		var db := 20.0 * log(maxf(pk[ch], 1e-6)) / log(10.0)
		var fallen := _level[ch] - METER_FALL_DB_PER_SEC * p_delta
		var nv := maxf(db, fallen)
		if nv < METER_DB_MIN:
			nv = -INF
		if nv != _level[ch]:
			_level[ch] = nv
			changed = true
	if changed:
		queue_redraw()


func _draw() -> void:
	var t := track()
	var selected := index == ProjectMgr.selected_mixer_track
	draw_rect(Rect2(Vector2.ZERO, size), AppTheme.PANEL_HEADER.lightened(0.08) if selected else AppTheme.PANEL)
	draw_rect(Rect2(size.x - 1, 0, 1, size.y), AppTheme.BORDER)
	var font := get_theme_default_font()

	# 番号と LED
	var num := "M" if index == 0 else str(index)
	draw_string(font, Vector2(6, 15), num, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, AppTheme.ACCENT if selected else AppTheme.TEXT_DIM)
	var led_col := AppTheme.LED_OFF if t.muted else (AppTheme.SOLO if t.solo else AppTheme.LED_ON)
	draw_rect(_led_rect(), led_col)

	# 名前（トラックの色の帯つき）
	draw_rect(Rect2(3, HEAD_H, size.x - 7, NAME_H), t.color.darkened(0.45))
	draw_rect(Rect2(3, HEAD_H, 3, NAME_H), t.color)
	draw_string(font, Vector2(9, HEAD_H + 16), t.display_name(index), HORIZONTAL_ALIGNMENT_LEFT, size.x - 14, 12, AppTheme.TEXT)

	# フェーダー
	var fr := _fader_rect()
	var cx := fr.position.x + fr.size.x * 0.5
	draw_rect(Rect2(cx - 2, fr.position.y, 4, fr.size.y), AppTheme.PANEL_DARK)
	var zero_y := fr.end.y - fr.size.y * gain_to_pos(1.0)
	draw_line(Vector2(fr.position.x - 3, zero_y), Vector2(fr.end.x + 3, zero_y), AppTheme.TEXT_DIM, 1.0)
	var vol := shown_volume()
	_showing_live = not is_equal_approx(vol, t.volume) or AudioEngine.live_values.has(_volume_key())
	var automated: bool = AudioEngine.automated_keys.has(_volume_key())
	var hy := fr.end.y - fr.size.y * gain_to_pos(vol)
	draw_rect(Rect2(fr.position.x - 2, hy - 6, fr.size.x + 4, 12), AppTheme.ACCENT if _drag_fader else (AppTheme.AUTOMATION if automated else AppTheme.TEXT))
	draw_line(Vector2(fr.position.x, hy), Vector2(fr.end.x, hy), AppTheme.PANEL_DARK, 2.0)

	# メーター（L / R）
	var mr := _meter_rect()
	for ch in 2:
		var r := Rect2(mr.position.x + ch * 8, mr.position.y, 7, mr.size.y)
		draw_rect(r, AppTheme.PANEL_DARK)
		var lv: float = _level[ch]
		if lv > METER_DB_MIN:
			var ratio := clampf(inverse_lerp(METER_DB_MIN, METER_DB_MAX, lv), 0.0, 1.0)
			var h := r.size.y * ratio
			var col := AppTheme.LED_ON
			if lv > 0.0:
				col = Color(1.0, 0.3, 0.25)
			elif lv > -6.0:
				col = AppTheme.SOLO
			draw_rect(Rect2(r.position.x, r.end.y - h, r.size.x, h), col)
	var zero_m := mr.end.y - mr.size.y * inverse_lerp(METER_DB_MIN, METER_DB_MAX, 0.0)
	draw_line(Vector2(mr.position.x - 2, zero_m), Vector2(mr.end.x, zero_m), Color(1, 1, 1, 0.35), 1.0)

	# 音量の数値
	draw_string(font, Vector2(4, size.y - 8), gain_to_text(vol), HORIZONTAL_ALIGNMENT_CENTER, size.x - 8, 11, AppTheme.AUTOMATION if _showing_live and AudioEngine.live_values.has(_volume_key()) else AppTheme.TEXT_DIM)


# ------------------------------------------------------------
# 操作
# ------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb and mb.pressed:
		if _on_press(mb):
			accept_event()
		return
	if mb and not mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and _drag_fader:
		_drag_fader = false
		ProjectMgr.update_mixer_track(index, {"volume": track().volume}, "音量", {"volume": _drag_start_volume})
		queue_redraw()
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm and _drag_fader:
		var fr := _fader_rect()
		var scale := 0.2 if mm.is_command_or_control_pressed() else 1.0
		var pos := _drag_start_pos - (mm.position.y - _drag_start_y) / fr.size.y * scale
		if mm.is_command_or_control_pressed():
			# Ctrl を押した瞬間に飛ばないよう、基準を取り直す
			_drag_start_pos = clampf(pos, 0.0, 1.0)
			_drag_start_y = mm.position.y
		ProjectMgr.preview_mixer_values(index, {"volume": pos_to_gain(pos)})
		accept_event()


## 処理したら true（フェーダー外のホイールは親のスクロールに渡す）
func _on_press(mb: InputEventMouseButton) -> bool:
	var p := mb.position
	var fr := _fader_rect().grow_individual(6, 8, 6, 8)
	match mb.button_index:
		MOUSE_BUTTON_LEFT:
			ProjectMgr.select_mixer_track(index)
			if _led_rect().grow(3).has_point(p):
				ProjectMgr.set_mixer_muted(index, not track().muted)
			elif fr.has_point(p):
				if mb.double_click:
					ProjectMgr.update_mixer_track(index, {"volume": 1.0}, "音量")
				else:
					_drag_fader = true
					_drag_start_volume = track().volume
					_drag_start_y = p.y
					_drag_start_pos = gain_to_pos(track().volume)
					# ハンドル以外をクリックしたら、その位置へ動かす
					var hy := _fader_rect().end.y - _fader_rect().size.y * _drag_start_pos
					if absf(p.y - hy) > 8.0:
						_drag_start_pos = clampf((_fader_rect().end.y - p.y) / _fader_rect().size.y, 0.0, 1.0)
						ProjectMgr.preview_mixer_values(index, {"volume": pos_to_gain(_drag_start_pos)})
					queue_redraw()
			elif mb.double_click and p.y < HEAD_H + NAME_H:
				rename_requested.emit(index)
		MOUSE_BUTTON_RIGHT:
			ProjectMgr.select_mixer_track(index)
			if _led_rect().grow(3).has_point(p):
				ProjectMgr.set_mixer_solo(index, not track().solo)
			else:
				menu_requested.emit(index)
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			if fr.has_point(p):
				var d := 0.02 * (1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0)
				ProjectMgr.update_mixer_track(index, {"volume": pos_to_gain(gain_to_pos(track().volume) + d)}, "音量")
			else:
				return false
	return true
