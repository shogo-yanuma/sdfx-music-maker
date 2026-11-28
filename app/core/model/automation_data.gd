class_name AutomationData
extends RefCounted
## オートメーション（ある値を時間に沿って動かす曲線）。プレイリストにクリップとして置く（パターンと同じ扱い）。
## points は (tick, 値 0..1) の並び（tick 昇順）。値と実際の単位の対応は AutomationTarget が決める。
## 注意: GDScript の Packed 配列は参照渡し。points を書き換えるときは duplicate() してから差し替える（Undo の履歴と共有しないため）。

const DEFAULT_BARS := 4

var id := 0
var name := "Automation"
var color := Color(0.55, 0.85, 0.6)
var target := {} ## {kind, track | effect_id | channel_id, param}（AutomationTarget）
var length_ticks := 0
var points := PackedVector2Array()


## p_tick（クリップの先頭からの tick）での値 0..1。点の外側は端の値
func value_at(p_tick: float) -> float:
	if points.is_empty():
		return 0.5
	if p_tick <= points[0].x:
		return points[0].y
	for i in range(1, points.size()):
		if p_tick <= points[i].x:
			var a := points[i - 1]
			var b := points[i]
			return a.y if b.x <= a.x else lerpf(a.y, b.y, (p_tick - a.x) / (b.x - a.x))
	return points[points.size() - 1].y


## 長さ p_clip_len のクリップでの点の並び（クリップ先頭からの tick, 値）。
## クリップがオートメーションの長さ p_loop_len より長ければ、曲線を繰り返す（境目では同じ tick に 2 点置いて値を跳ばす）
func clip_points(p_clip_len: int, p_loop_len: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	if points.is_empty() or p_clip_len <= 0:
		return out
	var loop_len := maxi(1, p_loop_len)
	var offset := 0
	while offset < p_clip_len:
		var rep_len := mini(loop_len, p_clip_len - offset)
		out.append(Vector2(offset, value_at(0)))
		for p in points:
			if p.x > 0 and p.x < rep_len:
				out.append(Vector2(offset + p.x, p.y))
		out.append(Vector2(offset + rep_len, value_at(rep_len)))
		offset += loop_len
	return out


## 1 回分の長さ（tick）。長さが未設定なら 1 小節
func loop_length(p_ticks_per_bar: int) -> int:
	return length_ticks if length_ticks > 0 else p_ticks_per_bar


## tick で並べ直したもの
static func sorted_points(p_points: PackedVector2Array) -> PackedVector2Array:
	var arr := Array(p_points)
	arr.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	return PackedVector2Array(arr)


func to_dict() -> Dictionary:
	var pts := []
	for p in points:
		pts.append([int(p.x), snappedf(p.y, 0.0001)])
	return {"id": id, "name": name, "color": color.to_html(false), "target": target, "length": length_ticks, "points": pts}


static func from_dict(d: Dictionary) -> AutomationData:
	var a := AutomationData.new()
	a.id = int(d.get("id", 0))
	a.name = str(d.get("name", "Automation"))
	a.color = Color.from_string(str(d.get("color", "")), a.color)
	var t = d.get("target", {})
	a.target = t.duplicate() if typeof(t) == TYPE_DICTIONARY else {}
	# JSON から読むと数値が float になるので、id 系は int に戻す
	for k in ["track", "effect_id", "channel_id"]:
		if a.target.has(k):
			a.target[k] = int(a.target[k])
	a.length_ticks = int(d.get("length", 0))
	for p in d.get("points", []):
		if p is Array and p.size() >= 2:
			a.points.append(Vector2(float(p[0]), clampf(float(p[1]), 0.0, 1.0)))
	a.points = sorted_points(a.points)
	return a
