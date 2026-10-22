extends SceneTree
## M16 验收检查：步骤指引（箭头 + 文字）
##
## 验收项（DESIGN_V2 §M16）：
##   1. 8 步逐一进入，标记指向该步目标
##   2. 目标在画面外 → 边缘箭头 + 方向文字；转到画面内 → 切 3D 标记
##   3. 对准后指引消失、交互提示出现
##   4. 取药步指向「下一盒未取」，取一盒后自动改指下一盒
##   5. 复盘阶段无指引
##   6. 不遮挡准星与提示（层级与位置断言）
##
## 全部走真实场景（dev_m16 实例化 main.tscn）：目标是真实的叫号面板、药盒、交付区，
## 没有替身。步骤切换用 `Director.jump_to()`（验收专用入口），
## 对准与按键走真实链路 InputRouter → Interactor。
##
## ⚠️ 同 verify_m5–m15：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m16.gd

const SCENE_PATH := "res://dev/dev_m16.tscn"

## M22 重排后的 8 步（编号与 Director.Step 一致）。
## 这里故意写死数字而不是引用 Director.Step：`--script` 模式下引用编译期常量
## 会提前编译 director.gd，autoload 还没注册，报「Identifier not found: EventBus」。
const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_VERIFY_ID := 4
const STEP_PICK := 5
const STEP_DELIVER := 7

## 每步的期望目标与文案。与 StepGuide 的目标表一一对应 ——
## 这张表是「契约的副本」，故意写死：从被测代码里读期望值等于自己验自己。
const EXPECT := [
	{"step": STEP_IDLE, "node": "CallPanelHit", "text": "叫号", "moving": false},
	{"step": STEP_CALL, "node": "PatientActor", "text": "患者入场", "moving": true},
	{"step": STEP_ARRIVE, "node": "PatientActor", "text": "患者就位", "moving": false},
	{"step": STEP_TAKE_RX, "node": "RxPaperHit", "text": "取清单", "moving": false},
	{"step": STEP_VERIFY_ID, "node": "RxPaperHit", "text": "核对姓名", "moving": false},
	{"step": STEP_PICK, "node": "drug_1", "text": "取药（第 1/3 盒）", "moving": false},
	{"step": STEP_DELIVER, "node": "DeliveryHit", "text": "交付", "moving": false},
]

var _fail := 0
var _scene: Node3D
var _guide: Node
var _hud: Node
var _station: Node
var _stage: Node
var _rig: Node
var _it: Node
var _bus: Node
var _director: Node
var _router: Node

var _elapsed := 0.0
var _started := false
var _guide_signals := 0


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M16] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_guide = _scene.get_node_or_null("Main/StepGuide")
	_hud = _scene.get_node_or_null("Main/HUD")
	_station = _scene.get_node_or_null("Main/Station")
	_stage = _scene.get_node_or_null("Main/PatientStage")
	_rig = _scene.get_node_or_null("Main/CameraRig")
	_it = _scene.get_node_or_null("Main/Interactor")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	_router = root.get_node_or_null("InputRouter")
	if _guide == null or _hud == null or _station == null or _director == null:
		push_error("[M16] 场景或单例缺失：guide=%s hud=%s station=%s director=%s"
			% [str(_guide), str(_hud), str(_station), str(_director)])
		_fail += 1
	if _bus != null:
		_bus.connect("step_guide_changed", Callable(self, "_on_guide_signal"))


func _process(delta: float) -> bool:
	_elapsed += delta
	if _started:
		return false
	_started = true
	_run()
	return false


func _on_guide_signal(_active: bool, _side: int, _text: String,
		_target_is_patient: bool) -> void:
	_guide_signals += 1


func _run() -> void:
	await physics_frame
	await physics_frame

	print("=== M16 验收检查 ===")
	_check_wiring()
	await _check_steps()
	await _check_edge()
	await _check_aimed()
	await _check_priority()
	await _check_dynamic()
	await _check_review()
	await _check_reset_sync()
	_check_dedup()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# -------------------------------------------------------------------- 装配

func _check_wiring() -> void:
	print("[装配] 节点、标记与信号")
	_expect(_guide.get_parent() != null and String(_guide.get_parent().name) == "Main",
		"StepGuide 挂在 Main 下（与 Station 同级）")
	_expect(_guide.get_node_or_null("PrimaryMarker") != null, "存在主标记 PrimaryMarker")
	_expect(_guide.get_node_or_null("SecondaryMarker") != null, "存在次标记 SecondaryMarker")

	# 标记不得参与交互射线：它是「提示」，不是「可点的东西」。
	# 有碰撞体的话，它自己会挡住它正在指的那个目标。
	var colliders := 0
	for m in ["PrimaryMarker", "SecondaryMarker"]:
		var n: Node = _guide.get_node_or_null(m)
		if n == null:
			continue
		for c in n.get_children():
			if c is CollisionShape3D or c is Area3D or c is StaticBody3D:
				colliders += 1
	_expect(colliders == 0, "标记不带碰撞体（不挡交互射线）", "%d 个" % colliders)

	# 标记在暗处要看得见：UNSHADED + 自发光
	var cone: Node = _guide.get_node_or_null("PrimaryMarker/Arrow")
	var mat: Object = (cone as MeshInstance3D).material_override if cone != null else null
	var sm: StandardMaterial3D = mat as StandardMaterial3D
	_expect(sm != null and sm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED,
		"标记材质 UNSHADED")
	_expect(sm != null and sm.emission_enabled and sm.emission_energy_multiplier >= 1.0,
		"标记自发光 ≥ 1.0", "%.2f" % (sm.emission_energy_multiplier if sm != null else 0.0))

	# 3D 文本必须显式赋 SystemFont（DESIGN_V2 §5.2-B3）
	var lbl: Node = _guide.get_node_or_null("PrimaryMarker/Text")
	var f: Object = (lbl as Label3D).font if lbl != null else null
	_expect(f is SystemFont, "标记文字用 SystemFont（与 UI 同源）")
	_expect(lbl != null and (lbl as Label3D).billboard == BaseMaterial3D.BILLBOARD_ENABLED,
		"标记文字始终朝向相机（billboard）")


# --------------------------------------------------- 逐步骤指向（验收 ①）

func _check_steps() -> void:
	print("[指向] 8 步逐一进入，标记指向该步目标")
	for row: Dictionary in EXPECT:
		var step: int = int(row["step"])
		_director.call("jump_to", step, "M16 验收")
		await process_frame
		await process_frame

		var target: Object = _guide.call("primary_target")
		_expect(target != null and _target_key(target) == String(row["node"]),
			"%s 目标 = %s" % [_step_name(step), String(row["node"])],
			_target_key(target))

		# 看向目标附近（不精确对准），让「在画面内」这条判定成立
		if target != null:
			_look_near(_pos_of(target, bool(row["moving"])))
			await physics_frame
			_it.call("refresh")
			_guide.call("refresh")
			await process_frame

		var st: Dictionary = _guide.call("state")
		_expect(bool(st.get("active", false)), "%s 有指引" % _step_name(step))
		_expect(bool(st.get("marker_visible", false)), "%s 3D 标记可见" % _step_name(step))
		_expect(int(st.get("side", -9)) == 0, "%s 目标在画面内 → 无边缘箭头" % _step_name(step),
			str(st.get("side", -9)))
		_expect(String(st.get("text", "")) == String(row["text"]),
			"%s 文案 = %s" % [_step_name(step), String(row["text"])],
			String(st.get("text", "")))

		# 标记必须**抬在目标上方**：压在目标上会挡住玩家最需要看清的那一小块
		if target != null:
			var tp: Vector3 = _pos_of(target, bool(row["moving"]))
			# 患者目标的锚点在脚下（y=0），标记却抬在头顶上方 ——
			# 直接相减会得到 1.8 m 这种「抬升」。判据要按头顶算。
			# 患者目标：ARRIVE 时锚点在脚下（要按头顶算）；CALL 时患者还没生成，
			# 指引落在入口点（y≈0）上方 0.24 m —— 那种情况不能再加身高。
			if String(row["node"]) == "PatientActor" and tp.y < 0.1:
				# M30 起角色身高 1.607–1.837 m，不能写死 1.62 ——
				# 写死会让高个子模型超出 0.42 的上界（实测 0.431 就红）
				tp.y += _actor_height()
			var mp: Vector3 = _guide.call("marker_position", 0)
			var dy: float = mp.y - tp.y
			var tol: float = 0.12 if bool(row["moving"]) else 0.01
			var flat: float = Vector2(mp.x - tp.x, mp.z - tp.z).length()
			_expect(dy > 0.10 and dy < 0.42, "%s 标记抬升 0.10–0.42 m" % _step_name(step),
				"%.3f" % dy)
			_expect(flat < tol, "%s 标记在目标正上方（水平偏移 < %.0f cm）"
				% [_step_name(step), tol * 100.0], "%.3f m" % flat)

	# 交付步：两个标记（告知是可选动作，只指交付区等于暗示「跳过也没事」）
	_director.call("jump_to", STEP_DELIVER, "M16 验收")
	_look_near(_anchor("DeliveryArea"))
	await physics_frame
	_guide.call("refresh")
	await process_frame
	var st2: Dictionary = _guide.call("state")
	# 次标记指向喇叭（SpeakerHit）。喇叭是 M26 的物件，本模块落地时它还不存在 ——
	# 目标表里写了但解析不到节点，指引会正确地跳过。所以判据分两态：
	#   有喇叭 → 必须是 2 个目标（交付 + 告知）
	#   没喇叭 → 只能 1 个，且不能凭空画出一个指向空气的次标记
	var has_speaker := _station.get_node_or_null("SpeakerHit") != null
	if has_speaker:
		_expect(int(st2.get("targets", 0)) == 2, "交付步有 2 个目标", str(st2.get("targets", 0)))
		_expect(bool(st2.get("secondary_visible", false)), "次标记（告知用法）可见")
		_expect(String(_guide.call("marker_text", 1)) == "告知用法（可选）", "次标记文案",
			String(_guide.call("marker_text", 1)))
		var sec_target: Node = _guide.get_node_or_null("SecondaryMarker")
		_expect(sec_target != null and sec_target.visible, "次标记节点存在且可见")
	else:
		_expect(int(st2.get("targets", 0)) == 1,
			"喇叭未落地（M26）→ 只有 1 个目标，不画指向空气的次标记",
			str(st2.get("targets", 0)))
		_expect(not bool(st2.get("secondary_visible", true)), "次标记不显示")


# --------------------------------------------- 画面外 → 边缘箭头（验收 ②）

func _check_edge() -> void:
	print("[边缘] 目标转出画面 → 箭头 + 文字；转回 → 3D 标记")
	# 第三轮没有「扫描处方」步：改用「取清单」—— 清单在窗台（z≈-1.2），
	# 背对药柜时同样在画面外，判据完全同构。
	_director.call("jump_to", STEP_TAKE_RX, "M16 验收")
	await process_frame

	# 背对扫描仪（正对药柜）
	_rig.call("set_view_deg", 180.0, 0.0)
	await physics_frame
	_it.call("refresh")
	_guide.call("refresh")
	await process_frame

	var st: Dictionary = _guide.call("state")
	_expect(int(st.get("side", 0)) != 0, "目标在画面外 → 给出方向", str(st.get("side", 0)))
	_expect(not bool(st.get("marker_visible", true)), "目标在画面外 → 3D 标记隐藏")
	_expect(bool(_hud.call("is_step_guide_visible")), "HUD 边缘箭头显示")
	var txt: String = String(_hud.call("step_guide_text"))
	_expect(txt.contains("转身"), "边缘文案含方向词「转身」", txt)
	_expect(txt.contains("取清单"), "边缘文案含动作「取清单」", txt)

	# 转回来（看向窗台上的清单）
	_look_near(_paper_pos())
	await physics_frame
	_it.call("refresh")
	_guide.call("refresh")
	await process_frame
	var st2: Dictionary = _guide.call("state")
	_expect(int(st2.get("side", -9)) == 0, "转回画面内 → 方向归零", str(st2.get("side", -9)))
	_expect(bool(st2.get("marker_visible", false)), "转回画面内 → 3D 标记出现")
	_expect(not bool(_hud.call("is_step_guide_visible")), "转回画面内 → 边缘箭头收起")


# ----------------------------------------------- 对准 → 指引退场（验收 ③）

func _check_aimed() -> void:
	print("[交接] 对准目标后指引退场，交互提示接上")
	_director.call("jump_to", STEP_IDLE, "M16 验收")
	await process_frame

	var panel: Node3D = _station.get_node_or_null("CallPanelHit") as Node3D
	_expect(panel != null, "存在叫号代理")
	if panel == null:
		return
	_face(panel.global_position)
	await physics_frame
	_it.call("refresh")
	_guide.call("refresh")
	await process_frame

	var st: Dictionary = _guide.call("state")
	_expect(not bool(st.get("active", true)), "已对准 → 指引收起")
	_expect(not bool(st.get("marker_visible", true)), "已对准 → 3D 标记隐藏")
	_expect(not bool(_hud.call("is_step_guide_visible")), "已对准 → 边缘箭头也不显示")
	var prompt: String = String(_hud.get_node("Root/Prompt").get("text"))
	_expect(prompt.contains("按 F"), "已对准 → 交互提示接上", prompt)


# --------------------------------------------- 与 M9 患者引导的优先级（⑤）

func _check_priority() -> void:
	print("[优先级] 两条边缘引导共存与抑制")
	# 先复位：上一段可能留下了演员，`_spawn` 会因「上一位尚未移除」而跳过，
	# 那一步就等不到 patient_arrived，断言会以「超时」的形式误报
	_director.call("reset")
	await process_frame

	# 走真实路径：叫号 → 等患者到位（M9 的引导在到位后才开始判定）
	_director.call("jump_to", STEP_CALL, "M16 验收")
	await _wait_step(STEP_ARRIVE, 6000)
	_expect(_step() == STEP_ARRIVE, "患者到位（真实滑入完成）", _step_name())

	# 第三轮的 ARRIVE 目标就是患者本身，两条引导不可能共存；
	# 切到「取清单」再验共存 —— 本步目标是窗台清单，患者仍站在窗口。
	_director.call("jump_to", STEP_TAKE_RX, "M16 验收")
	await process_frame

	# 背对窗口：患者不在画面 + 本步目标是处方单 → 两条引导应当共存
	_rig.call("set_view_deg", 180.0, 0.0)
	await physics_frame
	_it.call("refresh")
	_guide.call("refresh")
	await process_frame
	_expect(bool(_hud.call("is_patient_guidance_visible")),
		"目标不是患者时，M9 的患者引导保留")
	_expect(bool(_hud.call("is_step_guide_visible")), "同时步骤指引也在")
	var hp: float = float(_hud.call("guide_anchor_ratio", "patient"))
	var hs: float = float(_hud.call("guide_anchor_ratio", "step"))
	_expect(not is_equal_approx(hp, hs), "两条引导纵向错开", "%.2f vs %.2f" % [hp, hs])
	_expect(hs < hp, "步骤指引在患者引导上方", "%.2f < %.2f" % [hs, hp])

	# 合成一次「本步目标就是患者」：M9 的引导必须让位。
	# 为什么用合成信号而不是真实步骤：CALL_PATIENT 的终点就是患者到位，
	# 而 M9 的引导在到位后才开始判定 —— 真实链路里两者几乎不重叠。
	# 这条规则仍要验，因为一旦 M9 的判定时机改动，它就会立刻生效。
	_bus.emit_signal("patient_offscreen_changed", true, -1)
	_bus.emit_signal("step_guide_changed", true, -1, "患者入场", true)
	_expect(not bool(_hud.call("is_patient_guidance_visible")),
		"本步目标 = 患者时，M9 引导被抑制")
	_bus.emit_signal("step_guide_changed", true, -1, "扫描处方", false)
	_expect(bool(_hud.call("is_patient_guidance_visible")),
		"目标换回设备后，M9 引导恢复")


# ------------------------------------- 取药步动态目标（验收 ④）

func _check_dynamic() -> void:
	print("[动态] 取药步指向下一盒未取，取一盒后自动改指")
	_director.call("jump_to", STEP_PICK, "M16 验收")
	await process_frame
	var boxes: Array = _station.call("drug_boxes")
	if boxes.size() > 0:
		_look_near((boxes[0] as Node3D).global_position)
	await physics_frame
	_it.call("refresh")
	_guide.call("refresh")
	await process_frame

	_expect(boxes.size() == 3, "本轮 3 盒药", str(boxes.size()))
	var t1: Object = _guide.call("primary_target")
	_expect(t1 != null and _target_key(t1) == "drug_1", "初始指向第 1 盒",
		_target_key(t1))
	_expect(String(_guide.call("target_text")) == "取药（第 1/3 盒）", "文案 1/3",
		String(_guide.call("target_text")))

	# 取第 1 盒（走真实 F 链路）
	await _press_at((boxes[0] as Node3D).global_position)
	var t2: Object = _guide.call("primary_target")
	_expect(t2 != null and _target_key(t2) == "drug_2", "取走第 1 盒 → 改指第 2 盒",
		_target_key(t2))

	# 看向新目标再读标记位置：headless 的视口是正方形（100×100），
	# 横向半视场只有 37.5°，两个格位相差 35°，不转过去就会判成「画面外」
	_look_near((boxes[1] as Node3D).global_position)
	await physics_frame
	_it.call("refresh")
	_guide.call("refresh")
	await process_frame
	_expect(String(_guide.call("target_text")) == "取药（第 2/3 盒）", "文案 2/3",
		String(_guide.call("target_text")))

	# 标记要跟着挪到新格位，不能停在旧位置
	var mp: Vector3 = _guide.call("marker_position", 0)
	var bp: Vector3 = (boxes[1] as Node3D).global_position
	var flat: float = Vector2(mp.x - bp.x, mp.z - bp.z).length()
	var st: Dictionary = _guide.call("state")
	_expect(flat < 0.01 and bool(st.get("marker_visible", false)),
		"标记跟着挪到第 2 盒上方",
		"%.3f m · marker=%s box=%s side=%s vis=%s" % [flat, str(mp), str(bp),
			str(st.get("side")), str(st.get("marker_visible"))])

	await _press_at((boxes[1] as Node3D).global_position)
	_expect(String(_guide.call("target_text")) == "取药（第 3/3 盒）", "文案 3/3",
		String(_guide.call("target_text")))

	# 三盒取完：第三轮**不自动离开取药步** —— 本步的出口是「扫描出库」，
	# 药取完了但还没按扫描台，指引此时应该收起（没有下一盒可指），而不是指一个已飞走的盒子。
	await _press_at((boxes[2] as Node3D).global_position)
	await process_frame
	_guide.call("refresh")
	await process_frame
	_expect(_step() == STEP_PICK, "三盒取完仍停在取药（等扫描出库）", _step_name())
	var st_done: Dictionary = _guide.call("state")
	_expect(not bool(st_done.get("active", true)), "没有下一盒 → 指引收起")


# --------------------------------------------- 复盘阶段无指引（验收 ⑤）

func _check_review() -> void:
	print("[复盘] 复盘阶段不显示指引")
	_director.call("jump_to", STEP_DELIVER, "M16 验收")
	await process_frame
	_look_near(_anchor("DeliveryArea"))
	await physics_frame
	_guide.call("refresh")
	await process_frame
	_expect(bool(_guide.call("state").get("active", false)), "复盘前有指引")

	# 验收捷径：直接定格一条记录并开页（真实路径要等 3.4 s，等价但慢）
	_director.call("_archive_round")
	_director.call("enter_review")
	await process_frame
	var st: Dictionary = _guide.call("state")
	_expect(not bool(st.get("active", true)), "复盘阶段指引收起")
	_expect(not bool(st.get("marker_visible", true)), "复盘阶段无 3D 标记")
	_expect(not bool(_hud.call("is_step_guide_visible")), "复盘阶段无边缘箭头")

	await _wait_seconds(0.4)
	_expect(bool(_director.call("dismiss_review")), "复盘可关闭（过了最小停留）")
	await process_frame
	_expect(bool(_guide.call("state").get("active", false)), "关页后指引恢复")


# ------------------------------------------- 复位后 HUD 与指引不失联

## 这是一条**回归断言**，对应一个真实踩到的坑：
##
## HUD 订阅 `round_reset` 会把自己的引导状态清空；StepGuide 也订阅同一个信号重建目标。
## 若 StepGuide 沿用「状态没变就不广播」的去重缓存，复位后它认为状态没变、不重发，
## HUD 就永远停在清空态 —— 表现为「按 R 复位后边缘箭头再也不出现」，
## 而 StepGuide 自己的 state() 一切正常（截图时才看出来）。
func _check_reset_sync() -> void:
	print("[复位] HUD 与指引状态不失联")
	_director.call("jump_to", STEP_TAKE_RX, "M16 验收")
	_rig.call("set_view_deg", 180.0, 0.0)
	await physics_frame
	_it.call("refresh")
	_guide.call("refresh")
	await process_frame
	_expect(bool(_hud.call("is_step_guide_visible")), "复位前边缘箭头显示")

	var before := _guide_signals
	_director.call("reset")
	await process_frame
	_expect(_guide_signals > before, "复位后重新广播（没有沿用去重缓存）",
		"%d → %d" % [before, _guide_signals])

	# 复位后回到待机，目标是叫号面板；背对它让目标出画，箭头必须重新出现
	_rig.call("set_view_deg", 180.0, 0.0)
	await physics_frame
	_it.call("refresh")
	_guide.call("refresh")
	await process_frame
	_expect(bool(_hud.call("is_step_guide_visible")),
		"复位后边缘箭头仍会出现（HUD 未停在清空态）")


# ------------------------------------------------- 信号去重（工程约束）
func _check_dedup() -> void:
	print("[去重] 状态不变时不重复广播")
	_director.call("jump_to", STEP_IDLE, "M16 验收")
	_look_near(_anchor("CallPanel") + Vector3(0.0, 0.05, 0.0))
	_it.call("refresh")
	_guide.call("refresh")
	var n0 := _guide_signals
	_guide.call("refresh")
	_guide.call("refresh")
	_expect(_guide_signals == n0, "状态未变 → 不重复发信号",
		"%d → %d" % [n0, _guide_signals])


# -------------------------------------------------------------------- 工具

func _step() -> int:
	return int(_director.get("current_step"))


func _step_name(step: int = -1) -> String:
	return String(_director.call("step_name", step))


## 目标的「期望名」：药盒按 `id` 比，其余按节点名比。
##
## 为什么不比 `name`：药盒是程序化生成的，`round_reset` 重建时上一轮的盒子
## 还在树上排队释放，同名会被 Godot 自动改成 `@Area3D@N`。
## `id`（`drug_1`）由 DrugBox.setup 赋值，与重建次数无关。
func _target_key(target: Object) -> String:
	if target == null:
		return "null"
	var id: Variant = target.get("id")
	if id != null and String(id).begins_with("drug_"):
		return String(id)
	return String(target.get("name"))


## 窗台清单代理的位置（M22 起没有「扫描处方」步，边缘箭头用它当画面外目标）
func _paper_pos() -> Vector3:
	var p: Node3D = _station.get_node_or_null("RxPaperHit") as Node3D
	return p.global_position if p != null else _anchor("DeliveryArea")


func _anchor(n: String) -> Vector3:
	var m: Node3D = _scene.get_node_or_null("Main/Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


## 当前角色的身高（米）。没有患者时退回 V2 的 1.62
func _actor_height() -> float:
	var a: Node = _stage.call("get_current_actor") if _stage != null else null
	if a != null and a.has_method("get_height"):
		return float(a.call("get_height"))
	return 1.62


func _pos_of(target: Object, moving: bool) -> Vector3:
	var n: Node3D = target as Node3D
	if n == null:
		return Vector3.ZERO
	if moving and n.has_method("get_head_position"):
		var h: Vector3 = n.call("get_head_position")
		return h
	return n.global_position


## 把视线对准某个世界坐标：yaw 与 pitch 都从「相机 → 目标」算，不写死角度
func _face(pos: Vector3) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


## 看向目标附近但**不对准**它。
##
## 验收要的是「目标在画面内」，不是「已对准」—— 对准会让指引按设计退场（验收 ③），
## 两者互相抵消。
##
## 偏移量加在**俯仰**上而不是偏航上，两个原因：
##   1. 代理体是宽扁的（叫号面板 0.26 × 0.20 m，在 0.5 m 处横向半角 15°），
##      偏航 8° 根本打不空，射线仍会命中它；
##   2. 患者站在画面偏右 42° 处，再往右偏 24° 就出画了；往上偏不会。
## 垂直半视场 37.5°，抬 20° 仍在内缩框内，且大于所有代理体的纵向半角（最大 11°）。
func _look_near(pos: Vector3, off_deg: float = 20.0) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())) + off_deg)


func _press_at(pos: Vector3) -> void:
	await physics_frame
	_face(pos)
	_it.call("refresh")
	_it.call("reset_guard")
	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	# 与 setup_project_baseline.gd 一致：必须显式 -1，否则匹配不上
	e.device = -1
	e.pressed = true
	_router.call("_input", e)
	await physics_frame
	await physics_frame


func _wait_step(target: int, max_frames: int = 600) -> void:
	var n := 0
	while _step() != target and n < max_frames:
		await process_frame
		n += 1


func _wait_seconds(sec: float, max_frames: int = 20000) -> void:
	var t0 := _elapsed
	var n := 0
	while _elapsed - t0 < sec and n < max_frames:
		await process_frame
		n += 1


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
