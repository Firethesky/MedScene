extends Node3D
## M6 验收场景：UI 与信息展示系统
##
## 用 main.tscn 的完整场景（含真实 HUD 与显示器），只在这里喂 mock 数据 ——
## 验收的就是最终会跑在演示里的那套界面，不是另做一套测试界面。
##
## mock 处方用真实常见药名，只给名称与规格（需求 3.4）：
## 不写适应症、用法用量、禁忌，避免答辩时被追问本项目不做的内容。
##
## 操作：
##   1  显示处方（清单 + 显示器同步刷新）
##   2  勾选下一项（模拟 M10 的取药动作）
##   3  全部勾选 → 出库
##   4  复位
##   Tab 开关处方清单    I 打开药品信息（第 1 条）
##   P 截图             R 复位计数
##
## 命令行：
##   --shot  自动跑一遍并截 5 张图

const MOCK_PATIENT := "患者 P-20261020-01"
## 必须写成 Array[Dictionary]：Hud.set_prescription 的参数是类型化数组，
## 传字面量 Array 会在运行时被拒（"does not have the same element type"）。
const MOCK_ITEMS: Array[Dictionary] = [
	{"name": "阿莫西林胶囊", "spec": "0.25g × 24 粒"},
	{"name": "布洛芬缓释胶囊", "spec": "0.3g × 20 粒"},
	{"name": "奥美拉唑肠溶胶囊", "spec": "20mg × 14 粒"},
]

const SHOT_DIR := "res://dev/shots"
const WARMUP_FRAMES := 8

@onready var _hud: Hud = $Main/HUD
@onready var _dbg: Label = _make_debug_hud()

var _checked := 0


func _ready() -> void:
	if "--shot" in OS.get_cmdline_user_args():
		await _capture_all()
		get_tree().quit()


func _process(_delta: float) -> void:
	var cl: Node = _hud.call("get_checklist")
	var di: Node = _hud.call("get_drug_info")
	_dbg.text = "M6 UI 自检\n\n" \
		+ "步骤：%d · %s\n" % [Director.current_step, Director.STEP_NAMES.get(Director.current_step, "?")] \
		+ "清单：%s（%d / %d）\n" % [
			"打开" if bool(cl.get("visible")) else "关闭",
			int(cl.call("checked_count")), int(cl.call("item_count"))] \
		+ "药品信息：%s\n" % ("打开" if bool(di.get("visible")) else "关闭") \
		+ "UI 锁：%s\n\n" % ("锁定" if InputRouter.is_ui_locked() else "未锁") \
		+ "1 显示处方   2 勾选下一项   3 出库   4 复位\n" \
		+ "Tab 开关清单   I 药品信息   P 截图"


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	match k.keycode:
		KEY_1:
			show_prescription()
		KEY_2:
			check_next()
		KEY_3:
			checkout()
		KEY_4:
			reset_all()
		KEY_I:
			open_drug_info(0)
		KEY_P:
			await _capture_one("manual")


# ------------------------------------------------------------------ 演示动作

## 模拟 M10 的「扫描处方」：清单就位 + 显示器刷新 + 步骤推进
func show_prescription() -> void:
	_checked = 0
	_hud.call("set_prescription", MOCK_PATIENT, MOCK_ITEMS)
	EventBus.screen_content_changed.emit(&"prescription")
	_set_step(Director.Step.SCAN_RX)


func check_next() -> void:
	var cl: Node = _hud.call("get_checklist")
	var total: int = int(cl.call("item_count"))
	if _checked >= total:
		EventBus.toast.emit("清单已全部勾选")
		return
	# 走 M10 将来的真实路径：发信号，由面板自己改状态
	EventBus.checklist_toggled.emit(_checked, true)
	_checked += 1
	if _checked == total:
		_set_step(Director.Step.PLACE_ON_SCANNER)


func checkout() -> void:
	EventBus.screen_content_changed.emit(&"checkout")
	_set_step(Director.Step.CHECKOUT_SCAN)


func reset_all() -> void:
	_checked = 0
	_hud.call("get_checklist").call("close")
	_hud.call("get_drug_info").call("close")
	_hud.call("set_prescription", MOCK_PATIENT, MOCK_ITEMS)
	EventBus.screen_content_changed.emit(&"idle")
	_set_step(Director.Step.IDLE)


func open_drug_info(index: int) -> void:
	var cl: Node = _hud.call("get_checklist")
	var item: Dictionary = cl.call("get_item", index)
	if item.is_empty():
		EventBus.toast.emit("先按 1 生成处方清单")
		return
	var di: Node = _hud.call("get_drug_info")
	di.call("show_item", String(item["name"]), String(item["spec"]))


## M8 落地前，直接写 current_step 并广播信号。
## M8 之后这里要换成 Director 的迁移接口 —— 这是本文件唯一一处「临时实现」。
func _set_step(step: int) -> void:
	Director.current_step = step
	EventBus.step_changed.emit(step, {})


# ---------------------------------------------------------------------- 截图

func _capture_all() -> void:
	await _warmup()
	await _capture_one("idle")

	show_prescription()
	_hud.call("toggle_checklist")
	await _warmup()
	await _capture_one("checklist")

	check_next()
	check_next()
	await _warmup()
	await _capture_one("checked")

	open_drug_info(0)
	await _warmup()
	await _capture_one("druginfo")

	_hud.call("get_drug_info").call("close")
	_hud.call("get_checklist").call("close")
	checkout()
	await _warmup()
	await _capture_one("checkout")


func _warmup() -> void:
	for f in WARMUP_FRAMES:
		await get_tree().process_frame


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m6_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M6] 截图 %s err=%d" % [path, err])


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	# 避开 HUD 左上角的步骤条（约 24..74），否则截图里两者叠在一起
	panel.position = Vector2(20, 92)
	panel.size = Vector2(520, 210)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(500, 190)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(lbl)
	return lbl
