extends SceneTree
## M6 主题生成器（T6.1）
##
## 为什么用脚本生成 Theme 而不是在编辑器里点：
##   1. 字号层级与色板是一组需要整体协调的常量，写在代码里改一次全改；
##   2. .tres 手写容易漏掉 theme_type 的层级关系（尤其是 type_variation），
##      生成脚本跑一次即可，且失败会立刻报错；
##   3. 与 build_scene.gd 同样的取舍：几何/光照/主题都由脚本描述，
##      只有「资产」才是手工产物。
##
## 色板来自 docs/ART.md §2，不在这里另立一套 —— UI 与 3D 必须是同一个基调：
## 冷灰环境 + 唯一暖色（药柜灯带）→ UI 用冷灰底 + 青色强调 + 琥珀色警示。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/build_theme.gd

const OUT_PATH := "res://resources/theme/medscene_theme.tres"

# ---------------------------------------------------------------- 色板（UI 侧）
## 正文：比纯白低一档，避免在暗底上刺眼
const TEXT := Color(0.90, 0.93, 0.96)
## 次要信息（规格、提示）
const TEXT_DIM := Color(0.62, 0.68, 0.75)
## 强调色：与 3D 的交互标记 #1F7585 同色系，提亮到 UI 可读的明度
const ACCENT := Color(0.31, 0.70, 0.77)
## 警示 / 门禁 toast
const WARN := Color(0.90, 0.72, 0.42)
## 完成态（清单打勾）
const OK_GREEN := Color(0.46, 0.80, 0.58)
## 强调的「未做到」（M19 复盘页漏项）。刻意不是纯红：
## 需求 §5.1 要求「不判错、不惩罚」，但 §5.3 又要求漏项「正常强调」。
## 珊瑚红（比 #FF0000 低一档饱和）在暗底上足够跳出来，又不会把这一页读成成绩单。
const DANGER := Color(0.88, 0.44, 0.40)
## 面板底色：近黑冷灰，α0.94 让 3D 场景透出一点点，避免「贴纸感」
const PANEL_BG := Color(0.055, 0.072, 0.090, 0.94)
const PANEL_BORDER := Color(0.20, 0.28, 0.34, 0.95)
const BTN_BG := Color(0.12, 0.16, 0.20, 0.95)
const BTN_BG_HOVER := Color(0.17, 0.23, 0.28, 0.98)
const BTN_BG_PRESSED := Color(0.10, 0.35, 0.40, 0.98)

## 字号层级（1080p 下的实际像素）
const FS_H1 := 30
const FS_H2 := 22
const FS_BODY := 18
const FS_CAPTION := 14


func _initialize() -> void:
	var t := Theme.new()
	t.default_font = _font(400)
	t.default_font_size = FS_BODY

	_label_variations(t)
	_panel_styles(t)
	_button_styles(t)
	_line_styles(t)

	var err := ResourceSaver.save(t, OUT_PATH)
	print("[theme] 保存 %s err=%d" % [OUT_PATH, err])
	quit(0 if err == OK else 1)


# ---------------------------------------------------------------------- 字体

## 用系统字体而不是打包 TTF：
##   项目只跑 Windows 演示机，微软雅黑是必装项；打包一份 CJK 字体会让 exe 多 10 MB，
##   而这份体积换不来任何观感提升。
## 系统字体列表按优先级回退，任何一个缺失都能落到下一个。
func _font(weight: int) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = PackedStringArray([
		"Microsoft YaHei UI",
		"Microsoft YaHei",
		"Noto Sans CJK SC",
		"Source Han Sans SC",
		"Segoe UI",
	])
	f.font_weight = weight
	f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	f.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	# 系统回退开着：万一上面全缺，至少还能用引擎默认字体出字
	f.allow_system_fallback = true
	return f


func _label_variations(t: Theme) -> void:
	# type_variation：节点上写 theme_type_variation = "H1" 即可套用，
	# 不必给每个 Label 单独设字号 —— 这是 Godot 里唯一能「一处改全局」的机制
	_label_variant(t, "H1", FS_H1, TEXT, true)
	_label_variant(t, "H2", FS_H2, TEXT, false)
	_label_variant(t, "Body", FS_BODY, TEXT, false)
	_label_variant(t, "Caption", FS_CAPTION, TEXT_DIM, false)
	_label_variant(t, "Accent", FS_BODY, ACCENT, false)
	_label_variant(t, "Warn", FS_BODY, WARN, false)
	_label_variant(t, "Ok", FS_BODY, OK_GREEN, false)
	# 漏项标题：比正文大一档并加粗。强调靠「字号 + 颜色 + 符号」三者叠加，
	# 只靠颜色在投影仪上会被环境光吃掉
	_label_variant(t, "Danger", FS_BODY + 2, DANGER, true)
	_label_variant(t, "Tick", 26, OK_GREEN, false)


func _label_variant(t: Theme, name: String, size: int, color: Color, bold: bool) -> void:
	t.set_type_variation(name, "Label")
	t.set_font_size("font_size", name, size)
	t.set_color("font_color", name, color)
	if bold:
		t.set_font("font", name, _font(700))


# ---------------------------------------------------------------------- 面板

func _panel_styles(t: Theme) -> void:
	# 默认 PanelContainer 用带边框与阴影的卡片
	var card := StyleBoxFlat.new()
	card.bg_color = PANEL_BG
	card.border_color = PANEL_BORDER
	card.set_border_width_all(1)
	card.set_corner_radius_all(10)
	card.set_content_margin_all(18)
	card.shadow_color = Color(0.0, 0.0, 0.0, 0.35)
	card.shadow_size = 10
	card.shadow_offset = Vector2(0, 4)
	t.set_stylebox("panel", "PanelContainer", card)

	# 无内边距的变体：用于清单行这类需要自己控制留白的容器
	var bare := StyleBoxFlat.new()
	bare.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	bare.set_content_margin_all(0)
	t.set_type_variation("Bare", "PanelContainer")
	t.set_stylebox("panel", "Bare", bare)

	# 清单行：正常态透明，勾选态加一条左侧强调线
	var row := StyleBoxFlat.new()
	row.bg_color = Color(0.10, 0.14, 0.18, 0.55)
	row.set_corner_radius_all(6)
	row.content_margin_left = 12
	row.content_margin_right = 12
	row.content_margin_top = 8
	row.content_margin_bottom = 8
	t.set_type_variation("Row", "PanelContainer")
	t.set_stylebox("panel", "Row", row)

	var row_checked := row.duplicate() as StyleBoxFlat
	row_checked.bg_color = Color(0.10, 0.22, 0.24, 0.75)
	row_checked.border_color = OK_GREEN
	row_checked.border_width_left = 3
	t.set_type_variation("RowChecked", "PanelContainer")
	t.set_stylebox("panel", "RowChecked", row_checked)


# ---------------------------------------------------------------------- 按钮

func _button_styles(t: Theme) -> void:
	t.set_font_size("font_size", "Button", 17)
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", ACCENT)
	t.set_color("font_pressed_color", "Button", Color(1, 1, 1))
	t.set_color("font_disabled_color", "Button", TEXT_DIM)

	t.set_stylebox("normal", "Button", _btn_style(BTN_BG, PANEL_BORDER))
	t.set_stylebox("hover", "Button", _btn_style(BTN_BG_HOVER, ACCENT))
	t.set_stylebox("pressed", "Button", _btn_style(BTN_BG_PRESSED, ACCENT))
	t.set_stylebox("disabled", "Button", _btn_style(Color(0.08, 0.09, 0.11, 0.8), PANEL_BORDER))
	# focus 用透明框：本项目全程键盘不参与 UI 导航，画出焦点环反而像 bug
	var focus := StyleBoxFlat.new()
	focus.bg_color = Color(0, 0, 0, 0)
	t.set_stylebox("focus", "Button", focus)


func _btn_style(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb


# ---------------------------------------------------------------------- 分隔

func _line_styles(t: Theme) -> void:
	var line := StyleBoxLine.new()
	line.color = PANEL_BORDER
	line.thickness = 1
	t.set_stylebox("separator", "HSeparator", line)
	t.set_constant("separation", "HSeparator", 12)
