extends Node3D
## M21 彩排场景：整链路人工复核
##
## 这个场景不是给「验断言」用的（那是 `verify_m21.gd`），是给**彩排掐表**用的：
## 自动走一轮、记录每步耗时，对照讲稿看节奏对不对。
##
## 操作：
##   1–8  直接落到某一步
##   G    自动走一轮「完成告知」
##   J    自动走一轮「跳过告知」
##   T    开始/停止计时（掐表）
##   P    截图
##
## 命令行：
##   --shot  截 4 张关键画面（交代面板 / 复盘合规 / 复盘漏项 / 药柜形似药）

const SHOT_DIR := "res://dev/shots"

@onready var _main: Node3D = $Main
@onready var _hud: Node = $Main/HUD
@onready var _station: Node = $Main/Station
@onready var _rig: Node = $Main/CameraRig

var _dbg: Label
var _busy := false
## 每步进入时刻，用于算「这一步停了多久」
var _step_t0 := 0
var _step_log: Array[String] = []


func _ready() -> void:
	_dbg = _make_debug_hud()
	EventBus.step_changed.connect(_on_step_changed)
	if "--shot" in OS.get_cmdline_user_args():
		await _shot_all()
		get_tree().quit()


func _process(_delta: float) -> void:
	_update_dbg()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if _busy:
		return
	var k := event as InputEventKey
	match k.keycode:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8:
			Director.jump_to(k.keycode - KEY_1, "dev_m21")
		KEY_G:
			await _auto_round(true)
		KEY_J:
			await _auto_round(false)
		KEY_T:
			_step_log.clear()
			_step_t0 = Time.get_ticks_msec()
			EventBus.toast.emit("计时开始")
		KEY_P:
			await _capture_one("manual")


# ------------------------------------------------------------------ 自动一轮

## 自动走一轮。**取药那一步用 `checklist_toggled` 直接给结果**，
## 不做射线对准 —— 彩排要的是节奏，不是手感（手感在 M15 的 dev 场景里调）。
func _auto_round(with_counsel: bool) -> void:
	_busy = true
	Director.reset()
	await get_tree().process_frame

	Director.request(&"call")
	await get_tree().create_timer(2.3).timeout
	Director.request(&"receive_rx")
	Director.request(&"scan_rx")
	await get_tree().process_frame

	var rx: Prescription = Director.prescription
	for i in rx.drug_count():
		EventBus.checklist_toggled.emit(i, true)
		await get_tree().process_frame
	await get_tree().create_timer(0.1).timeout

	Director.request(&"place_drugs")
	await get_tree().create_timer(0.65).timeout
	Director.request(&"checkout")
	await get_tree().process_frame

	if with_counsel:
		Director.request(&"counsel")
		await get_tree().create_timer(1.7).timeout
		(_hud.call("get_counsel") as Node).call("close")
		await get_tree().process_frame

	Director.request(&"deliver")
	await get_tree().create_timer(4.5).timeout
	_busy = false
	print("[M21] 自动一轮完成（%s）" % ("告知" if with_counsel else "跳过告知"))


func _on_step_changed(step: int, _payload: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	if _step_t0 > 0:
		var dt := float(now - _step_t0) / 1000.0
		_step_log.append("%s %.1fs" % [Director.step_name(), dt])
	_step_t0 = now


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	panel.position = Vector2(20, 92)
	panel.size = Vector2(500, 240)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(480, 220)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	var review: Node = _hud.call("get_review")
	var tail := ""
	for i in range(maxi(0, _step_log.size() - 5), _step_log.size()):
		tail += "  " + _step_log[i] + "\n"
	_dbg.text = "M21 彩排自检\n\n" \
		+ "步骤：%s   阶段：%s\n" % [
			Director.step_name(), "复盘" if Director.is_review_open() else "运行"] \
		+ "药盒 %d  形似药 %d\n" % [
			(_station.call("drug_boxes") as Array).size(),
			(_station.call("decoys") as Array).size()] \
		+ "复盘：%s（红 %d / 黄 %d / 绿 %d）\n" % [
			"开" if bool(review.get("visible")) else "关",
			int(review.call("red_count")), int(review.call("yellow_count")),
			int(review.call("green_count"))] \
		+ "音效 %d 次\n" % AudioCue.total_plays() \
		+ tail + "\n1–8 切步  G 告知轮  J 跳过轮  T 计时  P 截图"


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	# 1 交代面板
	Director.jump_to(Director.Step.DELIVER, "shot")
	await _warmup(6)
	Director.request(&"counsel")
	await _warmup(12)
	await _capture_one("counsel")

	await get_tree().create_timer(1.7).timeout
	(_hud.call("get_counsel") as Node).call("close")
	Director.reset()
	await _warmup(6)

	# 2 药柜：目标药与形似药并排
	Director.jump_to(Director.Step.PICK, "shot")
	await _warmup(10)
	var cam: Camera3D = _rig.call("get_camera")
	var anchor: Node3D = _main.get_node_or_null("Anchors/CabinetSlot_2") as Node3D
	if anchor != null:
		var d: Vector3 = anchor.global_position - cam.global_position
		_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
			rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
	await _warmup(12)
	await _capture_one("cabinet_pairs")

	# 3 合规复盘
	await _auto_round(true)
	await _warmup(12)
	await _capture_one("review_compliant")

	# 4 漏项复盘
	Director.dismiss_review()
	await get_tree().process_frame
	await _auto_round(false)
	await _warmup(12)
	await _capture_one("review_missing")


func _warmup(frames: int = 8) -> void:
	for f in frames:
		await get_tree().process_frame


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m21_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M21] 截图 %s err=%d" % [path, err])
