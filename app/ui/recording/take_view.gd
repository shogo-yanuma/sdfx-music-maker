class_name TakeView
extends Control
## 録音の波形（録っている間も伸びていく）。使う範囲の外は暗くする

var recorder: VoiceRecorder
var offset_ms := 0.0


func _init(p_recorder: VoiceRecorder) -> void:
	recorder = p_recorder
	custom_minimum_size = Vector2(0, 110)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), AppTheme.PANEL_DARK)
	var n := recorder.peaks.size()
	if n == 0:
		return
	var total := maxf(0.001, recorder.seconds())
	var used := Vector2(0.0, total)
	if recorder.has_take():
		used = recorder.use_range(offset_ms)
	var mid := size.y * 0.5
	var w := int(size.x)
	var top := 0.05 # 小さい声でも形が見えるように、いちばん大きい音に合わせて拡大する
	for p in recorder.peaks:
		top = maxf(top, p)
	for x in w:
		var from := int(float(x) * n / w)
		var to := maxi(from + 1, int(float(x + 1) * n / w))
		var pk := 0.0
		for i in range(from, mini(to, n)):
			pk = maxf(pk, recorder.peaks[i])
		var t := (x + 0.5) / w * total
		var col := AppTheme.RECORD if recorder.recording else AppTheme.ACCENT
		if t < used.x or t > used.y:
			col = Color(AppTheme.TEXT_DIM, 0.35)
		var h := maxf(0.5, pk / top * mid * 0.92)
		draw_line(Vector2(x + 0.5, mid - h), Vector2(x + 0.5, mid + h), col)
