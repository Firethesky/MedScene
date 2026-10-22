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

## 基础朝向（度）。**0 = 正对药师**（+Z），再转 8° 让身体略侧。
##
## M30 起角色的初始朝向由 `patient_models.tres` 的 `yaw_offset` 逐角色抵消，
## 这里只表达「整体站姿偏一点」：V2 的 196° 是给程序化人形用的（它的正面朝 −Z），
## gltf 角色的正面朝 +Z，写 196° 会让所有人背对窗口。
@export var facing_deg := 8.0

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
## 步幅（米）。脚步间隔 = 步幅 / 速度 —— 滑入 2.05 m / 1.8 s ≈ 1.14 m/s
## 时是 0.54 s 一步，接近真实步频；把 `slide_in_time` 调快，脚步也跟着密。
## 需求 §8.2「随移动速度走节拍」的落地就是这个除法，不是固定间隔
const STRIDE := 0.62

var _force_variant := false
## 当前移动速度（米/秒）。生成 / 离场时按「距离 ÷ 时长」算
var _walk_speed := 0.0
## 距下一步还差多少秒
var _step_accum := 0.0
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


func _process(delta: float) -> void:
	if _actor == null or not is_instance_valid(_actor):
		set_process(false)
		_emit_guidance(false, 0)
		return

	# M31：脚步。**先于**「到位才引导」的判断 —— 患者在路上时没有引导，
	# 但有脚步声；把它写进引导分支里，观众就只能听到到达之后的那一步
	_tick_footsteps(delta)

	if not _arrived:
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
## 判定本体在 `ScreenProbe`（M16 抽出去的）：M16 的步骤指引问的是同一个问题，
## 两处各写一份时，一边改了余量、另一边没改，屏幕上会出现两个互相矛盾的箭头。
## 这里保留方法壳，因为 `verify_m9` 与 HUD 的历史路径都按这个名字读。
func is_head_on_screen(cam: Camera3D, head: Vector3) -> bool:
	return ScreenProbe.is_on_screen(get_viewport(), cam, head, guidance_margin_ratio)


## 脚步节拍。移动中按「步幅 / 速度」发 `patient_step`；一停下就清零 ——
## 需求 §8.2「停下即停」靠的是这一句 `_step_accum = 0.0`，不是淡出。
func _tick_footsteps(delta: float) -> void:
	if _actor == null or not _actor.is_moving() or _walk_speed <= 0.001:
		_step_accum = 0.0
		return
	var interval := STRIDE / _walk_speed
	_step_accum += delta
	# while 而不是 if：一帧 delta 超过一个间隔时（低帧率）要补发，
	# 否则「卡了一下」之后脚步会整体后移半拍
	while _step_accum >= interval:
		_step_accum -= interval
		EventBus.patient_step.emit()


# ---------------------------------------------------------------- 生命周期

func _on_step_changed(step: int, _payload: Dictionary) -> void:
	if step == Director.Step.CALL:
		_spawn()


func _on_step_leaving(step: int) -> void:
	if step == Director.Step.DELIVER:
		_begin_leave()
		return
	# M26 拦截分支：患者也要离场（需求 §3.2-3）。
	#
	# 为什么不能只看「离开 VERIFY_ID」：正常核对完成（放下清单 → 取药）同样
	# 会发 `step_leaving(VERIFY_ID)`，那时患者必须留在窗口。两条路在
	# `step_leaving` 上完全一样，只有分支事实分得开 —— `_apply_facts()` 在
	# `_advance_to()` 之前写 `intercepted`，所以这里读到的一定是本轮的值。
	if step == Director.Step.VERIFY_ID and Director.branch_taken() == &"intercept":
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
	a.configure(_pick_model_index())
	add_child(a)
	a.global_position = _entry
	a.rotation_degrees.y = facing_deg
	a.arrived.connect(_on_actor_arrived)
	a.departed.connect(_on_actor_departed.bind(a))

	_actor = a
	_arrived = false
	_leaving = false
	_emit_guidance(false, 0)
	_walk_speed = _entry.distance_to(_stop) / maxf(slide_in_time, 0.001)
	_step_accum = 0.0
	set_process(true)
	a.slide_in(_entry, _stop, slide_in_time)

	# 兜底轮换只用于「没有身份」的调试场景（debug_spawn / 直接跳步）：
	# 正式流程里角色由 Director 在 CALL 时掷出，与姓名各自独立（需求 §7.3）
	if cycle_variants:
		_variant = (_variant + 1) % maxi(PatientActor.model_count(), 1)


## 本轮该用哪个角色。**正式路径只认 `Director.identity.model_index`** ——
## 角色与姓名在 M23 的掷点里各自独立抽，PatientStage 不再自己轮换
## （自己轮换会让「模型与姓名独立」变成「模型与轮次绑定」，10 轮内就会出现固定配对）。
func _pick_model_index() -> int:
	if _force_variant:
		return _variant
	var ident: RoundIdentity = Director.identity
	if ident != null and ident.is_valid():
		return ident.model_index
	return _variant


func _on_actor_arrived() -> void:
	_arrived = true
	_leaving = false
	# 到位后开始盯「相机是否朝向窗口」（脚步在 `_process` 里按 `is_moving()` 自行停）
	set_process(true)
	# 只在流程确实还在等患者时才推进 —— 复位打断滑入后，到位回调仍会来，
	# 那时 current_step 已经不是 CALL_PATIENT 了，不能再推。
	if Director.current_step == Director.Step.CALL:
		Director.request(&"patient_arrived")


func _begin_leave() -> void:
	if _actor == null or not is_instance_valid(_actor) or _leaving:
		return
	_leaving = true
	_arrived = false
	_emit_guidance(false, 0)
	# 离场也要有脚步声（需求 §8.2「移入、移出都响」）——
	# 这里**不能** set_process(false)，否则滑出的 1.5 s 全程无声
	_walk_speed = _stop.distance_to(_entry + exit_offset) / maxf(slide_out_time, 0.001)
	_step_accum = 0.0
	set_process(true)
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


## 仅验收场景与调试使用：不走流程，直接让指定角色入场。
## 业务代码不得调用 —— 它绕过了 Director 的步骤门禁。
##
## v ≥ 0 时**强制**用这个角色（`_pick_model_index()` 会优先读 `_variant`，
## 因为此时 `Director.identity` 可能还停在上一轮的身份上）
func debug_spawn(v: int = -1) -> void:
	if v >= 0:
		_variant = posmod(v, maxi(PatientActor.model_count(), 1))
		_force_variant = true
	_spawn()
	_force_variant = false


## 仅验收场景与调试使用：立刻让当前患者离场
func debug_leave() -> void:
	_begin_leave()


# ------------------------------------------------------------------ 边缘引导

## 目标在视线的左侧还是右侧。判定本体在 `ScreenProbe`，理由同上。
func _side_of(cam: Camera3D, target: Vector3) -> int:
	return ScreenProbe.side_of(cam, target)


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
