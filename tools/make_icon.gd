extends SceneTree
## アプリのアイコン（app/icon/icon.svg）から Windows 用の icon.ico を作る。
## 16・24 ピクセルは線を太くした icon_small.svg を使う（細部がつぶれるため）。ICO の中身は各サイズの PNG。
## 実行: Godot --headless --path . -s res://tools/make_icon.gd

const DIR := "res://app/icon/"
const SIZES := [16, 24, 32, 48, 64, 128, 256]


func _initialize() -> void:
	var big := FileAccess.get_file_as_string(DIR + "icon.svg")
	var small := FileAccess.get_file_as_string(DIR + "icon_small.svg")
	var pngs: Array[PackedByteArray] = []
	for s in SIZES:
		var img := Image.new()
		var err := img.load_svg_from_string(small if s <= 24 else big, s / 256.0)
		if err != OK or img.get_width() != s:
			push_error("描画できません: %d px" % s)
			quit(1)
			return
		pngs.append(img.save_png_to_buffer())
	# ICO: ヘッダ（6 バイト）＋ 項目（16 バイト × 枚数）＋ 各 PNG
	var out := PackedByteArray()
	out.resize(6 + 16 * SIZES.size())
	out.encode_u16(0, 0)
	out.encode_u16(2, 1) # 1 = アイコン
	out.encode_u16(4, SIZES.size())
	var offset := out.size()
	for i in SIZES.size():
		var e := 6 + 16 * i
		var s: int = SIZES[i]
		out.encode_u8(e, s % 256) # 256 は 0 と書く決まり
		out.encode_u8(e + 1, s % 256)
		out.encode_u8(e + 2, 0) # パレット数
		out.encode_u8(e + 3, 0)
		out.encode_u16(e + 4, 1) # 面の数
		out.encode_u16(e + 6, 32) # ビット数
		out.encode_u32(e + 8, pngs[i].size())
		out.encode_u32(e + 12, offset)
		offset += pngs[i].size()
	for p in pngs:
		out.append_array(p)
	var f := FileAccess.open(DIR + "icon.ico", FileAccess.WRITE)
	f.store_buffer(out)
	f.close()
	print("作りました: %sicon.ico（%d バイト、%s px）" % [DIR, out.size(), SIZES])
	quit()
