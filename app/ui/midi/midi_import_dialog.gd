class_name MidiImportDialog
extends ConfirmationDialog
## 「ファイル → MIDI ファイルを読み込む」。.mid を選ぶ（またはウィンドウにドロップする）と、中身の概要と読み込み方を出す。

signal imported(plan: Dictionary)
signal failed(message: String)

var midi: MidiFile
var midi_name := ""
var _summary: Label
var _target: OptionButton
var _section: OptionButton
var _tempo: CheckBox
var _place: CheckBox
var _parts: Label
var _file_dialog: FileDialog

const TARGET_NEW := 0
const TARGET_SELECTED := 1
const TARGET_GM := 2


func _init() -> void:
	title = "MIDI ファイルの読み込み"
	ok_button_text = "読み込む"
	cancel_button_text = "キャンセル"
	min_size = Vector2i(560, 0)
	wrap_controls = true


func _ready() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	_summary = Label.new()
	_summary.add_theme_color_override("font_color", AppTheme.ACCENT)
	v.add_child(_summary)
	_parts = Label.new()
	_parts.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	_parts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_parts.custom_minimum_size = Vector2(520, 0)
	v.add_child(_parts)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	v.add_child(grid)

	grid.add_child(_label("読み込み先"))
	_target = OptionButton.new()
	_target.add_item("パートごとに、MIDI の楽器で鳴らす（GM 音源）", TARGET_GM)
	_target.add_item("パートごとに新しいシンセのチャンネルを作る", TARGET_NEW)
	_target.add_item("選択中のチャンネルにまとめる", TARGET_SELECTED)
	_target.item_selected.connect(func(_i: int) -> void: _refresh())
	grid.add_child(_target)

	grid.add_child(_label("パターンの区切り"))
	_section = OptionButton.new()
	for b in MidiImporter.SECTION_CHOICES:
		_section.add_item("%d 小節ごと" % b, b)
	_section.select(MidiImporter.SECTION_CHOICES.find(8))
	_section.tooltip_text = "曲をこの長さのパターンに分けます。中身が同じ区間は同じパターンを使い回します"
	grid.add_child(_section)

	grid.add_child(Control.new())
	_tempo = CheckBox.new()
	_tempo.button_pressed = true
	grid.add_child(_tempo)
	grid.add_child(Control.new())
	_place = CheckBox.new()
	_place.text = "プレイリストの空いているトラックに並べる"
	_place.button_pressed = true
	grid.add_child(_place)

	confirmed.connect(_do_import)

	_file_dialog = FileDialog.new()
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.use_native_dialog = true
	_file_dialog.filters = PackedStringArray(["*.mid, *.midi ; MIDI ファイル"])
	_file_dialog.file_selected.connect(func(path: String) -> void: open_path(path))
	add_child(_file_dialog)


func _label(p_text: String) -> Label:
	var l := Label.new()
	l.text = p_text
	return l


static func is_midi_file(p_path: String) -> bool:
	return p_path.get_extension().to_lower() in ["mid", "midi"]


func pick_file() -> void:
	_file_dialog.popup_centered_ratio(0.6)


## .mid を読んでダイアログを出す。読めなければエラーの文を返す
func open_path(p_path: String) -> String:
	var m := MidiFile.load_file(p_path)
	if not m.error.is_empty():
		failed.emit("MIDI ファイルを読み込めませんでした: " + m.error)
		return m.error
	midi = m
	midi_name = p_path.get_file().get_basename()
	# GM 音源を入れていれば MIDI の楽器で鳴らすのを先に選ぶ
	var gm_ok := GmCatalog.is_available()
	_target.set_item_disabled(_target.get_item_index(TARGET_GM), not gm_ok)
	_target.set_item_text(_target.get_item_index(TARGET_GM), "パートごとに、MIDI の楽器で鳴らす（GM 音源）" if gm_ok
		else "パートごとに、MIDI の楽器で鳴らす（GM 音源。ツール → 音源の追加 で入れると選べます）")
	_target.select(_target.get_item_index(TARGET_GM if gm_ok else TARGET_NEW))
	_refresh()
	size = Vector2i.ZERO
	popup_centered()
	return ""


func _refresh() -> void:
	if midi == null:
		return
	var p := ProjectMgr.project
	var bars := ceili(float(midi.end_tick()) * p.ppq / midi.division / p.ticks_per_bar())
	_summary.text = "%s: パート %d・ノート %d・約 %d 小節（BPM %s）" % [midi_name, midi.parts.size(), midi.note_count(), bars, str(midi.first_bpm())]
	var lines := PackedStringArray()
	for part in midi.parts:
		var to := ""
		match _target.get_selected_id():
			TARGET_NEW:
				to = " → シンセ「%s」" % MidiImporter.guess_preset(part)
			TARGET_GM:
				var bp := MidiImporter.gm_preset(part)
				to = " → GM「%s」" % GmCatalog.preset_name(bp[0], bp[1])
		lines.append("・%s（%d 音）%s" % [part.name, part.notes.size(), to])
	_parts.text = "\n".join(lines)
	var ch := ProjectMgr.selected_channel()
	_target.set_item_disabled(_target.get_item_index(TARGET_SELECTED), ch == null)
	_target.set_item_text(_target.get_item_index(TARGET_SELECTED), "選択中のチャンネル（%s）にまとめる" % ch.name if ch else "選択中のチャンネルにまとめる")
	var changes := midi.tempo_changes(p.ppq)
	_tempo.text = "曲のテンポを MIDI に合わせる（%s → %s%s）" % [str(p.bpm), str(midi.first_bpm()),
		"・途中の切り替え %d か所" % changes.size() if not changes.is_empty() else ""]
	_tempo.disabled = is_equal_approx(p.bpm, midi.first_bpm()) and changes == p.tempo_changes
	_tempo.button_pressed = not _tempo.disabled


func options() -> Dictionary:
	var ch := ProjectMgr.selected_channel()
	return {
		"name": midi_name,
		"target_channel_id": ch.id if _target.get_selected_id() == TARGET_SELECTED and ch else -1,
		"gm": _target.get_selected_id() == TARGET_GM,
		"section_bars": _section.get_selected_id(),
		"place": _place.button_pressed,
	}


func _do_import() -> void:
	if midi == null:
		return
	var plan := MidiImporter.build(ProjectMgr.project, midi, options())
	if _tempo.button_pressed:
		ProjectMgr.import_midi(plan, midi.first_bpm(), midi.tempo_changes(ProjectMgr.project.ppq))
	else:
		ProjectMgr.import_midi(plan)
	imported.emit(plan)
