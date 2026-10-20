class_name DrugBox
extends Interactable
## 药盒（M10 · T10.3）
##
## 继承 Interactable 而不是「Node3D + 挂一个交互代理」：
## 药盒本身就是被对准、被按 F 的那个东西，多套一层代理只会让
## 「射线命中的是谁」和「飞走的是谁」变成两个节点，交付时要同步两次。
##
## 模型来源：Drug.model_scene 目前全为 null（M2 的资产精细化没做），
## 这里回退到程序化方块 —— M7 的 docs/DATA.md §9 已把这条挂到 M10 名下。

const SIZE := Vector3(0.13, 0.070, 0.060)
## 取药弧线的拱高（米）
const PICK_ARC := 0.30

var drug: Drug
var index: int = 0

## 取药后飞向的暂存区位置。由 station 注入 ——
## 药盒不该知道场景结构（同 M7 的 cabinet_slot 用编号而不是 NodePath）
var staging_pos := Vector3.ZERO
## 取药飞行时长，station 可调（M11 校准节奏）
var flight_time := 0.45

var _taken := false
var _tween: Tween


## 在 add_child 之前调用。index 是处方里的序号，也就是清单行号 ——
## 取药时勾哪一行由它决定，不靠遍历顺序。
func setup(d: Drug, i: int) -> void:
	drug = d
	index = i
	id = StringName("drug_%d" % (i + 1))
	prompt_text = "取药"
	required_step = Director.Step.PICK_DRUGS
	blocked_text = "现在不需要取药"


func _ready() -> void:
	# 先建几何再 super()：Interactable._ready 会遍历子节点采集材质做高亮，
	# 顺序反了就是「盒子上永远不会亮」这种查半天的问题。
	_build_visual()
	on_interact = _on_take
	super()


func is_taken() -> bool:
	return _taken


## 取药（T10.3）：沿弧线飞向暂存区 + 清单打勾。
##
## 打勾走 EventBus 而不是直接调 Director.request(&"pick_done") ——
## 「勾满才推进」是 Director 的规则（FLOW[PICK_DRUGS].accept），
## 药盒自己跳过它，等于把流程规则复制了一份到业务层。
func _on_take(_node: Node) -> void:
	if _taken:
		return
	_taken = true
	# 退出交互不只是 enabled=false —— 还要移出交互层，
	# 否则射线仍会命中它并弹出「现在不需要取药」的提示
	enabled = false
	collision_layer = 0
	# M11：离柜时轻微放大再回弹。静止的盒子直接起飞会像「被擦掉」，
	# 有一个 0.2 s 的形变，视线才跟得上。缩放与位置是两条独立通道，不冲突。
	var pop := create_tween()
	pop.tween_property(self, "scale", Vector3.ONE * 1.12, 0.10).set_ease(Tween.EASE_OUT)
	pop.tween_property(self, "scale", Vector3.ONE, 0.12).set_ease(Tween.EASE_IN)
	_tween = DrugFlight.fly(self, staging_pos, PICK_ARC, flight_time)
	EventBus.checklist_toggled.emit(index, true)


## 之后的两段路程（暂存区 → 扫描区 → 交付区）
##
## 必须先杀掉在飞的补间：两条补间同时写同一个 global_position 时，
## 后结束的那条说了算 —— 表现为「药盒飞到了扫描区又被拽回暂存区」。
## 取药动画还没走完就点了「放入扫描区」时，这个竞态必然出现。
func move_to(target: Vector3, apex: float, duration: float) -> Tween:
	kill_flight()
	_tween = DrugFlight.fly(self, target, apex, duration)
	return _tween


func kill_flight() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


# -------------------------------------------------------------------- 几何

func _build_visual() -> void:
	var body := MeshInstance3D.new()
	body.name = "Body"
	var mesh := BoxMesh.new()
	mesh.size = SIZE
	body.mesh = mesh
	body.material_override = _mat(Color(0.90, 0.91, 0.94), 0.55)
	add_child(body)

	# 标签条：三种药三个颜色。真标签（贴图 / Label3D）留给 M11 ——
	# 在 1.5 m 外，一个色条比一行小字更容易分辨。
	var stripe := MeshInstance3D.new()
	stripe.name = "Stripe"
	var sm := BoxMesh.new()
	sm.size = Vector3(SIZE.x * 0.72, 0.020, 0.002)
	stripe.mesh = sm
	stripe.material_override = _mat(_stripe_color(index), 0.5)
	stripe.position = Vector3(0.0, 0.010, -SIZE.z * 0.5 - 0.0015)
	add_child(stripe)

	# 药名：只写名称（需求 3.4 只允许名称与规格，这里连规格都不写，
	# 因为 1.5 m 外两行字一定糊在一起）
	var label := Label3D.new()
	label.name = "Name"
	label.text = drug.name if drug != null else ""
	label.font_size = 40
	label.pixel_size = 0.0006
	label.modulate = Color(0.14, 0.16, 0.20)
	label.outline_size = 0
	label.rotation_degrees.y = 180.0
	label.position = Vector3(0.0, -0.016, -SIZE.z * 0.5 - 0.002)
	add_child(label)

	# 命中体比模型大一圈（M5 的代理体思路）：2 m 外仍能稳定对准
	var cs := CollisionShape3D.new()
	cs.name = "Hit"
	var shape := BoxShape3D.new()
	shape.size = SIZE + Vector3(0.05, 0.05, 0.05)
	cs.shape = shape
	add_child(cs)


func _stripe_color(i: int) -> Color:
	match i % 3:
		0:
			return Color(0.72, 0.26, 0.24)   # 红
		1:
			return Color(0.24, 0.44, 0.72)   # 蓝
		_:
			return Color(0.30, 0.56, 0.34)   # 绿


func _mat(color: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = 0.0
	return m
