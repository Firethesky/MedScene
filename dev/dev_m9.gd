extends Node3D
## M9 验收场景：患者演出与循环
##
## 用 main.tscn 的完整场景（真相机、真 HUD、真 PatientStage），只负责「摆姿势给人看」：
## 变体、滑入滑出、边缘引导各来一遍，并截图留档。
##
## 操作：
##   1 / 2 / 3  让对应变体直接入场（不走流程，调试入口）
##   4          当前患者离场
##   F          推进流程一步（走到「患者就位」看真实入场）
##   A / D      相机转向药柜 / 转回窗口（看边缘引导提示）
##   R          复位
##   P          截图
##
## 命令行：
##   --shot  依次截 5 张到 dev/shots/

const SHOT_DIR := "res://dev/shots"
const WARMUP_FRAMES := 8

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _stage: Node = $Main/PatientStage

var _dbg: Label
var _tick := 0


func _ready() -> void:
	_dbg = _make_debug_hud()
	EventBus.round_reset.connect(func() -> void: _tick = 0)
	if "--shot" in OS.get_cmdline_user_args():
		await _capture_all()
		get_tree().quit()


func _process(_delta: float) -> void:
	_update_dbg()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match (event as InputEventKey).keycode:
		KEY_1:
			_spawn_variant(0)
		KEY_2:
			_spawn_variant(1)
		KEY_3:
			_spawn_variant(2)
		KEY_4:
			_stage.call("debug_leave")
		KEY_F:
			_advance_one()
		KEY_A:
			_rig.call("set_view_deg", 180.0, 0.0)
		KEY_D:
			_rig.call("set_view_deg", 0.0, 0.0)
		KEY_R:
			Director.reset()
			_rig.call("set_view_deg", 0.0, 0.0)
		KEY_P:
			await _capture_one("manual")


# ------------------------------------------------------------------ 演示动作

func _spawn_variant(v: int) -> void:
	# 先清场，再让下一位入场：验收里「连续 3 轮不叠加」就是这条路径的加强版
	Director.reset()
	_stage.call("debug_spawn", v)


func _advance_one() -> void:
	if Director.current_step == Director.Step.PICK_DRUGS:
		# 取药步的接受动作是 pick_done，需要清单先勾满；这里模拟 M10 的取药
		if _tick < 3:
			EventBus.checklist_toggled.emit(_tick, true)
			_tick += 1
		return
	var acts: Array = Director.allowed_actions()
	if acts.is_empty():
		return
	Director.request(acts[0])


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	panel.position = Vector2(20, 92)
	panel.size = Vector2(430, 190)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(410, 172)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	var actor: Node = _stage.call("get_current_actor")
	var v := "-"
	if actor != null:
		v = str(int(actor.get("variant")) + 1)
	var view: Dictionary = _rig.call("get_view_state")
	_dbg.text = "M9 患者自检\n\n" \
		+ "步骤：%s\n" % Director.step_name() \
		+ "患者：%s（变体 %s）\n" % [_patient_state(), v] \
		+ "实例数：%d\n" % int(_stage.call("actor_count")) \
		+ "朝向：%s\n\n" % ("药柜" if absf(float(view["yaw_deg"])) > 90.0 else "窗口") \
		+ "1/2/3 变体入场   4 离场   F 推进\n" \
		+ "A 转向药柜   D 转回窗口   R 复位   P 截图"


func _patient_state() -> String:
	if bool(_stage.call("is_leaving")):
		return "离场中"
	if bool(_stage.call("is_arrived")):
		return "已到位"
	if _stage.call("get_current_actor") != null:
		return "滑入中"
	return "无"


# ---------------------------------------------------------------------- 截图

func _capture_all() -> void:
	await _warmup()
	for v in 3:
		_stage.call("debug_spawn", v)
		await _wait_arrived()
		await _warmup()
		await _capture_one("variant_%d" % (v + 1))
		_stage.call("debug_leave")
		# 等离场动画真的走完再生成下一位：滑出要 1.2 s，
		# 用固定帧数等会撞上「上一位还没走」的生成守卫，截出一张空场景
		await _wait_gone()

	# 引导：患者在场，相机转到药柜
	_stage.call("debug_spawn", 0)
	await _wait_arrived()
	_rig.call("set_view_deg", 180.0, 0.0)
	await _warmup()
	await _capture_one("guidance")

	_rig.call("set_view_deg", 0.0, 0.0)
	_stage.call("debug_leave")
	await _warmup()
	await _capture_one("leaving")


func _wait_arrived(max_frames: int = 600) -> void:
	var n := 0
	while not bool(_stage.call("is_arrived")) and n < max_frames:
		await get_tree().process_frame
		n += 1


func _wait_gone(max_frames: int = 600) -> void:
	var n := 0
	while int(_stage.call("actor_count")) > 0 and n < max_frames:
		await get_tree().process_frame
		n += 1


func _warmup() -> void:
	for f in WARMUP_FRAMES:
		await get_tree().process_frame


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m9_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M9] 截图 %s err=%d" % [path, err])
