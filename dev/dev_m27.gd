extends Node3D
## M27 演练场景：扫描出库并打包的三段动画
##
## 场景就是正式流程本身（main.tscn）。三段时序用**设计值**（0.40 / 0.50 / 0.60），
## 所以这里能看清每一段在画面上是什么样子；验收脚本则把它们压到几十毫秒。
##
## 操作：
##   1  取三盒 → 扫描出库（完整三段）
##   2  只取两盒 → 扫描出库（缺药也能完成）
##   3  交付（递出纸袋）
##   R  复位     P  截图
##
## 命令行：
##   godot --path . res://dev/dev_m27.tscn -- --shot
##     依次拍「飞行 / 扫描 / 打包 / 袋口合上 / 交付」五张，然后退出
##
## 判据（DESIGN_V3 §2-M27）：一个动作走完三段、期间步骤条不动、缺药也能完成。

const SHOT_DIR := "res://dev/shots"

@onready var _station: Node = $Main/Station
@onready var _rig: Node = $Main/CameraRig

var _director: Node
var _shot_mode := false


func _ready() -> void:
	_director = get_node_or_null("/root/Director")
	await get_tree().process_frame
	if "--shot" in OS.get_cmdline_user_args():
		_shot_mode = true
		await _shot_all()
		get_tree().quit()
		return
	print("""
[M27] 扫描打包演练（已跳到取药步）
  1 取三盒并扫描 · 2 只取两盒并扫描 · 3 交付
  R 复位 · P 截图
""")
	await _to_pick()
	_face_scan()


func _unhandled_input(event: InputEvent) -> void:
	if _shot_mode or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_1:
			await _take(3)
			_director.call("request", &"checkout")
		KEY_2:
			await _take(2)
			_director.call("request", &"checkout")
		KEY_3:
			_director.call("request", &"deliver")
		KEY_R:
			_director.call("reset")
			await _to_pick()
			_face_scan()
		KEY_P:
			await _capture("manual")
		_:
			pass


# ------------------------------------------------------------------ 流程

func _to_pick() -> void:
	_director.call("reset")
	await _wait(0.05)
	_director.call("request", &"call")
	_director.call("request", &"patient_arrived")
	await _wait(0.75)
	_director.call("request", &"receive_rx")
	await _wait(0.6)
	_director.call("request", &"paper_down")
	await _wait(0.5)
	_close_checklist()


func _take(n: int) -> void:
	var boxes: Array = _station.call("drug_boxes")
	for i in mini(n, boxes.size()):
		var b: Node = boxes[i]
		if is_instance_valid(b):
			b.set("flight_time", 0.30)
			b.call("execute")
			await _wait(0.36)


## 取药步会自动展开 Tab 清单面板（调试版才有）。截图里它挡住右侧半张台面，
## 而 M27 要看的是扫描区 —— 手动关掉
func _close_checklist() -> void:
	var hud: Node = $Main/HUD
	if hud == null or not hud.has_method("get_checklist"):
		return
	var cl: Node = hud.call("get_checklist")
	if cl != null and bool(cl.get("visible")):
		cl.call("close")


func _face_scan() -> void:
	var target: Vector3 = _anchor("ScanArea") + Vector3(0.0, 0.12, 0.0)
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = target - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


# ------------------------------------------------------------------ 截图

func _shot_all() -> void:
	print("\n[M27] 逐段截图")
	await _to_pick()
	_face_scan()
	await _warmup()
	await _capture("pick_ready")

	await _take(3)
	# 用设计值跑一遍，才能看到三段各自的样子
	_station.set("place_time", 0.40)
	_station.set("scan_time", 0.50)
	_station.set("pack_time", 0.60)
	var t0 := Time.get_ticks_msec()
	_director.call("request", &"checkout")

	await _wait_until_ms(t0, 220)
	await _capture("phase_fly")
	await _wait_until_ms(t0, 680)
	await _capture("phase_scan")
	await _wait_until_ms(t0, 1180)
	await _capture("phase_pack")
	# 2.0 s：三段总长 1.6 s + 帧开销，留足余量再拍「袋口合上」
	await _wait_until_ms(t0, 2050)
	await _capture("bag_closed")
	_report()

	_director.call("request", &"deliver")
	await _wait(0.35)
	await _capture("deliver_bag")
	_report()


func _capture(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m27_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M27] 截图 %s → %s" % [tag, "ok" if err == OK else str(err)])


func _report() -> void:
	var bag: Node3D = _station.call("bag") as Node3D
	print("\n[M27] 步骤 %s · 打包中=%s · 纸袋=%s" % [
		String(_director.call("step_name")),
		str(_director.call("is_packing")),
		"无" if bag == null else "%.2f, %.2f, %.2f" % [bag.global_position.x,
			bag.global_position.y, bag.global_position.z]])


# ------------------------------------------------------------------ 工具

func _anchor(n: String) -> Vector3:
	var m: Node3D = $Main/Anchors.get_node_or_null(n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _wait_until_ms(t0: int, ms: int) -> void:
	while Time.get_ticks_msec() - t0 < ms:
		await get_tree().process_frame


func _warmup(frames: int = 10) -> void:
	for i in frames:
		await get_tree().process_frame


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout
