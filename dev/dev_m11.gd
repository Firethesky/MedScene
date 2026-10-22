extends Node3D
## M11 验收场景：视觉打磨与节奏
##
## M11 没有独立的表现层 —— 它改的就是正式场景（main.tscn）里的几何、材质、
## 后处理与时长。所以这个场景不搭替身，只提供「看」和「量」的工具：
##
##   V        开关景深（对比患者面部处理前后）
##   1 / 2 / 3 直接放一位指定变体的患者
##   A / D    左右转 45°
##   G        自动演示一轮（含三段扩散环）
##   R        复位
##   P        截图
##
## 命令行：
##   --shot   依次截 6 张到 dev/shots/

const SHOT_DIR := "res://dev/shots"

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _it: Node = $Main/Interactor
@onready var _station: Node = $Main/Station
@onready var _stage: Node = $Main/PatientStage
@onready var _hud: Node = $Main/HUD

var _dbg: Label
var _busy := false
var _dof_on := true
var _yaw := 0.0
var _pitch := 0.0


func _ready() -> void:
	_dbg = _make_debug_hud()
	if "--shot" in OS.get_cmdline_user_args():
		await _shot_all()
		get_tree().quit()


func _process(_delta: float) -> void:
	_update_dbg()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match (event as InputEventKey).keycode:
		KEY_G:
			if not _busy:
				_auto_round()
		KEY_R:
			Director.reset()
		KEY_P:
			await _capture_one("manual")
		KEY_V:
			_toggle_dof()
		KEY_1, KEY_2, KEY_3:
			var v: int = (event as InputEventKey).keycode - KEY_1
			Director.reset()
			_stage.call("debug_spawn", v)
		KEY_A:
			_turn(-45.0)
		KEY_D:
			_turn(45.0)


func _turn(deg: float) -> void:
	_yaw = wrapf(_yaw + deg, -180.0, 180.0)
	_rig.call("set_view_deg", _yaw, _pitch)


## 景深开关：T11.1 的验收动作就是「把 DOF 关掉看一眼」。
## 关掉之后患者的头部仍然没有五官 —— 那才是「不建面部」这条设计成立的地方，
## DOF 只是第二道保险，不是唯一手段。
func _toggle_dof() -> void:
	var cam: Camera3D = _rig.call("get_camera")
	if cam == null or cam.attributes == null:
		return
	_dof_on = not _dof_on
	cam.attributes.dof_blur_far_enabled = _dof_on
	print("[M11] 景深 %s" % ("开" if _dof_on else "关"))


# ---------------------------------------------------------------- 自动演示

func _auto_round() -> void:
	_busy = true
	await _act("CallPanelHit")
	await _wait_step(2)
	await _press_paper()   # 取清单
	await _press_paper()   # 举起清单（不推进）
	await _press_paper()   # 放下清单 → 取药
	await _act("ScannerHit")
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b):
			await _aim_and_press((b as Node3D).global_position)
	await _act("ScanAreaHit")
	await _act("ScannerHit")
	await _act("DeliveryHit")
	_busy = false


## 纸质清单的按键（M24）：取清单 → 举起 → 放下，三个子态各按一次。
## 必须走 `Input.parse_input_event`（真实视口分发）：
## 举起态下纸在自己的 `_input()` 里消费 F，直接调 InputRouter 绕过了那一步
func _press_paper() -> void:
	var n: Node3D = _station.get_node_or_null("RxPaperHit") as Node3D
	if n == null:
		return
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = n.global_position - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
	await get_tree().physics_frame
	for i in 10:
		await get_tree().process_frame
	_it.call("refresh")
	_it.call("reset_guard")
	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	e.device = -1
	e.pressed = true
	Input.parse_input_event(e)
	await get_tree().physics_frame
	await get_tree().process_frame


func _act(n: String) -> void:
	var node: Node3D = _station.get_node_or_null(n) as Node3D
	if node == null:
		return
	await _aim_and_press(node.global_position)


func _aim_and_press(pos: Vector3) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_yaw = rad_to_deg(atan2(-d.x, -d.z))
	_pitch = rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length()))
	_rig.call("set_view_deg", _yaw, _pitch)
	await get_tree().physics_frame
	_it.call("refresh")
	_it.call("reset_guard")

	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	e.device = -1
	e.pressed = true
	InputRouter.call("_input", e)
	await get_tree().physics_frame


func _wait_step(target: int, max_frames: int = 900) -> void:
	var n := 0
	while int(Director.current_step) != target and n < max_frames:
		await get_tree().process_frame
		n += 1


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	panel.position = Vector2(20, 92)
	panel.size = Vector2(470, 210)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(450, 192)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	var cam: Camera3D = _rig.call("get_camera")
	var dof: float = 0.0
	if cam != null and cam.attributes != null:
		dof = cam.attributes.dof_blur_far_distance if cam.attributes.dof_blur_far_enabled else 0.0
	_dbg.text = "M11 视觉打磨与节奏自检\n\n" \
		+ "步骤：%s\n" % Director.step_name() \
		+ "患者：%s   景深：%s\n" % [
			"在场" if _stage.call("get_current_actor") != null else "无",
			"开 (%.2f m)" % dof if dof > 0.0 else "关"] \
		+ "扩散环：%d 个存活\n" % int(_station.call("pulse_count")) \
		+ "自动动画合计：%.2f s / 轮\n" % _auto_animation_total() \
		+ "\nV 景深  1/2/3 变体  A/D 转向  G 演示  R 复位  P 截图"


## 一轮里「不需要玩家操作、自己会动」的时间合计。
## 这是节奏校准唯一可机器验证的量 —— 真正的 4.5–5.5 min 靠讲解停留撑起来，
## 停留表在 docs/POLISH.md §4，不写进代码：写进去就变成了自动推进。
func _auto_animation_total() -> float:
	var pick := float(_station.get("pick_time"))
	return float(_stage.get("slide_in_time")) + pick * 3.0 \
		+ float(_station.get("place_time")) + float(_station.get("deliver_time")) \
		+ float(Director.loop_delay)


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	await _warmup()
	await _capture_one("idle")

	# 患者：默认视角，景深开。
	# 必须等滑入结束再截 —— 固定等 30 帧会截到半路（患者还在窗口右侧），
	# 看起来像「站位偏了」，实际是动画没走完。
	_stage.call("debug_spawn", 0)
	for i in 400:
		if bool(_stage.call("is_arrived")):
			break
		await get_tree().process_frame
	await _warmup(4)
	await _capture_one("patient")

	# 患者：关掉景深，验证「不建面部」本身也成立
	_toggle_dof()
	await _warmup()
	await _capture_one("patient_nodof")
	_toggle_dof()

	# 药柜：9 扇门的差异
	_rig.call("set_view_deg", 180.0, -4.0)
	await _warmup()
	await _capture_one("cabinet")

	# 台面：道具密度
	_rig.call("set_view_deg", -12.0, -26.0)
	await _warmup()
	await _capture_one("desk")

	# 反馈：取药扩散环（走真实链路）
	Director.reset()
	await _act("CallPanelHit")
	await _wait_step(2)
	await _press_paper()   # 取清单
	await _press_paper()   # 举起清单（不推进）
	await _press_paper()   # 放下清单 → 取药
	await _act("ScannerHit")
	var boxes: Array = _station.call("drug_boxes")
	if boxes.size() > 0:
		await _aim_and_press((boxes[0] as Node3D).global_position)
		_rig.call("set_view_deg", 180.0, -4.0)
		await _warmup(3)
		await _capture_one("pick_pulse")

	# 反馈：落位扩散环
	for i in range(1, boxes.size()):
		await _aim_and_press((boxes[i] as Node3D).global_position)
	await _act("ScanAreaHit")
	# 扫描区在 x=0.85，正前方看会贴到画面右边缘；转 -40° 让它进画面
	_rig.call("set_view_deg", -40.0, -22.0)
	await _warmup(26)
	await _capture_one("place_pulse")


func _warmup(frames: int = 8) -> void:
	for f in frames:
		await get_tree().process_frame


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m11_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M11] 截图 %s err=%d" % [path, err])
