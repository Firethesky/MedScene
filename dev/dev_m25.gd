extends Node3D
## M25 演练场景：九盒药柜、形似药可取、错药放回
##
## 场景就是正式流程本身（main.tscn）。取药步要手动跳过去 —— 这一轮关心的是
## 「柜上九盒长什么样、拿错了怎么放回去」，不是把前五步再走一遍。
##
## 操作：
##   1  取第 1 味真药          2  取第 1 味的形似药（错药）
##   3  放回暂存区里的第一盒    4  取完三味真药
##   R  复位                    P  截图 + 打印九盒坐标与字高
##
## 命令行：
##   godot --path . res://dev/dev_m25.tscn -- --shot
##     拍「九盒正视 / 取错后的暂存区 / 放回之后」三张，并打印事实计数
##
## 判据（DESIGN_V3 §2-M25）：9 盒同屏可读、形似药可取、放回后回原格位、步骤不倒退。

const SHOT_DIR := "res://dev/shots"
const TM := preload("res://scripts/util/text_metrics.gd")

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
[M25] 形似药演练（已跳到取药步）
  1 取真药 · 2 取形似药（错） · 3 放回 · 4 取完三味
  R 复位 · P 截图
""")
	_to_pick()


func _unhandled_input(event: InputEvent) -> void:
	if _shot_mode or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_1:
			_take(_boxes()[0])
		KEY_2:
			_take(_decoy(0))
		KEY_3:
			_return_first_staged()
		KEY_4:
			await _take_all()
		KEY_R:
			_director.call("reset")
			_to_pick()
		KEY_P:
			await _capture("manual")
			_report()
		_:
			pass


# ------------------------------------------------------------------ 动作

func _to_pick() -> void:
	_director.call("jump_to", 5, "M25 演练")
	_face_cabinet()
	# 取药步会自动展开 Tab 清单面板（调试版才有）。截图里它会挡住右侧一格药柜，
	# 而 M25 要看的是九盒 —— 手动关掉
	var hud: Node = $Main/HUD
	if hud != null and hud.has_method("get_checklist"):
		var cl: Node = hud.call("get_checklist")
		if cl != null and bool(cl.get("visible")):
			cl.call("close")
	for b: Node in _all():
		b.set("flight_time", 0.35)


func _face_cabinet() -> void:
	_rig.call("set_view_deg", 180.0, -8.0)


func _take(b: Node) -> void:
	if b != null:
		b.call("execute")


func _take_all() -> void:
	for b: Node in _boxes():
		b.call("execute")
		await _wait(0.5)


func _return_first_staged() -> void:
	for b: Node in _all():
		if bool(b.call("is_staged")):
			b.call("execute")
			return


# ------------------------------------------------------------------ 截图

func _shot_all() -> void:
	print("\n[M25] 逐态截图")
	_to_pick()
	await _warmup()
	_report()
	await _capture("cabinet9")

	# 取一盒错药（第 1 味的同名不同规格那盒）→ 转向桌面看它落在暂存区
	_take(_decoy(0))
	await _wait(0.7)
	_rig.call("set_view_deg", 0.0, -24.0)
	await _warmup()
	await _capture("wrong_staged")
	_report()

	# 放回（回柜），转回药柜看它回到原位
	_return_first_staged()
	await _wait(0.7)
	_face_cabinet()
	await _warmup()
	await _capture("returned")
	_report()

	# 取完三味真药：暂存区三盒成排
	await _take_all()
	await _warmup()
	await _capture("three_real")
	_report()


func _capture(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m25_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M25] 截图 %s → %s" % [tag, "ok" if err == OK else str(err)])


func _report() -> void:
	var cam: Camera3D = _rig.call("get_camera")
	print("\n[M25] 九盒（正视 1080p 字高）")
	for b: Node3D in _all():
		var nm: Label3D = b.get_node_or_null("Name") as Label3D
		var px: float = TM.projected_glyph_px(nm, cam, 1080) if nm != null else 0.0
		print("  %-14s x=%+.2f  药名 %.1f px  %s" % [String(b.name),
			b.global_position.x, px, String(b.call("box_label_text")).replace("\n", " / ")])
	var rec: RefCounted = _director.call("current_record")
	print("[M25] 事实 picked_wrong=%d returned=%d 已取真药=%s" % [
		int(rec.get("picked_wrong")), int(rec.get("returned")),
		str(rec.get("picked_correct"))])


# ------------------------------------------------------------------ 工具

func _boxes() -> Array:
	return _station.call("drug_boxes")


func _all() -> Array:
	var out: Array = []
	out.append_array(_station.call("drug_boxes"))
	out.append_array(_station.call("decoys"))
	return out


func _decoy(i: int) -> Node:
	var arr: Array = _station.call("decoys_for", i)
	return arr[0] if not arr.is_empty() else null


func _warmup(frames: int = 10) -> void:
	for i in frames:
		await get_tree().process_frame


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout
