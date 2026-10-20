extends Node3D
## 患者调度（M9 · T9.2–T9.4）
##
## 只做四件事：什么时候生成、从哪里滑到哪里、什么时候移除、患者不在画面里时给个边缘提示。
## 它**不判断流程** —— 全部由 Director 的步骤信号驱动：
##
##   进入 CALL_PATIENT  → 生成演员并从 PatientEntry 滑到 PatientStop
##   演员到位           → Director.request(&"patient_arrived")
##   离开 DELIVER       → 演员滑出（step_leaving 早于 loop_delay，滑出正好填满那段间隔）
##   round_reset        → 兜底移除，保证第二轮不会看到上一位
##
## 「画面边缘」为什么是世界空间而不是屏幕空间：相机可以自由环顾，
## 玩家此刻可能正看着药柜 —— 那一刻的「屏幕边缘」没有意义。
## 所以路径固定为「从窗口右侧的世界坐标滑入」，屏幕侧的引导只是兜底提示。

const ACTOR_PATH := "res://scenes/patient_actor.tscn"

## 滑入 / 滑出时长（秒）。M11 的节奏校准就调这两项：
## 8 步纯操作只有 60–90 s，5 分钟靠讲解撑，滑入太短会让讲解来不及接话。
## 1.4 → 1.8：患者从画面边缘走到窗口前，1.4 s 走 2.05 m 偏快（约 1.5 m/s），
## 1.8 s 落在 1.1 m/s，接近真实步速，也给「他来了」留出半句话的时间。
@export var slide_in_time := 1.8
@export var slide_out_time := 1.5

## 朝向（度）。180 = 正对药师；再转 16° 让身体略侧，
## 相机看到的是 3/4 侧面而不是正面 —— 配合「不建面部」，这是成本最低的规避方式。
@export var facing_deg := 196.0

## 滑出时越过入口继续走的距离，避免「滑回起点再凭空消失」
@export var exit_offset := Vector3(1.6, 0.0, 0.0)

## 是否轮换变体（3 位患者依次出现）
@export var cycle_variants := true

## 边缘引导：患者到位而相机没对着窗口时，在屏幕边缘给一条静态提示（无音效，符合 6.4）
@export var guidance_enabled := true
## 判定余量：按视口短边的比例内缩，落在内缩框里才算「在画面内」。
## 用比例而不是固定像素 —— 100 px 的 headless 视口和 1080p 窗口都得算得对。
@export var guidance_margin_ratio := 0.06

var _actor: PatientActor
var _arrived := false
var _leaving := false
var _variant := 0
var _entry := Vector3.ZERO
var _stop := Vector3.ZERO
var _guidance_on := false
var _guidance_side := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_entry = _anchor("PatientEntry")
	_stop = _anchor("PatientStop")
	EventBus.step_changed.connect(_on_step_changed)
	EventBus.step_leaving.connect(_on_step_leaving)
	EventBus.round_reset.connect(_on_round_reset)
	set_process(false)


func _process(_delta: float) -> void:
	if _actor == null or not is_instance_valid(_actor):
		set_process(false)
		_emit_guidance(false, 0)
		return

	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return

	var head: Vector3 = _actor.get_head_position()
	if is_head_on_screen(cam, head):
		_emit_guidance(false, 0)
		return
	_emit_guidance(true, _side_of(cam, head))


## 患者头部是否落在画面内。
##
## 用投影判定而不是「角度阈值」：玩家可能低头看台面、也可能抬头看灯，
## 横向角度算不出「患者此刻到底在不在画面里」。
## 单独抽成函数是为了能在 headless 下被断言 —— 视口只有 100×100 时，
## 投影矩阵依然是对的，判定逻辑可以照常验证。
func is_head_on_screen(cam: Camera3D, head: Vector3) -> bool:
	var rect: Rect2 = get_viewport().get_visible_rect()
	# 视口尚未初始化（窗口最小化等）：不判定，也不打扰玩家
	if rect.size.x < 8.0 or rect.size.y < 8.0:
		return true
	if cam.is_position_behind(head):
		return false
	var margin: float = minf(rect.size.x, rect.size.y) * guidance_margin_ratio
	var inner: Rect2 = rect.grow(-margin)
	return inner.has_point(cam.unproject_position(head))


# ---------------------------------------------------------------- 生命周期

func _on_step_changed(step: int, _payload: Dictionary) -> void:
	if step == Director.Step.CALL_PATIENT:
		_spawn()


func _on_step_leaving(step: int) -> void:
	if step == Director.Step.DELIVER:
		_begin_leave()


## 兜底：复位时立刻移除，不等滑出动画。
## 这一条保证「连续 N 轮不叠加」不依赖 loop_delay 与 slide_out_time 的大小关系 ——
## 只要有人把 loop_delay 调小到 0.2 s，靠动画自己走完的写法就会翻车。
func _on_round_reset() -> void:
	_despawn()
	_emit_guidance(false, 0)


func _spawn() -> void:
	if _actor != null and is_instance_valid(_actor):
		push_warning("[M9] 上一位患者尚未移除，跳过本次生成")
		return

	var packed: PackedScene = load(ACTOR_PATH)
	if packed == null:
		push_error("[M9] 无法加载 %s" % ACTOR_PATH)
		return

	var a: PatientActor = packed.instantiate() as PatientActor
	a.name = "PatientActor"
	a.configure(_variant)
	add_child(a)
	a.global_position = _entry
	a.rotation_degrees.y = facing_deg
	a.arrived.connect(_on_actor_arrived)
	a.departed.connect(_on_actor_departed.bind(a))

	_actor = a
	_arrived = false
	_leaving = false
	_emit_guidance(false, 0)
	a.slide_in(_entry, _stop, slide_in_time)

	if cycle_variants:
		_variant = (_variant + 1) % PatientActor.VARIANTS.size()


func _on_actor_arrived() -> void:
	_arrived = true
	_leaving = false
	# 到位后开始盯「相机是否朝向窗口」
	set_process(guidance_enabled)
	# 只在流程确实还在等患者时才推进 —— 复位打断滑入后，到位回调仍会来，
	# 那时 current_step 已经不是 CALL_PATIENT 了，不能再推。
	if Director.current_step == Director.Step.CALL_PATIENT:
		Director.request(&"patient_arrived")


func _begin_leave() -> void:
	if _actor == null or not is_instance_valid(_actor) or _leaving:
		return
	_leaving = true
	_arrived = false
	set_process(false)
	_emit_guidance(false, 0)
	_actor.slide_out(_entry + exit_offset, slide_out_time)


func _on_actor_departed(a: PatientActor) -> void:
	if _actor == a:
		_actor = null
	_leaving = false
	_arrived = false


func _despawn() -> void:
	if _actor != null and is_instance_valid(_actor):
		_actor.abort()
		_actor.queue_free()
	_actor = null
	_arrived = false
	_leaving = false
	set_process(false)


# ------------------------------------------------------------------ 对外查询

func get_current_actor() -> PatientActor:
	return _actor


func is_arrived() -> bool:
	return _arrived


func is_leaving() -> bool:
	return _leaving


func actor_count() -> int:
	var n := 0
	for c in get_children():
		if c is PatientActor:
			n += 1
	return n


## 仅验收场景与调试使用：不走流程，直接让指定变体入场。
## 业务代码不得调用 —— 它绕过了 Director 的步骤门禁。
func debug_spawn(v: int = -1) -> void:
	if v >= 0:
		_variant = posmod(v, PatientActor.VARIANTS.size())
	_spawn()


## 仅验收场景与调试使用：立刻让当前患者离场
func debug_leave() -> void:
	_begin_leave()


# ------------------------------------------------------------------ 边缘引导

## 目标在视线的左侧还是右侧。用叉积而不是 signed_angle_to：
## 后者「正方向是顺时针还是逆时针」在不同版本的文档里表述绕，
## 叉积的符号是确定的 —— fwd × to 的 y 分量为负即目标在右。
func _side_of(cam: Camera3D, target: Vector3) -> int:
	var fwd: Vector3 = -cam.global_transform.basis.z
	fwd.y = 0.0
	var to: Vector3 = target - cam.global_position
	to.y = 0.0
	if fwd.length_squared() < 0.000001 or to.length_squared() < 0.000001:
		return 1
	var c: Vector3 = fwd.cross(to)
	return 1 if c.y < 0.0 else -1


func _emit_guidance(active: bool, side: int) -> void:
	if active == _guidance_on and side == _guidance_side:
		return
	_guidance_on = active
	_guidance_side = side
	EventBus.patient_offscreen_changed.emit(active, side)


# -------------------------------------------------------------------- 锚点

func _anchor(n: String) -> Vector3:
	var parent: Node = get_parent()
	if parent != null:
		var m: Node3D = parent.get_node_or_null("Anchors/" + n) as Node3D
		if m != null:
			return m.global_position
		var found: Node = parent.find_child(n, true, false)
		if found is Node3D:
			return (found as Node3D).global_position
	push_error("[M9] 找不到锚点 %s" % n)
	return Vector3.ZERO
