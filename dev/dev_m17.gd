extends Node3D
## M17 验收场景：患者身份可见
##
## 与 dev_m10 / dev_m16 同一个思路 —— 场景就是正式流程本身（main.tscn）。
##
## 操作：
##   1–8  直接落到某一步（1 = 待机 … 8 = 交付）
##   C    把视线转到叫号面板（-55° / -20°，坐姿俯看）
##   F    对准 + 执行
##   R    复位
##   P    截图
##
## 命令行：
##   --shot  自动截 4 张（等待患者 / 身份显示 / 交付时仍可见 / 近距离）

const SHOT_DIR := "res://dev/shots"
## 坐姿看向叫号面板：yaw +55.5°、pitch -19.6°（由相机与锚点算出，写死只为快捷键方便）
const PANEL_YAW := 55.5
const PANEL_PITCH := -19.6

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _it: Node = $Main/Interactor
@onready var _panel: Node = $Main/Equipment/CallPanelDisplay
@onready var _vp: Node = $Main/Equipment/CallPanelDisplay/Viewport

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
			Director.jump_to(k.keycode - KEY_1, "dev_m17")
		KEY_C:
			_rig.call("set_view_deg", PANEL_YAW, PANEL_PITCH)
		KEY_F:
			_it.call("refresh")
			_it.call("reset_guard")
			InputRouter.call("_input", _key(KEY_F))
		KEY_R:
			Director.reset()
		KEY_P:
			await _capture_one("manual")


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
	panel.size = Vector2(460, 186)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(440, 168)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	_dbg.text = "M17 身份可见自检\n\n" \
		+ "步骤：%s\n" % Director.step_name() \
		+ "面板状态：%s\n" % String(_vp.call("state_id")) \
		+ "姓名：%s\n" % String(_vp.call("name_text")) \
		+ "副行：%s\n" % String(_vp.call("meta_text")) \
		+ "提示：%s\n" % String(_vp.call("hint_text")) \
		+ "高亮次数：%d\n\n" % int(_panel.call("flash_count")) \
		+ "1–8 切步骤   C 看面板   F 执行   R 复位   P 截图"


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	# 1 待机：面板显示「等待患者」
	Director.jump_to(Director.Step.IDLE, "shot")
	_rig.call("set_view_deg", PANEL_YAW, PANEL_PITCH)
	await _warmup(14)
	await _capture_one("identity_waiting")

	# 2 患者到位：姓名 / 年龄 / 处方号 + 「请核对姓名」
	Director.jump_to(Director.Step.PATIENT_ARRIVE, "shot")
	await _warmup(14)
	await _capture_one("identity_shown")

	# 3 交付步：身份仍然可见（不是「只在某一步显示」）
	Director.jump_to(Director.Step.DELIVER, "shot")
	await _warmup(10)
	await _capture_one("identity_at_deliver")

	# 4 近距离：把相机临时挪到面板前 0.45 m，检查字号与倾角是否真的可读。
	# 正式演示不能走动（需求 §9-1），这里只为了截图判断「1 m 外看不看得清」。
	var disp: Node3D = _panel as Node3D
	var normal: Vector3 = disp.global_transform.basis.z.normalized()
	_rig.global_position = disp.global_position + normal * 0.45 + Vector3(0.0, 0.10, 0.0)
	_aim_at(disp.global_position)
	await _warmup(10)
	await _capture_one("identity_closeup")
	_rig.global_position = Vector3(0.0, 1.20, 0.25)
	_rig.call("set_view_deg", PANEL_YAW, PANEL_PITCH)


## 对准某个世界坐标（不依赖写死的角度）
func _aim_at(pos: Vector3) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


func _warmup(frames: int = 8) -> void:
	for f in frames:
		await get_tree().process_frame


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m17_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M17] 截图 %s err=%d" % [path, err])
