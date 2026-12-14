class_name SampleEditor
extends VBoxContainer
## 選択中のサンプルのチャンネルを編集する（下のタブ「サンプル」）。元の WAV は変えない（非破壊）。
## 上: 逆再生・試聴・リセットとつまみ（ピッチ・音量・フェード）。中: チョップ（切り分け）。下: 波形。

signal record_requested ## 「● マイクで録音」
signal vocoder_requested(channel: ChannelData) ## 「シンセに歌わせる」
signal voice_editor_requested ## 「♪ 歌を 1 音ずつ直す」

## つまみの定義（ParamControl / EffectCatalog と同じ形）
const PARAMS := [
	{"name": "pitch", "label": "ピッチ", "min": -24.0, "max": 24.0, "default": 0.0, "unit": "半音", "steps": 49},
	{"name": "stretch", "label": "長さ", "min": ChannelData.MIN_STRETCH, "max": ChannelData.MAX_STRETCH, "default": 1.0, "unit": "%", "log": true},
	{"name": "gain_db", "label": "音量", "min": -24.0, "max": 12.0, "default": 0.0, "unit": "dB"},
	{"name": "fade_in", "label": "フェードイン", "min": 0.0, "max": 2000.0, "default": 0.0, "unit": "ms", "log": false},
	{"name": "fade_out", "label": "フェードアウト", "min": 0.0, "max": 2000.0, "default": 0.0, "unit": "ms", "log": false},
]
## 音程補正（ケロケロ）のつまみ
const TUNE_PARAMS := [
	{"name": "tune_speed", "label": "補正の速さ", "min": 0.0, "max": 200.0, "default": 0.0, "unit": "ms", "log": false},
	{"name": "tune_mix", "label": "かかり具合", "min": 0.0, "max": 1.0, "default": 1.0, "unit": "%", "log": false},
]
const EQUAL_CHOICES := [2, 4, 8, 16, 32]
const BEAT_CHOICES := [["1 拍", 1.0], ["1/2 拍", 0.5], ["1/4 拍", 0.25], ["1 小節", 4.0]]

var waveform: WaveformView
var _title: Label
var _reverse: CheckBox
var _keep: CheckBox
var _tempo: Button
var tempo_dialog: TempoDialog
var _tune_on: CheckBox
var _tune_key: OptionButton
var _tune_scale: OptionButton
var _tune_guess: Button
var _one_shot: CheckBox
var _controls := {}
var _body: Control
var _empty: Control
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
			AudioEngine.preview_channel(ch, ChannelData.SLICE_KEY if ch.is_chopped() else ch.root_key, _play_ticks(ch)))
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
	var reset := _button("編集をリセット", "切り取り・逆再生・ピッチ・長さ・音量・フェード・ケロケロ・チョップ・歌の 1 音ずつの直しを元に戻す（元の WAV のまま）")
	reset.pressed.connect(func() -> void: _apply_values(ChannelData.EDIT_DEFAULTS.duplicate(true), "サンプルの編集のリセット"))
	head.add_child(reset)
	var voice := _button("♪ 歌を 1 音ずつ直す", "歌を 1 音ずつに分けて、音程・長さ・タイミングをマウスで直す画面を開く")
	voice.add_theme_color_override("font_color", AppTheme.ACCENT)
	voice.pressed.connect(func() -> void: voice_editor_requested.emit())
	head.add_child(voice)
	var vocoder := _button("シンセに歌わせる", "ボコーダーを作る: この声の言葉で、シンセの和音がしゃべる・歌う。\nシンセのチャンネルとミキサーの設定、仮の和音までまとめて用意する（Ctrl+Z で戻せる）")
	vocoder.pressed.connect(func() -> void:
		if waveform.channel():
			vocoder_requested.emit(waveform.channel()))
	head.add_child(vocoder)
	_info = Label.new()
	_info.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_info.add_theme_font_size_override("font_size", 12)
	_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info.clip_text = true
	head.add_child(_info)
	head.add_child(_record_button())

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_body.add_child(row)
	var left := VBoxContainer.new() # つまみの下に「長さを保つ」と「曲のテンポに合わせる」
	left.add_theme_constant_override("separation", 4)
	row.add_child(left)
	var knobs := HBoxContainer.new()
	knobs.add_theme_constant_override("separation", 6)
	left.add_child(knobs)
	for pi in PARAMS:
		knobs.add_child(_param(pi))
	_controls["stretch"].tooltip_text = "音程を変えずに、長さだけ伸び縮みさせる（80〜130% くらいが自然。ダブルクリックで 100%）"
	var under := HBoxContainer.new()
	under.add_theme_constant_override("separation", 8)
	left.add_child(under)
	_keep = CheckBox.new()
	_keep.text = "長さを保つ"
	_keep.focus_mode = Control.FOCUS_NONE
	_keep.add_theme_font_size_override("font_size", 12)
	_keep.tooltip_text = "オン: 長さを変えずにピッチだけ変える（歌声向き。上下 3〜4 半音くらいまでが自然）\nオフ: 早回し・遅回し（長さも変わる）"
	_keep.toggled.connect(func(on: bool) -> void: _apply_values({"keep_length": on}, "長さを保つ" if on else "長さを保つのをやめる"))
	under.add_child(_keep)
	_tempo = _button("", "BPM の違う素材（ループなど）を、音程を変えずに曲のテンポに合わせる")
	_tempo.add_theme_font_size_override("font_size", 12)
	_tempo.pressed.connect(func() -> void:
		var ch := waveform.channel()
		if ch:
			tempo_dialog.open_for(ch))
	under.add_child(_tempo)
	tempo_dialog = TempoDialog.new()
	add_child(tempo_dialog)

	row.add_child(VSeparator.new())
	_build_tune(row)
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

	_empty = VBoxContainer.new()
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	(_empty as VBoxContainer).alignment = BoxContainer.ALIGNMENT_CENTER
	_empty.add_theme_constant_override("separation", 10)
	var empty_text := Label.new()
	empty_text.text = "選択中のチャンネルはサンプル（WAV）ではありません。\nWAV のチャンネルを選ぶと、ここで切り取り・逆再生・ピッチ・チョップができます。\n（声ネタは、ブラウザやエクスプローラーから WAV をチャンネルラックにドロップするか、マイクで録音）"
	empty_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	empty_text.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_empty.add_child(empty_text)
	var rec := _record_button()
	rec.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_empty.add_child(rec)
	add_child(_empty)

	ProjectMgr.selected_channel_changed.connect(_refresh)
	ProjectMgr.project_replaced.connect(_refresh)
	ProjectMgr.project_changed.connect(func(k: StringName) -> void:
		if k == ProjectMgr.KIND_CHANNELS or k == ProjectMgr.KIND_TEMPO:
			_refresh())
	_refresh()


func _param(p_info: Dictionary) -> ParamControl:
	var pc := ParamControl.new(p_info, float(p_info.default))
	var pname: String = p_info.name
	pc.previewed.connect(func(v: float) -> void:
		var ch := waveform.channel()
		if ch:
			ProjectMgr.preview_channel_values(ch, {pname: v}))
	pc.committed.connect(func(v: float, old: float) -> void:
		var ch := waveform.channel()
		if ch:
			ProjectMgr.update_channel(ch, {pname: v}, "サンプルの%s" % p_info.label, {pname: old}))
	pc.custom_minimum_size.x = 62
	_controls[pname] = pc
	return pc


## 音程補正（ケロケロボイス）: オン・キー・音階・声から推定、つまみ 2 つ
func _build_tune(p_row: Control) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	p_row.add_child(box)
	_tune_on = CheckBox.new()
	_tune_on.text = "ケロケロ（音程補正）"
	_tune_on.focus_mode = Control.FOCUS_NONE
	_tune_on.tooltip_text = "声の音程を、選んだ音階の一番近い音に吸い付かせる。\n伴奏やリバーブの無い、1 人の声できれいにかかる"
	_tune_on.toggled.connect(func(on: bool) -> void: _apply_values({"tune_on": on}, "ケロケロ" if on else "ケロケロをやめる"))
	box.add_child(_tune_on)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 4)
	box.add_child(line)
	_tune_key = OptionButton.new()
	_tune_key.focus_mode = Control.FOCUS_NONE
	_tune_key.tooltip_text = "曲のキー（主音）"
	for i in 12:
		_tune_key.add_item(NoteUtil.key_name(60 + i).trim_suffix("4"), i)
	_tune_key.item_selected.connect(func(i: int) -> void: _apply_values({"tune_key": i}, "ケロケロのキー"))
	line.add_child(_tune_key)
	_tune_scale = OptionButton.new()
	_tune_scale.focus_mode = Control.FOCUS_NONE
	_tune_scale.tooltip_text = "吸い付く先の音。音の数が少ないほど、大きくカクッと動いてケロケロが目立つ"
	_tune_scale.fit_to_longest_item = false # 横に並べるものが多いので、幅を抑える
	_tune_scale.clip_text = true
	_tune_scale.custom_minimum_size = Vector2(112, 0)
	for k in ChannelData.TUNE_SCALES:
		_tune_scale.add_item(ChannelData.TUNE_SCALES[k][0])
	_tune_scale.item_selected.connect(func(i: int) -> void: _apply_values({"tune_scale": ChannelData.TUNE_SCALES.keys()[i]}, "ケロケロの音階"))
	line.add_child(_tune_scale)
	_tune_guess = _button("声から推定", "声の音程を調べて、よく合うメジャーのキーを選ぶ（目安。曲のキーが分かっていれば、それを選ぶ）")
	_tune_guess.pressed.connect(guess_tune_key)
	line.add_child(_tune_guess)
	for pi in TUNE_PARAMS:
		p_row.add_child(_param(pi))
	_controls["tune_speed"].tooltip_text = "0 ms: 一瞬で吸い付く（ケロケロ） / 大きくすると自然な補正"
	_controls["tune_mix"].tooltip_text = "100%: 補正した声だけ / 下げると元の声を混ぜる"


func guess_tune_key() -> void:
	var ch := waveform.channel()
	if ch == null:
		return
	var key := AudioEngine.stream.guess_major_key(SoundPacks.resolve(ch.sample_path))
	if key < 0:
		_info.text = "声の音程が見つかりませんでした（伴奏の無い声で試してください）"
		return
	_apply_values({"tune_key": key, "tune_scale": "major"}, "ケロケロのキーを推定")


## 最後まで試聴できる長さ（「最後まで鳴らす」がオフでも途中で切れないように）
func _play_ticks(p_ch: ChannelData) -> int:
	var part := p_ch.sample_end - p_ch.sample_start
	if p_ch.is_chopped():
		part = float(p_ch.slices[0].end) - float(p_ch.slices[0].start)
	var secs := float(AudioEngine.stream.get_sample_info(p_ch.sample_path).get("seconds", 0.0))
	return maxi(1, ceili(part * secs * p_ch.length_factor() * ProjectMgr.project.bpm / 60.0 * ProjectMgr.project.ppq))


func _record_button() -> Button:
	var b := _button("● マイクで録音", "PC のマイクで声などを録って、サンプルのチャンネルにする")
	b.add_theme_color_override("font_color", AppTheme.RECORD)
	b.pressed.connect(func() -> void: record_requested.emit())
	return b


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
	_keep.set_pressed_no_signal(ch.keep_length)
	var off := TempoFit.is_off(ch, ProjectMgr.project.bpm) # 合わせた後で曲のテンポが変わった
	_tempo.text = "♩ 曲のテンポに合わせ直す" if off else "♩ 曲のテンポに合わせる"
	if off:
		_tempo.add_theme_color_override("font_color", AppTheme.ACCENT)
	else:
		_tempo.remove_theme_color_override("font_color")
	_tune_on.set_pressed_no_signal(ch.tune_on)
	_tune_key.select(ch.tune_key)
	_tune_scale.select(ChannelData.TUNE_SCALES.keys().find(ch.tune_scale))
	_tune_key.disabled = not ch.tune_on or ch.tune_scale == "chromatic" # すべての音ならキーは関係ない
	_tune_scale.disabled = not ch.tune_on
	_tune_guess.disabled = not ch.tune_on
	for k in ["tune_speed", "tune_mix"]:
		_controls[k].modulate.a = 1.0 if ch.tune_on else 0.4
	for k in _controls:
		(_controls[k] as ParamControl).set_value_no_signal(float(ch.get(k)))
	var info: Dictionary = AudioEngine.stream.get_sample_info(ch.sample_path)
	var secs := float(info.get("seconds", 0.0))
	_info.text = "%s   %.2f 秒（編集後 %.2f 秒）%s" % [ch.sample_path.get_file(), secs, secs * (ch.sample_end - ch.sample_start) * ch.length_factor(),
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
		cuts.append(VoiceNotes.to_edited(ch.voice_notes, p)) # 歌の音を動かしていれば、動かした後の位置に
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
	var step := p_beats * 60.0 / ProjectMgr.project.bpm / (secs * ch.length_factor()) # 0..1 での 1 区切り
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
	secs *= ch.length_factor()
	var ticks_per_sec := p.bpm / 60.0 * p.ppq
	var first := float(ch.slices[0].start)
	var notes: Array[NoteData] = []
	for i in ch.slices.size():
		var s: Dictionary = ch.slices[i]
		var t := roundi((float(s.start) - first) * secs * ticks_per_sec)
		var len := maxi(p.ticks_per_step() / 2, roundi((float(s.end) - float(s.start)) * secs * ticks_per_sec))
		notes.append(NoteData.create(ch.id, t, len, ChannelData.SLICE_KEY + i, 0.8))
	var end := 0
	for n in notes:
		end = maxi(end, n.end_tick())
	var bars := ceili(float(end) / p.ticks_per_bar())
	if bars > pat.length_bars:
		ProjectMgr.set_pattern_length(pat, mini(64, bars))
	ProjectMgr.edit_notes("チョップを並べる (%s)" % ch.name, pat, notes, [] as Array[NoteData])
