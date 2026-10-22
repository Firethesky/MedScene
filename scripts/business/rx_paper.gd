class_name RxPaper
extends Node3D
## 纸质清单（M24 · T24.1–T24.5）
##
## 清单在第三轮不是 UI 面板，而是**一张有位置的纸**：窗台 → 桌面 → 举起。
## 三种状态都是真实的空间变换，观众看到的是「他把纸拿过来、举起来看、放下」，
## 而不是「一张卡片闪现」。
##
## 为什么用 `SubViewport` 贴图而不是 `Label3D` 贴在纸面上：
## Label3D 的物理尺寸由 `font_size × pixel_size` 决定，纸只有 0.16 m 宽，
## 六行中文必然糊成一片 —— 那正是 M29 花了一整个模块修掉的缺陷。
## 视口把「纸有多大」与「字有多清晰」解耦：纸可以很小，贴图仍然是 320×440。
##
## 分辨率是算出来的（不是调出来的）：
##   纸面 0.16 × 0.22 m，举起时距相机 0.35 m，垂直 FOV 75°、1080p
##   → 屏上 703.8 px/rad，0.22 / 0.35 × 703.8 ≈ 442 px
##   → 视口 440 px ≈ 1:1，**视口里的字号就是屏幕上的像素数**（判据 ≥ 18 px）。
##
## 与流程的关系只有两条，都写在 Director 的迁移表里：
##   `receive_rx`  （第 4 步出口）→ 纸飞到桌面
##   `paper_down`  （第 5 步出口）→ 纸放回桌面，进入取药
## 本文件不判断「现在该做什么」，只判断「纸此刻在哪、能不能被点」。

## 纸的物理尺寸（米）。与视口一起决定字号的可读性，改一个就要重算另一个
const PAPER_SIZE := Vector2(0.16, 0.22)
const VIEWPORT_SIZE := Vector2i(320, 440)

## 举起时纸面距相机的距离（米）。0.35 是「占满视野但还能看到纸边」的距离，
## 再近会贴脸（纸面 0.22 m 在 0.35 m 处占 36° 垂直视角）
const LIFT_DISTANCE := 0.35

## 窗台上的落点：交付区左侧 0.60 m（与 V2 的处方单位置一致）
const SILL_OFFSET_X := -0.60
## 窗台态的后仰角。**不能平放**：窗台比视点低 19 cm、远 1.45 m，
## 平放的纸在这个视角下被压缩成一条 3 cm 的细线（sin 7.5° ≈ 0.13），
## 观众根本看不出窗台上有一张纸。后仰 55° 让它朝向药师，也像「随手靠在窗上」
const SILL_TILT_DEG := -55.0
## 桌面态：完全平放，字朝上，纸的上沿朝远处（正常的桌面阅读方向）
const DESK_TILT_DEG := -90.0

## 拦截时纸飞回患者手中的落点：窗台之外 0.65 m、抬高 4 cm。
## 患者站位在 z = −2.55，纸停在 z ≈ −1.85（窗口外沿附近）——
## 再远会穿进玻璃，再近看起来像「还留在窗台上」。
const RETURN_DEPTH := -0.65
const RETURN_TIME := 0.70

## 各段动画时长（秒）。全部可被验收压到毫秒级
@export var place_time := 0.45
@export var move_time := 0.42
@export var lift_time := 0.30
@export var lower_time := 0.26
@export var collapse_time := 0.26

## 飞行弧高（米）。纸飞过桌面时不希望贴着台面擦过去
const FLIGHT_ARC := 0.06

enum State {
	SILL,       ## 窗台（患者刚放下 / 本轮未开始）
	DESK,       ## 桌面正中（已接单，可举起）
	LIFTED,     ## 举到眼前（占 UI 锁）
	COLLAPSED,  ## 取药开始后收起，不再可交互
}

## 当前状态。验收与代理都读它
var state: State = State.SILL

var _screen: RxPaperScreen
var _mesh: MeshInstance3D
var _mat: StandardMaterial3D
var _hit: Node3D

var _sill_pos := Vector3.ZERO
var _desk_pos := Vector3.ZERO

## UI 锁是否持有。**必须与 push 严格配对**：锁泄漏的表现是「环顾突然转不动」，
## 而玩家会以为是鼠标坏了
var _lock_held := false

## 正在播放「放下」动画 / 期间又收到了收起请求。
## 收起必须等落桌动画结束，否则「放回桌面」这个动作在画面上不存在
var _lowering := false
var _collapse_pending := false

## 动画代数。任何新动画都会让上一条的收尾回调失效 ——
## 否则「举起 → 立刻复位」会让复位之后的那一帧又被旧的收尾逻辑改回 LIFTED
var _gen := 0
var _tween: Tween


func _ready() -> void:
	_mesh = $Paper as MeshInstance3D
	_screen = $Viewport/Screen as RxPaperScreen

	var quad := QuadMesh.new()
	quad.size = PAPER_SIZE
	_mesh.mesh = quad

	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.albedo_texture = ($Viewport as SubViewport).get_texture()
	_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	# 双面可见：纸被举起时从背后看也是纸，不是一块消失的薄片
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat.emission_enabled = true
	_mat.emission = Color(0.10, 0.60, 0.70)
	_mat.emission_energy_multiplier = 0.0
	_mesh.material_override = _mat

	# 本轮还没开始时窗台是空的 —— 纸在患者就位那一刻才出现（需求 §6.1）
	visible = false

	EventBus.step_changed.connect(_on_step_changed)
	EventBus.round_reset.connect(_on_round_reset)
	EventBus.round_identity_ready.connect(_on_identity_ready)
	EventBus.prescription_updated.connect(_on_prescription_updated)
	EventBus.step_branched.connect(_on_step_branched)


## Station 在建好锚点之后调用。位置从锚点来，本文件不认房间尺寸
func setup(sill_pos: Vector3, desk_pos: Vector3) -> void:
	_sill_pos = sill_pos
	_desk_pos = desk_pos
	global_transform = _sill_xf()
	state = State.SILL
	visible = false
	_refresh_content()


## 绑定命中代理。代理是 Station 的直接子节点（见 rx_paper_hit.gd 的说明），
## 纸移动时由 `_sync_hit()` 把它一起搬过去
func bind_hit(h: Node3D) -> void:
	_hit = h
	_sync_hit()


# ------------------------------------------------------------------ 交互

## 命中代理按下 F 时调到这里。
##
## 第 4 步：只提交 `receive_rx` —— 纸飞向桌面由 `step_changed(TAKE_RX)` 驱动。
## 这样「点击」与「直接 request」两条路都会让纸跟着动，视觉不会和流程脱节
## （验收脚本与 dev 场景经常直接调 Director，不点物件）。
##
## 第 5 步：桌面态 → 举起；举起态 → 放下并提交 `paper_down`
func on_hit() -> void:
	var step := int(Director.current_step)
	if step == Director.Step.TAKE_RX:
		Director.request(&"receive_rx")
	elif step == Director.Step.VERIFY_ID:
		if state == State.LIFTED:
			lower_and_submit()
		else:
			lift()


## 能不能被点。取药步之后纸已收起，射线不该停在它上面
func can_interact() -> bool:
	if state == State.COLLAPSED or not visible:
		return false
	var step := int(Director.current_step)
	return step == Director.Step.TAKE_RX or step == Director.Step.VERIFY_ID


## 当前该显示的提示词（代理补「按 F · 」前缀）
func prompt_now() -> String:
	if state == State.LIFTED:
		return "放下清单"
	if int(Director.current_step) == Director.Step.TAKE_RX:
		return "取清单"
	return "举起细看"


func lift() -> void:
	if state == State.LIFTED or state == State.COLLAPSED:
		return
	state = State.LIFTED
	_hold_lock(true)
	EventBus.paper_lifted.emit()
	_fly(_lift_xf(), lift_time, 0.0)
	EventBus.toast.emit("清单举到眼前 · 再按 F 或 ESC 放下")


## 放下。submit = true 时同时提交 `paper_down` ——
## 「放下」在第三轮就是「核对完了」的那一下（Director 的迁移表里只有这一个出口）
##
## 提交**先于**动画：流程要立刻推进（玩家按下的那一下就该看到步骤条动），
## 纸的落桌动画继续跑完。`paper_down` 会让步骤变成 PICK，从而请求收起 ——
## 收起会等这段落桌动画结束（见 `_collapse_pending`），否则纸会从脸前直接消失，
## 观众看不到「放回桌面」这个动作
func lower(submit: bool) -> void:
	if state != State.LIFTED:
		return
	state = State.DESK
	_hold_lock(false)
	_lowering = true
	_fly(_desk_xf(), lower_time, 0.0, func() -> void:
		EventBus.paper_placed.emit()
		_lowering = false
		if _collapse_pending:
			_collapse_pending = false
			collapse())
	if submit:
		Director.request(&"paper_down")


## 再点与 ESC 的共同入口。两条路必须完全等价（验收 ③），所以只有这一个函数
func lower_and_submit() -> void:
	lower(true)


func set_glow(e: float) -> void:
	if _mat != null:
		_mat.emission_energy_multiplier = e


# ------------------------------------------------------------------ 状态迁移

func _to_desk() -> void:
	if state == State.DESK or state == State.LIFTED or state == State.COLLAPSED:
		return
	state = State.DESK
	visible = true
	# M31：文件里是「唰 + 嗒」两段，嗒落在 0.415 s —— 与 move_time 0.42 s 对齐
	EventBus.paper_flying.emit()
	_fly(_desk_xf(), move_time, FLIGHT_ARC)


## 第 6 步开始：纸让出桌面。**收起时机在 PICK 的 enter，不是交付前** ——
## 药盒在取药时落到暂存区，纸若还在桌面上就会被盒子叠住（DESIGN_V3 §2-M24 决定三）
func collapse() -> void:
	if state == State.COLLAPSED:
		return
	if _lowering:
		# 正在落桌：等它落地再收起（见 `lower()` 的说明）
		_collapse_pending = true
		return
	_hold_lock(false)
	state = State.COLLAPSED
	var target := _desk_xf()
	target.origin.y -= 0.04
	# 代数守卫由 `_fly` 的收尾包装负责（它已经比过 gen），这里只判状态
	_fly(target, collapse_time, 0.0, func() -> void:
		if state != State.COLLAPSED:
			return
		visible = false
		if _hit != null:
			_hit.set("enabled", false))


func _on_round_reset() -> void:
	_gen += 1
	_lowering = false
	_collapse_pending = false
	_hold_lock(false)
	state = State.SILL
	visible = false
	global_transform = _sill_xf()
	_sync_hit()
	if _hit != null:
		_hit.set("enabled", true)
	_screen.clear()


func _on_step_changed(step: int, _payload: Dictionary) -> void:
	match step:
		Director.Step.ARRIVE:
			_refresh_content()
			_place_on_sill()
		Director.Step.VERIFY_ID:
			# 接单完成（receive_rx 的出口）：纸从窗台飞到桌面。
			# **不是 TAKE_RX**：第 3 步是「清单在窗台上等你点」，纸必须还在窗台 ——
			# 挂错一步的表现是「患者刚放下纸，它自己就飞到桌上了」
			_to_desk()
		Director.Step.PICK:
			collapse()
		_:
			pass


## 患者把清单放到窗台。时长刻意与 `Director.RX_PLACE_DELAY`（0.5 s）对齐：
## 第 3 步的出口是 Director 的定时器，纸的落位动画必须在它之前结束，
## 否则「可点」的那一刻纸还在飞
func _place_on_sill() -> void:
	_gen += 1
	state = State.SILL
	visible = true
	if _hit != null:
		_hit.set("enabled", true)
	# 从患者一侧（-Z）斜着落下来
	var start := _sill_xf()
	start.origin += Vector3(0.0, 0.10, -0.16)
	global_transform = start
	_sync_hit()
	_fly(_sill_xf(), place_time, 0.0, func() -> void:
		EventBus.paper_placed.emit())


## 拦截：清单飞回患者手中（需求 §3.2-2）。
##
## 这是「一个动作完成拦截」的一半 —— 另一半是患者离场（`PatientStage`）。
## 玩家此刻不可能把纸举在眼前（举起态占 UI 锁，点不到喇叭），
## 所以这里只处理桌面态；仍然调一次 `_hold_lock(false)` 做兜底，
## 免得将来有人给喇叭开一条「举起时也能点」的口子时锁泄漏。
func _on_step_branched(branch: StringName) -> void:
	if branch != &"intercept":
		return
	_hold_lock(false)
	_lowering = false
	_collapse_pending = false
	state = State.COLLAPSED
	var target := _desk_xf()
	target.origin = _sill_pos + Vector3(0.0, 0.04, RETURN_DEPTH)
	_fly(target, RETURN_TIME, 0.0, func() -> void:
		# 需求 §8.2：返还清单复用「落窗台」音
		EventBus.paper_placed.emit()
		visible = false)


func _on_identity_ready(_id: Variant) -> void:
	_refresh_content()


func _on_prescription_updated(_rx: Variant) -> void:
	_refresh_content()


## 纸面内容 = 身份（纸面名）+ 处方（药名与规格）。
## 数据只走两条既有契约：`RoundIdentity.to_paper()` 与 `Prescription.to_items()`
func _refresh_content() -> void:
	var paper := {}
	var ident: RoundIdentity = Director.identity
	var rx: Prescription = Director.prescription
	if ident != null:
		paper = ident.to_paper()
	elif rx != null:
		paper = {"id": rx.patient_id, "name": "", "age": 0}
	var items: Array[Dictionary] = []
	if rx != null:
		items = rx.to_items()
	_screen.set_content(paper, items)


# ------------------------------------------------------------------ 输入

## 举起时的输入消费（验收 ③：再点与 ESC 等价）。
##
## **必须在这里拦 ESC**：`InputRouter` 的 ESC 是「应急清锁」，
## 它会无条件把 UI 锁计数清零。如果让它先收到，纸还举着、锁却已经没了 ——
## 表现为「按 ESC 之后还能一边举着纸一边环顾」。
## Godot 的 `_input` 按场景树**逆序**分发（后加入的先收到），
## Main 子树晚于 Autoload 注册，所以这里先拿到事件；`set_input_as_handled()`
## 之后 InputRouter 不会再看见它。
##
## F 也在这里消费：举起时 `is_ui_locked()` 为真，InputRouter 本来就不会转发 F，
## 但显式消费掉可以避免「关掉纸的同时又叫了下一个号」这类顺序事故
func _input(event: InputEvent) -> void:
	if state != State.LIFTED:
		return
	var take := false
	if event.is_action_pressed("interact"):
		take = true
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
			take = true
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			take = true
	if not take:
		return
	get_viewport().set_input_as_handled()
	lower_and_submit()


# ------------------------------------------------------------------ 变换

func _sill_xf() -> Transform3D:
	var b := Basis.from_euler(Vector3(deg_to_rad(SILL_TILT_DEG), 0.0, 0.0))
	# 后仰时纸的下沿要落在窗台面上：中心抬高「半高 × cos(倾角)」
	var lift := PAPER_SIZE.y * 0.5 * cos(deg_to_rad(SILL_TILT_DEG))
	var p := _sill_pos + Vector3(SILL_OFFSET_X, lift, 0.0)
	return Transform3D(b, p)


func _desk_xf() -> Transform3D:
	var b := Basis.from_euler(Vector3(deg_to_rad(DESK_TILT_DEG), 0.0, 0.0))
	return Transform3D(b, _desk_pos)


## 举到眼前：位置在相机前方 0.35 m，朝向取相机朝向。
## 这样纸面法线（局部 +Z）正好指回相机 —— 验收 ④ 的夹角因此是 0°
func _lift_xf() -> Transform3D:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return global_transform
	var b := cam.global_transform.basis.orthonormalized()
	return Transform3D(b, cam.global_position - b.z * LIFT_DISTANCE)


## 命中代理跟着纸走。代理挂在 Station 下，不能靠父子关系继承变换
func _sync_hit() -> void:
	if _hit == null or not is_instance_valid(_hit):
		return
	_hit.global_transform = Transform3D(global_transform.basis, global_position)


## 纸的移动统一走这里：插值 + 可选弧线 + 代数守卫。
##
## 用 `Transform3D.interpolate_with` 而不是分别插值 position / rotation：
## 后者在 90° 旋转上会让中间帧的基向量长度掉到 0.7 左右，
## 纸会在飞行途中「缩一下」——这正是 M29 那类「看起来只是有点怪」的缺陷
func _fly(target: Transform3D, dur: float, arc: float, on_done: Callable = Callable()) -> void:
	_gen += 1
	var gen := _gen
	if _tween != null and _tween.is_valid():
		_tween.kill()
	var from := global_transform
	_tween = create_tween()
	_tween.tween_method(func(k: float) -> void:
		if gen != _gen:
			return
		var xf := from.interpolate_with(target, k)
		if arc > 0.0:
			xf.origin.y += sin(k * PI) * arc
		global_transform = xf
		_sync_hit()
	, 0.0, 1.0, maxf(dur, 0.001))
	if on_done.is_valid():
		_tween.tween_callback(func() -> void:
			if gen == _gen:
				on_done.call())


func _hold_lock(on: bool) -> void:
	if on == _lock_held:
		return
	_lock_held = on
	if on:
		InputRouter.push_ui_lock()
	else:
		InputRouter.pop_ui_lock()


# ------------------------------------------------------------------ 读接口

func state_name() -> String:
	match state:
		State.SILL: return "sill"
		State.DESK: return "desk"
		State.LIFTED: return "lifted"
		State.COLLAPSED: return "collapsed"
	return "?"


func is_lifted() -> bool:
	return state == State.LIFTED


func is_visible_paper() -> bool:
	return visible


func screen() -> RxPaperScreen:
	return _screen


func hit() -> Node3D:
	return _hit


func sill_position() -> Vector3:
	return _sill_xf().origin


func desk_position() -> Vector3:
	return _desk_pos


## 纸面法线（世界）。举起时应当指向相机
func normal() -> Vector3:
	return global_transform.basis.z.normalized()


func is_lock_held() -> bool:
	return _lock_held
