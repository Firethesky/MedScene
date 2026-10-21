class_name MedFont
extends RefCounted
## 全项目唯一的中文字体回退链（M16 抽取）。
##
## 抽出来的理由不是「少写几行」，是**只有一条链要维护**：
##   1. UI Theme（`dev/tools/build_theme.gd`）
##   2. 3D 名称标签（M15 `Interactable.build_label`）
##   3. 步骤指引标记（M16 `StepGuide`）
## 三处各写一份时，改字体只改一处、另外两处继续用旧链，
## 裸机导出就会出现「UI 有字、3D 标签是方框」这种半坏状态。
##
## `Label3D` 默认字体与 Theme 不是一套（DESIGN_V2 §5.2-B3），
## 所以 3D 文本必须显式赋这里返回的 SystemFont。

const FALLBACKS := [
	"Microsoft YaHei UI",
	"Microsoft YaHei",
	"Noto Sans CJK SC",
	"Source Han Sans SC",
	"Segoe UI",
]


## 与 UI 主题同源的系统字体。weight 取 400（正文）/ 500（强调）。
static func system_font(weight: int = 400) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(FALLBACKS)
	f.font_weight = weight
	f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	f.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	# 允许系统兜底：真机上回退链第一项缺失时不至于整段空白
	f.allow_system_fallback = true
	return f
