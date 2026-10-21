extends Node3D
## M16 验收场景：步骤指引
##
## 与 dev_m10 同一个思路 —— 这个场景就是正式流程本身（main.tscn），
## 指引指的是真实的叫号面板、真实的药盒、真实的交付区，没有占位物。
##
## 操作：
##   1–8  直接落到某一步（1 = 待机 … 8 = 交付），看该步的指引
##   A/D  左右转 20°（用来把目标转出画面，看边缘箭头）
##   F    对准 + 执行
##   R    复位
##   P    截图
##   G    自动巡游：8 步逐个进入并截图（仅验收场景，正式演示不用）
##
## 命令行：
##   --shot  自动截 6 张（待机标记 / 已对准 / 目标在画面外 / 取药 / 交付双标记 / 复盘无指引）

const SHOT_DIR := "res://dev/shots"

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _it: Node = $Main/Interactor
@onready var _station: Node = $Main/Station
@onready var _stage: Node = $Main/PatientStage
@onready var _hud: Node = $Main/HUD
@onready var _guide: Node = $Main/StepGuide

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
	var k := event as InputEventKey
	match k.keycode:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8:
			var step: int = k.keycode - KEY_1
			Director.jump_to(step, "dev_m16")
		KEY_A:
			_turn(-20.0)
		KEY_D:
			_turn(20.0)
		KEY_F:
			_it.call("refresh")
			_it.call("reset_guard")
			InputRouter.call("_input", _key(KEY_F))
		KEY_R:
			Director.reset()
		KEY_G:
			if not _busy:
				_shot_all()
		KEY_P:
			await _capture_one("manual")


func _turn(delta_deg: float) -> void:
	var st: Dictionary = _rig.call("get_view_state")
	_rig.call("set_view_deg", float(st.get("yaw_deg", 0.0)) + delta_deg,
		float(st.get("pitch_deg", 0.0)))


func _key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	# 与 setup_project_baseline.gd 一致：必须显式 -1，否则匹配不上
	e.device = -1
	e.pressed = true
	return e


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	panel.position = Vector2(20, 92)
	panel.size = Vector2(460, 214)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(440, 196)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	var st: Dictionary = _guide.call("state")
	var tgt: Object = _guide.call("primary_target")
	_dbg.text = "M16 步骤指引自检\n\n" \
		+ "步骤：%s\n" % Director.step_name() \
		+ "目标：%s\n" % (String(tgt.name) if tgt != null else "（无）") \
		+ "指引：%s · %s\n" % ["显示" if bool(st.get("active", false)) else "已收起",
			"画面内（3D 标记）" if int(st.get("side", 0)) == 0 else "画面外（边缘箭头）"] \
		+ "文案：%s\n" % String(st.get("text", "")) \
		+ "标记：主 %s / 次 %s\n\n" % [
			"可见" if bool(st.get("marker_visible", false)) else "隐藏",
			"可见" if bool(st.get("secondary_visible", false)) else "隐藏"] \
		+ "1–8 切步骤   A/D 转向   F 执行   R 复位   P 截图   G 自动巡游"


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	_busy = true
	await _warmup(10)

	# 1 待机：3D 标记压在叫号面板上方
	Director.jump_to(Director.Step.IDLE, "shot")
	_rig.call("set_view_deg", 0.0, -6.0)
	await _warmup(12)
	await _capture_one("guide_idle")

	# 2 已对准：指引退场，只剩「按 F · 叫号」
	var call_panel: Node3D = _station.get_node_or_null("CallPanelHit") as Node3D
	if call_panel != null:
		await _aim(call_panel.global_position)
		await _warmup(12)
		await _capture_one("guide_aimed")

	# 3 目标在画面外：转身看药柜，边缘箭头出现
	Director.jump_to(Director.Step.SCAN_RX, "shot")
	_rig.call("set_view_deg", 180.0, -4.0)
	await _warmup(12)
	await _capture_one("guide_edge")

	# 4 取药步：标记指向下一盒未取的药
	Director.jump_to(Director.Step.PICK_DRUGS, "shot")
	_rig.call("set_view_deg", 180.0, -4.0)
	await _warmup(14)
	await _capture_one("guide_pick")

	# 5 交付步：主标记指交付区，次标记指处方单（告知用药）
	Director.jump_to(Director.Step.DELIVER, "shot")
	_rig.call("set_view_deg", 0.0, -14.0)
	await _warmup(14)
	await _capture_one("guide_deliver")

	# 6 复盘阶段：无指引。走真实交付路径，把循环间隔压短以便尽快开页
	Director.loop_delay = 0.2
	var delivery: Node3D = _station.get_node_or_null("DeliveryHit") as Node3D
	if delivery != null:
		await _aim(delivery.global_position)
		await _warmup(4)
		_it.call("reset_guard")
		InputRouter.call("_input", _key(KEY_F))
	await _wait_review(4.0)
	await _warmup(10)
	await _capture_one("guide_review")

	_busy = false


func _aim(pos: Vector3) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
	await get_tree().physics_frame
	_it.call("refresh")


func _wait_review(max_sec: float) -> void:
	var t := 0.0
	while not Director.is_review_open() and t < max_sec:
		await get_tree().process_frame
		t += get_process_delta_time()


func _warmup(frames: int = 8) -> void:
	for f in frames:
		await get_tree().process_frame


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m16_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M16] 截图 %s err=%d" % [path, err])
