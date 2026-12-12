class_name AppInfo
extends RefCounted
## アプリの名前とバージョン。番号は project.godot の application/config/version だけに書く
## （タイトルバー・このアプリについて・MCP・exe のプロパティはすべてここから）。

const NAME := "SDFX Music Maker"
const HOME := "https://github.com/shogo-yanuma/sdfx-music-maker"


static func version() -> String:
	return ProjectSettings.get_setting("application/config/version", "")


## "SDFX Music Maker 0.1.0"
static func full_name() -> String:
	return ("%s %s" % [NAME, version()]).strip_edges()
