extends SceneTree
## M21 集成验收：需求 §11 十条 + 三轮完整彩排
##
## 这个脚本不重复各模块自己的断言（M1–M20 已经覆盖到部件级），
## 它只回答一个问题：**整条链路串起来之后，需求验收标准还成立吗**。
##
## 分工：
##   M1–M20  部件级 —— 相机限位、交互契约、流程迁移、UI 渲染、音效参数…
##   M21     系统级 —— 需求 §11 十条逐条、三轮彩排状态一致、面板与音效协同
##
## ⚠️ 同 verify_m5–m20：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m21.gd

const DEV_SCENE := "res://dev/dev_m21.tscn"
const EXE_PATH := "res://build/windows/MedScene.exe"

## Director.Step / Phase 的枚举值（--script 模式下不引用枚举）
const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_VERIFY_ID := 4
const STEP_PICK := 5
const STEP_DELIVER := 7
const PHASE_REVIEW := 1

## 与 Director / PatientStage 的常量保持一致（verify_m11/m14 有专门断言盯着它们）
const SLIDE_IN := 1.8
const LOOP_DELAY := 3.0
const REVIEW_DELAY := 0.4
const MIN_REVIEW_MS := 300
const DWELL := 1.5
## Station 的 place_time / deliver_time
const PLACE_TIME := 0.40
const DELIVER_TIME := 0.70
## M27 的扫描 + 打包两段（scan_time 0.50 + pack_time 0.60）
const PACK_TOTAL := 1.10

var _fail := 0
var _scene: Node3D
var _hud: Node
var _counsel: Node
var _review: Node
var _guide: Node
var _station: Node
var _signs: Node
var _rig: Node
var _audio: Node
var _bus: Node
var _director: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(DEV_SCENE)
	if packed == null:
		push_error("[M21] 无法加载 %s" % DEV_SCENE)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_hud = _scene.get_node_or_null("Main/HUD")
	_guide = _scene.get_node_or_null("Main/StepGuide")
	_station = _scene.get_node_or_null("Main/Station")
	_signs = _scene.get_node_or_null("Main/Signs")
	_rig = _scene.get_node_or_null("Main/CameraRig")
	_audio = root.get_node_or_null("AudioCue")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	if _hud == null or _guide == null or _station == null or _signs == null \
			or _rig == null or _audio == null or _bus == null or _director == null:
		push_error("[M21] 关键节点缺失")
		_fail += 1
		quit(1)


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await process_frame
	_counsel = _hud.call("get_counsel")
	_review = _hud.call("get_review")

	print("=== M21 集成验收（需求 §11 十条）===")
	_check_duration_budget()        # ①
	await _check_yaw_360()          # ②
	await _check_step_guides()      # ③
	_check_no_walk_no_hands()       # ⑧
	_check_static_signs()           # ⑩
	await _check_identity_and_decoy()  # ⑨

	print()
	print("=== 三轮完整彩排（含一次跳过告知）===")
	await _check_three_rounds()     # ④⑤⑥⑦ + 一致性

	_check_package()
	print()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------ ① 一轮含复盘 ≤ 10 分钟

## 不能真跑 10 分钟。这里验的是「**自动推进部分**占多少」——
## 需求 §9-5 明确「不设自动计时推进，全程等玩家操作」，
## 所以真正决定时长的是讲解，而不是引擎里的定时器。
##
## 自动部分 = 患者滑入 + 3 次药盒飞行 + 交付飞行 + 循环间隔 + 复盘延迟。
## 只要它远小于 600 s，剩下的就完全由人控 —— 讲快讲慢都不会「来不及」或「超时」。
func _check_duration_budget() -> void:
	print("[①] 时长预算")
	# 三次取药飞行 + 一次扫描打包 + 交付飞行（M27 起 checkout 自身要演 1.5 s）
	var flight := 3.0 * (PLACE_TIME + 0.05) + PACK_TOTAL + PLACE_TIME + DELIVER_TIME + 0.10
	var auto_total := SLIDE_IN + flight + LOOP_DELAY + REVIEW_DELAY
	_expect(auto_total <= 15.0,
		"自动推进总时长 ≤ 15 s（其余由讲解人控）", "%.1f s" % auto_total)
	_expect(auto_total / 600.0 <= 0.03,
		"自动部分占 10 min 预算 ≤ 3%", "%.1f%%" % (auto_total / 6.0))
	# 单步最长等待：loop_delay。超过 4 s 会让「讲完了但画面还没动」变得明显
	_expect(LOOP_DELAY <= 4.0, "最长单步自动等待 ≤ 4 s", "%.1f s" % LOOP_DELAY)
	# 复盘不自动关闭 —— 它是唯一「讲多久都行」的环节，也是时长失控的唯一风险点
	_expect(MIN_REVIEW_MS <= 1000,
		"复盘最小停留只做防抖，不构成阅读门槛", "%d ms" % MIN_REVIEW_MS)


# ------------------------------------------------ ② 偏航 360° 连续旋转

func _check_yaw_360() -> void:
	print("[②] 360° 连续旋转")
	_rig.call("reset_view")
	await process_frame

	# 直接设到 540° / 720°：若还有限位，这两个值会被裁回 ±180
	_rig.call("set_view_deg", 540.0, 0.0)
	await process_frame
	var s1: Dictionary = _rig.call("get_view_state")
	_expect(absf(float(s1["yaw_raw_deg"]) - 540.0) < 0.5,
		"偏航可到 540°（一圈半，无裁剪）", "%.1f°" % float(s1["yaw_raw_deg"]))
	_expect(absf(absf(float(s1["yaw_deg"])) - 180.0) < 0.5,
		"540° 显示值折回 ±180", "%.1f°" % float(s1["yaw_deg"]))

	_rig.call("set_view_deg", 720.0, 0.0)
	await process_frame
	var s2: Dictionary = _rig.call("get_view_state")
	_expect(absf(float(s2["yaw_raw_deg"]) - 720.0) < 0.5,
		"偏航可到 720°（两整圈）", "%.1f°" % float(s2["yaw_raw_deg"]))
	_expect(absf(float(s2["yaw_deg"])) < 0.5,
		"720° 显示值折回 0°（转满一圈与原地不动可区分）", "%.1f°" % float(s2["yaw_deg"]))

	# 反向：-540 也要能到。任意方向可达 = 不需要反向绕行
	_rig.call("set_view_deg", -540.0, 0.0)
	await process_frame
	var s3: Dictionary = _rig.call("get_view_state")
	_expect(absf(float(s3["yaw_raw_deg"]) + 540.0) < 0.5,
		"反向也可到 −540°", "%.1f°" % float(s3["yaw_raw_deg"]))
	_rig.call("reset_view")
	await process_frame


# ------------------------------------------------ ③ 每步箭头 + 文字指向

func _check_step_guides() -> void:
	print("[③] 每步都有指引")
	var no_target: Array[String] = []
	var no_text: Array[String] = []
	# 第三轮：第 7 步（告知用法）是并发格，按设计**没有独立标记**，
	# 它作为第 8 步的次标记出现 —— 所以这里验的是主路径的 6 步。
	for step in [STEP_CALL, STEP_ARRIVE, STEP_TAKE_RX, STEP_VERIFY_ID, STEP_PICK,
			STEP_DELIVER]:
		_director.call("jump_to", step, "verify_m21")
		await process_frame
		await process_frame
		var st: Dictionary = _guide.call("state")
		if int(st.get("targets", 0)) < 1:
			no_target.append("%d(%s)" % [step, _director.call("step_name", step)])
		if String(st.get("text", "")).is_empty():
			no_text.append("%d(%s)" % [step, _director.call("step_name", step)])
	_expect(no_target.is_empty(), "主路径 6 个流程步都有指引目标", ", ".join(no_target))
	_expect(no_text.is_empty(), "主路径 6 个流程步都有动作文案", ", ".join(no_text))

	# 待机步的指引指向叫号面板（提示「按 F 叫号」）—— 这是设计，不是遗漏。
	# 我最初写的断言是「待机步无目标」，错了：屏幕上没有「现在该做什么」时，
	# 观众就不知道从哪儿开始。
	_director.call("jump_to", STEP_IDLE, "verify_m21")
	await process_frame
	await process_frame
	var idle_st: Dictionary = _guide.call("state")
	_expect(int(idle_st.get("targets", 0)) == 1, "待机步指向叫号面板",
		str(idle_st.get("targets")))
	_expect(String(idle_st.get("text", "")) == "叫号", "待机步文案为「叫号」",
		String(idle_st.get("text", "")))


# ------------------------------------------ ⑧ 无走动、无手部模型

func _check_no_walk_no_hands() -> void:
	print("[⑧] 无走动、无手部")
	var cam: Camera3D = _rig.call("get_camera")
	var p0: Vector3 = cam.global_position

	# 转一整圈再看位置：视角旋转绝不能带来位移（需求 §9-1 坐姿固定）
	for i in 12:
		_rig.call("set_view_deg", 30.0 * i, 0.0)
		await process_frame
	var p1: Vector3 = cam.global_position
	_expect(p0.distance_to(p1) < 0.0001, "转一圈后相机位移为 0",
		"%.6f m" % p0.distance_to(p1))

	# 手部：相机子树里除了 Camera3D 不该有任何可见几何
	var meshes := 0
	_count_meshes(_rig, func() -> void: meshes += 1)
	_expect(meshes == 0, "相机子树内无手部/身体模型", str(meshes))
	_rig.call("reset_view")
	await process_frame


func _count_meshes(n: Node, hit: Callable) -> void:
	if n is MeshInstance3D or n is Label3D:
		hit.call()
	for c in n.get_children():
		_count_meshes(c, hit)


# ------------------------------------------------ ⑩ 2 个静态标识、非交互

func _check_static_signs() -> void:
	print("[⑩] 静态标识")
	var count: int = int(_signs.call("sign_count"))
	_expect(count == 3, "空间内 3 个静态医学标识（M28 增警示牌）", str(count))

	# 非交互：标识子树里不能有 Area3D（Interactable 的基类）。
	# 有的话它就会成为第 6 个可交互物，需求 §11-10 的「不构成新交互点」当场破
	var areas: Array[String] = []
	for id in (_signs.call("sign_ids") as Array):
		var node: Node3D = _signs.call("sign_node", String(id))
		if node != null and _has_area(node):
			areas.append(String(id))
	_expect(areas.is_empty(), "标识不带交互体（不是新的交互点）", ", ".join(areas))

	var texts: Array[String] = []
	for id in (_signs.call("sign_ids") as Array):
		texts.append(String(_signs.call("sign_text", String(id))))
	var empty := 0
	for t: String in texts:
		if t.is_empty():
			empty += 1
	_expect(texts.size() == count and empty == 0, "每个标识都有文案",
		"%d 块 / 空 %d" % [texts.size(), empty])


func _has_area(n: Node) -> bool:
	if n is Area3D:
		return true
	for c in n.get_children():
		if _has_area(c):
			return true
	return false


# ------------------------------------ ⑨ 目标药与形似药同屏、身份可见

func _check_identity_and_decoy() -> void:
	print("[⑨] 形似药同屏 + 身份可见")
	_director.call("reset")
	await process_frame

	var boxes: Array = _station.call("drug_boxes")
	var decoys: Array = _station.call("decoys")
	_expect(boxes.size() == 3, "药柜 3 个目标药盒", str(boxes.size()))
	_expect(decoys.size() == 6, "6 个形似药（每味药两盒）", str(decoys.size()))

	# 同屏：真药与它那两盒形似药的水平距离要在一眼能同时看到的范围内。
	# 三盒等距 0.19 m，最远的一盒距真药 0.38 m —— 在 1.3 m 处约 17°，
	# 仍在中心视野里（判据取 0.40，留 2 cm 余量）。
	# 注意不能按 `decoys[i]` 配对：形似药是「每味两盒」顺序排的，下标早就对不上了。
	var far: Array[String] = []
	for i in boxes.size():
		var b: Node3D = boxes[i] as Node3D
		for d: Node in _station.call("decoys_for", i):
			var dist := b.global_position.distance_to((d as Node3D).global_position)
			if dist > 0.40:
				far.append("%d:%.2fm" % [i, dist])
	_expect(far.is_empty(), "真药与两盒形似药间距 ≤ 0.40 m（同屏可见）", ", ".join(far))

	# 身份：叫号步要把「发给谁」显示出来（M17）。
	# 必须等患者滑入完成 —— 面板在 `patient_arrived` 那一刻才切到患者态，
	# 只等一帧会读到 waiting（首版就是这么错的）
	_director.call("jump_to", STEP_CALL, "verify_m21")
	await _wait(SLIDE_IN + 0.6)
	# 按能力找而不是按名字找：`CallPanelScreen` 是 class_name，
	# 实例化进 `call_panel_display.tscn` 后节点名是 `Viewport`
	# （显示器也有一个叫 Viewport 的 SubViewport，靠 has_method 区分）
	var call_screen: Node = null
	# 判别用 `name_text()`（叫号面板专有）：M28 起显示器也有 `state_id()`，
	# 只按 state_id 找会先命中显示器，读到的状态是 "rx" 而不是 "patient"
	for n in _scene.find_children("*", "SubViewport", true, false):
		if n.has_method("name_text"):
			call_screen = n
			break
	_expect(call_screen != null, "存在叫号面板 SubViewport")
	if call_screen != null:
		var state_id := String(call_screen.call("state_id"))
		_expect(state_id == "patient", "叫号后进入患者态", state_id)
		var nm := String(call_screen.call("name_text"))
		var ident: Variant = _director.get("identity")
		var want := String(ident.get("name")) if ident != null else ""
		_expect(not want.is_empty() and nm == want, "面板显示本轮患者姓名", nm)
		var shown: Dictionary = call_screen.call("identity")
		_expect(int(shown.get("age", 0)) > 0, "面板显示患者年龄",
			str(shown.get("age", 0)))
	_director.call("reset")
	await process_frame


# ------------------------------------------------ ④⑤⑥⑦ 三轮彩排

## 三轮：告知 → 合规；跳过 → 漏项；告知 → 合规。
##
## 每轮走**真实 request 链路**，唯一替身是「取药」那一步：
## 直接发 `checklist_toggled` 而不做射线对准。理由：M10 已经用真实 F 链路验过
## 取药（44 项断言，含「先取第 2 盒 → 第 2 行打勾」），而 M21 要验的是
## 「8 步串起来之后整轮是否稳定」，重复验射线只会让彩排慢一倍。
func _check_three_rounds() -> void:
	var snaps: Array[Dictionary] = []
	var plans := [true, false, true]   # 告知 / 跳过 / 告知

	for r in 3:
		var with_counsel: bool = plans[r]
		var snap := await _one_round(with_counsel)
		snaps.append(snap)
		print("  — 第 %d 轮：%s → 复盘 %d 行（红 %d / 黄 %d / 绿 %d）/ 音效 %s" % [
			r + 1, "告知" if with_counsel else "跳过告知", int(snap["rows"]),
			int(snap["red"]), int(snap["yellow"]), int(snap["green"]),
			str(snap["audio"])])

		# M32：六项三色。告知轮第 6 项绿，跳过轮第 6 项黄；
		# 两轮的缺药都是红（这三轮没走取药动作）
		_expect(int(snap["rows"]) == 6, "第 %d 轮复盘六项逐条列出" % (r + 1),
			str(snap["rows"]))
		_expect(int(snap["yellow"]) == (2 if with_counsel else 3),
			"第 %d 轮（%s）黄条数正确" % [r + 1, "告知" if with_counsel else "跳过"],
			str(snap["yellow"]))
		# 红条只可能来自「身份不符」或「取错药」，本轮掷点随机 —— 所以不钉红条数，
		# 钉「三色合计 = 6」，那才是「逐条列全」的机器判据
		_expect(int(snap["red"]) + int(snap["yellow"]) + int(snap["green"]) == 6,
			"第 %d 轮三色合计 = 6" % (r + 1), "%d+%d+%d" % [
				int(snap["red"]), int(snap["yellow"]), int(snap["green"])])
		_expect(bool(snap["review_visible"]), "第 %d 轮复盘页已打开" % (r + 1))
		_expect(int(snap["step"]) == STEP_IDLE, "第 %d 轮回到待机" % (r + 1),
			str(snap["step"]))
		_expect(int(snap["boxes"]) == 3 and int(snap["decoys"]) == 6,
			"第 %d 轮药盒与形似药已复位" % (r + 1),
			"%d / %d" % [int(snap["boxes"]), int(snap["decoys"])])
		_expect(int(snap["checked"]) == 0, "第 %d 轮清单已清空" % (r + 1),
			str(snap["checked"]))
		_expect(not bool(snap["patient"]), "第 %d 轮患者已离场" % (r + 1))

		# 四个音效各响一次（beep 两次：接单扫描 + 出库扫描）
		var a: Dictionary = snap["audio"]
		_expect(int(a["call"]) == 1 and int(a["beep"]) == 2
			and int(a["place"]) == 1 and int(a["deliver"]) == 1,
			"第 %d 轮四个音效各响一次" % (r + 1), str(a))

		# 关页进入下一轮
		var closed: bool = _director.call("request", &"dismiss_review")
		_expect(closed, "第 %d 轮复盘可关闭" % (r + 1))
		await process_frame

	# 三轮的结构快照必须一致（复盘内容与音效计数除外 —— 那是本轮结果）
	var keys := ["step", "phase_after", "boxes", "decoys", "checked", "patient"]
	var drift: Array[String] = []
	for k in keys:
		var v0 = snaps[0][k]
		for i in range(1, snaps.size()):
			if str(snaps[i][k]) != str(v0):
				drift.append("%s: %s≠%s" % [k, str(v0), str(snaps[i][k])])
	_expect(drift.is_empty(), "三轮结构快照一致（无跨轮残留）", ", ".join(drift))

	# 复盘页不自动关闭：静置 5 s 再确认一次（用最后一轮）
	await _wait(LOOP_DELAY + REVIEW_DELAY + 0.4)
	var one_more := await _one_round(true)
	_expect(bool(one_more["review_visible"]), "第 4 轮复盘已开（用于静置测试）")
	await _wait(5.0)
	_expect(bool(_review.get("visible")), "复盘页静置 5 s 不自动关闭")
	_expect(bool(_director.call("is_review_open")), "静置 5 s 仍在 REVIEW 阶段")
	_director.call("request", &"dismiss_review")
	await process_frame


func _one_round(with_counsel: bool) -> Dictionary:
	_director.call("reset")
	await process_frame
	await process_frame
	_audio.call("reset_counts")

	# 1 叫号 → 患者滑入（自动推进到 PATIENT_ARRIVE）
	_director.call("request", &"call")
	await _wait(SLIDE_IN + 0.5)
	var at_arrive: bool = int(_director.get("current_step")) == STEP_ARRIVE

	# 2 清单落窗台（自动）→ 取清单 → 放下清单
	await _wait(0.3)
	_director.call("request", &"receive_rx")
	await process_frame
	_director.call("request", &"paper_down")
	await process_frame

	# 3 取药：直接调真实药盒的 execute()（M10 已验真实 F 链路）。
	# 第三轮清单不打勾，所以不能再靠 checklist_toggled 推进。
	var boxes: Array = _station.call("drug_boxes")
	for b in boxes:
		if is_instance_valid(b):
			(b as Node).call("execute")
			await process_frame
	await _wait(0.1)

	# 4 扫描出库并打包（本步出口）→ 等三段动画演完（M27）
	_director.call("request", &"checkout")
	var t0 := Time.get_ticks_msec()
	while int(_director.get("current_step")) != STEP_DELIVER \
			and Time.get_ticks_msec() - t0 < 4000:
		await process_frame
	await process_frame

	# 5 交付步：可选告知
	if with_counsel:
		_director.call("request", &"counsel")
		await process_frame
		await _wait(DWELL + 0.2)
		_counsel.call("close")
		await process_frame

	# 6 交付 → loop_delay → 待机 → 复盘
	_director.call("request", &"deliver")
	await _wait(DELIVER_TIME + 0.3 + LOOP_DELAY + REVIEW_DELAY + 0.4)

	var stage: Node = _scene.find_child("PatientStage", true, false)
	var patient_alive := false
	if stage != null and stage.has_method("actor"):
		patient_alive = stage.call("actor") != null
	elif stage != null:
		# 没有 actor() 时退回数子节点：演员是动态挂上去的
		for c in stage.get_children():
			if c is Node3D and not (c is Marker3D):
				patient_alive = true
				break

	return {
		"step": int(_director.get("current_step")),
		"phase_after": int(_director.get("phase")),
		"boxes": (_station.call("drug_boxes") as Array).size(),
		"decoys": (_station.call("decoys") as Array).size(),
		"checked": int(_hud.call("get_checklist").call("checked_count")),
		"patient": patient_alive,
		"arrived": at_arrive,
		# M32：复盘页改为六项三色，快照记「红/黄/绿各几条」
		"rows": int(_review.call("row_count")),
		"red": int(_review.call("red_count")),
		"yellow": int(_review.call("yellow_count")),
		"green": int(_review.call("green_count")),
		"review_visible": bool(_review.get("visible")),
		"audio": {
			"call": int(_audio.call("play_count", &"call")),
			"beep": int(_audio.call("play_count", &"beep")),
			"place": int(_audio.call("play_count", &"place")),
			"deliver": int(_audio.call("play_count", &"deliver")),
		},
	}


# ------------------------------------------------------------------ 交付包

func _check_package() -> void:
	print("[交付] exe 与资源完整性")
	var f := FileAccess.open(EXE_PATH, FileAccess.READ)
	if f == null:
		_expect(false, "存在 %s（先跑 --export-release）" % EXE_PATH)
		return
	var size_mb := float(f.get_length()) / 1048576.0
	f.close()
	_expect(size_mb > 50.0, "单文件 exe 已生成", "%.1f MB" % size_mb)

	var must: Array[String] = [
		"scenes/main.tscn",
		"scenes/patient_actor.tscn",
		"resources/data/rx_demo.tres",
		"resources/data/review_rules.tres",
		"ui/counsel_panel.tscn",
		"ui/review_panel.tscn",
		"audio/sfx/call.wav",
		"audio/sfx/deliver.wav",
		"scripts/autoload/audio_cue.gd",
		"default_bus_layout.tres",
	]
	var lost: Array[String] = []
	for p in must:
		if not _exe_has(p):
			lost.append(p)
	_expect(lost.is_empty(), "第二轮新增资源全部在包里", "缺 " + str(lost))

	var leak: Array[String] = []
	for p in ["dev/dev_m21.tscn", "dev/tools/verify_m21.gd"]:
		if _exe_has(p):
			leak.append(p)
	_expect(leak.is_empty(), "验收场景与脚本未混入交付包", str(leak))


func _exe_has(needle: String) -> bool:
	var f := FileAccess.open(EXE_PATH, FileAccess.READ)
	if f == null:
		return false
	var n := needle.to_utf8_buffer()
	var chunk := 2 * 1024 * 1024
	var carry := PackedByteArray()
	while true:
		var buf := f.get_buffer(chunk)
		if buf.is_empty():
			break
		var hay := carry + buf
		if _index_of(hay, n) >= 0:
			f.close()
			return true
		var keep := maxi(n.size() - 1, 0)
		carry = hay.slice(maxi(hay.size() - keep, 0))
	f.close()
	return false


func _index_of(hay: PackedByteArray, needle: PackedByteArray) -> int:
	var n := needle.size()
	if n == 0 or hay.size() < n:
		return -1
	var i := hay.find(needle[0], 0)
	while i >= 0 and i + n <= hay.size():
		var ok := true
		for k in n:
			if hay[i + k] != needle[k]:
				ok = false
				break
		if ok:
			return i
		i = hay.find(needle[0], i + 1)
	return -1


# -------------------------------------------------------------------- helpers

func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
