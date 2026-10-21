class_name Interactor
extends Node3D
## 屏幕中心射线交互（M5 · T5.2 / T5.3 / T5.5）
##
## 职责只有三件：
##   1. 每物理帧从相机中心发一条射线，找当前对准的 Interactable；
##   2. 目标变化时切换高亮、广播 prompt_show / prompt_hide；
##   3. 收到 interact_requested（由 InputRouter 分发 F 键）时执行目标，不可用则出 toast。
##
## 它不判断业务：能不能交互问 Interactable，该不该推进问 Director。
## 这样 M10 只需往回调里填动作，不用回来改这个文件。
##
## 为什么射线查「第 3 层」而不是全部几何：
##   Interactable 的代理碰撞体比模型大一圈，如果射线也查普通几何，
##   台面边缘、玻璃、柜门会先挡住射线，出现「明明对准了却打不中」。
##   限定层之后，命中集合里只可能有交互物，代理体的大小才有意义。

## 交互距离上限。药柜 1.30 m、窗口 1.70 m、扫描仪 1.16 m 都在此之内；
## 3.0 m 是给 M10 的药品飞行与远景留的余量，不是精度上限。
@export var max_distance: float = 3.0
## 交互层掩码，与 Interactable.LAYER_MASK 一致
@export var interact_mask: int = Interactable.LAYER_MASK
## 防重入窗口（秒）。演示时人会紧张，连按 F 是常态 ——
## 没有这个守卫，一步会被触发两次。M10 按 DESIGN 的 T10.8 定为 0.3 s：
## 比 M5 的 0.15 s 更保守，代价是连点药盒时每次要间隔 0.3 s（取药动画本来就要 0.45 s）。
@export var reentry_guard: float = 0.3

# ---------------------------------------------------------------- 准星吸附（M15）
#
# 解决的是「2 m 外 3 cm 的物件对不准」：中心射线没打中时，从屏幕中心向外
# 采一圈辅助射线，命中最近的那个可用目标。
#
# 只吸附 `is_available()` 的目标。吸附一个「按 F 只弹 toast」的东西，
# 等于把玩家往错误的方向拽 —— 比不吸附更糟。

## 总开关。关掉后行为退回 M5 的中心射线，验收脚本用它做对照
@export var snap_enabled: bool = true
## 采样方向数（8 = 每 45° 一条）
@export var snap_dirs: int = 8
## 采样环半径（度），由内向外。第一环命中就不再跑外环
@export var snap_ring_deg: Array[float] = [1.2, 2.4]
## 滞回系数：已吸附目标要偏离 > 环半径 × 该系数才释放。
## 1.4 是手调出来的：小于 1.2 会在两个相邻物件之间来回跳，大于 1.6 会「粘住」甩不掉
@export var snap_release_factor: float = 1.4

var _camera: Camera3D
var _target: Interactable
var _last_exec_ms: int = -100000
## 上一次广播出去的提示文案。用来判断「目标没变但文案变了」
var _last_prompt: String = ""
## 当前目标是不是靠吸附拿到的（中心射线没命中）。验收与调试用
var _snapped: bool = false
## 上一次探测打出的辅助射线数。用来断言「中心命中时不跑环采样」
var _snap_rays: int = 0


func _ready() -> void:
	# 与 UI 同频：即使树被暂停也要能响应（M8 的循环复位期间不暂停，留作保险）
	process_mode = Node.PROCESS_MODE_ALWAYS
	_camera = _resolve_camera()
	EventBus.interact_requested.connect(_on_interact_requested)


func _physics_process(_delta: float) -> void:
	var t: Interactable = _probe()
	# 目标没变，但它的提示文案可能变了（M10 的 StepProxy 按步骤换文案）：
	# 只比较「上一次广播出去的字符串」，变了才重播，不会每帧刷屏。
	if t != null and is_instance_valid(t) and t == _target:
		_sync_prompt(t)
		return
	_set_target(t)


## 立刻重算一次目标，不等下一个物理帧。
## 验收脚本与「执行后目标失效」的即时刷新都走这里。
func refresh() -> void:
	var t: Interactable = _probe()
	if t == _target:
		if t != null and is_instance_valid(t):
			_sync_prompt(t, true)
		return
	_set_target(t)


## 当前对准的物件，无则 null。M6/M10 与验收脚本读取。
func get_target() -> Interactable:
	return _target


func get_target_id() -> StringName:
	return _target.id if _target != null else &""


# -------------------------------------------------------------------- 目标

func _set_target(t: Interactable) -> void:
	if t == _target:
		return
	if _target != null and is_instance_valid(_target):
		_target.set_highlight(false)
	_target = t
	if _target == null:
		_last_prompt = ""
		EventBus.prompt_hide.emit()
		return
	_target.set_highlight(true)
	_sync_prompt(_target, true)


## 文案有变化（或强制）时才广播。force 给 refresh() 用 ——
## 验收脚本调用 refresh() 之后会立刻读提示，必须同步发出去。
func _sync_prompt(t: Interactable, force: bool = false) -> void:
	var p: String = t.get_prompt()
	if force or p != _last_prompt:
		_last_prompt = p
		EventBus.prompt_show.emit(p)


func _on_interact_requested() -> void:
	# 面板打开时不响应 F（面板里用鼠标点击，两套输入不混）
	if InputRouter.is_ui_locked():
		return
	if _target == null or not is_instance_valid(_target):
		return
	var now: int = Time.get_ticks_msec()
	if now - _last_exec_ms < int(reentry_guard * 1000.0):
		return
	# 只有「真的执行了」才占用守卫窗口。
	# 若被门禁拦下也占用，玩家先按错一次再按对，正确的那次会被静默吞掉 ——
	# 演示时表现为「按了没反应」，比多弹一次 toast 严重得多。
	if _target.execute():
		_last_exec_ms = now
	# 执行后目标可能已经失效（药盒被取走），立刻刷新提示，避免提示停留在一件不存在的东西上
	refresh()


## 清空防重入窗口。验收脚本用（headless 下计时器不可靠，不能靠 sleep 绕过守卫），
## 演示现场也可作为应急复位的一部分。
func reset_guard() -> void:
	_last_exec_ms = -100000


# -------------------------------------------------------------------- 射线

## 中心射线 + 环形吸附（M15）。
##
## 判定顺序是写死的，调参时不要打乱：
##   1. 中心命中 → 直接用，不吸附（玩家已经对准了，再拽反而是干扰）
##   2. 中心未命中且已吸附 → 目标仍在释放角内就保持（滞回）
##   3. 否则跑环采样，取由内向外第一个**可用**目标
func _probe() -> Interactable:
	var cam: Camera3D = _ensure_camera()
	if cam == null:
		return null
	var vp: Viewport = cam.get_viewport()
	if vp == null:
		return null

	var center: Vector2 = vp.get_visible_rect().size * 0.5
	_snap_rays = 0

	var hit: Interactable = _cast(cam, center)
	if hit != null:
		_snapped = false
		return hit

	if not snap_enabled:
		_snapped = false
		return null

	var release := _release_deg()
	if _snapped and _target != null and is_instance_valid(_target) and _target.is_available():
		if _off_deg(cam, vp, _target) <= release:
			return _target

	var best: Interactable = _probe_ring(cam, vp)
	# 同一个目标已经被甩出释放角，就不再重新吸附它。
	# 少了这一句，滞回形同虚设：环射线仍能打到它，
	# 玩家怎么转都「粘」在上面，表现为吸附关不掉。
	if best != null and best == _target and _off_deg(cam, vp, best) > release:
		best = null
	_snapped = best != null
	return best


## 以屏幕中心为圆心，按 snap_ring_deg 由内向外、每环 snap_dirs 个方向采样。
## 只在中心射线未命中时调用 —— 场景里 < 15 个交互物，16 条射线的成本可忽略，
## 但没有必要每帧都付。
func _probe_ring(cam: Camera3D, vp: Viewport) -> Interactable:
	var center: Vector2 = vp.get_visible_rect().size * 0.5
	for ring: float in snap_ring_deg:
		var r: float = _px_for_deg(cam, vp, ring)
		if r <= 0.0:
			continue
		for i in snap_dirs:
			var ang: float = TAU * float(i) / float(snap_dirs)
			var px: Vector2 = center + Vector2(cos(ang), sin(ang)) * r
			_snap_rays += 1
			var t: Interactable = _cast(cam, px)
			if t != null and t.is_available():
				return t
	return null


func _cast(cam: Camera3D, px: Vector2) -> Interactable:
	var from: Vector3 = cam.project_ray_origin(px)
	var dir: Vector3 = cam.project_ray_normal(px)
	var space: PhysicsDirectSpaceState3D = cam.get_world_3d().direct_space_state
	if space == null:
		return null
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * max_distance, interact_mask)
	q.collide_with_areas = true
	q.collide_with_bodies = false
	q.hit_from_inside = false
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		return null
	var col: Object = hit["collider"]
	if col is Interactable:
		return col as Interactable
	return null


## 视口高度的一半对应多少像素/度。用 tan 而不是线性近似：
## fov 75° 时线性近似在边缘会差 10% 以上，环半径会随视角漂。
func _px_for_deg(cam: Camera3D, vp: Viewport, deg: float) -> float:
	var half := deg_to_rad(cam.fov * 0.5)
	if half <= 0.0:
		return 0.0
	var h2: float = vp.get_visible_rect().size.y * 0.5
	return h2 * tan(deg_to_rad(deg)) / tan(half)


## 目标当前偏离屏幕中心多少度（按像素半径反算，与吸附环同一套换算）
func _angle_to_deg(cam: Camera3D, vp: Viewport, t: Interactable) -> float:
	if cam.is_position_behind(t.global_position):
		return 180.0
	var center: Vector2 = vp.get_visible_rect().size * 0.5
	var px: float = (cam.unproject_position(t.global_position) - center).length()
	if px <= 0.001:
		return 0.0
	var half := deg_to_rad(cam.fov * 0.5)
	var h2: float = vp.get_visible_rect().size.y * 0.5
	return rad_to_deg(atan(tan(half) * px / h2))


## 目标中心偏离多少度 —— **减去它自己的角半径**，得到「差多少度才真的脱离它」。
##
## 为什么不能直接用中心夹角做滞回判据：代理体本身就有角尺寸
## （药盒 0.13 m 在 1.3 m 处约 2.9° 半角）。用中心夹角的话，
## 「已经贴住物件边缘」和「完全在空处」会被算成同一个数值，
## 释放角一旦小于代理半角，吸附窗口就空了 —— 表现为「吸附从来没生效过」。
func _off_deg(cam: Camera3D, vp: Viewport, t: Interactable) -> float:
	return maxf(0.0, _angle_to_deg(cam, vp, t) - _angular_radius_deg(cam, t))


## 代理体的角半径（度）。取碰撞形状最大半边长，不用半对角线：
## 对角线会把方盒的四个角算进去，虚高 1.7 倍，释放角跟着虚高。
func _angular_radius_deg(cam: Camera3D, t: Interactable) -> float:
	var r := 0.0
	for c in t.get_children():
		if c is CollisionShape3D:
			var s: Shape3D = (c as CollisionShape3D).shape
			if s is BoxShape3D:
				var b := (s as BoxShape3D).size
				r = maxf(r, maxf(b.x, maxf(b.y, b.z)) * 0.5)
			elif s is SphereShape3D:
				r = maxf(r, (s as SphereShape3D).radius)
	var d: float = cam.global_position.distance_to(t.global_position)
	if d <= 0.001:
		return 90.0
	return rad_to_deg(atan(r / d))


func _release_deg() -> float:
	var maxr := 0.0
	for r in snap_ring_deg:
		maxr = maxf(maxr, r)
	return maxr * snap_release_factor


## 当前目标是否靠吸附得到
func is_snapped() -> bool:
	return _snapped


## 上一次探测用了几条辅助射线（中心命中时应为 0）
func snap_probe_count() -> int:
	return _snap_rays


func _ensure_camera() -> Camera3D:
	if _camera != null and is_instance_valid(_camera):
		return _camera
	_camera = _resolve_camera()
	return _camera


func _resolve_camera() -> Camera3D:
	# 优先问父节点要（CameraRig 暴露 get_camera()），
	# 退路是视口当前相机 —— 这样 Interactor 挂在主场景下也能工作
	var p: Node = get_parent()
	if p != null and p.has_method("get_camera"):
		var c: Object = p.call("get_camera")
		if c is Camera3D:
			return c as Camera3D
	return get_viewport().get_camera_3d()
