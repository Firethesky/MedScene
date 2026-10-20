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

var _camera: Camera3D
var _target: Interactable
var _last_exec_ms: int = -100000
## 上一次广播出去的提示文案。用来判断「目标没变但文案变了」
var _last_prompt: String = ""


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

func _probe() -> Interactable:
	var cam: Camera3D = _camera
	if cam == null or not is_instance_valid(cam):
		cam = _resolve_camera()
		_camera = cam
	if cam == null:
		return null
	var vp: Viewport = cam.get_viewport()
	if vp == null:
		return null

	# 用 project_ray_* 而不是 -basis.z：这样即使将来给相机加一点视差或
	# 视口尺寸不是 16:9，中心射线仍然严格对准屏幕中心那个像素
	var center: Vector2 = vp.get_visible_rect().size * 0.5
	var from: Vector3 = cam.project_ray_origin(center)
	var dir: Vector3 = cam.project_ray_normal(center)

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


func _resolve_camera() -> Camera3D:
	# 优先问父节点要（CameraRig 暴露 get_camera()），
	# 退路是视口当前相机 —— 这样 Interactor 挂在主场景下也能工作
	var p: Node = get_parent()
	if p != null and p.has_method("get_camera"):
		var c: Object = p.call("get_camera")
		if c is Camera3D:
			return c as Camera3D
	return get_viewport().get_camera_3d()
