class_name SoundPacks
extends RefCounted
## 追加音源（オーケストラ・ギター・ベース・GM 音源）の一覧と置き場所。
## 開発中は tools/fetch_*.sh で res://samples/<id> に置く。エクスポートした exe では res:// に足せないので、
## アプリの「音源の追加」でユーザーのデータフォルダ（user://sound_packs/<id>）にダウンロードする。
## 曲ファイルには常に res://samples/... のパスを保存し、読むときに resolve() で実際の場所へ読み替える
## （開発環境と exe のどちらで作った曲でも、同じように開けるように）。

const RES_ROOT := "res://samples/"
const INSTALLED_MARK := ".installed" ## ダウンロードして展開し終えた印（途中で止まったものは使わない）

## parts: ダウンロードする zip（GitHub のタグのアーカイブ）と展開先（<id> の下のフォルダ）。
## zip の中の先頭のフォルダ（リポジトリ名-タグ）は外して展開する。skip を含むパスは展開しない。
## file があれば zip ではなく、ダウンロードしたものをそのまま dir/file に置く（SoundFont など 1 つのファイル）
const PACKS := [
	{
		"id": "vsco2",
		"name": "オーケストラ（VSCO 2 CE）",
		"description": "弦・金管・木管・鍵盤・打楽器の 67 種類（楽器 × 奏法）",
		"size": "ダウンロード・展開後とも 約 3GB",
		"license": "CC0（自由に使えます）",
		"home": "https://github.com/sgossner/VSCO-2-CE",
		"parts": [
			{"dir": "", "url": "https://github.com/sgossner/VSCO-2-CE/archive/refs/tags/1.1.0.zip", "skip": []},
		],
	},
	{
		"id": "freepats",
		"name": "ギター・ベース（FreePats）",
		"description": "エレキギター（クリーン）・エレキベース（指弾き・ピック）",
		"size": "ダウンロード 約 130MB（FLAC）",
		"license": "CC0（自由に使えます）",
		"home": "https://freepats.zenvoid.org/ElectricGuitar/",
		"parts": [
			# 軽量版（small）は使わないので展開しない
			{"dir": "guitar_clean", "url": "https://github.com/freepats/electric-guitar-FSBS-clean/archive/refs/tags/2026-08-07.zip", "skip": ["small", "picture.jpg"]},
			{"dir": "bass", "url": "https://github.com/freepats/electric-bass-YR/archive/refs/tags/2019-09-30.zip", "skip": []},
		],
	},
	{
		"id": "musescore_general",
		"name": "GM 音源（MuseScore General）",
		"description": "ピアノ・ギター・弦・管・シンセなど GM の標準の 128 種類とドラムセット",
		"size": "ダウンロード 約 40MB",
		"license": "MIT（自由に使えます。著作権表示は「ヘルプ → このアプリについて」）",
		"home": "https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/",
		"parts": [
			{"dir": "", "url": "https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General.sf3", "file": "MuseScore_General.sf3", "skip": []},
		],
	},
]

## ダウンロードした音源の置き場所（テストで差し替える）
static var user_root := "user://sound_packs/"
## 開発用の音源（tools/fetch_*.sh）の置き場所。曲に保存するパスは常に RES_ROOT（テストで「開発用が無い」状態を作るために分けている）
static var dev_root := RES_ROOT


static func pack(p_id: String) -> Dictionary:
	for p in PACKS:
		if p.id == p_id:
			return p
	return {}


static func res_dir(p_id: String) -> String:
	return dev_root + p_id


static func user_dir(p_id: String) -> String:
	return user_root.path_join(p_id)


## "dev"（開発用の samples に置いてある）/ "installed"（ダウンロード済み）/ "none"
static func status(p_id: String) -> String:
	if _has_files(res_dir(p_id)):
		return "dev"
	if FileAccess.file_exists(user_dir(p_id).path_join(INSTALLED_MARK)):
		return "installed"
	return "none"


static func is_available(p_id: String) -> bool:
	return status(p_id) != "none"


## 音源のフォルダの実際の場所（res://samples/<id> か user://sound_packs/<id>）。無ければ空
static func dir_of(p_id: String) -> String:
	match status(p_id):
		"dev":
			return res_dir(p_id)
		"installed":
			return user_dir(p_id)
	return ""


## 曲に保存されたパス（res://samples/<id>/...）を、実際に読める場所へ読み替える。読み替え先が無ければそのまま。
## SFZ は、フォルダの分け方が違っても（tools/fetch_freepats.sh は bass_finger・bass_pick、ダウンロードは bass）同じ名前のものを探す
static func resolve(p_path: String) -> String:
	if not p_path.begins_with(RES_ROOT):
		return p_path
	var rel := p_path.trim_prefix(RES_ROOT)
	var id := rel.get_slice("/", 0)
	var dir := "" if pack(id).is_empty() else dir_of(id)
	if dir.is_empty():
		return p_path
	var real := dir.path_join(rel.trim_prefix(id + "/"))
	if FileAccess.file_exists(real):
		return real
	if real.get_extension().to_lower() == "sfz":
		for sub in DirAccess.get_directories_at(dir):
			var moved := dir.path_join(sub).path_join(real.get_file())
			if FileAccess.file_exists(moved):
				return moved
	return p_path


## 実際の場所のパスを、曲に保存する形（res://samples/...）に戻す
static func canonical(p_path: String) -> String:
	var root := user_root if user_root.ends_with("/") else user_root + "/"
	if p_path.begins_with(root):
		return RES_ROOT + p_path.trim_prefix(root)
	return p_path


## ダウンロードした音源を消す（開発用の samples のものは消さない）
static func uninstall(p_id: String) -> bool:
	var dir := user_dir(p_id)
	if not DirAccess.dir_exists_absolute(dir):
		return true
	return remove_tree(dir)


## フォルダを中身ごと消す
static func remove_tree(p_dir: String) -> bool:
	var d := DirAccess.open(p_dir)
	if d == null:
		return not DirAccess.dir_exists_absolute(p_dir)
	d.include_hidden = true
	for sub in d.get_directories():
		if not remove_tree(p_dir.path_join(sub)):
			return false
	for f in d.get_files():
		if DirAccess.remove_absolute(p_dir.path_join(f)) != OK:
			return false
	return DirAccess.remove_absolute(p_dir) == OK


## zip の中のパス（先頭のフォルダを外したもの）を展開するか
static func should_extract(p_rel: String, p_skip: Array) -> bool:
	if p_rel.is_empty() or p_rel.ends_with("/"):
		return false
	for s in p_skip:
		if p_rel.contains(s):
			return false
	return true


## zip の中のパスから先頭のフォルダ（"VSCO-2-CE-1.1.0/" など）を外す
static func strip_top(p_path: String) -> String:
	var i := p_path.find("/")
	return p_path.substr(i + 1) if i >= 0 else ""


static func _has_files(p_dir: String) -> bool:
	var d := DirAccess.open(p_dir)
	if d == null:
		return false
	for f in d.get_files():
		if not f.begins_with("."):
			return true
	return not Array(d.get_directories()).filter(func(n: String) -> bool: return not n.begins_with(".")).is_empty()
