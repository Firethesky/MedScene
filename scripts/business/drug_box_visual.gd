class_name DrugBoxVisual
extends RefCounted
## 药盒视觉构造（M18 从 `drug_box.gd` 抽出）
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

## 盒体尺寸。M10 起由 `DrugBox.SIZE` 引用，两处必须同源
const SIZE := Vector3(0.13, 0.070, 0.060)


## 造一个药盒外观。返回药名标签（调用方需要时可改文案）。
##
## label_text 与 sub_text 分开传而不是直接传一整段：
## 药盒只显示名称（1.5 m 外两行字会糊），形似药要连规格一起显示
## （否则「0.25 g」和「0.5 g」两盒看起来完全一样，形似药就白摆了）。
static func build(parent: Node3D, label_text: String, sub_text: String,
		index: int, label_font_size: int = 40) -> Label3D:
	var body := MeshInstance3D.new()
	body.name = "Body"
	var mesh := BoxMesh.new()
	mesh.size = SIZE
	body.mesh = mesh
	body.material_override = mat(Color(0.90, 0.91, 0.94), 0.55)
	parent.add_child(body)

	# 标签条：三种药三个颜色。真标签（贴图）留给后续美术，
	# 在 1.5 m 外，一个色条比一行小字更容易分辨。
	var stripe := MeshInstance3D.new()
	stripe.name = "Stripe"
	var sm := BoxMesh.new()
	sm.size = Vector3(SIZE.x * 0.72, 0.020, 0.002)
	stripe.mesh = sm
	stripe.material_override = mat(stripe_color(index), 0.5)
	stripe.position = Vector3(0.0, 0.010, -SIZE.z * 0.5 - 0.0015)
	parent.add_child(stripe)

	var label := Label3D.new()
	label.name = "Name"
	label.text = label_text if sub_text.is_empty() else "%s\n%s" % [label_text, sub_text]
	label.font = MedFont.system_font()
	label.font_size = label_font_size
	label.pixel_size = 0.0006
	label.modulate = Color(0.14, 0.16, 0.20)
	label.outline_size = 0
	label.rotation_degrees.y = 180.0
	label.position = Vector3(0.0, -0.016, -SIZE.z * 0.5 - 0.002)
	parent.add_child(label)
	return label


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
