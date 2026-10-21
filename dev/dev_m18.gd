extends Node3D
## M18 验收场景：形似药与静态标识
##
## 场景就是正式流程本身（main.tscn），没有替身。
##
## 操作：
##   1–8  直接落到某一步
##   C    看药柜精细格位（目标药 + 形似药并排）
##   V    看左墙宣教栏
##   H    看高警示标识
##   P    截图
##
## 命令行：
##   --shot  自动截 4 张（并排 / 高警示 / 宣教栏 / 对准形似药无提示）

const SHOT_DIR := "res://dev/shots"

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _it: Node = $Main/Interactor
@onready var _station: Node = $Main/Station
@onready var _signs: Node = $Main/Signs
@onready var _hud: Node = $Main/HUD

var _dbg: Label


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
			Director.jump_to(k.keycode - KEY_1, "dev_m18")
		KEY_C:
			_aim_at(_anchor("CabinetSlot_2"))
		KEY_V:
			_aim_at((_signs.call("sign_node", "education") as Node3D).global_position)
		KEY_H:
			_aim_at((_signs.call("sign_node", "high_alert") as Node3D).global_position)
		KEY_P:
			await _capture_one("manual")


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	panel.position = Vector2(20, 92)
	panel.size = Vector2(470, 200)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(450, 182)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	var decoys: Array = _station.call("decoys")
	var lines := ""
	for i in mini(decoys.size(), 3):
		var d: Node = decoys[i]
		lines += "  %s\n" % String(d.call("label_text")).replace("\n", " / ")
	_dbg.text = "M18 形似药与标识自检\n\n" \
		+ "步骤：%s\n" % Director.step_name() \
		+ "药盒：%d   形似药：%d\n" % [
			(_station.call("drug_boxes") as Array).size(), decoys.size()] \
		+ lines \
		+ "标识：%s\n" % str(_signs.call("sign_ids")) \
		+ "最小字高：%.3f m\n\n" % float(_signs.call("min_glyph_height")) \
		+ "1–8 切步骤   C 药柜   H 高警示   V 宣教栏   P 截图"


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	Director.jump_to(Director.Step.PICK_DRUGS, "shot")
	await _warmup(10)

	# 1 目标药与形似药并排（精细格位）
	_aim_at(_anchor("CabinetSlot_2"))
	await _warmup(12)
	await _capture_one("decoy_pairs")

	# 2 对准形似药：屏幕上不该出现「按 F · xxx」
	var decoy: Node3D = _station.call("decoy_for", 1) as Node3D
	if decoy != null:
		_aim_at(decoy.global_position)
		_it.call("refresh")
		await _warmup(12)
		await _capture_one("decoy_aim")

	# 3 高警示标识
	var ha: Node3D = _signs.call("sign_node", "high_alert") as Node3D
	if ha != null:
		_aim_at(ha.global_position)
		await _warmup(12)
		await _capture_one("sign_high_alert")

	# 4 左墙宣教栏
	var ed: Node3D = _signs.call("sign_node", "education") as Node3D
	if ed != null:
		_aim_at(ed.global_position)
		await _warmup(12)
		await _capture_one("sign_education")

	# 5 近距离：格位前的两盒药。正式演示不走动（需求 §9-1），
	# 这张只用来判断「1.5 m 外那两行字到底看不看得清」
	_rig.global_position = _anchor("CabinetSlot_2") + Vector3(0.0, -0.15, -0.55)
	_aim_at(_anchor("CabinetSlot_2") + Vector3(0.0, 0.02, 0.0))
	await _warmup(12)
	await _capture_one("decoy_closeup")

	# 6 近距离：宣教栏
	if ed != null:
		_rig.global_position = ed.global_position + Vector3(1.25, -0.05, 0.0)
		_aim_at(ed.global_position)
		await _warmup(12)
		await _capture_one("sign_education_closeup")
	_rig.global_position = Vector3(0.0, 1.20, 0.25)


func _aim_at(pos: Vector3) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


func _warmup(frames: int = 8) -> void:
	for f in frames:
		await get_tree().process_frame


func _anchor(n: String) -> Vector3:
	var m: Node3D = _main.get_node_or_null("Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m18_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M18] 截图 %s err=%d" % [path, err])
