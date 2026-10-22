extends Node3D
## M28 演练场景：显示器 8 态与警示牌
##
## 场景就是正式流程本身（main.tscn）。8 个状态用 `jump_to` 直接切换 ——
## 这一轮要检查的是「每一步屏幕上是什么」，不是流程本身能不能走通（那是 M22）。
##
## 操作：
##   1–8  跳到对应步骤，看屏幕内容
##   9    把视线转向右侧墙的警示牌
##   0    正对显示器（量面片贴合）
##   R    复位    P    截图
##
## 命令行：
##   godot --path . res://dev/dev_m28.tscn -- --shot
##     依次拍 8 个状态 + 一张「面片贴合」特写 + 一张警示牌，然后退出
##
## 判据（DESIGN_V3 §2-M28）：8 态文案与需求 §7.1 一致、面片与外壳平行无缝隙、
## 屏幕法线指向视点、警示牌纯装饰。

const SHOT_DIR := "res://dev/shots"

@onready var _rig: Node = $Main/CameraRig

var _director: Node
var _mon: Node3D
var _shot_mode := false


func _ready() -> void:
	_director = get_node_or_null("/root/Director")
	await get_tree().process_frame
	_mon = $Main/Equipment/MonitorDisplay as Node3D
	if "--shot" in OS.get_cmdline_user_args():
		_shot_mode = true
		await _shot_all()
		get_tree().quit()
		return
	print("""
[M28] 显示器 8 态演练
  1–8 跳步骤 · 9 看警示牌 · 0 正对显示器 · R 复位 · P 截图
""")
	_face_monitor()


func _unhandled_input(event: InputEvent) -> void:
	if _shot_mode or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8:
			var step := int(k.keycode) - int(KEY_1)
			_director.call("jump_to", step, "dev_m28")
			_face_monitor()
			_report()
		KEY_9:
			_face_sign()
		KEY_0:
			_face_monitor()
		KEY_R:
			_director.call("reset")
			_face_monitor()
			_report()
		KEY_P:
			await _capture("manual")
		_:
			pass


# ------------------------------------------------------------------ 截图

func _shot_all() -> void:
	print("\n[M28] 逐态截图")
	for step in 8:
		_director.call("jump_to", step, "shot")
		_face_monitor()
		await _warmup(8)
		await _capture("state_%d_%s" % [step + 1, _mon.get_node("Viewport").call("state_id")])
		_report()
	# 面片贴合特写：稍微偏一点角度才看得出「面片是否浮在外壳外面」
	_director.call("jump_to", 3, "shot")
	_face_monitor(12.0, 6.0)
	await _warmup(8)
	await _capture("face_angle")
	_face_sign()
	await _warmup(8)
	await _capture("sign_right_wall")


func _capture(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m28_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M28] 截图 %s → %s" % [tag, "ok" if err == OK else str(err)])


func _report() -> void:
	var vp: Node = _mon.get_node("Viewport")
	print("[M28] step=%s 态=%s 标题=%s 患者=%s 页脚=%s 正文=%s" % [
		String(_director.call("step_name")), vp.call("state_id"),
		vp.call("title_text"), vp.call("patient_text"), vp.call("status_text"),
		str(vp.call("body_rows"))])


# ------------------------------------------------------------------ 视线

## 正对显示器（可选偏移，用来观察面片是否浮起）
func _face_monitor(dyaw: float = 0.0, dpitch: float = 0.0) -> void:
	_aim(_mon.global_position, dyaw, dpitch)


func _face_sign() -> void:
	var signs: Node = $Main/Signs
	var n: Node3D = signs.call("sign_node", "safety_notice") as Node3D
	_aim(n.global_position if n != null else Vector3(2.942, 1.52, -0.60), 0.0, 0.0)


func _aim(target: Vector3, dyaw: float, dpitch: float) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = target - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)) + dyaw,
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())) + dpitch)


# ------------------------------------------------------------------ 工具

func _warmup(frames: int = 10) -> void:
	for i in frames:
		await get_tree().process_frame
