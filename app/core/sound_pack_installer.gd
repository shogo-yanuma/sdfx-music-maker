class_name SoundPackInstaller
extends Node
## 追加音源をダウンロードして展開する（Python や 7-Zip は使わない。Godot の HTTPRequest と ZIPReader だけ）。
## 1. 各 zip を user://sound_packs/.download/ にダウンロード
## 2. 別スレッドで user://sound_packs/.staging/<id>/ に展開（画面を止めない）
## 3. 全部そろったら user://sound_packs/<id>/ に置き換えて、印（.installed）を書く
## 途中で止めたり失敗したりしたら、作りかけのものは消す（前に入れていた音源はそのまま）。

signal progress(pack_id: String, ratio: float, text: String) ## ratio < 0 は「全体の大きさが分からない」
signal finished(pack_id: String, ok: bool, message: String)

var pack_id := "" ## 作業中の音源（空なら何もしていない）

var _http: HTTPRequest
var _thread: Thread
var _parts: Array = []
var _part_index := 0
var _cancel := false
var _zip_path := ""


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.use_threads = true
	_http.max_redirects = 10
	_http.download_chunk_size = 1 << 20
	_http.request_completed.connect(_on_downloaded)
	add_child(_http)


func is_busy() -> bool:
	return pack_id != ""


func install(p_id: String) -> bool:
	if is_busy():
		return false
	var p := SoundPacks.pack(p_id)
	if p.is_empty():
		return false
	pack_id = p_id
	_parts = p.parts
	_part_index = 0
	_cancel = false
	SoundPacks.remove_tree(_staging())
	DirAccess.make_dir_recursive_absolute(_download_dir())
	DirAccess.make_dir_recursive_absolute(_staging())
	_start_part()
	return true


## 手元の zip から入れる（テストや、ダウンロードできない環境のため）。p_zips は parts と同じ順
func install_from_zips(p_id: String, p_zips: Array) -> bool:
	if is_busy():
		return false
	var p := SoundPacks.pack(p_id)
	if p.is_empty() or p_zips.size() != p.parts.size():
		return false
	pack_id = p_id
	_parts = p.parts
	_part_index = 0
	_cancel = false
	SoundPacks.remove_tree(_staging())
	DirAccess.make_dir_recursive_absolute(_staging())
	_extract_chain(p_zips)
	return true


func cancel() -> void:
	if not is_busy():
		return
	_cancel = true
	if _http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		_http.cancel_request()
		_fail("取り消しました")


func _process(_delta: float) -> void:
	if not is_busy() or _http.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
		return
	var got := _http.get_downloaded_bytes()
	var total := _http.get_body_size()
	var label := "ダウンロード中 (%d/%d) %s" % [_part_index + 1, _parts.size(), _mb(got)]
	if total > 0:
		progress.emit(pack_id, float(got) / total, label + " / " + _mb(total))
	else:
		progress.emit(pack_id, -1.0, label)


func _start_part() -> void:
	var part: Dictionary = _parts[_part_index]
	_zip_path = _download_dir().path_join("%s_%d.%s" % [pack_id, _part_index, part.file.get_extension() if part.has("file") else "zip"])
	_http.download_file = _zip_path
	var err := _http.request(part.url)
	if err != OK:
		_fail("ダウンロードを始められません（%s）" % error_string(err))


func _on_downloaded(p_result: int, p_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if _cancel or not is_busy():
		return
	if p_result != HTTPRequest.RESULT_SUCCESS or p_code != 200:
		_fail("ダウンロードできませんでした（%s）" % ("HTTP %d" % p_code if p_result == HTTPRequest.RESULT_SUCCESS else _result_text(p_result)))
		return
	_extract_chain([_zip_path], true)


## p_zips を順に展開する。p_from_download なら 1 つ展開したら次の部品をダウンロードする
func _extract_chain(p_zips: Array, p_from_download := false) -> void:
	_thread = Thread.new()
	_thread.start(_extract_worker.bind(p_zips, p_from_download))


func _extract_worker(p_zips: Array, p_from_download: bool) -> void:
	for z in p_zips:
		var part: Dictionary = _parts[_part_index]
		var dest := _staging().path_join(part.dir) if part.dir != "" else _staging()
		var err := _place_file(z, dest.path_join(part.file), p_from_download) if part.has("file") else _extract_zip(z, dest, part.skip)
		if p_from_download:
			DirAccess.remove_absolute(z)
		if err != "":
			_after_extract.call_deferred(err, p_from_download)
			return
		if not p_from_download:
			_part_index += 1
	_after_extract.call_deferred("", p_from_download)


func _extract_zip(p_zip: String, p_dest: String, p_skip: Array) -> String:
	var zip := ZIPReader.new()
	if zip.open(p_zip) != OK:
		return "zip を開けません"
	var files := zip.get_files()
	var done := 0
	for f in files:
		if _cancel:
			zip.close()
			return "取り消しました"
		done += 1
		var rel := SoundPacks.strip_top(f)
		if not SoundPacks.should_extract(rel, p_skip):
			continue
		var out := p_dest.path_join(rel)
		DirAccess.make_dir_recursive_absolute(out.get_base_dir())
		var fa := FileAccess.open(out, FileAccess.WRITE)
		if fa == null:
			zip.close()
			return "書き込めません: %s" % out
		fa.store_buffer(zip.read_file(f))
		fa.close()
		if done % 20 == 0:
			_report_extract.call_deferred(float(done) / files.size())
	zip.close()
	return ""


## zip でない部品: ダウンロードしたものをそのまま置く（ダウンロードしたものは移し、手元のものは写す）
func _place_file(p_src: String, p_dest: String, p_move: bool) -> String:
	DirAccess.make_dir_recursive_absolute(p_dest.get_base_dir())
	var err := DirAccess.rename_absolute(p_src, p_dest) if p_move else DirAccess.copy_absolute(p_src, p_dest)
	if err != OK:
		return "置けません: %s（%s）" % [p_dest, error_string(err)]
	return ""


func _report_extract(p_ratio: float) -> void:
	if is_busy():
		progress.emit(pack_id, p_ratio, "展開中 (%d/%d) %d%%" % [_part_index + 1, _parts.size(), int(p_ratio * 100)])


func _after_extract(p_error: String, p_from_download: bool) -> void:
	if _thread:
		_thread.wait_to_finish()
		_thread = null
	if p_error != "":
		_fail(p_error)
		return
	if _cancel:
		_fail("取り消しました")
		return
	if p_from_download:
		_part_index += 1
		if _part_index < _parts.size():
			_start_part()
			return
	_finish()


func _finish() -> void:
	var dest := SoundPacks.user_dir(pack_id)
	SoundPacks.remove_tree(dest)
	var err := DirAccess.rename_absolute(_staging(), dest)
	if err != OK:
		_fail("音源を置けませんでした（%s）" % error_string(err))
		return
	var mark := FileAccess.open(dest.path_join(SoundPacks.INSTALLED_MARK), FileAccess.WRITE)
	if mark:
		mark.store_string(JSON.stringify({"id": pack_id, "parts": _parts.map(func(p: Dictionary) -> String: return p.url)}))
		mark.close()
	SfzInstrument.clear_cache()
	var id := pack_id
	pack_id = ""
	finished.emit(id, true, "入れました")


func _fail(p_message: String) -> void:
	if _thread and _thread.is_started() and not _thread.is_alive():
		_thread.wait_to_finish()
		_thread = null
	if _thread:
		return # 展開のスレッドが止まってから _after_extract が呼ぶ
	SoundPacks.remove_tree(_staging())
	if _zip_path != "":
		DirAccess.remove_absolute(_zip_path)
	var id := pack_id
	pack_id = ""
	finished.emit(id, false, p_message)


func _exit_tree() -> void:
	_cancel = true
	if _thread:
		_thread.wait_to_finish()


func _download_dir() -> String:
	return SoundPacks.user_root.path_join(".download")


func _staging() -> String:
	return SoundPacks.user_root.path_join(".staging").path_join(pack_id)


static func _mb(p_bytes: int) -> String:
	return "%.1fMB" % (p_bytes / 1048576.0)


static func _result_text(p_result: int) -> String:
	match p_result:
		HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE:
			return "つながりません。インターネットの接続を確かめてください"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "安全な接続を確立できません"
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN, HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR:
			return "ファイルを保存できません。空き容量を確かめてください"
		HTTPRequest.RESULT_TIMEOUT:
			return "時間切れ"
	return "エラー %d" % p_result
