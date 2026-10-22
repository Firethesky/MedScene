extends Node3D
## M19 验收场景：科普 UI（交代面板 + 复盘页）
##
## 场景就是正式流程本身（main.tscn），没有替身 —— 面板挂在 HUD 上，
## 所以这里验的就是演示现场会看到的那两个面板。
##
## 操作：
##   1–8  直接落到某一步
##   K    在交付步打开交代面板（等价于对准处方单按 F）
##   L    跑一轮「跳过告知」→ 看漏项复盘
##   M    跑一轮「完成告知」→ 看合规复盘
##   P    截图
##
## 命令行：
##   --shot  自动截 4 张（交代面板 / 漏项复盘 / 合规复盘 / 灰色段近看）

const SHOT_DIR := "res://dev/shots"

@onready var _main: Node3D = $Main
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
			Director.jump_to(k.keycode - KEY_1, "dev_m19")
		KEY_K:
			await _open_counsel()
		KEY_L:
			await _run_round(false)
		KEY_M:
			await _run_round(true)
		KEY_P:
			await _capture_one("manual")


# ------------------------------------------------------------------ 流程驱动

func _open_counsel() -> void:
	Director.jump_to(Director.Step.DELIVER, "dev_m19")
	await get_tree().process_frame
	Director.request(&"counsel")


## 跑一轮并停在复盘页。`with_counsel` 决定这一轮告不告知。
##
## 不走「叫号 → 患者滑入 → 接单」的完整 8 步：那要等 1.8 s 患者动画，
## 而本场景要验的是复盘页的两种形态，不是流程本身（M8/M10/M14 已各自验过）。
func _run_round(with_counsel: bool) -> void:
	var review: Node = _hud.call("get_review")
	if Director.is_review_open():
		Director.dismiss_review()
		await get_tree().process_frame

	Director.jump_to(Director.Step.DELIVER, "dev_m19")
	await get_tree().process_frame

	if with_counsel:
		var counsel: Node = _hud.call("get_counsel")
		Director.request(&"counsel")
		# 停留门控 1.5 s，等它过去再关（等价于讲解完按下 F）
		await get_tree().create_timer(1.6).timeout
		counsel.call("close")

	Director.request(&"deliver")
	# loop_delay 3.0 + REVIEW_DELAY 0.4
	await get_tree().create_timer(3.6).timeout
	print("[M19] 复盘开页：%d 行（红 %d / 黄 %d / 绿 %d）%s" % [
		int(review.call("row_count")), int(review.call("red_count")),
		int(review.call("yellow_count")), int(review.call("green_count")),
		"· 拦截轮" if bool(review.call("is_intercept_round")) else ""])


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	panel.position = Vector2(20, 92)
	panel.size = Vector2(470, 190)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(450, 172)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl


func _update_dbg() -> void:
	if _dbg == null:
		return
	var counsel: Node = _hud.call("get_counsel")
	var review: Node = _hud.call("get_review")
	var rec: Variant = Director.last_record()
	_dbg.text = "M19 科普 UI 自检\n\n" \
		+ "步骤：%s    阶段：%s\n" % [
			Director.step_name(),
			"复盘" if Director.is_review_open() else "运行"] \
		+ "交代面板：%s（%d 组 / %d 条）\n" % [
			"开" if bool(counsel.get("visible")) else "关",
			int(counsel.call("group_count")), int(counsel.call("point_count"))] \
		+ "复盘面板：%s（红 %d / 黄 %d / 绿 %d）\n" % [
			"开" if bool(review.get("visible")) else "关",
			int(review.call("red_count")), int(review.call("yellow_count")),
			int(review.call("green_count"))] \
		+ "上一轮记录：%s\n\n" % ("无" if rec == null else str(rec)) \
		+ "1–8 切步   K 交代   L 跳过告知   M 完成告知   P 截图"


# ---------------------------------------------------------------------- 截图

func _shot_all() -> void:
	# 1 交代面板
	await _open_counsel()
	await _warmup(12)
	await _capture_one("counsel")

	# 关掉交代，避免挡住后续
	await get_tree().create_timer(1.6).timeout
	(_hud.call("get_counsel") as Node).call("close")
	Director.reset()
	await _warmup(6)

	# 2 漏项复盘
	await _run_round(false)
	await _warmup(12)
	await _capture_one("review_missing")

	# 3 合规复盘
	await _run_round(true)
	await _warmup(12)
	await _capture_one("review_compliant")

	# 4 回到漏项态再截一张（灰字段落是信息落点，需要单独看）
	Director.dismiss_review()
	await get_tree().process_frame
	await _run_round(false)
	await _warmup(12)
	await _capture_one("review_missing_again")


func _warmup(frames: int = 8) -> void:
	for f in frames:
		await get_tree().process_frame


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m19_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M19] 截图 %s err=%d" % [path, err])
