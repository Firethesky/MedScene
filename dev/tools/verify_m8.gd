extends SceneTree
## M8 验收检查：流程导演（状态机）
##
## 验收项（DESIGN M8）：
##   1. 用占位逻辑（无 3D 表现）能按 F 键顺序推进 8 步，并回到第 1 步
##   2. 任意时刻调用 reset() 后，药品回到柜中、清单清空、患者移除、屏幕复位
##   3. 第二轮与第一轮完全一致
##
## 三条都走**真实信号链路**：InputRouter → interact_requested → Interactor →
## Interactable.execute → Director.request → EventBus → UI/占位物。
## 只有「F 键」这一下是脚本注入的（与 verify_m5 同一套 _press_f），其余全是真的。
##
## ⚠️ 同 verify_m5/m6/m7：不写业务类的类型注解，用 Node + call()/get()。
##    --script 模式下脚本先于 autoload 注册编译，出现 EventBus / Director
##    这类全局标识符的类型注解会直接编译失败。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m8.gd

const SCENE_PATH := "res://dev/dev_m8.tscn"

## Director.Step 的枚举值（不在 --script 模式下引用枚举，见文件头）
const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_VERIFY_ID := 4
const STEP_PICK := 5
const STEP_DELIVER := 7

var _fail := 0
var _scene: Node3D
var _it: Node
var _router: Node
var _bus: Node
var _director: Node
var _cl: Node
var _mon_vp: Node
var _stage: Node
var _station: Node

var _elapsed := 0.0
var _started := false
var _blocked := ""


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M8] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_it = _scene.get_node_or_null("Main/Interactor")
	_router = root.get_node_or_null("InputRouter")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	if _it == null or _router == null or _bus == null or _director == null:
		push_error("[M8] 场景或单例缺失：interactor=%s router=%s bus=%s director=%s"
			% [str(_it), str(_router), str(_bus), str(_director)])
		_fail += 1
	_bus.connect("step_blocked", Callable(self, "_on_step_blocked"))


func _process(delta: float) -> bool:
	_elapsed += delta
	if _started:
		return false
	_started = true
	_run()
	return false


func _on_step_blocked(reason: String) -> void:
	_blocked = reason


func _run() -> void:
	# 等两个物理帧：占位交互物的 Area 形状要进物理空间之后射线才查得到
	await physics_frame
	await physics_frame

	_station = _scene.get_node_or_null("Main/Station")
	var hud: Node = _scene.get_node_or_null("Main/HUD")
	_cl = hud.call("get_checklist") if hud != null else null
	_stage = _scene.get_node_or_null("Main/PatientStage")
	var mon: Node = _scene.get_node_or_null("Main/Equipment/MonitorDisplay")
	_mon_vp = mon.get_node_or_null("Viewport") if mon != null else null

	# 动画压到最短：headless 下 delta 走得比真实时间慢
	_station.set("pick_time", 0.01)
	# M27：扫描出库是三段动画，验收里压到毫秒级（否则每轮多等 1.5 s）
	_station.set("place_time", 0.02)
	_station.set("scan_time", 0.02)
	_station.set("pack_time", 0.03)
	# 患者由 M9 的 PatientStage 驱动，时长在它身上
	_stage.set("slide_in_time", 0.01)
	_stage.set("slide_out_time", 0.01)
	_director.set("loop_delay", 0.02)

	print("=== M8 验收检查 ===")
	_check_flow_table()
	_check_initial_state()
	await _check_gate()
	await _check_round_trip("第一轮")
	var snap1: Dictionary = _snapshot()
	await _check_round_trip("第二轮")
	var snap2: Dictionary = _snapshot()
	_check_rounds_identical(snap1, snap2)
	await _check_reset_midway()
	await _check_ghost_advance()
	await _check_reentry()

	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------------------------ 迁移表

func _check_flow_table() -> void:
	print("[迁移表] T8.1 8 步闭合，每步都有出口")
	var consts: Dictionary = (_director.get_script() as Script).get_script_constant_map()
	var flow: Dictionary = consts.get("FLOW", {})
	_expect(flow.size() == 8, "FLOW 有 8 条", "实际 %d" % flow.size())

	# 沿「每行第一个出口」走一遍主路径：必须 8 步不重复并回到 IDLE。
	# 第 5 步有两个出口（放下 → 取药；拦截 → 待机），主路径取放下那条。
	var seen: Array[int] = [STEP_IDLE]
	var cur := STEP_IDLE
	for i in 9:
		var row: Dictionary = flow.get(cur, {})
		var accept: Dictionary = row.get("accept", {})
		if accept.is_empty():
			break
		cur = int(accept.values()[0])
		if cur == STEP_IDLE:
			break
		seen.append(cur)
	_expect(cur == STEP_IDLE, "主路径走 8 步后回到 IDLE", "停在 %d" % cur)
	var uniq: Dictionary = {}
	for st in seen:
		uniq[st] = true
	# 主路径是 7 步：第 7 步（告知用法）是并发格，不在单线上。
	var conc: Dictionary = consts.get("CONCURRENT", {})
	var conc_steps: Array = []
	for k: int in conc.keys():
		for v: int in conc[k]:
			conc_steps.append(v)
	_expect(uniq.size() == 7 and conc_steps.has(6),
		"主路径 7 步 + 告知用法为并发格（共 8 步）", "%d 步 / 并发 %s" % [uniq.size(), str(conc_steps)])

	var bad_accept: Array[String] = []
	var labels: Dictionary = consts.get("ACTION_LABELS", {})
	for st: int in flow.keys():
		var row: Dictionary = flow[st]
		var accept: Dictionary = row.get("accept", {})
		# NOTIFY 是并发格，没有独立出口 —— 唯一允许空 accept 的一步
		if accept.is_empty() and st != 6:
			bad_accept.append("%d 无接受动作" % st)
		for a in accept.keys():
			if not labels.has(a):
				bad_accept.append("%d 的动作 %s 无中文名" % [st, String(a)])
		for a in row.get("in_place", []):
			if not labels.has(a):
				bad_accept.append("%d 的原地动作 %s 无中文名" % [st, String(a)])
	_expect(bad_accept.is_empty(), "每步都有出口且动作都有中文名",
		", ".join(bad_accept))


func _check_initial_state() -> void:
	print("[初值] 启动即待机，占位物就位")
	_expect(_step() == STEP_IDLE, "current_step = IDLE", str(_step()))
	_expect(int(_cl.call("item_count")) == 0, "清单为空", str(_cl.call("item_count")))
	_expect(not _has_patient(), "患者未生成")
	_expect(_boxes_in_slots() == 3, "3 个药盒在柜中", str(_boxes_in_slots()))


# -------------------------------------------------------------------- 门禁

func _check_gate() -> void:
	print("[门禁] 待机时提交「交付」应被拒绝")
	_expect(not bool(_director.call("is_action_allowed", &"deliver")),
		"is_action_allowed(deliver) = false")
	_blocked = ""
	var ok: bool = bool(_director.call("request", &"deliver"))
	_expect(not ok, "request(deliver) 返回 false")
	_expect(_blocked != "", "step_blocked 已发射", "文案「%s」" % _blocked)
	_expect(_step() == STEP_IDLE, "步骤未变", str(_step()))
	await process_frame


# ------------------------------------------------------- 完整一轮（8 步 + 循环）

func _check_round_trip(tag: String) -> void:
	print("[流程] %s：按 F 推进 8 步并回到待机" % tag)

	# 1 待机 → 叫号。这一条必须在「按下那一帧」断言：滑入时长被压到 0.01 s，
	# 只要 await 过一帧，患者就已经到位、步骤已经是 2 了。
	await physics_frame
	_press_f_now()
	_expect(_step() == STEP_CALL, "F · 叫号 → 1 叫号", _step_name())

	# 2 叫号 → 患者就位（M9 的滑入完成发 patient_arrived）
	await _wait_step(STEP_ARRIVE, 3000)
	_expect(_step() == STEP_ARRIVE, "患者滑入完成 → 2 患者就位", _step_name())
	_expect(_has_patient(), "患者已出现")

	# 3 患者就位 → 取清单：清单落窗台是**自动**的（rx_placed），不需要按 F
	await _wait_step(STEP_TAKE_RX, 3000)
	_expect(_step() == STEP_TAKE_RX, "清单落窗台 → 3 取清单（自动）", _step_name())
	_expect(int(_cl.call("item_count")) == 3, "清单渲染出 3 项", str(_cl.call("item_count")))

	# 4 取清单 → 核对姓名
	await _press_f()
	_expect(_step() == STEP_VERIFY_ID, "F · 取清单 → 4 核对姓名", _step_name())

	# 5 核对姓名 → 取药（放下清单）
	await _press_f()
	_expect(_step() == STEP_PICK, "F · 放下清单 → 5 取药", _step_name())

	# 6 取药：三盒逐个取，**取满不会自动推进** —— 本步的出口是扫描出库
	for i in 3:
		await _press_f()
		_expect(_boxes_in_slots() == 2 - i, "第 %d 次取药 → 柜中剩 %d 盒" % [i + 1, 2 - i],
			str(_boxes_in_slots()))
	_expect(_step() == STEP_PICK, "三盒取完仍停在取药（等扫描出库）", _step_name())

	# 7 扫描出库 → 交付（本步的出口）
	# M27：一个动作三段动画（飞行 / 扫描 / 打包），步骤条演完才动
	await _press_f()
	await _wait_step(STEP_DELIVER, 6000)
	_expect(_step() == STEP_DELIVER, "F · 扫描出库（三段动画后）→ 8 交付", _step_name())
	_expect(_screen_status().contains("发药完成"), "屏幕切到「发药完成」", _screen_status())

	# 8 交付 → 延迟 → 回到第 1 步
	await physics_frame
	_press_f_now()
	_expect(bool(_director.call("is_pending")), "交付后进入循环间隔", str(_step()))
	await _wait_step(STEP_IDLE, 3000)
	_expect(_step() == STEP_IDLE, "间隔结束 → 回到 1 待机", _step_name())
	_expect(not bool(_director.call("is_pending")), "间隔已清")

	# 复位后的四项状态
	_expect(int(_cl.call("item_count")) == 0, "清单已清空", str(_cl.call("item_count")))
	_expect(not _has_patient(), "患者已移除")
	_expect(_boxes_in_slots() == 3, "药盒全部回柜", "%d / 3" % _boxes_in_slots())
	_expect(_screen_status().contains("等待患者"), "屏幕复位", _screen_status())

	# M14：回到待机 REVIEW_DELAY 后会打开复盘页。下一轮开始前必须先关掉它。
	await _skip_review()


func _check_rounds_identical(a: Dictionary, b: Dictionary) -> void:
	print("[一致性] 第二轮与第一轮的状态快照")
	var diff: Array[String] = []
	for k: String in a.keys():
		if str(a[k]) != str(b[k]):
			diff.append("%s: %s ≠ %s" % [k, str(a[k]), str(b[k])])
	_expect(diff.is_empty(), "两轮快照完全一致",
		", ".join(diff) if not diff.is_empty() else "%d 个字段" % a.size())


# ------------------------------------------------------------ 中途复位（T8.4）

func _check_reset_midway() -> void:
	print("[复位] 取药途中 reset()")
	await _advance_to(STEP_PICK)
	await _press_f()
	await _press_f()
	# 药盒飞行靠 Tween，推进一帧再读位置，否则读到的是「还没开始飞」
	await process_frame
	_expect(int(_cl.call("checked_count")) == 2, "已勾 2 项", str(_cl.call("checked_count")))
	_expect(_boxes_in_slots() == 1, "1 个药盒还在柜中", str(_boxes_in_slots()))

	_director.call("reset")
	await process_frame
	_expect(_step() == STEP_IDLE, "复位 → 待机", _step_name())
	_expect(int(_cl.call("item_count")) == 0 and int(_cl.call("checked_count")) == 0,
		"清单清空", "%d / %d" % [int(_cl.call("checked_count")), int(_cl.call("item_count"))])
	_expect(_boxes_in_slots() == 3, "药盒全部回柜", "%d / 3" % _boxes_in_slots())
	_expect(not _has_patient(), "患者已移除")
	_expect(_screen_status().contains("等待患者"), "屏幕复位", _screen_status())


## 循环间隔期间复位，2.5 s 后不允许出现「幽灵推进」。
## 这是现场最容易翻车的一处：讲解时按了复位，几秒后流程自己往前走了一步。
func _check_ghost_advance() -> void:
	print("[幽灵推进] 循环间隔中 reset()，间隔到期不得自己推进")
	_director.set("loop_delay", 0.30)
	await _advance_to(STEP_DELIVER)
	await _press_f()                      # 交付 → 进入 0.3 s 间隔
	_expect(bool(_director.call("is_pending")), "间隔进行中")

	_director.call("reset")
	await process_frame
	_expect(_step() == STEP_IDLE and not bool(_director.call("is_pending")),
		"复位立即生效", _step_name())

	# 等到远超间隔时长，再确认流程没动
	await _wait_seconds(0.6)
	_expect(_step() == STEP_IDLE, "间隔到期后仍是待机（无幽灵推进）", _step_name())
	_director.set("loop_delay", 0.02)


# -------------------------------------------------------------- 防重入（T10.8）

func _check_reentry() -> void:
	print("[防重入] 取药步同一帧连按两次 F")
	await _advance_to(STEP_PICK)
	var before: int = int(_cl.call("checked_count"))
	# 先清空守卫：不清的话上一动作留下的 150 ms 窗口会把第一下也吞掉，
	# 测出来的就是「两次都没执行」，而不是「第二次被拦」
	_it.call("reset_guard")
	_press_f_raw()
	_press_f_raw()
	await process_frame
	var after: int = int(_cl.call("checked_count"))
	_expect(after == before + 1, "只取走一盒", "%d → %d" % [before, after])
	_director.call("reset")
	await process_frame


# -------------------------------------------------------------------- helpers

## 从待机一路推进到指定步骤（走真实动作，不跳表）
func _advance_to(target: int) -> void:
	if _step() != STEP_IDLE:
		_director.call("reset")
		await process_frame
	while _step() != target:
		match _step():
			STEP_IDLE:
				await _aim_press(_node_pos("CallPanelHit"))
			STEP_CALL:
				await _wait_step(STEP_ARRIVE, 3000)
			STEP_ARRIVE:
				await _wait_step(STEP_TAKE_RX, 3000)
			STEP_TAKE_RX, STEP_VERIFY_ID:
				# M24：纸有三个子态（窗台 / 桌面 / 举起）。同一张纸按三次：
				# 取清单 → 举起 → 放下。循环每转一圈按一次，状态自己会往前走
				await _press_paper()
			STEP_PICK:
				# 取药步的出口是扫描出库；取满三盒后按扫描台
				var b: Node3D = _pending_box()
				if b != null:
					await _aim_press(b.global_position)
				else:
					await _aim_press(_node_pos("ScannerHit"))
			STEP_DELIVER:
				await _aim_press(_node_pos("DeliveryHit"))
			_:
				return
		# 防止某一步卡住导致死循环
		if _step() == target:
			return


func _snapshot() -> Dictionary:
	var actor: Node = _stage.call("get_current_actor")
	var p: Vector3 = actor.global_position if actor != null else Vector3.ZERO
	return {
		"step": _step(),
		"items": int(_cl.call("item_count")),
		"checked": int(_cl.call("checked_count")),
		"patient_present": _has_patient(),
		"patient_pos": str(p.snapped(Vector3(0.001, 0.001, 0.001))),
		"boxes_in_slots": _boxes_in_slots(),
		"screen": _screen_status(),
		"pending": bool(_director.call("is_pending")),
	}


func _step() -> int:
	return int(_director.get("current_step"))


func _step_name() -> String:
	return String(_director.call("step_name"))


func _has_patient() -> bool:
	return _stage.call("get_current_actor") != null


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


## 仍在柜中的药盒数。用 is_taken 而不是比较坐标：
## 刚取走的盒子在第一帧还停在原位，比坐标会把它算成「还在柜中」
func _boxes_in_slots() -> int:
	var n := 0
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b) and not bool(b.call("is_taken")):
			n += 1
	return n


## 某个交互代理的世界位置（按节点名找，找不到返回原点）
func _node_pos(n: String) -> Vector3:
	var p: Node3D = _station.get_node_or_null(n) as Node3D
	return p.global_position if p != null else Vector3.ZERO


## 柜中第一盒还没被取的药（取药步的「下一盒」）
func _pending_box() -> Node3D:
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b) and not bool(b.call("is_taken")):
			return b as Node3D
	return null


## 把视线对准世界坐标（yaw / pitch 都从「相机 → 目标」算，不写死角度）
func _aim(pos: Vector3) -> void:
	var rig: Node = _scene.get_node_or_null("Main/CameraRig")
	var cam: Camera3D = rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


## 对准 + 刷新目标 + 按 F（F 现在执行的是「中心射线对准的那个物件」）
func _aim_press(pos: Vector3) -> void:
	_aim(pos)
	# 相机是**平滑**转过去的（camera_rig 的指数平滑），只等一帧射线还在半路，
	# 表现为「对准了但按 F 没反应」。等 12 帧让角度收敛。
	for i in 12:
		await process_frame
	_it.call("refresh")
	await _press_f()


## 纸质清单的按键（M24）。举起态下纸在自己的 `_input()` 里消费 F，
## 而 `_press_f()` 直接调 InputRouter，绕过了视口分发 —— 必须走真实输入链路
func _press_paper() -> void:
	var n: Node3D = _station.get_node_or_null("RxPaperHit") as Node3D
	if n == null:
		_expect(false, "找到纸质清单代理")
		return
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


func _press_f() -> void:
	# 先等一个物理帧：步骤切换会改占位交互物的碰撞层，
	# 层变更要到下一次物理步进才对射线生效，不等就会「按了没反应」
	await physics_frame
	_press_f_now()
	await physics_frame


## 只按下、不等待。需要在「按下那一帧」就断言状态的地方用它 ——
## 一旦 await 过一帧，滑入 Tween 或循环定时器可能已经推进，断言看到的是下一状态。
func _press_f_now() -> void:
	_it.call("reset_guard")
	_press_f_raw()


## 不重置防重入窗口的裸按键 —— 同一帧连按两次用的就是它
func _press_f_raw() -> void:
	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	# 与 setup_project_baseline.gd 一致：必须显式 -1，否则匹配不上
	e.device = -1
	e.pressed = true
	_router.call("_input", e)


func _wait_step(target: int, max_frames: int) -> void:
	var n := 0
	while _step() != target and n < max_frames:
		await process_frame
		n += 1


## 按「模拟时间」等待，而不是按帧数：
## headless 下 delta 与真实时间脱钩，数帧等不到定时器。
func _wait_seconds(sec: float, max_frames: int = 20000) -> void:
	var t0 := _elapsed
	var n := 0
	while _elapsed - t0 < sec and n < max_frames:
		await process_frame
		n += 1


## M14：关掉本轮复盘页。回到待机 REVIEW_DELAY 后它会自动打开，
## 脚本要继续跑就得先关（与真人操作一致：看完复盘按 F 继续）。
##
## 不能直接调 dismiss_review 了事：页面还没开出来时它返回 false，
## 0.3 s 的最小停留也会挡。所以先等它开，再等过防抖。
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
