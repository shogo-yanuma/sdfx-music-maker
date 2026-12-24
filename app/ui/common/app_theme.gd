class_name AppTheme
extends RefCounted
## アプリ全体の配色とテーマ。色はここに集約し、各 UI はこの定数を参照する。

const BG := Color(0.13, 0.14, 0.16)
const PANEL := Color(0.18, 0.19, 0.22)
const PANEL_DARK := Color(0.11, 0.12, 0.14)
const PANEL_HEADER := Color(0.22, 0.24, 0.28)
const BORDER := Color(0.08, 0.08, 0.1)
const TEXT := Color(0.86, 0.88, 0.92)
const TEXT_DIM := Color(0.6, 0.63, 0.7)
const ACCENT := Color(1.0, 0.58, 0.16) # FL Studio 風のオレンジ
const PLAY := Color(0.4, 0.85, 0.45)
const RECORD := Color(1.0, 0.3, 0.3)
const LED_ON := Color(0.45, 0.95, 0.4)
const LED_OFF := Color(0.25, 0.3, 0.27)

const STEP_OFF := Color(0.30, 0.31, 0.35)
const STEP_OFF_ALT := Color(0.24, 0.26, 0.32) # 1 拍ごとに交互
const STEP_ON := ACCENT
const PLAYHEAD := Color(1.0, 1.0, 1.0, 0.18)
const SOLO := Color(1.0, 0.85, 0.3)
const SELECTED := Color(0.45, 0.95, 0.4) # 選択中チャンネルのランプ
const AUTOMATION := Color(0.35, 0.8, 1.0) ## オートメーションが付いているつまみ
const TEMPO := Color(0.95, 0.45, 0.75) ## テンポの切り替え（プレイリストのテンポの行）

## 新しいチャンネルに順番に割り当てる色
const CHANNEL_COLORS := [
	Color(0.9, 0.45, 0.35), Color(0.9, 0.7, 0.35), Color(0.85, 0.8, 0.45), Color(0.5, 0.8, 0.55),
	Color(0.45, 0.75, 0.75), Color(0.45, 0.6, 0.9), Color(0.6, 0.6, 0.95), Color(0.8, 0.5, 0.85),
]


static func build() -> Theme:
	var t := Theme.new()
	t.default_font_size = 14

	t.set_stylebox("panel", "PanelContainer", flat(PANEL))
	t.set_stylebox("panel", "Panel", flat(PANEL))
	t.set_color("font_color", "Label", TEXT)

	var tab_panel := flat(PANEL)
	t.set_stylebox("panel", "TabContainer", tab_panel)
	t.set_stylebox("tab_selected", "TabContainer", flat(PANEL, 0, Vector4(12, 6, 12, 6)))
	t.set_stylebox("tab_unselected", "TabContainer", flat(PANEL_DARK, 0, Vector4(12, 6, 12, 6)))
	t.set_stylebox("tab_hovered", "TabContainer", flat(PANEL_HEADER, 0, Vector4(12, 6, 12, 6)))
	t.set_stylebox("tabbar_background", "TabContainer", flat(BG))
	t.set_color("font_selected_color", "TabContainer", ACCENT)
	return t


static func flat(p_color: Color, p_radius := 0, p_margin := Vector4(6, 4, 6, 4)) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = p_color
	s.set_corner_radius_all(p_radius)
	s.content_margin_left = p_margin.x
	s.content_margin_top = p_margin.y
	s.content_margin_right = p_margin.z
	s.content_margin_bottom = p_margin.w
	return s
