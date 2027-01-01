class_name AboutDialog
extends AcceptDialog
## 「ヘルプ → このアプリについて」。バージョンと、使っているライブラリのライセンスを出す。
## licenses/*.txt は各ライブラリの原文の写し（export_presets.cfg の include_filter で exe にも入れる）。

const LICENSE_DIR := "res://app/ui/about/licenses/"
const LICENSES := [
	["SDFX Music Maker", "sdfx_music_maker.txt"],
	["godot-cpp", "godot-cpp.txt"],
	["libogg", "libogg.txt"],
	["libvorbis", "libvorbis.txt"],
	["MuseScore General（GM 音源。「音源の追加」で入れたとき）", "musescore_general.txt"],
	["Mozilla のルート証明書の一覧（Android 版の https に使う）", "cacert.txt"],
]

var version_label: Label
var license_text: TextEdit


func _init() -> void:
	title = "このアプリについて"
	ok_button_text = "閉じる"


func _ready() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	add_child(v)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	v.add_child(head)
	var icon := TextureRect.new()
	icon.texture = load("res://app/icon/icon.svg")
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size = Vector2(72, 72)
	head.add_child(icon)
	var info := VBoxContainer.new()
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_child(info)
	var name_label := Label.new()
	name_label.text = AppInfo.NAME
	name_label.add_theme_font_size_override("font_size", 22)
	info.add_child(name_label)
	version_label = Label.new()
	version_label.text = "バージョン %s（Godot %s）" % [AppInfo.version(), Engine.get_version_info().string]
	version_label.add_theme_color_override("font_color", AppTheme.TEXT_DIM)
	info.add_child(version_label)
	var link := LinkButton.new()
	link.text = "GitHub のページ"
	link.uri = AppInfo.HOME
	info.add_child(link)

	var caption := Label.new()
	caption.text = "ライセンス"
	v.add_child(caption)
	license_text = TextEdit.new()
	license_text.editable = false
	license_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	license_text.custom_minimum_size = Vector2(620, 300)
	license_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(license_text)

	about_to_popup.connect(func() -> void:
		if license_text.text.is_empty(): # 長いので、初めて開いたときに作る
			license_text.text = build_license_text())


static func build_license_text() -> String:
	var out := PackedStringArray()
	for e in LICENSES:
		out.append(_section(e[0], FileAccess.get_file_as_string(LICENSE_DIR + e[1])))
	out.append(_section("dr_flac", "Public Domain (Unlicense) / MIT No Attribution\nhttps://github.com/mackron/dr_libs"))
	out.append(_section("Godot Engine", Engine.get_license_text()))
	# Godot に含まれるライブラリ（FreeType・mbed TLS など）
	var parts := PackedStringArray()
	for c in Engine.get_copyright_info():
		parts.append(c.name)
		for p in c.parts:
			for who in p.copyright:
				parts.append("    © " + who)
			parts.append("    License: " + p.license)
	out.append(_section("Third-party components in Godot Engine", "\n".join(parts)))
	var texts := Engine.get_license_info()
	for key in texts:
		out.append(_section("License: " + key, texts[key]))
	return "\n\n".join(out)


static func _section(p_title: String, p_body: String) -> String:
	return "==== %s ====\n\n%s" % [p_title, p_body.strip_edges()]
