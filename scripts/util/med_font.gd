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

## 字体资源缓存。键 = "weight|msdf"（见 system_font 的注释）
static var _cache: Dictionary = {}


## 与 UI 主题同源的系统字体。weight 取 400（正文）/ 500（强调）。
##
## `msdf` 打开距离场字形（M29）。**这是 Font 的属性，不是 Label3D 的属性** ——
## Godot 4 里 `Label3D` 没有 `msdf` 字段，写成 `label.msdf = true` 会直接
## 抛「Invalid assignment」并中断建标签的整个函数（M29 第一版就踩了这个坑，
## 表现是「盒子上一个字的标签都没有」，而不是「字糊」）。
##
## 缓存：每个药盒两个标签，六盒就是 12 个 Label3D。不复用字体资源的话，
## 每张 MSDF 图集都要重新生成一次（每次约 10 ms，且显存里各存一份）。
## 键取「weight + msdf」，因为这两项决定字形位图，其余参数是渲染期的。
static func system_font(weight: int = 400, msdf: bool = false) -> SystemFont:
	var key := "%d|%s" % [weight, str(msdf)]
	if _cache.has(key):
		return _cache[key] as SystemFont

	var f := SystemFont.new()
	f.font_names = PackedStringArray(FALLBACKS)
	f.font_weight = weight
	f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	f.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	# 允许系统兜底：真机上回退链第一项缺失时不至于整段空白
	f.allow_system_fallback = true
	if msdf:
		f.multichannel_signed_distance_field = true
		# 像素范围决定边缘过渡带有多宽；8 以下在缩小 2–3 倍时会重新出现锯齿
		f.msdf_pixel_range = 12
		# 图集里每个字形的生成尺寸。48 是默认值，64 给 2.6 倍缩小留余量
		f.msdf_size = 64
	_cache[key] = f
	return f
