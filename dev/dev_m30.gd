extends Node3D
## M30 演练场景：7 个 gltf 角色
##
## 用 `PatientStage.debug_spawn(i)` 直接让某个角色站到窗口前 ——
## 这一轮要看的是「人长得对不对、站得正不正、有没有动画」，
## 流程能不能走通由 M9/M22 负责。
##
## 操作：
##   1–7  切到对应角色（顺序 = patient_models.tres = 年龄带顺序）
##   R    清场    P    截图
##
## 命令行：
##   godot --path . res://dev/dev_m30.tscn -- --shot
##     7 个角色各拍一张 + 一张「动画循环 3 s 后」的对照，然后退出

const SHOT_DIR := "res://dev/shots"

@onready var _stage: Node = $Main/PatientStage
@onready var _rig: Node = $Main/CameraRig

var _shot_mode := false


func _ready() -> void:
	await get_tree().process_frame
	if "--shot" in OS.get_cmdline_user_args():
		_shot_mode = true
		await _shot_all()
		get_tree().quit()
		return
	print("""
[M30] 患者角色演练
  1–7 切角色 · R 清场 · P 截图
""")
	_face_patient()
	_spawn(0)


func _unhandled_input(event: InputEvent) -> void:
	if _shot_mode or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7:
			_spawn(int(k.keycode) - int(KEY_1))
		KEY_R:
			_stage.call("_despawn")
		KEY_P:
			await _capture("manual")
		_:
			pass


func _spawn(index: int) -> void:
	_stage.call("debug_spawn", index)
	_face_patient()
	_report()


func _report() -> void:
	var a: Node = _stage.call("get_current_actor")
	if a == null:
		print("[M30] 没有患者")
		return
	print("[M30] 角色=%s 身高=%.3f 动画=%s 可见rig=%d 位置=(%.3f, %.3f, %.3f)" % [
		a.call("get_model_id"), float(a.call("get_height")),
		str(a.call("is_anim_playing")), int(a.call("visible_rig_count")),
		(a as Node3D).global_position.x, (a as Node3D).global_position.y,
		(a as Node3D).global_position.z])


# ------------------------------------------------------------------ 截图

func _shot_all() -> void:
	print("\n[M30] 逐个角色截图")
	var n := int(PatientActor.model_count())
	for i in n:
		_stage.call("debug_spawn", i)
		_face_patient()
		# 等滑入演完（slide_in_time 1.8 s），否则拍到的是走廊里的人
		await get_tree().create_timer(2.0).timeout
		await _warmup(8)
		var a: Node = _stage.call("get_current_actor")
		var id := String(a.call("get_model_id")) if a != null else "none"
		await _capture("model_%d_%s" % [i + 1, id])
		_report()
		_stage.call("_despawn")
		await _warmup(4)
	# 动画对照：同一个人隔 3 s 再拍一张（站立呼吸，姿态应有差别）
	_stage.call("debug_spawn", 3)
	_face_patient()
	await get_tree().create_timer(2.0).timeout
	await _warmup(8)
	await _capture("anim_t0")
	await get_tree().create_timer(3.0).timeout
	await _capture("anim_t3")


func _capture(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m30_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M30] 截图 %s → %s" % [tag, "ok" if err == OK else str(err)])


# ------------------------------------------------------------------ 视线

func _face_patient() -> void:
	var target := Vector3(0.25, 1.05, -2.55)
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = target - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


func _warmup(frames: int = 10) -> void:
	for i in frames:
		await get_tree().process_frame
