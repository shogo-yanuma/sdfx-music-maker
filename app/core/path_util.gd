class_name PathUtil
extends RefCounted
## プロジェクトファイルに書くパスの変換。
## プロジェクトと同じフォルダ以下の音源は "./" 始まりの相対パスで保存し、フォルダごと移動しても開けるようにする。


static func to_portable(p_path: String, p_project_dir: String) -> String:
	if p_path.is_empty() or p_path.begins_with("res://") or p_project_dir.is_empty():
		return p_path
	var path := p_path.replace("\\", "/")
	var dir := p_project_dir.replace("\\", "/").trim_suffix("/") + "/"
	if path.to_lower().begins_with(dir.to_lower()):
		return "./" + path.substr(dir.length())
	return path


static func resolve(p_path: String, p_project_dir: String) -> String:
	if p_path.begins_with("./") and not p_project_dir.is_empty():
		return p_project_dir.path_join(p_path.substr(2))
	return p_path
