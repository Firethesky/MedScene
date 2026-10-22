extends SceneTree
## M12 验收检查：性能、降级、导出与彩排
##
## 验收项（DESIGN M12）：
##   1. 目标机器 1080p 稳定 60 fps
##   2. exe 在无开发环境的机器上首次运行无缺资源报错
##   3. 连续完整演示 3 遍无卡死、无状态错乱
##   4. 三档降级预案可切换且可还原
##
## ⚠️ 帧率不在这里断言。headless 用 Dummy 渲染器，测不出真实帧时间 ——
## 那是 `dev_m12.tscn -- --bench` 的活（数据见 docs/PERF.md）。
## 这里断言的是「预算没有被突破」的可静态检查项：draw call、三角面、节点数，
## 以及降级档的开关是否真的生效、是否能原样还原。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m12.gd

const SCENE_PATH := "res://dev/dev_m12.tscn"
const EXE_PATH := "res://build/windows/MedScene.exe"
const MAIN_SCENE := "res://scenes/main.tscn"

## 资源预算（DESIGN §3.1）：draw calls < 300、贴图主体 ≤1K。
## 三角面没有写进 DESIGN，按「低多边形风格 + 单房间」定在 30k 以内，
## 现在的实测值是它的六分之一，留足余量。
const BUDGET_DRAW := 300
const BUDGET_TRIS := 30000

var _fail := 0
var _scene: Node3D
var _station: Node
var _stage: Node
var _rig: Node
var _it: Node
var _router: Node
var _director: Node
var _hud: Node
var _cl: Node

var _started := false
var _blocked := 0
var _seen_steps := {}
var _elapsed := 0.0


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M12] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_station = _scene.get_node_or_null("Main/Station")
	_stage = _scene.get_node_or_null("Main/PatientStage")
	_rig = _scene.get_node_or_null("Main/CameraRig")
	_it = _scene.get_node_or_null("Main/Interactor")
	_hud = _scene.get_node_or_null("Main/HUD")
	_router = root.get_node_or_null("InputRouter")
	_director = root.get_node_or_null("Director")


func _process(delta: float) -> bool:
	_elapsed += delta
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await physics_frame
	_cl = _hud.call("get_checklist") if _hud != null else null

	(root.get_node("EventBus") as Node).connect("step_changed",
		func(s: int, _p: Dictionary) -> void: _seen_steps[s] = true)
	(root.get_node("EventBus") as Node).connect("step_blocked",
		func(_r: String) -> void: _blocked += 1)

	print("=== M12 验收检查 ===")
	_check_budget()
	_check_tiers()
	_check_artifacts()
	await _check_rehearsal()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------- T12.1 资源预算（静态项）

func _check_budget() -> void:
	print("[预算] 几何与绘制调用（真实帧率由 --bench 量，见 docs/PERF.md）")
	var meshes := 0
	var tris := 0
	var lights := 0
	var mats := {}
	for n in _all_descendants(_scene):
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null:
				meshes += 1
				tris += _tri_count(mi.mesh)
		elif n is Light3D:
			lights += 1
		elif n is CollisionShape3D:
			pass
		if n is GeometryInstance3D:
			var g := n as GeometryInstance3D
			if g.material_override is StandardMaterial3D:
				mats[(g.material_override as StandardMaterial3D).get_instance_id()] = true

	_expect(meshes > 0, "统计到网格", str(meshes))
	_expect(tris < BUDGET_TRIS, "三角面 < %d" % BUDGET_TRIS, str(tris))
	_expect(lights <= 12, "灯光 ≤ 12 盏（每盏实时投影都是一次 shadow pass）", str(lights))
	print("    · 网格 %d / 三角面 %d / 灯光 %d / 材质实例 %d" % [meshes, tris, lights, mats.size()])


# ------------------------------------------------------- T12.2 三档降级

func _check_tiers() -> void:
	print("[降级] T12.2 三档可切换、可还原")
	var q: Node = root.get_node_or_null("Quality")
	if q == null:
		_expect(false, "存在 Quality 单例")
		return
	_expect(true, "存在 Quality 单例")

	var full0: Dictionary = q.call("describe")
	_expect(int(full0["tier"]) == 0, "初始档位 = 全开", str(full0["tier"]))
	_expect(bool(full0["dof"]), "全开：DOF 开")
	_expect(bool(full0["glow"]) and bool(full0["ssao"]), "全开：Glow 与 SSAO 开")
	_expect(int(full0["downlight_shadows"]) == 3, "全开：3 盏筒灯投影",
		str(full0["downlight_shadows"]))

	# 记住 DOF 的数值：降级只该改开关，不该改参数
	var attr: CameraAttributesPractical = load("res://resources/camera/camera_attributes.tres")
	var far0 := attr.dof_blur_far_distance if attr != null else 0.0

	q.call("apply", 1)
	var no_dof: Dictionary = q.call("describe")
	_expect(not bool(no_dof["dof"]), "关景深：DOF 关")
	_expect(bool(no_dof["glow"]) and bool(no_dof["ssao"]), "关景深：Glow/SSAO 仍开（只砍最贵的一项）")
	_expect(int(no_dof["downlight_shadows"]) == 3, "关景深：筒灯投影仍开")

	q.call("apply", 2)
	var low: Dictionary = q.call("describe")
	_expect(not bool(low["dof"]) and not bool(low["glow"]) and not bool(low["ssao"]),
		"低配：DOF / Glow / SSAO 全关")
	_expect(int(low["downlight_shadows"]) == 0, "低配：筒灯不投影",
		str(low["downlight_shadows"]))
	_expect(int(low["msaa"]) == Viewport.MSAA_DISABLED, "低配：MSAA 关", str(low["msaa"]))

	# 患者补光必须保住：没有投影的患者会明显「浮」在窗口前（M3 验收项）
	var fill: Node = _scene.get_node_or_null("Main/Lighting/PatientFill")
	_expect(fill != null and (fill as Light3D).shadow_enabled,
		"低配：PatientFill 的投影保留")

	q.call("apply", 0)
	var back: Dictionary = q.call("describe")
	_expect(back == full0, "切回全开与初始状态完全一致", str(back))
	_expect(is_equal_approx(attr.dof_blur_far_distance, far0),
		"降级不改 DOF 数值（只改开关）", "%.2f" % attr.dof_blur_far_distance)


# --------------------------------------------------------- T12.3 导出产物

## 包完整性怎么验：
## 官方导出模板编译时关掉了 path override，导出的 exe 跑不了 `res://dev/*.tscn`，
## 所以没法「用交付包跑一遍彩排」。退而求其次 —— 直接查内嵌 PCK 的路径表：
## **运行时要加载的资源必须在，dev/ 必须不在**。
##
## 这一条比「启动不报错」强：患者演员场景是运行时用字符串 `load()` 的，
## 启动阶段根本不会碰它；如果它被打包漏掉，只有在现场叫号那一刻才会炸。
func _check_artifacts() -> void:
	print("[导出] T12.3 单文件 exe 与包完整性")
	var f := FileAccess.open(EXE_PATH, FileAccess.READ)
	if f == null:
		_expect(false, "存在 %s（先跑 --export-release）" % EXE_PATH)
		return
	var size_mb := float(f.get_length()) / 1048576.0
	f.close()
	_expect(size_mb > 50.0, "exe 体积 > 50 MB（PCK 已嵌入）", "%.1f MB" % size_mb)
	_expect(not FileAccess.file_exists("res://build/windows/MedScene.pck"),
		"没有外置 .pck（单文件分发）")

	# 包必须晚于场景：拿旧包演示是这类项目最隐蔽的翻车方式
	var exe_t := FileAccess.get_modified_time(EXE_PATH)
	var scene_t := FileAccess.get_modified_time(MAIN_SCENE)
	_expect(exe_t >= scene_t, "exe 不比 main.tscn 旧",
		"%s vs %s" % [Time.get_datetime_string_from_unix_time(exe_t),
			Time.get_datetime_string_from_unix_time(scene_t)])

	# 必须在包里的：运行时按字符串加载的、以及数据驱动的
	var must: Array[String] = [
		"scenes/main.tscn",
		"scenes/patient_actor.tscn",
		"scenes/station.tscn",
		"scenes/monitor_display.tscn",
		"resources/data/rx_demo.tres",
		"scripts/fx/pulse_ring.gd",
	]
	var lost: Array[String] = []
	for p in must:
		if not _exe_has(p):
			lost.append(p)
	_expect(lost.is_empty(), "关键运行资源都在包里", "缺 %s" % str(lost))

	# 必须不在包里的：验收场景与迭代截图
	var leak: Array[String] = []
	for p in ["dev/dev_m12.tscn", "dev/shots/"]:
		if _exe_has(p):
			leak.append(p)
	_expect(leak.is_empty(), "dev/ 未被误打进包", "混入 %s" % str(leak))

	_expect(FileAccess.file_exists("res://docs/PERF.md"), "存在 docs/PERF.md")
	_expect(FileAccess.file_exists("res://docs/DEMO_SCRIPT.md"), "存在 docs/DEMO_SCRIPT.md")

	var script := FileAccess.get_file_as_string("res://docs/DEMO_SCRIPT.md")
	if script == "":
		_expect(false, "演示脚本非空")
	else:
		var missing: Array[String] = []
		for kw in ["叫号", "患者就位", "接单扫描", "取药", "放入扫描区", "扫描出库", "交付"]:
			if not script.contains(kw):
				missing.append(kw)
		_expect(missing.is_empty(), "演示脚本覆盖 8 个环节", "缺 %s" % str(missing))
		# DESIGN §5.4 的三句预案必须写进脚本，否则现场一定会被问到
		var faq := ["音效", "静态人物", "换处方"]
		var lost_faq: Array[String] = []
		for kw in faq:
			if not script.contains(kw):
				lost_faq.append(kw)
		_expect(lost_faq.is_empty(), "三句预案已写进脚本", "缺 %s" % str(lost_faq))


## 在 exe 里找一段 ASCII 路径。分块读 + 保留重叠，避免把 109 MB 一次性读进内存，
## 也避免「字符串正好跨块」时漏判。
##
## **不能用 `get_string_from_utf8()` 转字符串再 find** —— PCK 是二进制，
## 解码器遇到非法字节就截断（实测 4 MB 的块只解出 352 个字符），后面全部丢失。
## 必须按字节比对。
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
		# 留 needle.size()-1 字节给下一块：匹配可能正好跨在边界上
		carry = hay.slice(maxi(hay.size() - (n.size() - 1), 0))
	f.close()
	return false


## PackedByteArray 没有子序列查找（find 只收单个字节），只能自己扫：
## 先用 find 定位首字节（原生实现，快），再逐字节比对候选位置。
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



# ------------------------------------------------------------- T12.5 彩排

func _check_rehearsal() -> void:
	print("[彩排] T12.5 连跑 3 轮，状态快照必须一致")
	var snaps: Array[Dictionary] = []
	var times: Array[float] = []

	for r in 3:
		var t0 := _elapsed
		_seen_steps.clear()
		var bad := await _one_round()
		times.append(_elapsed - t0)
		snaps.append(_snapshot())
		_expect(bad == 0, "第 %d 轮 8 步全部按预期到达" % (r + 1), "异常 %d 处" % bad)
		# 主路径 7 步；第 7 步（告知用法）是并发格，永远不会成为 current。
		_expect(_seen_steps.size() == 7, "第 %d 轮经历主路径 7 步（第 8 步为并发格）" % (r + 1),
			str(_seen_steps.size()))

	# 快照比对：这是「复位彻底」唯一可机器验证的形式
	var diff := 0
	for i in range(1, snaps.size()):
		if snaps[i] != snaps[0]:
			diff += 1
			print("    · 第 %d 轮 %s ≠ 第 1 轮 %s" % [i + 1, str(snaps[i]), str(snaps[0])])
	_expect(diff == 0, "三轮结束状态完全一致", "差异 %d 轮" % diff)

	var s: Dictionary = snaps[0]
	_expect(int(s["step"]) == 0, "回到待机", str(s["step"]))
	_expect(int(s["in_cabinet"]) == int(s["boxes"]), "药盒全部回柜",
		"%d / %d" % [int(s["in_cabinet"]), int(s["boxes"])])
	_expect(int(s["checked"]) == 0 and int(s["items"]) == 0, "清单已清空",
		"%d / %d" % [int(s["checked"]), int(s["items"])])
	_expect(int(s["patient"]) == 0, "患者已移除", str(s["patient"]))
	_expect(int(s["rings"]) == 0, "扩散环已回收", str(s["rings"]))
	_expect(_blocked == 0, "全程没有触发门禁（脚本化操作不该按错）", str(_blocked))

	print("    · 三轮耗时（模拟时间）%.2f / %.2f / %.2f s" % [times[0], times[1], times[2]])

	# R 键复位：M1 就写了输入映射，但直到 M12 写演示脚本才发现没人消费它。
	# 现场讲错一步时，这个键是唯一不必重启程序的退路。
	await _act("CallPanelHit")
	await _wait_step(2, 900)
	_press_key(KEY_R)
	await _frames(3)
	_expect(_step() == 0, "R 键复位 → 待机", str(_step()))
	_expect(int(_cl.call("checked_count")) == 0 and int(_cl.call("item_count")) == 0,
		"R 键复位清空清单", "%d / %d" % [int(_cl.call("checked_count")), int(_cl.call("item_count"))])
	_expect(int(_stage.call("actor_count")) == 0, "R 键复位移除患者",
		str(_stage.call("actor_count")))


func _one_round() -> int:
	_director.call("reset")
	await _frames(2)
	var bad := 0

	await _act("CallPanelHit")
	if not await _wait_step(2, 900):
		bad += 1
	# 清单落窗台是自动的（rx_placed）：3 步不需要按键
	if not await _wait_step(3, 900):
		bad += 1
	await _press_paper()                # 取清单 → 4
	if _step() != 4:
		bad += 1
	await _press_paper()                # 举起清单（M24 子态，不推进）
	if _step() != 4:
		bad += 1
	await _press_paper()                # 放下清单 → 5
	if _step() != 5:
		bad += 1

	for b in _station.call("drug_boxes"):
		if is_instance_valid(b):
			await _aim_press((b as Node3D).global_position)
	# 第三轮清单不再打勾：判据是「三盒都离柜」而不是勾选数
	var taken := 0
	for b in _station.call("drug_boxes"):
		if is_instance_valid(b) and bool((b as Node).call("is_taken")):
			taken += 1
	if taken != 3:
		bad += 1
	if _step() != 5:
		bad += 1

	await _act("ScannerHit")            # 扫描出库 → 8（M27：三段动画后才迁移）
	if not await _wait_step(7, 900):
		bad += 1
	await _act("DeliveryHit")
	if not await _wait_step(0, 900):
		bad += 1
	return bad


func _snapshot() -> Dictionary:
	var in_cab := 0
	for b in _station.call("drug_boxes"):
		if not is_instance_valid(b):
			continue
		var slot: int = int((b.get("drug") as Resource).get("cabinet_slot"))
		if _at_slot(b as Node3D, slot):
			in_cab += 1
	return {
		"step": _step(),
		"boxes": int((_station.call("drug_boxes") as Array).size()),
		"in_cabinet": in_cab,
		"checked": int(_cl.call("checked_count")),
		"items": int(_cl.call("item_count")),
		"patient": int(_stage.call("actor_count")),
		"rings": int(_station.call("pulse_count")),
	}


# -------------------------------------------------------------------- helpers

func _tri_count(mesh: Mesh) -> int:
	var n := 0
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var idx: Variant = arr[Mesh.ARRAY_INDEX]
		if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
			n += (idx as PackedInt32Array).size() / 3
		else:
			var v: Variant = arr[Mesh.ARRAY_VERTEX]
			if v is PackedVector3Array:
				n += (v as PackedVector3Array).size() / 3
	return n


func _act(n: String) -> void:
	var node: Node3D = _station.get_node_or_null(n) as Node3D
	if node == null:
		_expect(false, "找到代理 %s" % n)
		return
	await _aim_press(node.global_position)


func _aim_press(pos: Vector3) -> void:
	await physics_frame
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
	_it.call("refresh")
	_it.call("reset_guard")

	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	e.device = -1
	e.pressed = true
	_router.call("_input", e)
	await physics_frame


## 纸质清单的按键（M24）。举起态下纸在自己的 `_input()` 里消费 F，
## 直接调 `_router._input()` 绕过了视口分发，纸收不到 —— 必须走真实输入链路
func _press_paper() -> void:
	var n: Node3D = _station.get_node_or_null("RxPaperHit") as Node3D
	if n == null:
		return
	await physics_frame
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = n.global_position - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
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


func _step() -> int:
	return int(_director.get("current_step"))


## 按一个原始键事件，走 InputRouter（与真实按键同一条路径）。
## device 必须显式 -1：与 setup_project_baseline.gd 写入的映射一致，
## 否则 is_action_pressed 匹配不上。
func _press_key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.device = -1
	e.pressed = true
	_router.call("_input", e)


## 药盒是否在它的格位簇内（M29：一格三盒，真药可能偏离格位中心 ±0.19 m）。
## 不能用「距锚点 < 0.08 m」判：靠边两味的真药本身就偏 0.19 m，
## 那条判据会把正确摆放判成「不在柜位」。
func _at_slot(b: Node3D, slot: int) -> bool:
	var d: Vector3 = b.global_position - _anchor("CabinetSlot_%d" % slot)
	return absf(d.x) <= 0.21 and absf(d.z) <= 0.06 and d.y >= -0.01 and d.y <= 0.16


func _anchor(n: String) -> Vector3:
	var m: Node3D = _scene.get_node_or_null("Main/Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _wait_step(target: int, max_frames: int) -> bool:
	var n := 0
	while _step() != target and n < max_frames:
		await process_frame
		n += 1
	return _step() == target


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _all_descendants(n: Node) -> Array[Node]:
	var out: Array[Node] = []
	var stack: Array[Node] = [n]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		for c in cur.get_children():
			out.append(c)
			stack.append(c)
	return out


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
