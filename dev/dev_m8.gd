extends Node3D
## M8 验收场景：流程导演（状态机）
##
## 场景就是正式流程本身（main.tscn）。M8 要验的是「步骤推进」，而真实设备分布在
## 三个方向（叫号面板在左前、药盒在正后方、扫描区在右前）—— 自动化脚本挨个对准，
## 验的就不是流程而是视角了。所以这里只保留**一个**替身：
##
##   FlowProxy —— 跟随相机的代理体，永远落在屏幕中心，按 F 执行当前步骤的动作。
##                它是 M8 唯一保留的替身；M9 的患者、M10 的药盒都已经是真的了。
##
## 为什么药盒也走替身而不是直接对准：`_take_next_drug()` 调的是真实药盒的
## `execute()`，业务动作（弧线飞行 + 清单打勾）一点没绕过，绕过的只是「瞄准」。
##
## 操作：
##   F  执行当前步骤的动作（与正式流程同一条路径）
##   R  复位（模拟现场按错时的应急复位）
##   P  截图
##
## 命令行：
##   --shot  自动跑一遍并截 4 张图

const SHOT_DIR := "res://dev/shots"
const WARMUP_FRAMES := 6

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _interactor: Node = $Main/Interactor
@onready var _stage: Node = $Main/PatientStage
@onready var _station: Node = $Main/Station

var _proxy: Interactable
var _dbg: Label
var _rounds := 0


func _ready() -> void:
	_build_proxy()
	_dbg = _make_debug_hud()

	EventBus.step_changed.connect(_on_step_changed)
	EventBus.round_reset.connect(_on_round_reset)
	_sync_proxy()

	if "--shot" in OS.get_cmdline_user_args():
		await _capture_all()
		get_tree().quit()


func _process(_delta: float) -> void:
	_update_dbg()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match (event as InputEventKey).keycode:
		KEY_R:
			Director.reset()
		KEY_P:
			await _capture_one("manual")


# ------------------------------------------------------------------ 占位交互物

## 挂在相机上的代理体：0.7 m 正前方，永远在屏幕中心。
## 这样验收时不需要「先把视角转到某个物件上」，F 一定命中 ——
## 但走的仍是 Interactor 的中心射线，不是绕过交互框架直接调 Director。
func _build_proxy() -> void:
	var cam: Camera3D = _rig.call("get_camera")
	if cam == null:
		push_error("[M8] 取不到相机，占位交互物无法挂载")
		return

	_proxy = Interactable.new()
	_proxy.name = "FlowProxy"
	_proxy.id = &"flow_proxy"
	# 门禁不用 required_step：同一步骤要接受不同动作（取药要点 3 次），
	# 由 _on_proxy_interact 按当前步骤分派更直接。
	_proxy.required_step = -1
	# 不可见，脉冲高亮没有意义，关掉省一次每帧材质写入
	_proxy.highlight_energy = 0.0

	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	# 代理体比「模型」大一圈：0.6 m 的方片，允许玩家视角偏一点仍能命中
	box.size = Vector3(0.6, 0.6, 0.04)
	shape.shape = box
	_proxy.add_child(shape)

	var mi := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(0.3, 0.3)
	mi.mesh = quad
	mi.visible = false
	_proxy.add_child(mi)

	_proxy.position = Vector3(0.0, 0.0, -0.7)
	_proxy.on_interact = _on_proxy_interact
	cam.add_child(_proxy)


func _on_proxy_interact(_node: Node) -> void:
	# 第三轮 8 步的分派（M22）。与 `Director.FLOW` 一一对应：
	#   IDLE → 叫号；TAKE_RX → 取清单；VERIFY_ID → 放下清单；
	#   PICK → 取下一盒，取完则扫描出库；DELIVER → 交付。
	# ARRIVE 没有玩家动作（清单落窗台是自动的），代理在这一步被移出交互层。
	match Director.current_step:
		Director.Step.IDLE:
			Director.request(&"call")
		Director.Step.TAKE_RX:
			Director.request(&"receive_rx")
		Director.Step.VERIFY_ID:
			Director.request(&"paper_down")
		Director.Step.PICK:
			if _untaken_count() > 0:
				_take_next_drug()
			else:
				Director.request(&"checkout")
				# M27：三段动画（飞行 / 扫描 / 打包）演完才迁移到交付
				await _wait_step(7)
		Director.Step.DELIVER:
			Director.request(&"deliver")
		_:
			pass


## 取下一盒：调真实药盒的 execute()。
## 走 execute() 而不是直接发 checklist_toggled —— 门禁、防重入、飞行动画
## 都在那一条路径上，绕过去等于把 M10 验成了假的。
func _take_next_drug() -> void:
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b) and not bool(b.call("is_taken")):
			b.call("execute")
			_sync_proxy()
			return
	EventBus.toast.emit("药已取完")


func _untaken_count() -> int:
	var n := 0
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b) and not bool(b.call("is_taken")):
			n += 1
	return n


## 步骤变化后同步代理体的可用性与文案。
## 叫号步没有「玩家动作」（等患者滑入），把代理体移出交互层 ——
## 不是设 enabled=false，那样 F 会弹一条「现在不需要」的 toast，属于噪音。
func _sync_proxy() -> void:
	if _proxy == null:
		return
	var step: int = Director.current_step
	# CALL（等患者滑入）与 ARRIVE（等清单落窗台）都没有玩家动作，
	# 代理在这两步移出交互层 —— 不是 enabled=false，那样 F 会弹「现在不需要」的噪音。
	var idle := step == Director.Step.CALL or step == Director.Step.ARRIVE
	_proxy.collision_layer = (0 if idle else Interactable.LAYER_MASK)
	_proxy.prompt_text = _prompt_for(step)
	_interactor.call("refresh")


func _prompt_for(step: int) -> String:
	match step:
		Director.Step.IDLE:
			return "叫号"
		Director.Step.ARRIVE:
			return "接单"
		Director.Step.TAKE_RX:
			return "扫描处方"
		Director.Step.PICK:
			return "取药（剩余 %d）" % _untaken_count()
		Director.Step.PICK:
			return "放入扫描区"
		Director.Step.DELIVER:
			return "扫描出库"
		Director.Step.DELIVER:
			return "交付"
		_:
			return "等待"


# ------------------------------------------------------------------ 信号订阅

func _on_step_changed(step: int, payload: Dictionary) -> void:
	_sync_proxy()
	print("[M8] %s → %s" % [
		String(Director.STEP_NAMES.get(int(payload.get("from", step)), "?")),
		String(Director.STEP_NAMES.get(step, "?"))])


func _on_round_reset() -> void:
	_rounds += 1
	_sync_proxy()


# ------------------------------------------------------------------ 调试面板

func _make_debug_hud() -> Label:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 30
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	# 避开 HUD 左上角的步骤条（约 24..74）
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
	var cl: Node = (_main.get_node("HUD") as Hud).call("get_checklist")
	_dbg.text = "M8 流程自检\n\n" \
		+ "步骤：%d / 8 · %s\n" % [int(Director.current_step) + 1, Director.step_name()] \
		+ "待迁移：%s\n" % ("是（循环间隔）" if Director.is_pending() else "否") \
		+ "清单：%d / %d\n" % [int(cl.call("checked_count")), int(cl.call("item_count"))] \
		+ "药盒在柜：%d / %d\n" % [_untaken_count(), int((_station.call("drug_boxes") as Array).size())] \
		+ "患者：%s\n\n" % ("在场" if _stage.call("get_current_actor") != null else "无") \
		+ "F 执行当前步骤    R 复位    P 截图"


# ---------------------------------------------------------------------- 截图

func _capture_all() -> void:
	await _warmup()
	await _capture_one("idle")

	Director.request(&"call")
	await _wait_step(Director.Step.ARRIVE)
	await _capture_one("arrive")

	Director.request(&"receive_rx")
	Director.request(&"scan_rx")
	await _warmup()
	await _capture_one("picking")

	_take_next_drug()
	await _warmup()
	await _capture_one("picked")


func _warmup() -> void:
	for f in WARMUP_FRAMES:
		await get_tree().process_frame


func _wait_step(target: int, max_frames: int = 600) -> void:
	var n := 0
	while int(Director.current_step) != target and n < max_frames:
		await get_tree().process_frame
		n += 1


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m8_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M8] 截图 %s err=%d" % [path, err])
