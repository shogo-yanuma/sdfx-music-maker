class_name TestBase
extends SceneTree
## テストの土台。tests/test_*.gd は `extends TestBase` にして `_run()` だけを書く。
## _run は 1 フレーム後（autoload の準備が済んでから）に呼ばれ、終わると結果（RESULT: PASS / FAIL）を出して終了する。
## _run の中で await してよい。

var _failed := 0


func _initialize() -> void:
	_start.call_deferred()


func _start() -> void:
	await _run()
	print("RESULT: ", "PASS" if _failed == 0 else "FAIL (%d)" % _failed)
	quit(1 if _failed > 0 else 0)


## 各テストで上書きする
func _run() -> void:
	pass


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_failed += 1
		print("  FAIL ", msg)


## p_cond が true になるまで（最長 p_timeout 秒）待つ。ヘッドレスはフレームが速く回るので、フレーム数ではなく時間で待つ。
## 最後の p_cond の結果を返す
func _wait_until(p_cond: Callable, p_timeout := 10.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while not p_cond.call():
		if Time.get_ticks_msec() - t0 > p_timeout * 1000.0:
			return false
		await process_frame
	return true
