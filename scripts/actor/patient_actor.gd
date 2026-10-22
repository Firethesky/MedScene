class_name PatientActor
extends Node3D
## 患者演员（M9 建立 · M30 换成 gltf 角色）
##
## 需求 §7.3：7 个成品角色（排除 `little_boy_B`）、站立循环 `Take 001`、
## 模型与姓名各自独立随机、采用模型自带面部。
##
## **M30 推翻了 V2 的两条约束**：
##   ① 「静态模型、全程无骨骼动画」→ 站立时循环 `Take 001`（移动仍是整体位移，不做行走动画）；
##   ② 「不建面部」→ 用成品模型自带的面部。
##
## 三件事必须一起做，少一件都不成立：
##   1. **可见性隔离**：动画有 444 条轨道，同时驱动 8 副骨架。不隐藏其余 7 个，
##      观众会看到 8 个人一起呼吸（资产是「8 个人并排站」的布局）。
##   2. **水平补偿**：8 个角色的脚中心横跨 −2.24 … +2.07 m。不补偿就会站到窗口外。
##      补偿量来自 `patient_models.tres`（由 `dev/tools/measure_patient.gd` 量出）。
##   3. **朝向补偿**：各角色的初始偏航从 −87.8° 到 +77.2°。不补偿有人会背对玩家。
##
## 补偿的层级：`_spin`（朝向）在外、`_shift`（水平）在内。
## 顺序不能反 —— 先平移再旋转，旋转中心才是「脚中心」；反过来旋转中心会偏到资产原点，
## 角色会绕着一个看不见的点甩出去。
##
## 关于根位移：`Take 001` 在 `rig_CharRoot*` 上没有 translation 轨道，
## 骨盆位移幅度约 2 cm（呼吸），10 个循环不会走偏（`verify_m30` 有一条断言盯着）。

signal arrived
signal departed

## 角色资产（整套 8 个角色，运行时只显示 1 个）
const MODEL_SCENE := "res://resources/models/low_poly_people/scene.gltf"
## 接入表（7 条，顺序与 `NamePool.model_bands` 一致）
const MODELS_PATH := "res://resources/data/patient_models.tres"
## 站立循环动画名（资产里只有这一条）
const ANIM_NAME := "Take 001"
## rig 节点名前缀：8 个角色各有一个
const RIG_PREFIX := "rig_CharRoot"

## 缓存：一轮一次实例化 5.7 MB 资产太浪费，PackedScene 与数据表各存一份静态
static var _scene_cache: PackedScene
static var _set_cache: PatientModelSet

## 当前角色下标（= `Director.identity.model_index`）
var model_index := 0
## 当前角色 id（验收与调试读它）
var model_id := ""
## 当前角色身高（米）。胶囊体与「头部屏幕位置」都按它算
var height := 1.70

var _model_root: Node3D
var _spin: Node3D
var _shift: Node3D
var _anim: AnimationPlayer
var _body: StaticBody3D
var _tween: Tween
var _built := false


func _ready() -> void:
	_build_collision()
	_rebuild()


## 切换角色。可以在 add_child 之前或之后调用，两种顺序都安全
## （`PatientStage._spawn()` 是先在树外 configure、再入树）。
func configure(index: int) -> void:
	model_index = index
	if _built:
		_rebuild()


## 头部世界坐标，供 PatientStage 判断「患者在不在画面里」。
## 取身高上方 8 cm —— 比头顶略低，落在额头位置，投影判定更稳
func get_head_position() -> Vector3:
	return global_position + Vector3(0.0, height - 0.08, 0.0)


# ------------------------------------------------------------------ 数据

static func model_set() -> PatientModelSet:
	if _set_cache == null:
		_set_cache = load(MODELS_PATH) as PatientModelSet
	return _set_cache


static func model_scene() -> PackedScene:
	if _scene_cache == null:
		_scene_cache = load(MODEL_SCENE) as PackedScene
	return _scene_cache


## 可用的角色数（0 表示数据缺失，`_spawn()` 会拒生成）
static func model_count() -> int:
	var s := model_set()
	return s.count() if s != null else 0


# ------------------------------------------------------------------ 滑入滑出

## 世界空间滑入。不做行走动画，只平移整棵子树。
func slide_in(from: Vector3, to: Vector3, duration: float) -> void:
	_kill_tween()
	global_position = from
	# **必须存进 `_tween`**：M9 的第一版用的是局部变量 `tw`，于是 `is_moving()`
	# 永远返回 false —— 它读的是 `_tween`。这个缺陷一直没暴露，因为在此之前
	# 没有人问过「他在不在走」；M31 的脚步节拍是第一个消费者
	_tween = create_tween()
	_tween.tween_property(self, "global_position", to, maxf(duration, 0.001)) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_tween.finished.connect(func() -> void:
		_tween = null
		arrived.emit())


## 世界空间滑出。结束后自己 queue_free —— 移除由演员负责，
## 调度器不需要记「还要不要删」这件事。
func slide_out(to: Vector3, duration: float) -> void:
	_kill_tween()
	_tween = create_tween()
	_tween.tween_property(self, "global_position", to, maxf(duration, 0.001)) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	_tween.finished.connect(func() -> void:
		_tween = null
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


# ------------------------------------------------------------------ 构建

func _rebuild() -> void:
	_clear_model()

	var set := model_set()
	var rec: PatientModel = set.model_at(model_index) if set != null else null
	if rec == null:
		push_error("[M30] 角色表为空或第 %d 条缺失" % model_index)
		return

	model_id = rec.id
	height = rec.height

	var packed := model_scene()
	if packed == null:
		push_error("[M30] 无法加载 %s" % MODEL_SCENE)
		return

	# 层级：Model → Spin（朝向）→ Shift（水平）→ gltf
	# 先平移再旋转，旋转中心才是脚中心（见文件头）
	_model_root = Node3D.new()
	_model_root.name = "Model"
	add_child(_model_root)

	_spin = Node3D.new()
	_spin.name = "Spin"
	_spin.rotation_degrees.y = rec.yaw_offset
	_model_root.add_child(_spin)

	_shift = Node3D.new()
	_shift.name = "Shift"
	_shift.position = Vector3(rec.offset_x, 0.0, rec.offset_z)
	_spin.add_child(_shift)

	var inst := packed.instantiate() as Node3D
	_shift.add_child(inst)

	_isolate(inst, rec.node_path)
	_start_anim(inst)

	_rebuild_collision()
	_built = true


## 只显示选中的角色。资产是「8 个人并排站」的布局：
## 其余 7 个 rig 与所有配件（发型 / 眼镜 / 听诊器）都是 `RootNode` 的**平级节点**，
## 配件没有挂在任何骨架下，角色移动时它们会留在原地 —— 所以一并隐藏。
func _isolate(inst: Node3D, rig_name: String) -> void:
	var root_node: Node3D = null
	for n in inst.find_children("*", "Node3D", true, false):
		if String(n.name).begins_with("RootNode"):
			root_node = n as Node3D
			break
	if root_node == null:
		push_error("[M30] 找不到 RootNode，无法隔离角色")
		return
	var found := false
	for c in root_node.get_children():
		var keep := String(c.name) == rig_name
		if keep:
			found = true
		# 只对 Node3D 设 visible；空占位节点（casual_Female_G 之类）没有渲染内容
		if c is Node3D:
			(c as Node3D).visible = keep
	if not found:
		push_error("[M30] 资产里没有角色节点 %s" % rig_name)


func _start_anim(inst: Node3D) -> void:
	_anim = _find_anim(inst)
	if _anim == null:
		push_warning("[M30] 找不到 AnimationPlayer")
		return
	if not _anim.has_animation(ANIM_NAME):
		push_warning("[M30] 没有动画 %s" % ANIM_NAME)
		return
	# 资产里的动画是「播一次」（loop_mode = 0）。站立要循环，
	# 但**不能**用 `play(name, -1)` 的第二个参数改速度来凑，循环必须写进动画资源
	var a: Animation = _anim.get_animation(ANIM_NAME)
	a.loop_mode = Animation.LOOP_LINEAR
	_anim.play(ANIM_NAME)


func _clear_model() -> void:
	if _model_root != null and is_instance_valid(_model_root):
		_model_root.queue_free()
	_model_root = null
	_spin = null
	_shift = null
	_anim = null


# ------------------------------------------------------------------ 碰撞

## 碰撞：胶囊，站在世界层（第 1 层），**不能**放交互层 ——
## 放了就会被 Interactor 的中心射线命中，变成「按 F 对患者说话」这种不存在的交互。
##
## M30：胶囊按角色身高重建。固定 1.60 m 会让高个子被射线穿过头顶、
## 矮个子挡住空气（7 个角色身高 1.61–1.84 m）。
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


func _rebuild_collision() -> void:
	if _body == null:
		return
	var cs := _body.get_node_or_null("Shape") as CollisionShape3D
	if cs == null:
		return
	var cap := cs.shape as CapsuleShape3D
	if cap == null:
		return
	# 胶囊高度略低于身高：头顶留 6 cm，射线不会在头发上「提前命中」
	cap.height = maxf(height - 0.06, 0.8)
	cs.position = Vector3(0.0, cap.height * 0.5, 0.0)


# ------------------------------------------------------------------ 对外查询

func get_model_id() -> String:
	return model_id


func get_height() -> float:
	return height


func anim_player() -> AnimationPlayer:
	return _anim


func is_anim_playing() -> bool:
	return _anim != null and _anim.is_playing()


## 当前可见的角色 rig 数量（应为 1）
func visible_rig_count() -> int:
	var n := 0
	if _model_root == null:
		return 0
	for c in _model_root.find_children("*", "Node3D", true, false):
		if String(c.name).begins_with(RIG_PREFIX) and (c as Node3D).visible:
			n += 1
	return n


## 选中的 rig 节点（验收量位置用）
func rig_node() -> Node3D:
	if _model_root == null:
		return null
	for c in _model_root.find_children("*", "Node3D", true, false):
		if String(c.name) == _rig_name_of(model_id):
			return c as Node3D
	return null


func _rig_name_of(id: String) -> String:
	var set := model_set()
	if set == null:
		return ""
	for m in set.models:
		if m != null and m.id == id:
			return m.node_path
	return ""


func _find_anim(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n as AnimationPlayer
	for c in n.get_children():
		var r := _find_anim(c)
		if r != null:
			return r
	return null
