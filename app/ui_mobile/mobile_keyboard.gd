class_name MobileKeyboard
extends Control
## スマホ用の画面の鍵盤（音作りの途中で弾いて確かめる）。押している間だけ鳴る（LiveInput で、選んでいるチャンネルを鳴らす）。
## 横になぞると、指の下の鍵盤に切り替わる（グリッサンド）。複数の指で和音も弾ける。

const OCTAVES := 2
const BLACK := [1, 3, 6, 8, 10]
const WHITE_OF := [0, 2, 4, 5, 7, 9, 11]

var base_key := 60 ## 左端の C（C4）
var _held := {} ## 指（タッチの index、マウスは -1）-> 鳴らしている音


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size.y = 96


func set_octave_shift(p_dir: int) -> void:
	release_all()
	base_key = clampi(base_key + 12 * p_dir, 12, 96)
	queue_redraw()


func _white_w() -> float:
	return size.x / (7.0 * OCTAVES + 1.0)


## p_pos にある鍵盤の音（黒鍵を先に調べる）
func key_at(p_pos: Vector2) -> int:
	var w := _white_w()
	if p_pos.y < size.y * 0.6:
		for i in 7 * OCTAVES + 1:
			var k := _white_key(i)
			if k + 1 <= base_key + 12 * OCTAVES and BLACK.has((k + 1) % 12) and i < 7 * OCTAVES:
				var x := (i + 1) * w - w * 0.3
				if p_pos.x >= x and p_pos.x < x + w * 0.6:
					return k + 1
	var wi := clampi(int(p_pos.x / w), 0, 7 * OCTAVES)
	return _white_key(wi)


func _white_key(p_i: int) -> int:
	return base_key + 12 * (p_i / 7) + WHITE_OF[p_i % 7]


func _draw() -> void:
	var w := _white_w()
	var font := get_theme_default_font()
	var on := _held.values()
	for i in 7 * OCTAVES + 1:
		var k := _white_key(i)
		var r := Rect2(i * w + 1, 0, w - 2, size.y)
		draw_rect(r, AppTheme.ACCENT if on.has(k) else Color(0.85, 0.86, 0.9))
		if k % 12 == 0:
			draw_string(font, Vector2(r.position.x + 4, size.y - 8), NoteUtil.key_name(k), HORIZONTAL_ALIGNMENT_LEFT, w - 6, 12, Color(0.2, 0.2, 0.25))
	for i in 7 * OCTAVES:
		var k := _white_key(i)
		if BLACK.has((k + 1) % 12):
			var x := (i + 1) * w - w * 0.3
			draw_rect(Rect2(x, 0, w * 0.6, size.y * 0.6), AppTheme.ACCENT.darkened(0.2) if on.has(k + 1) else Color(0.1, 0.1, 0.12))


func _gui_input(event: InputEvent) -> void:
	var st := event as InputEventScreenTouch
	if st:
		if st.pressed:
			_press(st.index, key_at(st.position))
		else:
			_release(st.index)
		accept_event()
		return
	var sd := event as InputEventScreenDrag
	if sd:
		_slide(sd.index, key_at(sd.position))
		accept_event()
		return
	if DisplayServer.is_touchscreen_available():
		return # タッチの端末ではマウス（タッチから作られたもの）を使わない
	var mb := event as InputEventMouseButton
	if mb and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_press(-1, key_at(mb.position))
		else:
			_release(-1)
		accept_event()
		return
	var mm := event as InputEventMouseMotion
	if mm and _held.has(-1):
		_slide(-1, key_at(mm.position))
		accept_event()


func _press(p_finger: int, p_key: int) -> void:
	_held[p_finger] = p_key
	LiveInput.note_on("touch%d" % p_finger, p_key, 0.8)
	queue_redraw()


func _release(p_finger: int) -> void:
	if _held.erase(p_finger):
		LiveInput.note_off("touch%d" % p_finger)
		queue_redraw()


func _slide(p_finger: int, p_key: int) -> void:
	if _held.get(p_finger, -1) != p_key and _held.has(p_finger):
		_press(p_finger, p_key)


func release_all() -> void:
	for f in _held.keys():
		_release(f)


func _notification(p_what: int) -> void:
	if p_what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		release_all()
