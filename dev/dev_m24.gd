extends Node3D
## M24 演练场景：纸质清单的三态
##
## 场景就是正式流程本身（main.tscn），没有替身 —— 纸的观感必须和交付时一模一样，
## 用替身摆出来的「好看」没有意义。
##
## 操作：
##   1  窗台态（患者刚放下）
##   2  桌面态（已接单）
##   3  举起态（核对姓名）
##   4  收起态（进入取药）
##   R  复位
##   P  截图 + 打印纸面文字与字高
##
## 命令行：
##   godot --path . res://dev/dev_m24.tscn -- --shot
##     依次拍 sill / desk / lifted 三态 + 纸面视口原图，打印每行字高，然后退出
##
## 判据（DESIGN_V3 §2-M24）：举起时纸面正对相机、每行字高 ≥ 18 px（1080p）。

const SHOT_DIR := "res://dev/shots"
const TM := preload("res://scripts/util/text_metrics.gd")

## 1080p 下的字高判据
const LINE_MIN_PX := 18.0

@onready var _station: Node = $Main/Station
@onready var _rig: Node = $Main/CameraRig

var _director: Node
var _paper: Node
var _shot_mode := false


func _ready() -> void:
	_director = get_node_or_null("/root/Director")
	# Station 的子节点在它的 _ready 里建，等一帧再取
	await get_tree().process_frame
	_paper = _station.get_node_or_null("RxPaper")
	if _paper == null:
		push_error("[M24] 找不到 RxPaper")
		return
	if "--shot" in OS.get_cmdline_user_args():
		_shot_mode = true
		await _shot_all()
		get_tree().quit()
		return
	print("""
[M24] 纸质清单演练
  1 窗台态 · 2 桌面态 · 3 举起态 · 4 收起态
  R 复位 · P 截图
""")


func _unhandled_input(event: InputEvent) -> void:
	if _shot_mode or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_1:
			await _to_sill()
			_rig.call("set_view_deg", -14.0, -6.0)
		KEY_2:
			await _to_desk()
			_rig.call("set_view_deg", 0.0, -22.0)
		KEY_3:
			await _to_lift()
		KEY_4:
			await _to_pick()
		KEY_R:
			_director.call("reset")
		KEY_P:
			await _capture("manual")
			_report()
		_:
			pass


# ------------------------------------------------------------------ 状态

func _to_sill() -> void:
	_director.call("reset")
	await _wait(0.05)
	_director.call("request", &"call")
	_director.call("request", &"patient_arrived")
	await _wait(0.75)


func _to_desk() -> void:
	await _to_sill()
	_director.call("request", &"receive_rx")
	await _wait(0.6)


func _to_lift() -> void:
	await _to_desk()
	_paper.call("lift")
	await _wait(0.45)


func _to_pick() -> void:
	if String(_paper.call("state_name")) != "lifted":
		await _to_lift()
	_paper.call("lower_and_submit")
	await _wait(0.8)


# ------------------------------------------------------------------ 截图

func _shot_all() -> void:
	print("\n[M24] 逐态截图")
	await _to_sill()
	_rig.call("set_view_deg", -14.0, -6.0)
	await _warmup()
	_report()
	await _capture("sill")

	await _to_desk()
	_rig.call("set_view_deg", 0.0, -22.0)
	await _warmup()
	await _capture("desk")

	await _to_lift()
	await _warmup()
	_report()
	await _capture("lifted")

	# 纸面原图：判字高用这张，不受房间光照与景深影响
	await _capture_viewport("paper_viewport")
	await _to_pick()
	_rig.call("set_view_deg", 0.0, -22.0)
	await _warmup()
	await _capture("collapsed")


func _capture(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m24_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M24] 截图 %s → %s" % [tag, "ok" if err == OK else str(err)])


func _capture_viewport(tag: String) -> void:
	var vp: SubViewport = _paper.get_node_or_null("Viewport") as SubViewport
	if vp == null:
		return
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	var path := "%s/m24_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M24] 纸面原图 → %s（%d×%d）" % ["ok" if err == OK else str(err),
		img.get_width(), img.get_height()])


## 打印纸面文字与字高（1080p / 举起距离）
func _report() -> void:
	var screen: Node = _paper.call("screen")
	var cam: Camera3D = _rig.call("get_camera")
	var dist: float = cam.global_position.distance_to((_paper as Node3D).global_position)
	var ppm: float = TM.px_per_meter(dist, cam.fov, 1080)
	var m_per_vpx: float = 0.22 / 440.0
	print("\n[M24] 状态 %s · 距相机 %.2f m" % [String(_paper.call("state_name")), dist])
	var texts: Array = screen.call("line_texts")
	var sizes: Array = screen.call("line_font_sizes")
	for i in texts.size():
		var fs: int = int(sizes[i]) if i < sizes.size() else 0
		print("  %-28s 视口 %2d px → 屏上 %.1f px" % [String(texts[i]), fs,
			float(fs) * m_per_vpx * ppm])


func _warmup(frames: int = 10) -> void:
	for i in frames:
		await get_tree().process_frame


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout
