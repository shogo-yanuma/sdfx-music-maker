class_name SampleEditor
extends VBoxContainer
## 選択中のサンプルのチャンネルを編集する（下のタブ「サンプル」）。元の WAV は変えない（非破壊）。
## 上: 逆再生・試聴・リセットとつまみ（ピッチ・音量・フェード）。中: チョップ（切り分け）。下: 波形。

## つまみの定義（ParamControl / EffectCatalog と同じ形）
const PARAMS := [
	{"name": "pitch", "label": "ピッチ", "min": -24.0, "max": 24.0, "default": 0.0, "unit": "半音", "steps": 49},
	{"name": "gain_db", "label": "音量", "min": -24.0, "max": 12.0, "default": 0.0, "unit": "dB"},
	{"name": "fade_in", "label": "フェードイン", "min": 0.0, "max": 2000.0, "default": 0.0, "unit": "ms", "log": false},
	{"name": "fade_out", "label": "フェードアウト", "min": 0.0, "max": 2000.0, "default": 0.0, "unit": "ms", "log": false},
]
const EQUAL_CHOICES := [2, 4, 8, 16, 32]
const BEAT_CHOICES := [["1 拍", 1.0], ["1/2 拍", 0.5], ["1/4 拍", 0.25], ["1 小節", 4.0]]

var waveform: WaveformView
var _title: Label
var _reverse: CheckBox
var _one_shot: CheckBox
var _controls := {}
var _body: Control
var _empty: Label
var _sensitivity := 0.5
var _info: Label


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	_body = VBoxContainer.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 6)
	add_child(_body)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	_body.add_child(head)
	_title = Label.new()
	_title.add_theme_color_override("font_color", AppTheme.ACCENT)
	_title.custom_minimum_size = Vector2(200, 0)
	_title.clip_text = true
	head.add_child(_title)
	var play := _button("▶ 試聴", "切り取り・逆再生・ピッチなどを反映して鳴らす（チョップしていれば 1 つ目の断片）")
	play.pressed.connect(func() -> void:
		var ch := waveform.channel()
		if ch:
			AudioEngine.preview_channel(ch, ChannelData.SLICE_KEY if ch.is_chopped() else ch.root_key, ProjectMgr.project.ppq * 8))
	head.add_child(play)
	_reverse = CheckBox.new()
	_reverse.text = "逆再生"
	_reverse.focus_mode = Control.FOCUS_NONE
	_reverse.tooltip_text = "切り取った範囲をまるごと逆に鳴らす（チョップした断片だけ逆にするときは、波形の断片を右クリック）"
	_reverse.toggled.connect(func(on: bool) -> void: _apply_values({"reverse": on}, "逆再生"))
	head.add_child(_reverse)
	_one_shot = CheckBox.new()
	_one_shot.text = "最後まで鳴らす"
	_one_shot.focus_mode = Control.FOCUS_NONE
	_one_shot.tooltip_text = "オン: ノートの長さに関係なく最後まで鳴らす / オフ: ノートを離したら止める（チョップを刻むときはオフが便利）"
	_one_shot.toggled.connect(func(on: bool) -> void: _apply_values({"one_shot": on}, "鳴らし方"))
	head.add_child(_one_shot)
	var reset := _button("編集をリセット", "切り取り・逆再生・ピッチ・音量・フェード・チョップを元に戻す（元の WAV のまま）")
	reset.pressed.connect(func() -> void: _apply_values(ChannelData.EDIT_DEFAULTS.duplicate(true), "サンプルの編集のリセット"))
	head.add_child(reset)
	_info = Label.new()
	_info.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_info.add_theme_font_size_override("font_size", 12)
	_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info.clip_text = true
	head.add_child(_info)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_body.add_child(row)
	for pi in PARAMS:
		var pc := ParamControl.new(pi, float(pi.default))
		var pname: String = pi.name
		pc.previewed.connect(func(v: float) -> void:
			var ch := waveform.channel()
			if ch:
				ProjectMgr.preview_channel_values(ch, {pname: v}))
		pc.committed.connect(func(v: float, old: float) -> void:
			var ch := waveform.channel()
			if ch:
				ProjectMgr.update_channel(ch, {pname: v}, "サンプルの%s" % pi.label, {pname: old}))
		_controls[pname] = pc
		row.add_child(pc)

	row.add_child(VSeparator.new())
	var chop := VBoxContainer.new()
	chop.add_theme_constant_override("separation", 4)
	row.add_child(chop)
	var chop_title := Label.new()
	chop_title.text = "チョップ（切り分けて鍵盤に並べる。1 つ目が C4、次が C#4 …）"
	chop_title.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	chop_title.add_theme_font_size_override("font_size", 12)
	chop.add_child(chop_title)
	var chop_row := HBoxContainer.new()
	chop_row.add_theme_constant_override("separation", 6)
	chop.add_child(chop_row)
	var by_onset := _button("言葉の頭で切る", "音の立ち上がり（言葉や打音の頭）を見つけて、そこで切る")
	by_onset.pressed.connect(chop_by_onsets)
	chop_row.add_child(by_onset)
	var sens := OptionButton.new()
	sens.focus_mode = Control.FOCUS_NONE
	sens.tooltip_text = "細かさ（細かいほど、小さな立ち上がりでも切る）"
	for spec in [["粗く", 0.2], ["ふつう", 0.5], ["細かく", 0.85]]:
		sens.add_item(spec[0])
	sens.select(1)
	sens.item_selected.connect(func(i: int) -> void: _sensitivity = [0.2, 0.5, 0.85][i])
	chop_row.add_child(sens)
	var equal := MenuButton.new()
	equal.text = "等分 ▼"
	equal.flat = false
	equal.focus_mode = Control.FOCUS_NONE
	equal.tooltip_text = "始まり〜終わりを同じ長さに分ける"
	for n in EQUAL_CHOICES:
		equal.get_popup().add_item("%d 等分" % n, n)
	equal.get_popup().id_pressed.connect(chop_equal)
	chop_row.add_child(equal)
	var beats := MenuButton.new()
	beats.text = "拍で ▼"
	beats.flat = false
	beats.focus_mode = Control.FOCUS_NONE
	beats.tooltip_text = "曲のテンポで、始まりから拍ごとに切る（声を曲のテンポで録ったとき）"
	for i in BEAT_CHOICES.size():
		beats.get_popup().add_item(BEAT_CHOICES[i][0], i)
	beats.get_popup().id_pressed.connect(func(i: int) -> void: chop_by_beats(BEAT_CHOICES[i][1]))
	chop_row.add_child(beats)
	var clear := _button("やめる", "チョップをやめる（切れ目をすべて消す）")
	clear.pressed.connect(func() -> void: _apply_values({"slices": []}, "チョップをやめる"))
	chop_row.add_child(clear)
	var to_roll := _button("ピアノロールに並べる", "断片を、元の位置どおりに今のパターンへノートとして並べる（並べ替えて新しいフレーズに）")
	to_roll.pressed.connect(place_slices_in_pattern)
	chop_row.add_child(to_roll)

	waveform = WaveformView.new()
	waveform.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(waveform)
	var hint := Label.new()
	hint.text = "▼ をドラッグ: 始まり・終わり   クリック: 試聴   ダブルクリック: そこで切る   切れ目のドラッグ: 動かす   右クリック: 断片の逆再生・切れ目を消す"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(AppTheme.TEXT_DIM, 0.7))
	hint.clip_text = true
	_body.add_child(hint)

	_empty = Label.new()
	_empty.text = "選択中のチャンネルはサンプル（WAV）ではありません。\nWAV のチャンネルを選ぶと、ここで切り取り・逆再生・ピッチ・チョップができます。\n（声ネタは、ブラウザやエクスプローラーから WAV をチャンネルラックにドロップ）"
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	add_child(_empty)

	ProjectMgr.selected_channel_changed.connect(_refresh)
	ProjectMgr.project_replaced.connect(_refresh)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_CHANNELS:
			_refresh())
	_refresh()


func _button(p_text: String, p_tip: String) -> Button:
	var b := Button.new()
	b.text = p_text
	b.tooltip_text = p_tip
	b.focus_mode = Control.FOCUS_NONE
	return b


func _apply_values(p_values: Dictionary, p_name: String) -> void:
	var ch := waveform.channel()
	if ch:
		ProjectMgr.update_channel(ch, p_values, p_name)


func _refresh() -> void:
	var ch := waveform.channel()
	_body.visible = ch != null
	_empty.visible = ch == null
	if ch == null:
		return
	_title.text = "サンプル: %s" % ch.name
	_reverse.set_pressed_no_signal(ch.reverse)
	_one_shot.set_pressed_no_signal(ch.one_shot)
	for k in _controls:
		(_controls[k] as ParamControl).set_value_no_signal(float(ch.get(k)))
	var info: Dictionary = AudioEngine.stream.get_sample_info(ch.sample_path)
	var secs := float(info.get("seconds", 0.0))
	_info.text = "%s   %.2f 秒（切り取り後 %.2f 秒）%s" % [ch.sample_path.get_file(), secs, secs * (ch.sample_end - ch.sample_start),
		"   断片 %d 個（C4〜%s）" % [ch.slices.size(), NoteUtil.key_name(ChannelData.SLICE_KEY + ch.slices.size() - 1)] if ch.is_chopped() else ""]
	waveform.queue_redraw()


# ------------------------------------------------------------
# チョップ
# ------------------------------------------------------------

func chop_by_onsets() -> void:
	var ch := waveform.channel()
	if ch == null:
		return
	var cuts := []
	for p in AudioEngine.stream.detect_onsets(ch.sample_path, _sensitivity):
		cuts.append(p)
	_apply_cuts(ch, cuts, "言葉の頭で切る")


func chop_equal(p_count: int) -> void:
	var ch := waveform.channel()
	if ch == null:
		return
	var cuts := []
	for i in range(1, p_count):
		cuts.append(lerpf(ch.sample_start, ch.sample_end, float(i) / p_count))
	_apply_cuts(ch, cuts, "%d 等分" % p_count)


func chop_by_beats(p_beats: float) -> void:
	var ch := waveform.channel()
	if ch == null:
		return
	var secs := float(AudioEngine.stream.get_sample_info(ch.sample_path).get("seconds", 0.0))
	if secs <= 0.0:
		return
	var step := p_beats * 60.0 / ProjectMgr.project.bpm / secs # 0..1 での 1 区切り
	var cuts := []
	var p := ch.sample_start + step
	while p < ch.sample_end - 0.0005 and cuts.size() < 127:
		cuts.append(p)
		p += step
	_apply_cuts(ch, cuts, "拍で切る")


func _apply_cuts(p_ch: ChannelData, p_cuts: Array, p_name: String) -> void:
	var sl := WaveformView.slices_from_cuts(p_ch.sample_start, p_ch.sample_end, p_cuts)
	ProjectMgr.update_channel(p_ch, {"slices": sl}, "%s (%s)" % [p_name, p_ch.name])


## 断片を元の時間どおりに今のパターンへ並べる（1 回の Undo。足りなければパターンを伸ばす）
func place_slices_in_pattern() -> void:
	var ch := waveform.channel()
	var pat := ProjectMgr.current_pattern()
	if ch == null or pat == null or not ch.is_chopped():
		return
	var p := ProjectMgr.project
	var secs := float(AudioEngine.stream.get_sample_info(ch.sample_path).get("seconds", 0.0))
	var speed := pow(2.0, ch.pitch / 12.0) # ピッチを上げると速く鳴る
	var ticks_per_sec := p.bpm / 60.0 * p.ppq
	var first := float(ch.slices[0].start)
	var notes: Array[NoteData] = []
	for i in ch.slices.size():
		var s: Dictionary = ch.slices[i]
		var t := roundi((float(s.start) - first) * secs / speed * ticks_per_sec)
		var len := maxi(p.ticks_per_step() / 2, roundi((float(s.end) - float(s.start)) * secs / speed * ticks_per_sec))
		notes.append(NoteData.create(ch.id, t, len, ChannelData.SLICE_KEY + i, 0.8))
	var end := 0
	for n in notes:
		end = maxi(end, n.end_tick())
	var bars := ceili(float(end) / p.ticks_per_bar())
	if bars > pat.length_bars:
		ProjectMgr.set_pattern_length(pat, mini(64, bars))
	ProjectMgr.edit_notes("チョップを並べる (%s)" % ch.name, pat, notes, [] as Array[NoteData])
