class_name DrugBoxVisual
extends RefCounted
## 药盒视觉构造（M18 从 `drug_box.gd` 抽出；M29 参数化）
##
## 抽出来的唯一理由：形似药（`DrugDecoy`）必须和药盒**长得一模一样**，
## 但它不能是 `Interactable`（继承它就会被射线命中、被吸附、按 F 弹 toast，
## 等于凭空造出一个错误分支，直接违反需求 §9-4）。
##
## 复制一份 `_build_visual()` 会有两份盒体尺寸、两份色条位置、两份字号 ——
## 改一处忘一处，形似药就会「看起来不太像」；而它存在的全部意义就是像。
##
## 为什么是静态函数而不是节点：这里只造几何，不持有状态。
## 谁调用、挂在哪个节点下、要不要加碰撞体，由调用方决定 ——
## 这正是药盒与形似药的唯一区别。
##
## M29：样式从「写死」变成一张 `STYLE` 表。理由是同一份构造要同时服务
## 三种尺寸（V2 的 0.13 m / V3 的 0.18 m / 诊断用的中间态），
## 而 `dev_m29` 必须能在同一场景里逐项切换参数做对照实验。
## 参数化的边界只到「盒体尺寸 + 文字排布」，不引入主题系统。

## 盒体尺寸（M29 定案：0.18 × 0.11 × 0.06）。
##
## 宽度 0.18 来自 DESIGN_V3 §5.2-B2；高度从 0.07 抬到 0.13 是 M29 实测的连带结论 ——
## 药名要 18 px 就必须有 0.0328 m 字高，而药名是 7–8 个汉字，单行宽 0.26 m 放不进 0.18 m，
## 只能折成两行（行距收紧后 0.074 m）+ 规格行（0.030 m）+ 色条（0.008 m）。
## 0.11 m 时实测文字块 0.113 m 溢出，故取 0.13。
const SIZE := Vector3(0.18, 0.13, 0.06)

## 默认样式。**改这里就是改正式外观**，诊断变体在 `dev_m29` 里另行覆盖。
##
## 字号与 pixel_size 的乘积才是世界尺寸（见 `TextMetrics.glyph_world_height`）：
##   name 48 × 0.000684 = 0.0328 m → 正视 1.257 m 处 18.4 px（1080p / FOV 75）
##   spec 36 × 0.000620 = 0.0223 m → 12.5 px（规格是次要信息，只要求「能对上」）
##
## 为什么不是「font_size 越大越好」：字形纹理是按 font_size 生成的，
## 而屏幕像素由 font_size × pixel_size 决定。只调大 font_size 会把字放大，
## 屏幕像素数不变 —— 那是「字更大」，不是「字更清」。
##
## `name_line_spacing` 为负：中文没有西文的降部，行距按字体的 ascent+descent
## 走会多出约 16% 的空白，两行药名 + 规格行就放不进 0.12 m 的盒面。
## 取 −10 px（48 px 字号的 21%），既不压字，也把三行压进盒面。
const STYLE := {
	"size": SIZE,
	"layout": "stack",          # stack = 药名 + 规格两个标签；inline = V2 的单标签两行
	"name_font": 48,
	"name_px": 0.000684,
	"name_line_spacing": -10.0,
	"spec_font": 36,
	"spec_px": 0.000620,
	"msdf": true,
	"gap": 0.008,               # 标签离盒面的距离（米）。2 mm 会与盒面共面
	"stripe_y": 0.0535,
	"stripe_h": 0.006,
	"stripe_w": 0.72,
}

## 剂型后缀表：药名折行时优先在剂型前断开。
##
## 「奥美拉唑肠溶胶囊」按字数硬折会得到「奥美拉唑 / 肠溶胶囊」（正确），
## 但「布洛芬缓释胶囊」硬折 4+4 会得到「布洛芬缓 / 释胶囊」—— 把「缓释」拆开，
## 恰好拆掉了与「混悬液」区分的关键词。所以按语义断，不按字数断。
const FORM_SUFFIXES := [
	"缓释胶囊", "肠溶胶囊", "肠溶片", "混悬液", "胶囊", "颗粒", "片", "液",
]

## 折行后的最大行字数。超过它说明盒宽不够 —— 验收有一条断言盯着。
const MAX_LINE_CHARS := 5


## 造一个药盒外观。返回药名标签（调用方需要时可改文案）。
##
## name_text / spec_text 分开传而不是直接传一整段：
## 药名要按语义折行、规格要独立字号，一整段字符串做不到。
## M25：**双面印标签**（需求 §6.3）。
##
## 取药之后盒子落在暂存区，玩家从桌面一侧看过去正好是它的背面 ——
## 单面印的表现是「刚拿起来的药变成一块白砖」，而这一刻恰恰是
## 「要不要放回柜台」的判断点。所以背面必须也能读到药名与规格。
##
## 代价是每盒多两个 Label3D（九盒 +18 个）。字体资源是共享的 MSDF，
## 没有额外的图集开销；M29 的判据只量正面那对，不受影响。
static func build(parent: Node3D, name_text: String, spec_text: String,
		index: int, style: Dictionary = STYLE) -> Label3D:
	var size: Vector3 = style.get("size", SIZE)
	_build_body(parent, size, index, style)
	var label := _build_labels(parent, name_text, spec_text, size, style, false)
	_build_labels(parent, name_text, spec_text, size, style, true)
	return label


static func _build_body(parent: Node3D, size: Vector3, index: int,
		style: Dictionary) -> void:
	var body := MeshInstance3D.new()
	body.name = "Body"
	var mesh := BoxMesh.new()
	mesh.size = size
	body.mesh = mesh
	body.material_override = mat(Color(0.90, 0.91, 0.94), 0.55)
	parent.add_child(body)

	# 标签条：三种药三个颜色。真标签（贴图）留给后续美术，
	# 在 1.5 m 外，一个色条比一行小字更容易分辨。
	var stripe := MeshInstance3D.new()
	stripe.name = "Stripe"
	var sm := BoxMesh.new()
	sm.size = Vector3(size.x * float(style.get("stripe_w", 0.72)),
		float(style.get("stripe_h", 0.020)), 0.002)
	stripe.mesh = sm
	stripe.material_override = mat(stripe_color(index), 0.5)
	stripe.position = Vector3(0.0, float(style.get("stripe_y", 0.010)),
		-size.z * 0.5 - 0.0015)
	parent.add_child(stripe)

	# 背面同色条（M25）：双面印标签，色条也是标签的一部分
	var stripe_b := MeshInstance3D.new()
	stripe_b.name = "StripeBack"
	var sm_b := BoxMesh.new()
	sm_b.size = sm.size
	stripe_b.mesh = sm_b
	stripe_b.material_override = mat(stripe_color(index), 0.5)
	stripe_b.position = Vector3(0.0, float(style.get("stripe_y", 0.010)),
		size.z * 0.5 + 0.0015)
	parent.add_child(stripe_b)


## back = true 时造背面那一套（贴 +Z 面、不翻转、节点名加 Back）
static func _build_labels(parent: Node3D, name_text: String, spec_text: String,
		size: Vector3, style: Dictionary, back: bool = false) -> Label3D:
	var gap := float(style.get("gap", 0.008))
	var z := (size.z * 0.5 + gap) if back else (-size.z * 0.5 - gap)
	var suffix := "Back" if back else ""
	var flip := not back
	var msdf := bool(style.get("msdf", true))
	var font := MedFont.system_font(400, msdf)

	if String(style.get("layout", "stack")) == "inline":
		# V2 布局：一个标签装两行，字号相同。保留它不是为了兼容，
		# 是为了 `dev_m29` 能在同一场景里复现「修复前」的样子做对照。
		var l := _make_label("Name" + suffix, "%s\n%s" % [name_text, spec_text], font,
			int(style.get("name_font", 32)), float(style.get("name_px", 0.0006)),
			Vector3(0.0, float(style.get("name_dy", -0.016)), z), flip)
		parent.add_child(l)
		return l

	var name_font := int(style.get("name_font", 48))
	var name_px := float(style.get("name_px", 0.000684))
	var spec_font := int(style.get("spec_font", 36))
	var spec_px := float(style.get("spec_px", 0.00062))
	var spacing := float(style.get("name_line_spacing", -10.0))

	var broken := break_name(name_text)
	var lines := broken.split("\n").size()
	# 行高取自字体本身（ascent+descent），不按「1 em」估 —— 中文字体的实际行高
	# 通常是 1.16 em，按 1 em 排会让两行药名多占 5 mm，正好把规格行挤到盒外。
	var line_h := (font.get_height(name_font) + spacing) * name_px
	var name_h := line_h * float(lines)
	var spec_h := font.get_height(spec_font) * spec_px

	var stripe_h := float(style.get("stripe_h", 0.008))
	var area_top := size.y * 0.5 - stripe_h - 0.005
	var area_bottom := -size.y * 0.5 + 0.004
	var block_h := name_h + 0.004 + spec_h
	var mid := (area_top + area_bottom) * 0.5
	var name_dy := mid + block_h * 0.5 - name_h * 0.5
	var spec_dy := mid - block_h * 0.5 + spec_h * 0.5

	if block_h > area_top - area_bottom + 0.0001 and not back:
		push_warning("[DrugBoxVisual] 文字块 %.3f m 高于可用区 %.3f m（盒高 %.3f），会溢出"
			% [block_h, area_top - area_bottom, size.y])

	var name_label := _make_label("Name" + suffix, broken, font, name_font, name_px,
		Vector3(0.0, name_dy, z), flip)
	name_label.line_spacing = spacing
	parent.add_child(name_label)

	if not spec_text.is_empty():
		parent.add_child(_make_label("Spec" + suffix, spec_text, font, spec_font, spec_px,
			Vector3(0.0, spec_dy, z), flip))
	return name_label


static func _make_label(n: String, text: String, font: Font, font_size: int,
		pixel: float, pos: Vector3, flip: bool = true) -> Label3D:
	var l := Label3D.new()
	l.name = n
	l.text = text
	# M29 的核心修复：距离场字形与屏幕像素解耦。
	# 位图字形在缩小 2.6 倍时按 mipmap LOD 采样，正视糊、斜看反而清晰（各向异性过滤）。
	# ⚠️ msdf 是 **Font** 的属性，Label3D 没有这个字段 —— 写在标签上会抛错并中断整个函数。
	l.font = font
	l.font_size = font_size
	l.pixel_size = pixel
	l.modulate = Color(0.14, 0.16, 0.20)
	l.outline_size = 0
	# 正面朝 -Z（药柜一侧），背面不翻转（朝 +Z，桌面一侧）
	if flip:
		l.rotation_degrees.y = 180.0
	l.position = pos
	return l


## 药名折行：优先在剂型前断开，否则按 `MAX_LINE_CHARS` 硬折。
##
## 只做两行。三行在 0.11 m 高的盒面上放不下（3 × 0.0328 = 0.098 m，
## 加上规格行就溢出了），而现实里的药名也确实是「主体 + 剂型」两段结构。
static func break_name(name_text: String) -> String:
	if name_text.length() <= MAX_LINE_CHARS:
		return name_text
	for suffix: String in FORM_SUFFIXES:
		if name_text.ends_with(suffix):
			var head := name_text.substr(0, name_text.length() - suffix.length())
			if head.length() >= 1 and head.length() <= MAX_LINE_CHARS:
				return "%s\n%s" % [head, suffix]
	var cut := int(ceil(float(name_text.length()) * 0.5))
	return "%s\n%s" % [name_text.substr(0, cut), name_text.substr(cut)]


static func stripe_color(i: int) -> Color:
	match i % 3:
		0:
			return Color(0.72, 0.26, 0.24)   # 红
		1:
			return Color(0.24, 0.44, 0.72)   # 蓝
		_:
			return Color(0.30, 0.56, 0.34)   # 绿


static func mat(color: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = 0.0
	return m
