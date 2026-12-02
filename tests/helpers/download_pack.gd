extends SceneTree
## 手動確認用: 追加音源を本当にダウンロードして入れる（置き場所は tests/out/dl_packs。本物の user://sound_packs は使わない）。
## 実行: Godot --headless --path . -s res://tests/helpers/download_pack.gd -- freepats

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var id: String = args[0] if args.size() > 0 else "freepats"
	SoundPacks.user_root = "res://tests/out/dl_packs/"
	SoundPacks.dev_root = "res://tests/out/no_dev_samples/"
	var inst := SoundPackInstaller.new()
	root.add_child(inst)
	var last := [0]
	inst.progress.connect(func(_id: String, ratio: float, text: String) -> void:
		var now := Time.get_ticks_msec()
		if now - last[0] > 3000:
			last[0] = now
			print("  ", text, "" if ratio < 0 else "  (%d%%)" % int(ratio * 100)))
	var t0 := Time.get_ticks_msec()
	var done := []
	inst.finished.connect(func(_id: String, ok: bool, msg: String) -> void: done.append([ok, msg]))
	print("start: ", id, " ", inst.install(id))
	while done.is_empty():
		await create_timer(0.2).timeout
	print("finished: ", done[0], " in %.1fs" % ((Time.get_ticks_msec() - t0) / 1000.0))
	var cat := SfzInstrument.freepats_catalog() if id == "freepats" else SfzInstrument.vsco_flat()
	print("catalog: ", cat.size())
	var bad := []
	for e in cat:
		var path: String = e[1] if e is Array else e.path
		var r := SfzInstrument.load_zones(path)
		print("  ", path.get_file(), " zones=", r.zones.size(), " missing=", r.missing)
		if r.zones.is_empty() or r.missing > 0:
			bad.append(path)
	print("RESULT: ", "PASS" if done[0][0] and bad.is_empty() and not cat.is_empty() else "FAIL")
	quit()
