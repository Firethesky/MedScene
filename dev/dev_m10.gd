extends Node3D
## M10 验收场景：业务动作
##
## 这个场景就是正式流程本身（main.tscn）—— M10 没有占位逻辑，
## 全部是真实的设备、真实的药盒、真实的飞行。所以它既是验收场景，也是演示本体。
##
## 操作：
##   F  对准 + 执行（与正式演示同一条路径：InputRouter → Interactor → Interactable → Director）
##   G  自动演示：按 8 步顺序自己对准、自己按 F（**仅验收场景**，正式演示不用）
##   R  复位
##   P  截图
##
## 命令行：
##   --shot  自动走一轮并截 6 张

const SHOT_DIR := "res://dev/shots"

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _it: Node = $Main/Interactor
@onready var _station: Node = $Main/Station
@onready var _stage: Node = $Main/PatientStage
@onready var _hud: Node = $Main/HUD

var _dbg: Label
var _busy := false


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


## 对准 + 按 F。走的是正式输入链路，不是直接调 Director。
func _aim_and_press(pos: Vector3) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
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


func _wait_step(target: int, max_frames: int = 600) -> void:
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
	panel.size = Vector2(440, 196)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(420, 178)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	var cl: Node = _hud.call("get_checklist")
	_dbg.text = "M10 业务动作自检\n\n" \
		+ "步骤：%s\n" % Director.step_name() \
		+ "清单：%d / %d%s\n" % [int(cl.call("checked_count")), int(cl.call("item_count")),
			"（展开）" if bool(cl.get("visible")) else ""] \
		+ "药盒：在柜 %d / 共 %d\n" % [_in_cabinet(), int((_station.call("drug_boxes") as Array).size())] \
		+ "患者：%s\n\n" % ("在场" if _stage.call("get_current_actor") != null else "无") \
		+ "F 执行   G 自动演示   R 复位   P 截图"


func _in_cabinet() -> int:
	var n := 0
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b) and not bool(b.call("is_taken")):
			n += 1
	return n


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	await _warmup()
	await _capture_one("idle")

	# 转身看药柜：三个药盒与药名
	_rig.call("set_view_deg", 180.0, -4.0)
	await _warmup()
	await _capture_one("cabinet")

	# 叫号 → 患者 → 接单 → 扫描 → 取一盒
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
	await _warmup()
	await _capture_one("picking")

	# 取完剩下两盒 → 正对工作台看暂存区
	for i in range(1, boxes.size()):
		await _aim_and_press((boxes[i] as Node3D).global_position)
	_rig.call("set_view_deg", 0.0, -18.0)
	await _warmup()
	await _capture_one("staging")

	await _act("ScanAreaHit")
	# 等归位动画走完（0.32 s）再截，否则截到的是半路
	await _warmup(40)
	await _capture_one("placed")

	await _act("ScannerHit")
	await _act("DeliveryHit")
	await _warmup(20)
	await _capture_one("delivered")


func _warmup(frames: int = 8) -> void:
	for f in frames:
		await get_tree().process_frame


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m10_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M10] 截图 %s err=%d" % [path, err])
