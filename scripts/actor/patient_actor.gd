class_name PatientActor
extends Node3D
## 患者演员（M9 · T9.1–T9.3）
##
## 需求 3.3 的硬约束：静态模型，全程无骨骼动画、无姿势变化。
## 所以这个类里**没有** AnimationPlayer，也没有任何逐帧动画 —— 它只会平移，
## 而且平移由 PatientStage 决定起止点与时长。
##
## 关于模型（T9.1 的「选型」）：
##   本项目没有原创建模能力，assets/models 为空，M9 开工时也没有可用网络拉 CC0 资产。
##   因此用程序化低多边形人形：胶囊四肢 + 盒状躯干 + 球状头，**不建面部**。
##   这不是妥协，是取舍 —— 1 m 距离下，一张粗糙的脸比一张没有的脸更容易被审视出问题
##   （需求 §9 风险表第 1 条）。M11 再用 DOF 与构图弱化，若届时有正式模型，
##   只需替换 _rebuild() 里的几何生成，滑入滑出与变体契约都不动。
##
## 三个变体只换配色、发型与身高，不换拓扑 —— 观众看到的是「不同的人」，
## 而不是「同一个方块换了个颜色」。

signal arrived
signal departed

## 身高基准（米）。视点 1.20 m 坐姿，患者 1.70 m 站立时，
## 窗口台面 1.00 m 之上正好露出胸腹与头部。
const BASE_HEIGHT := 1.70

## 三个变体：外套 / 裤装 / 头发 / 肤色 / 身高系数 / 是否长发 / 围巾色
##
## 配色刻意比现实里"深色外套"亮一档：患者站在深蓝色背景墙前，
## 首版用 (0.24,0.31,0.42) 的藏青，在 2.8 m 外几乎与墙融成一片，
## 只剩一个头和一块深色块 —— 那不是"低调"，那是看不清。
##
## M11 的修正：肤色整体压暗一档（0.87 → 0.82 起），头发从"顶盖"补成"包住后脑与两侧"。
## 原因很直接 —— DOF 会把 2.8 m 处的一切糊开，糊开之后只剩**明度块**：
## 一块过亮的脸会变成画面里最抢眼的白色圆斑，而补全的头发能把这块亮斑切成两半。
## 围巾 alpha = 0 表示不戴，用它做第三个变体的辨识点，成本只有两个盒体。
const VARIANTS: Array[Dictionary] = [
	{
		"coat": Color(0.40, 0.48, 0.60),   # 藏青外套
		"pants": Color(0.22, 0.23, 0.26),
		"hair": Color(0.11, 0.09, 0.08),
		"skin": Color(0.82, 0.68, 0.58),
		"height_scale": 1.00,
		"long_hair": false,
		"scarf": Color(0, 0, 0, 0),
	},
	{
		"coat": Color(0.74, 0.68, 0.57),   # 米色风衣
		"pants": Color(0.30, 0.30, 0.32),
		"hair": Color(0.22, 0.15, 0.11),
		"skin": Color(0.80, 0.65, 0.55),
		"height_scale": 0.97,
		"long_hair": true,
		"scarf": Color(0.58, 0.44, 0.40),
	},
	{
		"coat": Color(0.42, 0.55, 0.46),   # 墨绿夹克
		"pants": Color(0.46, 0.42, 0.35),
		"hair": Color(0.09, 0.09, 0.10),
		"skin": Color(0.86, 0.72, 0.62),
		"height_scale": 0.94,
		"long_hair": false,
		"scarf": Color(0.24, 0.28, 0.36),
	},
]

## 当前变体下标
var variant := 0

var _model: Node3D
var _body: StaticBody3D
var _tween: Tween
var _built := false
var _mat_cache: Dictionary = {}


func _ready() -> void:
	_build_collision()
	_rebuild()


## 切换变体。可以在 add_child 之前或之后调用，两种顺序都安全。
func configure(v: int) -> void:
	variant = posmod(v, VARIANTS.size())
	if _built:
		_rebuild()


## 头部世界坐标，供 PatientStage 判断「患者在不在画面里」
func get_head_position() -> Vector3:
	var s := float(VARIANTS[variant].get("height_scale", 1.0))
	return global_position + Vector3(0.0, BASE_HEIGHT * s - 0.08, 0.0)


# ------------------------------------------------------------------ 滑入滑出

## 世界空间滑入。不做骨骼动画，只平移整棵子树。
func slide_in(from: Vector3, to: Vector3, duration: float) -> void:
	_kill_tween()
	global_position = from
	var tw := create_tween()
	tw.tween_property(self, "global_position", to, maxf(duration, 0.001)) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.finished.connect(func() -> void: arrived.emit())


## 世界空间滑出。结束后自己 queue_free —— 移除由演员负责，
## 调度器不需要记「还要不要删」这件事。
func slide_out(to: Vector3, duration: float) -> void:
	_kill_tween()
	var tw := create_tween()
	tw.tween_property(self, "global_position", to, maxf(duration, 0.001)) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.finished.connect(func() -> void:
		departed.emit()
		queue_free())


## 立刻中止当前补间（复位用）。不释放节点 —— 释放由调用方决定，
## 因为「中止」和「移除」是两件事，混在一起会出现半路 free 掉正在回调的节点。
func abort() -> void:
	_kill_tween()


func is_moving() -> bool:
	return _tween != null and _tween.is_valid() and _tween.is_running()


func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


# -------------------------------------------------------------------- 几何

func _rebuild() -> void:
	if _model != null and is_instance_valid(_model):
		_model.queue_free()
	_model = Node3D.new()
	_model.name = "Model"
	add_child(_model)

	var v: Dictionary = VARIANTS[variant]
	var coat: Color = v["coat"]
	var pants: Color = v["pants"]
	var hair: Color = v["hair"]
	var skin: Color = v["skin"]
	var s := float(v["height_scale"])
	_model.scale = Vector3(s, s, s)

	# 腿：从脚底 (y=0) 到髋 (y=0.78)
	for side in [-1.0, 1.0]:
		_capsule(_model, "Leg", 0.075, 0.78, Vector3(0.085 * side, 0.39, 0.0), pants)

	# 躯干：0.78 → 1.42
	_box(_model, "Torso", Vector3(0.34, 0.64, 0.21), Vector3(0.0, 1.10, 0.0), coat)
	# 髋部过渡，避免躯干与腿之间出现硬缝
	_box(_model, "Hip", Vector3(0.30, 0.10, 0.19), Vector3(0.0, 0.80, 0.0), pants)

	# 肩与手臂：从 1.38 垂到 0.82
	# 手臂比外套暗一档：同色时手臂与躯干在 2.8 m 外会糊成一块矩形，
	# 有了这层明度差，剪影才读得出「人」而不是「纸板」
	var arm_color: Color = coat.darkened(0.18)
	for side in [-1.0, 1.0]:
		_sphere(_model, "Shoulder", 0.092, Vector3(0.175 * side, 1.36, 0.0), coat)
		var arm := _capsule(_model, "Arm", 0.055, 0.58, Vector3(0.225 * side, 1.10, 0.0), arm_color)
		# 双臂微微外张，避免与躯干共面产生的「纸片感」
		arm.rotation_degrees.z = -5.0 * side
		# 袖口：手臂末端的深色收口。没有它，手臂是一条到手的圆柱。
		# 名字必须带左右后缀：同名兄弟节点会被 Godot 改成 "@Cuff@2"，
		# 之后任何按名字查节点的代码（含验收）都会漏掉一个
		_cylinder(_model, "Cuff" + _side_tag(side), 0.060, 0.055,
			Vector3(0.225 * side, 0.845, 0.0), coat.darkened(0.30))

	# 颈与头：头中心 1.575，顶 1.696 ≈ BASE_HEIGHT
	_cylinder(_model, "Neck", 0.045, 0.10, Vector3(0.0, 1.45, 0.0), skin)
	var head := _sphere(_model, "Head", 0.105, Vector3(0.0, 1.575, 0.0), skin)
	head.scale = Vector3(1.0, 1.15, 1.05)

	# 衣领 + 前襟 + 翻领 + 胸袋（T11.1 的「衣着可读性」）
	# 这四个件的总成本是 5 个盒体，作用是在 2.8 m 外把「一块布」读成「一件外套」
	_box(_model, "Collar", Vector3(0.20, 0.05, 0.20), Vector3(0.0, 1.415, 0.0), coat.darkened(0.30))
	_box(_model, "Placket", Vector3(0.020, 0.44, 0.010), Vector3(0.0, 1.20, -0.108),
		coat.darkened(0.22))
	for side in [-1.0, 1.0]:
		var lapel := _box(_model, "Lapel" + _side_tag(side), Vector3(0.032, 0.24, 0.010),
			Vector3(0.072 * side, 1.30, -0.108), coat.darkened(0.16))
		# 上端向外张开成 V 形：左侧要正角、右侧要负角（绕 z 正转会把上端推向 -x）
		lapel.rotation_degrees.z = 12.0 * side
	_box(_model, "Pocket", Vector3(0.085, 0.075, 0.008), Vector3(0.105, 1.16, -0.108),
		coat.darkened(0.12))

	# 头发：顶盖 + 后脑 + 两侧 + 刘海。
	# 第一版只有顶盖，正面看是一个「戴帽子的光头」—— 补上后脑与两侧才包得住头骨
	var hair_mesh := _sphere(_model, "Hair", 0.110, Vector3(0.0, 1.612, 0.008), hair)
	hair_mesh.scale = Vector3(1.03, 0.78, 1.03)
	_box(_model, "HairMass", Vector3(0.19, 0.20, 0.055), Vector3(0.0, 1.545, 0.088), hair)
	for side in [-1.0, 1.0]:
		_box(_model, "HairSide" + _side_tag(side), Vector3(0.028, 0.115, 0.115),
			Vector3(0.098 * side, 1.545, 0.020), hair)
	var fringe := _box(_model, "HairFringe", Vector3(0.150, 0.045, 0.020),
		Vector3(0.0, 1.672, -0.092), hair)
	fringe.rotation_degrees.x = -14.0
	if bool(v["long_hair"]):
		_box(_model, "HairBack", Vector3(0.20, 0.30, 0.07), Vector3(0.0, 1.47, 0.075), hair)

	# 围巾：第三个变体的辨识点。alpha=0 的变体不建，省两个节点
	var scarf: Color = v["scarf"]
	if scarf.a > 0.0:
		_box(_model, "Scarf", Vector3(0.225, 0.06, 0.205), Vector3(0.0, 1.40, 0.0), scarf)
		var tail := _box(_model, "ScarfTail", Vector3(0.055, 0.14, 0.018),
			Vector3(0.035, 1.315, -0.108), scarf)
		tail.rotation_degrees.z = -6.0

	_built = true


## 碰撞：胶囊，站在世界层（第 1 层），**不能**放交互层 ——
## 放了就会被 Interactor 的中心射线命中，变成「按 F 对患者说话」这种不存在的交互。
func _build_collision() -> void:
	_body = StaticBody3D.new()
	_body.name = "Body"
	_body.collision_layer = 1
	_body.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.name = "Shape"
	var cap := CapsuleShape3D.new()
	cap.radius = 0.24
	cap.height = 1.60
	cs.shape = cap
	cs.position = Vector3(0.0, 0.80, 0.0)
	_body.add_child(cs)
	add_child(_body)


## 左右件的名字后缀。Godot 遇到同名兄弟节点会自动改成 "@Name@2"，
## 名字里带 @ 的节点在编辑器里既难找、也难被 prefix 匹配到 —— 直接给唯一名更省事。
static func _side_tag(side: float) -> String:
	return "L" if side < 0.0 else "R"


# ------------------------------------------------------------------ 几何工具

func _material(color: Color) -> StandardMaterial3D:
	# 同色复用同一份材质：三个人形 + 六个部件，没必要造十几个资源
	var key := color.to_html()
	if _mat_cache.has(key):
		return _mat_cache[key] as StandardMaterial3D
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	# 布料没有金属感，metallic 默认 0 即可；这里显式写出来是为了防止将来
	# 有人把默认材质改成 PBR 预设时人物跟着变塑料
	m.metallic = 0.0
	_mat_cache[key] = m
	return m


func _mesh_node(parent: Node3D, n: String, mesh: Mesh, pos: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = n
	mi.mesh = mesh
	mi.material_override = _material(color)
	mi.position = pos
	parent.add_child(mi)
	return mi


func _box(parent: Node3D, n: String, size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _mesh_node(parent, n, mesh, pos, color)


func _capsule(parent: Node3D, n: String, radius: float, height: float, pos: Vector3, color: Color) -> MeshInstance3D:
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = height
	mesh.radial_segments = 12
	mesh.rings = 4
	return _mesh_node(parent, n, mesh, pos, color)


func _sphere(parent: Node3D, n: String, radius: float, pos: Vector3, color: Color) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 16
	mesh.rings = 8
	return _mesh_node(parent, n, mesh, pos, color)


func _cylinder(parent: Node3D, n: String, radius: float, height: float, pos: Vector3, color: Color) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 12
	return _mesh_node(parent, n, mesh, pos, color)
