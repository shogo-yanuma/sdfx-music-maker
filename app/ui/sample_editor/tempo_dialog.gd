class_name TempoDialog
extends ConfirmationDialog
## 「曲のテンポに合わせる」: 素材の BPM を決めて、音程を変えずに長さを曲に合わせる。
## BPM は、前に決めた値 → ファイル名 → 長さ（ちょうど何小節かとみなす）の順で見当を付けて入れておく。

var bpm_box: SpinBox
var result: Label
var _source: Label
var _ch: ChannelData
var _secs := 0.0 # 切り取った範囲の、元の長さ


func _init() -> void:
	title = "曲のテンポに合わせる"
	ok_button_text = "合わせる"
	cancel_button_text = "キャンセル"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.custom_minimum_size = Vector2(460, 0)
	add_child(box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	row.add_child(_label("素材の BPM"))
	bpm_box = SpinBox.new()
	bpm_box.min_value = TempoFit.MIN_BPM
	bpm_box.max_value = TempoFit.MAX_BPM
	bpm_box.step = 0.01
	bpm_box.custom_arrow_step = 1.0
	bpm_box.update_on_text_changed = true # 数字を打っている途中でも結果を出す（確定前に「合わせる」を押しても効く）
	bpm_box.value_changed.connect(func(_v: float) -> void: _refresh())
	row.add_child(bpm_box)
	for spec in [["÷2", 0.5, "半分のテンポにする"], ["×2", 2.0, "倍のテンポにする"]]:
		var b := _button(spec[0], spec[2])
		b.pressed.connect(func() -> void: bpm_box.value *= spec[1])
		row.add_child(b)
	_source = _label("")
	_source.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	box.add_child(_source)
	var bars := HBoxContainer.new()
	bars.add_theme_constant_override("separation", 6)
	box.add_child(bars)
	bars.add_child(_label("BPM が分からないとき: この長さは"))
	for n in [1, 2, 4, 8]:
		var b := _button("%d 小節" % n, "切り取った範囲がちょうど %d 小節だとして、BPM を求める" % n)
		b.pressed.connect(set_bars.bind(n))
		bars.add_child(b)
	result = _label("")
	result.add_theme_color_override("font_color", AppTheme.ACCENT)
	box.add_child(result)
	confirmed.connect(_apply)


func open_for(p_ch: ChannelData) -> void:
	_ch = p_ch
	var full := float(AudioEngine.stream.get_sample_info(SoundPacks.resolve(p_ch.sample_path)).get("seconds", 0.0))
	_secs = full * (p_ch.sample_end - p_ch.sample_start)
	var bpm := p_ch.source_bpm
	_source.text = "前に合わせたときの値です"
	if bpm <= 0.0:
		bpm = TempoFit.bpm_from_name(p_ch.sample_path, full)
		_source.text = "ファイル名から読み取りました"
	if bpm <= 0.0:
		var g := TempoFit.guess_from_length(_secs, ProjectMgr.project.beats_per_bar)
		bpm = g.get("bpm", 0.0)
		_source.text = "ちょうど %d 小節のループだとした場合の見当です。違っていたら直してください" % g.get("bars", 0)
	if bpm <= 0.0:
		bpm = ProjectMgr.project.bpm
		_source.text = "見当が付きませんでした。素材の BPM を入れてください"
	bpm_box.set_value_no_signal(bpm)
	_refresh()
	popup_centered()


func set_bars(p_bars: int) -> void:
	bpm_box.value = TempoFit.bpm_from_bars(_secs, p_bars, ProjectMgr.project.beats_per_bar)
	_source.text = "ちょうど %d 小節として求めました" % p_bars


func _refresh() -> void:
	if _ch == null:
		return
	var song := ProjectMgr.project.bpm
	var s := TempoFit.stretch_for(_ch, bpm_box.value, song)
	var secs := _secs * s * _ch.length_factor() / _ch.stretch
	result.text = "曲は %s BPM → 長さ %d%%（%.2f 秒 = %.2f 拍）。音程は変わりません" % [String.num(song, 2), roundi(s * 100.0), secs, secs * song / 60.0]
	if s < 0.75 or s > 1.35:
		result.text += "\n大きく変えるので、音が少しざらつくことがあります"


func _apply() -> void:
	if _ch and ProjectMgr.project.channels.has(_ch):
		ProjectMgr.update_channel(_ch, {"stretch": TempoFit.stretch_for(_ch, bpm_box.value, ProjectMgr.project.bpm), "source_bpm": bpm_box.value}, "曲のテンポに合わせる")


func _label(p_text: String) -> Label:
	var l := Label.new()
	l.text = p_text
	return l


func _button(p_text: String, p_tip: String) -> Button:
	var b := Button.new()
	b.text = p_text
	b.tooltip_text = p_tip
	b.focus_mode = Control.FOCUS_NONE
	return b
