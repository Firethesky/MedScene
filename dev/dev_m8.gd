extends Node3D
## M8 验收场景：流程导演（状态机）
##
## 用 main.tscn 的完整场景（真 HUD、真显示器、真相机与交互器），在它上面加三样
## **占位逻辑**，把 8 步流程真正跑起来。这三样都是「验收用的替身」，不是 M9/M10 的实现：
##
##   FlowProxy  —— 跟随相机的占位交互物。永远落在屏幕中心，按 F 执行当前步骤的动作。
##                 真实版由 M10 把交互分别挂到叫号面板 / 处方单 / 扫描仪 / 交付区上。
##   Patient    —— 占位患者（一个方块）。从 PatientEntry 滑到 PatientStop，到位后发
##                 patient_arrived。真实版由 M9 换成静态人物模型。
##   DrugBox×3  —— 占位药盒。取药时从 CabinetSlot_N 飞到 DrugStaging，round_reset 时回柜。
##                 真实版由 M10 按 .tres 的 cabinet_slot 摆放。
##
## 它们存在的唯一目的：证明 Director 的迁移表、enter 钩子与 reset 在**真实信号链路**上成立
## （InputRouter → interact_requested → Interactor → Interactable → Director → EventBus → UI）。
##
## 操作：
##   F  执行当前步骤的动作（与正式流程同一条路径）
##   R  复位（模拟现场按错时的应急复位）
##   P  截图
##
## 命令行：
##   --shot  自动跑一遍并截 3 张图

const SHOT_DIR := "res://dev/shots"
const WARMUP_FRAMES := 6

## 占位患者滑入时长（秒）。验收脚本会把它压到极小值 ——
## headless 下 delta 比真实时间走得慢，等 0.6 s 要耗掉大量帧。
var slide_time := 0.6
## 占位药盒飞行时长（秒），同上
var fly_time := 0.25

@onready var _main: Node3D = $Main
@onready var _rig: Node = $Main/CameraRig
@onready var _interactor: Node = $Main/Interactor

var _proxy: Interactable
var _patient: MeshInstance3D
var _patient_tween: Tween
var _boxes: Array[MeshInstance3D] = []
var _taken: Array[bool] = []
var _box_tweens: Array[Tween] = []
var _dbg: Label
var _rounds := 0

var _entry := Vector3.ZERO
var _stop := Vector3.ZERO
var _staging := Vector3.ZERO

## 锚点给的是「脚下」的世界坐标（Marker3D 在地面上），
## 占位方块的原点在几何中心，所以要抬半个身高 —— M9 换真实模型时同理，
## 模型原点在脚下就不用加这一下。
const PATIENT_H := 1.70


func _ready() -> void:
	_entry = _anchor("PatientEntry")
	_stop = _anchor("PatientStop")
	_staging = _anchor("DrugStaging")

	_build_proxy()
	_build_patient()
	_build_boxes()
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
	match Director.current_step:
		Director.Step.IDLE:
			Director.request(&"call")
		Director.Step.PATIENT_ARRIVE:
			Director.request(&"receive_rx")
		Director.Step.SCAN_RX:
			Director.request(&"scan_rx")
		Director.Step.PICK_DRUGS:
			_take_next_drug()
		Director.Step.PLACE_ON_SCANNER:
			Director.request(&"place_drugs")
		Director.Step.CHECKOUT_SCAN:
			Director.request(&"checkout")
		Director.Step.DELIVER:
			Director.request(&"deliver")
		_:
			pass


## 步骤变化后同步代理体的可用性与文案。
## 叫号步没有「玩家动作」（等患者滑入），把代理体移出交互层 ——
## 不是设 enabled=false，那样 F 会弹一条「现在不需要」的 toast，属于噪音。
func _sync_proxy() -> void:
	if _proxy == null:
		return
	var step: int = Director.current_step
	_proxy.collision_layer = (0 if step == Director.Step.CALL_PATIENT
		else Interactable.LAYER_MASK)
	_proxy.prompt_text = _prompt_for(step)
	_interactor.call("refresh")


func _prompt_for(step: int) -> String:
	match step:
		Director.Step.IDLE:
			return "叫号"
		Director.Step.PATIENT_ARRIVE:
			return "接单"
		Director.Step.SCAN_RX:
			return "扫描处方"
		Director.Step.PICK_DRUGS:
			return "取药（剩余 %d）" % (_boxes.size() - _taken_count())
		Director.Step.PLACE_ON_SCANNER:
			return "放入扫描区"
		Director.Step.CHECKOUT_SCAN:
			return "扫描出库"
		Director.Step.DELIVER:
			return "交付"
		_:
			return "等待"


# -------------------------------------------------------------------- 占位患者

func _build_patient() -> void:
	_patient = _make_box("PatientPlaceholder", Vector3(0.42, PATIENT_H, 0.30),
		Color(0.52, 0.56, 0.62))
	_patient.global_position = _stand_pos(_entry)
	_patient.visible = false


func _slide_in() -> void:
	_patient.visible = true
	_patient.global_position = _stand_pos(_entry)
	if _patient_tween != null and _patient_tween.is_valid():
		_patient_tween.kill()
	_patient_tween = create_tween()
	_patient_tween.tween_property(_patient, "global_position", _stand_pos(_stop), slide_time) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_patient_tween.finished.connect(func() -> void:
		# 复位打断了滑入的话，这一步已经不在 CALL_PATIENT 了，别再推进流程
		if Director.current_step == Director.Step.CALL_PATIENT:
			Director.request(&"patient_arrived")
	)


# -------------------------------------------------------------------- 占位药盒

func _build_boxes() -> void:
	var count: int = _drug_count()
	for i in count:
		var b := _make_box("DrugBox_%d" % (i + 1), Vector3(0.12, 0.07, 0.06),
			Color(0.86, 0.88, 0.92))
		b.global_position = _slot_pos(i + 1)
		_boxes.append(b)
		_taken.append(false)


## 取下一盒药：飞向暂存区 + 清单打勾。
## 清单打勾必须走 EventBus —— Director 就是靠这个信号判断取药步结束的，
## 直接调 Director.request(&"pick_done") 会跳过「勾满才推进」这条规则。
func _take_next_drug() -> void:
	for i in _boxes.size():
		if _taken[i]:
			continue
		_taken[i] = true
		var tw := create_tween()
		tw.tween_property(_boxes[i], "global_position", _staging, fly_time) \
			.set_trans(Tween.TRANS_SINE)
		_box_tweens.append(tw)
		EventBus.checklist_toggled.emit(i, true)
		_sync_proxy()
		return
	EventBus.toast.emit("药已取完")


func _taken_count() -> int:
	var n := 0
	for t in _taken:
		if t:
			n += 1
	return n


func _drug_count() -> int:
	if Director.prescription == null:
		return 0
	return Director.prescription.drug_count()


# ------------------------------------------------------------------ 信号订阅

func _on_step_changed(step: int, payload: Dictionary) -> void:
	if step == Director.Step.CALL_PATIENT:
		_slide_in()
	_sync_proxy()
	print("[M8] %s → %s" % [
		String(Director.STEP_NAMES.get(int(payload.get("from", step)), "?")),
		String(Director.STEP_NAMES.get(step, "?"))])


## 一轮结束：把占位物还原到「第一轮开始前」的样子。
## 这一段就是 M9/M10 将来要写的真实清理逻辑的缩小版。
func _on_round_reset() -> void:
	if _patient_tween != null and _patient_tween.is_valid():
		_patient_tween.kill()
	# 药盒可能在飞行途中被复位（取药步按 R）：不先杀 Tween，
	# 它会在下一帧继续往暂存区写位置，药盒就「飞回去了又自己飞走」
	for tw in _box_tweens:
		if tw != null and tw.is_valid():
			tw.kill()
	_box_tweens.clear()
	_patient.visible = false
	_patient.global_position = _stand_pos(_entry)
	for i in _boxes.size():
		_taken[i] = false
		_boxes[i].global_position = _slot_pos(i + 1)
	_rounds += 1
	_sync_proxy()


# -------------------------------------------------------------------- 构建工具

func _anchor(n: String) -> Vector3:
	var m: Node3D = _main.get_node_or_null("Anchors/" + n) as Node3D
	if m == null:
		push_error("[M8] 缺少锚点 Anchors/%s" % n)
		return Vector3.ZERO
	return m.global_position


func _slot_pos(slot: int) -> Vector3:
	return _anchor("CabinetSlot_%d" % slot)


## 地面锚点 → 方块中心
func _stand_pos(ground: Vector3) -> Vector3:
	return ground + Vector3(0.0, PATIENT_H * 0.5, 0.0)


func _make_box(n: String, size: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = n
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.7
	mi.material_override = mat
	_main.add_child(mi)
	return mi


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
	panel.size = Vector2(430, 168)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	var lbl := Label.new()
	lbl.position = Vector2(34, 104)
	lbl.size = Vector2(410, 150)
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
		+ "药盒在柜：%d / %d\n\n" % [_boxes.size() - _taken_count(), _boxes.size()] \
		+ "F 执行当前步骤    R 复位    P 截图"


# ---------------------------------------------------------------------- 截图

func _capture_all() -> void:
	await _warmup()
	await _capture_one("idle")

	Director.request(&"call")
	# 等占位患者滑到位，而不是数固定帧 —— 滑入时长一改，数帧就会截到半路
	await _wait_step(Director.Step.PATIENT_ARRIVE)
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
