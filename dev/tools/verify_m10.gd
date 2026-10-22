extends SceneTree
## M10 验收检查：业务动作
##
## 验收项（DESIGN M10）：
##   1. 从叫号开始完整走完 8 步并自动循环
##   2. 清单随取药逐项打勾且顺序正确
##   3. 连按 F 不会重复触发同一步骤
##   4. 每一步都等待玩家操作，无自动超时推进
##
## 全部走真实链路：InputRouter → interact_requested → Interactor 中心射线 →
## Interactable.execute → 业务动作 → Director.request。
## 没有一处直接改 current_step，也没有一处直接调 Director 推进流程。
##
## ⚠️ 同 verify_m5–m9：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m10.gd

const SCENE_PATH := "res://dev/dev_m10.tscn"

## M22 重排后的 8 步（不引用 Director.Step：--script 下会提前编译 autoload）
const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_VERIFY_ID := 4
const STEP_PICK := 5
const STEP_DELIVER := 7

const PROXY_NAMES: Array[String] = [
	"CallPanelHit", "RxPaperHit", "ScannerHit", "ScanAreaHit", "DeliveryHit",
]

var _fail := 0
var _scene: Node3D
var _station: Node
var _stage: Node
var _rig: Node
var _it: Node
var _router: Node
var _bus: Node
var _director: Node
var _cl: Node
var _mon_vp: Node

var _elapsed := 0.0
var _started := false
var _blocked := ""


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M10] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_station = _scene.get_node_or_null("Main/Station")
	_stage = _scene.get_node_or_null("Main/PatientStage")
	_rig = _scene.get_node_or_null("Main/CameraRig")
	_it = _scene.get_node_or_null("Main/Interactor")
	_router = root.get_node_or_null("InputRouter")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	if _station == null or _rig == null or _it == null or _director == null:
		push_error("[M10] 场景或单例缺失：station=%s rig=%s interactor=%s director=%s"
			% [str(_station), str(_rig), str(_it), str(_director)])
		_fail += 1
	_bus.connect("step_blocked", Callable(self, "_on_blocked"))


func _process(delta: float) -> bool:
	_elapsed += delta
	if _started:
		return false
	_started = true
	_run()
	return false


func _on_blocked(reason: String) -> void:
	_blocked = reason


func _run() -> void:
	await physics_frame
	await physics_frame

	var hud: Node = _scene.get_node_or_null("Main/HUD")
	_cl = hud.call("get_checklist") if hud != null else null
	var mon: Node = _scene.get_node_or_null("Main/Equipment/MonitorDisplay")
	_mon_vp = mon.get_node_or_null("Viewport") if mon != null else null

	# 动画压到最短：headless 下 delta 走得比真实时间慢
	_station.set("place_time", 0.05)
	_station.set("scan_time", 0.05)
	_station.set("pack_time", 0.06)
	_station.set("deliver_time", 0.05)
	_station.set("flash_time", 0.05)
	_stage.set("slide_in_time", 0.03)
	_stage.set("slide_out_time", 0.03)
	_director.set("loop_delay", 0.05)

	print("=== M10 验收检查 ===")
	_check_wiring()
	await _check_gate()
	await _check_round()
	await _check_reentry()
	await _check_reset()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# -------------------------------------------------------------------- 装配

func _check_wiring() -> void:
	print("[装配] 交互代理与药盒")
	for n in PROXY_NAMES:
		_expect(_station.get_node_or_null(n) != null, "存在代理 %s" % n)

	var boxes: Array = _station.call("drug_boxes")
	var rx: Resource = _director.get("prescription")
	var drugs: Array = rx.get("drugs") if rx != null else []
	_expect(boxes.size() == drugs.size() and boxes.size() == 3,
		"药盒数 = 处方药品数", "%d vs %d" % [boxes.size(), drugs.size()])

	var mismatch := 0
	for i in boxes.size():
		var b: Node = boxes[i]
		if b.get("drug") != drugs[i] or int(b.get("index")) != i:
			mismatch += 1
	_expect(mismatch == 0, "药盒与处方逐条对应（drug / index）", "错位 %d" % mismatch)

	# 药盒初始在各自格位（容差 8 cm，涵盖「盒底贴层板」的半高偏移）
	var off := 0
	for i in boxes.size():
		var b: Node3D = boxes[i]
		var slot: int = int((b.get("drug") as Resource).get("cabinet_slot"))
		if not _at_slot(b, slot):
			off += 1
	_expect(off == 0, "药盒初始在柜位", "偏离 %d 个" % off)

	# 扫描仪：第三轮只有一个动作（扫描出库并打包）—— 扫处方与放入扫描区都已取消
	var scanner: Node = _station.call("beam_proxy")
	var acts: Dictionary = scanner.get("actions") if scanner != null else {}
	_expect(acts.has(STEP_PICK) and acts.size() == 1, "扫描仪代理只在取药步有一个动作",
		str(acts.keys()))


# ------------------------------------------------------------ 门禁（T10.4）

func _check_gate() -> void:
	print("[门禁] 非当前步骤的物件不可用，且不假装能按")
	var area: Node = _station.get_node_or_null("ScanAreaHit")
	_expect(area != null and not bool(area.call("is_available")),
		"待机时扫描区不可用（清单门禁）")

	var scanner: Node = _station.get_node_or_null("ScannerHit")
	_expect(scanner != null and not String(scanner.call("get_prompt")).contains("按 F"),
		"非扫描步骤时扫描仪不显示「按 F」", String(scanner.call("get_prompt")))

	var call: Node = _station.get_node_or_null("CallPanelHit")
	_expect(call != null and String(call.call("get_prompt")) == "按 F · 叫号",
		"待机时叫号面板提示正确", String(call.call("get_prompt")))
	await process_frame


# ------------------------------------------------------- 完整一轮（8 步 + 循环）

func _check_round() -> void:
	print("[流程] 从叫号走完 8 步并自动循环")

	# 1 待机 → 叫号
	await _press_node("CallPanelHit")
	_expect(_step() == STEP_CALL, "F · 叫号 → 1 叫号", _step_name())

	# 2 患者就位（M9）
	await _wait_step(STEP_ARRIVE, 3000)
	_expect(_step() == STEP_ARRIVE, "患者滑入完成 → 2 患者就位", _step_name())

	# 3 清单落窗台（自动）→ 取清单
	await _wait_step(STEP_TAKE_RX, 3000)
	_expect(_step() == STEP_TAKE_RX, "清单落窗台 → 3 取清单（自动）", _step_name())
	await _press_paper()
	_expect(_step() == STEP_VERIFY_ID, "F · 取清单 → 4 核对姓名", _step_name())

	# 4 核对姓名：第一次按 F 把纸举到眼前（M24 的子态，步骤不动）
	await _press_paper()
	_expect(_step() == STEP_VERIFY_ID, "F · 举起清单不推进步骤", _step_name())
	_expect(bool(_router.call("is_ui_locked")), "举起时占 UI 锁")

	# 4.1 再按 F 放下（= 核对完成）→ 取药
	await _press_paper()
	_expect(_step() == STEP_PICK, "F · 放下清单 → 5 取药", _step_name())
	_expect(not bool(_router.call("is_ui_locked")), "放下后释放 UI 锁")
	_expect(int(_cl.call("item_count")) == 3, "清单渲染 3 项", str(_cl.call("item_count")))
	_expect(bool(_cl.get("visible")), "取药步自动展开清单")
	_expect(not bool(_router.call("is_ui_locked")),
		"清单是被动展开（不占 UI 锁，仍能转身）")

	# 4.1 静置：不许自动推进（第三轮清单不再打勾，判据改看柜中药盒数）
	var before: int = _in_cabinet()
	await _wait_seconds(0.5)
	_expect(_step() == STEP_PICK and _in_cabinet() == before,
		"静置 0.5 s 不自动推进", "%s / 柜中 %d" % [_step_name(), _in_cabinet()])

	# 5 取药：故意先取第 2 盒，验证「取哪盒勾哪行」
	var boxes: Array = _station.call("drug_boxes")
	for b in boxes:
		b.set("flight_time", 0.05)
	# 第一盒拉长飞行时长，好在半路采样验证弧线
	(boxes[1] as Node).set("flight_time", 0.4)

	var from: Vector3 = (boxes[1] as Node3D).global_position
	var to: Vector3 = _anchor("DrugStaging")
	await _press_node_pos(from)
	await _wait_seconds(0.2)
	var mid: Vector3 = (boxes[1] as Node3D).global_position
	var seg := to - from
	var t: float = (mid - from).dot(seg) / seg.length_squared()
	var on_line: Vector3 = from + seg * clampf(t, 0.0, 1.0)
	_expect(t > 0.05 and t < 0.95, "取药时确实在飞", "t=%.2f" % t)
	_expect(mid.y > on_line.y + 0.02, "飞行走弧线（高于直线）",
		"高出 %.3f m" % (mid.y - on_line.y))

	_expect(bool((boxes[1] as Node).call("is_taken")), "取第 2 盒 → 该盒标记已取")
	_expect(not bool((boxes[0] as Node).call("is_taken")), "第 1 盒仍未取（顺序正确）")

	await _press_node_pos((boxes[0] as Node3D).global_position)
	# 等盒子真的离开格位再数。`_press_node_pos` 只等一个物理帧，而飞行时长是
	# 0.05 s —— headless 下几帧的时间远小于它，直接数会读到「还没起飞」的 2。
	# 这条断言历史上偶发失败（改动前就有），判据本身没错，是采样太早
	await _wait_seconds(0.10)
	_expect(_in_cabinet() == 1, "再取第 1 盒 → 柜中剩 1 盒", str(_in_cabinet()))
	await _press_node_pos((boxes[2] as Node3D).global_position)
	_expect(_step() == STEP_PICK, "三盒取完仍停在取药（等扫描出库）", _step_name())

	# 6 扫描出库并打包（第三轮：这是取药步的出口，不再是独立一步）
	await _press_node("ScannerHit")
	# M27：扫描出库是三段动画（飞行 / 扫描 / 打包），步骤条要等演完才动。
	# 直接断言「按下即交付」会红 —— 那不是回归，是判据变了
	await _wait_step(STEP_DELIVER, 4000)
	_expect(_step() == STEP_DELIVER, "F · 扫描出库（三段动画后）→ 8 交付", _step_name())
	_expect(not bool(_cl.get("visible")), "进入交付后清单收起")
	await _wait_seconds(0.15)
	var near := 0
	for b in _station.call("drug_boxes"):
		if not is_instance_valid(b):
			continue
		var p: Vector3 = (b as Node3D).global_position
		if p.distance_to(_anchor("ScanArea")) < 0.35:
			near += 1
	_expect(near == 3, "3 盒归位到扫描区", "%d / 3" % near)
	# M27 起三盒是**装进纸袋**的，所以「横向排开」只在飞行段成立 ——
	# 打包完成后它们本来就该叠在袋里（袋宽 0.24 < 三盒并排的 0.54）。
	# 判据改成「袋子在扫描区、三盒都在袋子里（不可见）」
	var bag: Node3D = _station.call("bag") as Node3D
	_expect(bag != null, "打包产生了纸袋")
	if bag != null:
		_expect(bag.global_position.distance_to(_anchor("ScanArea")) < 0.35,
			"纸袋在扫描区", "%.2f m" % bag.global_position.distance_to(_anchor("ScanArea")))
	var hidden := 0
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b) and not bool((b as Node3D).visible):
			hidden += 1
	_expect(hidden == 3, "三盒已进袋（不可见）", "%d / 3" % hidden)

	_expect(_screen_status().contains("发药完成"), "屏幕切到「发药完成」", _screen_status())

	# 8 交付 → 循环
	await _press_node("DeliveryHit")
	_expect(bool(_director.call("is_pending")), "交付后进入循环间隔", _step_name())
	await _wait_step(STEP_IDLE, 3000)
	_expect(_step() == STEP_IDLE, "间隔结束 → 回到 1 待机", _step_name())
	await _wait_seconds(0.3)
	_expect(int(_cl.call("item_count")) == 0, "清单已清空", str(_cl.call("item_count")))
	_expect(_in_cabinet() == 3, "药盒回柜", "%d / 3" % _in_cabinet())
	_expect(_stage.call("get_current_actor") == null, "患者已移除")

	# M14：回到待机 REVIEW_DELAY 后会打开复盘页，后续操作前先关掉
	await _skip_review()


# -------------------------------------------------------------- 防重入（T10.8）

func _check_reentry() -> void:
	print("[防重入] 同一帧连按两次 F")
	await _to_pick()
	var boxes: Array = _station.call("drug_boxes")
	for b in boxes:
		b.set("flight_time", 0.05)

	var before: int = int(_cl.call("checked_count"))
	_aim((boxes[0] as Node3D).global_position)
	_it.call("reset_guard")
	_press_raw()
	_press_raw()
	await process_frame
	var after: int = int(_cl.call("checked_count"))
	_expect(after == before + 1, "只取走一盒", "%d → %d" % [before, after])
	_director.call("reset")
	await process_frame


# --------------------------------------------------------------- 中途复位

func _check_reset() -> void:
	print("[复位] 取药途中 reset()")
	await _to_pick()
	var boxes: Array = _station.call("drug_boxes")
	for b in boxes:
		b.set("flight_time", 0.05)
	await _press_node_pos((boxes[0] as Node3D).global_position)
	_expect(int(_cl.call("checked_count")) == 1, "已勾 1 项", str(_cl.call("checked_count")))

	_director.call("reset")
	await process_frame
	_expect(_step() == STEP_IDLE, "复位 → 待机", _step_name())
	_expect(int(_cl.call("item_count")) == 0, "清单清空", str(_cl.call("item_count")))
	_expect(_in_cabinet() == 3, "药盒全部回柜", "%d / 3" % _in_cabinet())


# -------------------------------------------------------------------- helpers

func _to_pick() -> void:
	_director.call("reset")
	await process_frame
	await _press_node("CallPanelHit")
	await _wait_step(STEP_ARRIVE, 3000)
	await _wait_step(STEP_TAKE_RX, 3000)   # 清单落窗台是自动的
	await _press_paper()                    # 取清单 → 4
	await _press_paper()                    # 举起清单（不推进）
	await _press_paper()                    # 放下清单 → 5
	_expect(_step() == STEP_PICK, "（前置）到达取药步", _step_name())


func _press_node(n: String) -> void:
	var node: Node3D = _station.get_node_or_null(n) as Node3D
	if node == null:
		_expect(false, "找到代理 %s" % n)
		return
	await _press_node_pos(node.global_position)


## 纸质清单的按键（M24）。
##
## **不能用 `_press_raw()`**：它直接调 `InputRouter._input()`，绕过了视口的事件分发。
## 纸在举起态是在自己的 `_input()` 里消费 F 的（那时 UI 锁为真，路由器本来也不转发），
## 直接调路由器等于「按了但纸收不到」—— 流程会卡在第 5 步。
## `Input.parse_input_event()` 走完整链路：视口 → RxPaper._input → 放下 + paper_down。
func _press_paper() -> void:
	var n: Node3D = _station.get_node_or_null("RxPaperHit") as Node3D
	if n == null:
		_expect(false, "找到纸质清单代理")
		return
	await physics_frame
	_aim(n.global_position)
	for i in 12:
		await process_frame
	_it.call("refresh")
	_it.call("reset_guard")
	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	e.device = -1
	e.pressed = true
	Input.parse_input_event(e)
	await physics_frame
	await process_frame


func _press_node_pos(pos: Vector3) -> void:
	await physics_frame
	_aim(pos)
	# 相机是平滑转过去的：只等一帧射线还在半路，表现为「对准了却按不中」。
	# 12 帧后角度收敛（指数平滑，damping 12 时约 1 帧走 1/e）。
	for i in 12:
		await process_frame
	_it.call("refresh")
	_it.call("reset_guard")
	_press_raw()
	await physics_frame


## 对准世界坐标：yaw 与 pitch 都从「相机 → 目标」算，不写死角度
func _aim(pos: Vector3) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
	_it.call("refresh")


func _press_raw() -> void:
	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	# 与 setup_project_baseline.gd 一致：必须显式 -1，否则匹配不上
	e.device = -1
	e.pressed = true
	_router.call("_input", e)


func _step() -> int:
	return int(_director.get("current_step"))


func _step_name() -> String:
	return String(_director.call("step_name"))


## 药盒是否在它的格位簇内（M29：一格三盒，真药可能偏离格位中心 ±0.19 m）。
## 不能用「距锚点 < 0.08 m」判：靠边两味的真药本身就偏 0.19 m，
## 那条判据会把正确摆放判成「不在柜位」。
func _at_slot(b: Node3D, slot: int) -> bool:
	var d: Vector3 = b.global_position - _anchor("CabinetSlot_%d" % slot)
	return absf(d.x) <= 0.21 and absf(d.z) <= 0.06 and d.y >= -0.01 and d.y <= 0.16


func _anchor(n: String) -> Vector3:
	var m: Node3D = _scene.get_node_or_null("Main/Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _in_cabinet() -> int:
	var n := 0
	for b in _station.call("drug_boxes"):
		if not is_instance_valid(b):
			continue
		var slot: int = int((b.get("drug") as Resource).get("cabinet_slot"))
		if _at_slot(b as Node3D, slot):
			n += 1
	return n


## 屏幕当前文字（M28：8 态由步骤驱动，标题才是主状态行，
## 只看 Patient / Status 会漏掉「发药完成」这类只出现在标题里的文案）
func _screen_status() -> String:
	if _mon_vp == null:
		return ""
	var tl: Label = _mon_vp.find_child("Title", true, false) as Label
	var pl: Label = _mon_vp.find_child("Patient", true, false) as Label
	var sl: Label = _mon_vp.find_child("Status", true, false) as Label
	return "%s | %s | %s" % [tl.text if tl != null else "", pl.text if pl != null else "",
		sl.text if sl != null else ""]


func _wait_step(target: int, max_frames: int) -> void:
	var n := 0
	while _step() != target and n < max_frames:
		await process_frame
		n += 1


## 按「模拟时间」等待：headless 下 delta 与真实时间脱钩
func _wait_seconds(sec: float, max_frames: int = 20000) -> void:
	var t0 := _elapsed
	var n := 0
	while _elapsed - t0 < sec and n < max_frames:
		await process_frame
		n += 1


## M14：关掉本轮复盘页（回到待机后自动打开，脚本继续跑要先关）
func _skip_review() -> void:
	await _wait_seconds(0.5)
	if not bool(_director.call("is_review_open")):
		return
	await _wait_seconds(0.35)
	_director.call("dismiss_review")
	await process_frame


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
