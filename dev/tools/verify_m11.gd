extends SceneTree
## M11 验收检查：视觉打磨与节奏
##
## 验收项（DESIGN M11）：
##   1. 患者面部在 1 m 距离下不被审视出问题
##   2. 药柜近看不露复制痕迹
##   3. 交互反馈强化（无音效）
##   4. 单轮流程时长落在 4.5–5.5 min
##
## 「观感」本身没法机器判定，所以这里全部换成可量化的替代判据：
##   面部 → 景深参数 + 关键距离是否落在过渡带 + 「不建面部」的结构约束仍然成立
##   复制感 → 门板宽度 / 玻璃明度 / 把手 / 标签牌的**非一致性**
##   反馈   → 扩散环的产生、扩张与自动回收；药盒弹跳；清单行闪烁
##   节奏   → 各段时长在区间内 + 自动动画合计 + 「静置不推进」
##
## ⚠️ 同 verify_m5–m10：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m11.gd

const SCENE_PATH := "res://dev/dev_m11.tscn"
const ACTOR_PATH := "res://scenes/patient_actor.tscn"
const CAMERA_ATTR := "res://resources/camera/camera_attributes.tres"

const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_PICK := 5

## 景深参数的可接受区间。区间不是「审美」，是**约束**：
##   far 太小 → 交付区/扫描区（1.1–1.5 m）被糊掉，「对准 + F」看不清目标；
##              更严重的是墙面标语（3.08 m）一起糊掉，违反需求 §7.2（M29 实测）
##   far 太大 → 走廊背墙（3.80 m）也不虚化，纵深白做
##
## M29 把 far 从 2.05 抬到 3.20：旧值下宣教栏落在虚化带 66% 处，
## 字高 22.5 px 却比关掉景深时糊 7.4 倍（梯度 0.0227 vs 0.1669）。
## 患者不再虚化 —— M9 本来就没有面部几何，第三轮还要求身份更清楚。
const DOF_FAR_MIN := 3.0
const DOF_FAR_MAX := 3.5
const DOF_TRANS_MIN := 1.0
const DOF_AMOUNT_MIN := 0.08
const DOF_AMOUNT_MAX := 0.13

var _fail := 0
var _scene: Node3D
var _station: Node
var _stage: Node
var _rig: Node
var _it: Node
var _router: Node
var _director: Node
var _cl: Node

var _elapsed := 0.0
var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M11] 无法加载 %s" % SCENE_PATH)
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
	_director = root.get_node_or_null("Director")
	if _station == null or _rig == null or _it == null or _director == null:
		push_error("[M11] 场景或单例缺失")
		_fail += 1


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

	var hud: Node = _scene.get_node_or_null("Main/HUD")
	_cl = hud.call("get_checklist") if hud != null else null

	print("=== M11 验收检查 ===")
	_check_dof()
	_check_patient()
	_check_backdrop()
	_check_cabinet()
	_check_desk()
	_check_pacing_values()
	await _check_feedback()
	await _check_no_auto_advance()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------------- T11.1 患者面部处理

func _check_dof() -> void:
	print("[景深] T11.1 患者面部弱化")
	var attr: CameraAttributesPractical = load(CAMERA_ATTR) as CameraAttributesPractical
	if attr == null:
		_expect(false, "加载相机属性 %s" % CAMERA_ATTR)
		return

	_expect(attr.dof_blur_far_enabled, "远景虚化已开启")
	var far := attr.dof_blur_far_distance
	var trans := attr.dof_blur_far_transition
	var amt := attr.dof_blur_amount
	_expect(far >= DOF_FAR_MIN and far <= DOF_FAR_MAX,
		"far_distance 在 %.1f–%.1f m" % [DOF_FAR_MIN, DOF_FAR_MAX], "%.2f" % far)
	_expect(trans >= DOF_TRANS_MIN, "transition ≥ %.1f m" % DOF_TRANS_MIN, "%.2f" % trans)
	_expect(amt >= DOF_AMOUNT_MIN and amt <= DOF_AMOUNT_MAX,
		"amount 在 %.2f–%.2f" % [DOF_AMOUNT_MIN, DOF_AMOUNT_MAX], "%.2f" % amt)
	_expect(not attr.dof_blur_near_enabled,
		"近景虚化保持关闭（否则工作台与交互物会一起糊）")

	# 关键距离：交互物与墙面标语必须清晰，患者也不虚化（没有面部可虚）
	var cam_pos: Vector3 = _anchor("CameraAnchor")
	var patient: Vector3 = _anchor("PatientStop") + Vector3(0.0, 1.62, 0.0)
	var d_patient := cam_pos.distance_to(patient)
	_expect(d_patient < far, "患者（%.2f m）不被虚化" % d_patient, "far=%.2f" % far)

	# 墙面标语：需求 §7.2 要求正视可读，必须在零虚化区。
	# 位置来自 signs.gd 的数据表（不是锚点 —— 标识是运行时构造的，M18 定的）。
	var sign_node: Node3D = _scene.get_node_or_null("Main/Signs/education") as Node3D
	var d_sign := 999.0
	if sign_node != null:
		d_sign = cam_pos.distance_to(sign_node.global_position)
	_expect(sign_node != null and d_sign < far,
		"墙面标语（%.2f m）不被虚化" % d_sign, "far=%.2f" % far)

	# 纵深还在：走廊背墙 3.80 m 必须仍落在虚化带内
	_expect(far + trans <= 4.4,
		"满虚化距离 ≤ 4.4 m（走廊背墙仍在虚化带内）", "%.2f" % (far + trans))

	var near_anchors: Array[String] = ["ScanArea", "DeliveryArea", "CabinetSlot_2", "Scanner"]
	var blurred := 0
	var nearest := 99.0
	for n in near_anchors:
		var d := cam_pos.distance_to(_anchor(n))
		nearest = minf(nearest, d) if n == "ScanArea" else nearest
		if d >= far:
			blurred += 1
			print("    · %s 距离 %.2f m ≥ far，会被虚化" % [n, d])
	_expect(blurred == 0, "四个交互锚点都在 far 之内（不被虚化）", "最近 %.2f m" % nearest)


## M30 改写了这一段：V2 验的是「程序化人形的衣着件补全、仍不建面部」，
## 现在角色是 gltf 成品模型，两条都反转 ——
##   · 衣着/发型由贴图表达，不再是 Collar/Placket/Lapel 这些盒体；
##   · 面部**必须有**（需求 §7.3 明确采用成品模型自带面部）。
## 保留下来的契约只有一条：DOF 下角色不能糊成一块纯色（等价于「有贴图」）。
func _check_patient() -> void:
	print("[患者] gltf 角色：有贴图、有骨架、只显示一个")
	var packed: PackedScene = load(ACTOR_PATH)
	var a: Node3D = packed.instantiate() as Node3D
	root.add_child(a)
	a.call("configure", 0)

	var model: Node = a.get_node_or_null("Model")
	_expect(model != null, "存在 Model 根")
	if model == null:
		a.queue_free()
		return

	_expect(int(a.call("visible_rig_count")) == 1, "只显示 1 个角色",
		str(int(a.call("visible_rig_count"))))

	var skel: Skeleton3D = null
	var textured := 0
	var meshes := 0
	for c in _all_descendants(a):
		if c is Skeleton3D and skel == null:
			skel = c as Skeleton3D
		if c is MeshInstance3D:
			meshes += 1
			var mi := c as MeshInstance3D
			var mat: Material = mi.material_override
			if mat == null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
				mat = mi.mesh.surface_get_material(0)
			if mat is StandardMaterial3D and (mat as StandardMaterial3D).albedo_texture != null:
				textured += 1
	_expect(skel != null, "角色带骨架（站立动画的前提）")
	_expect(meshes >= 1, "角色有网格", "x%d" % meshes)
	_expect(textured >= 1, "角色材质带贴图（DOF 下不会糊成纯色块）", "x%d" % textured)

	# 面部：M30 起允许且要求 —— 有 head 骨即有头部蒙皮
	var has_head := false
	if skel != null:
		for b in skel.get_bone_count():
			if skel.get_bone_name(b).to_lower().contains("head"):
				has_head = true
	_expect(has_head, "有头部骨骼（成品模型自带面部）")

	# 身高契约：M9 的头部判定按角色身高算，7 个角色都在 1.55–1.85 m
	var h := float(a.call("get_height"))
	_expect(h >= 1.55 and h <= 1.85, "身高在 1.55–1.85 m", "%.3f" % h)
	a.queue_free()


func _check_backdrop() -> void:
	print("[背景] T11.1 窗口外的走廊暗示")
	var bg: Node = _scene.get_node_or_null("Main/Backdrop")
	_expect(bg != null, "存在 Backdrop 组")
	if bg == null:
		return
	var wanted: Array[String] = ["CorridorWall", "Wainscot", "ChairRail", "CorridorFloor",
		"DoorJamb", "DoorLeaf", "DoorVision", "LightBox", "NoticeBoard", "CorridorStrip"]
	var missing: Array[String] = []
	for w in wanted:
		if bg.get_node_or_null(w) == null:
			missing.append(w)
	_expect(missing.is_empty(), "十件远景构件齐备", "缺 %s" % str(missing))

	# 背景必须比房间暗：远景比近景亮，窗口会读成一块发光灯箱
	var wall: Node = bg.get_node_or_null("CorridorWall")
	var room: Node = _scene.get_node_or_null("Main/Room/WallLeft")
	var wc := _albedo_of(wall)
	var rc := _albedo_of(room)
	_expect(wc.v < rc.v - 0.05, "走廊背墙明度低于室内墙面",
		"%.2f vs %.2f" % [wc.v, rc.v])

	# 灯箱必须低于 Glow 阈值（1.10），否则它会糊成一团白斑
	var lb: Node = bg.get_node_or_null("LightBox")
	var e := _emission_energy(lb)
	_expect(e > 0.0 and e < 1.10, "灯箱自发光低于 Glow 阈值", "%.2f" % e)

	# 中文标签真的挂上了字体（SystemFont 缺失时 Label3D 会退回默认字体 → 方块）
	var txt: Label3D = bg.get_node_or_null("LightBoxText") as Label3D
	_expect(txt != null and txt.text != "" and txt.font != null, "灯箱有中文标签且指定了字体",
		txt.text if txt != null else "无")


# ----------------------------------------------------- T11.2 药柜复制感

func _check_cabinet() -> void:
	print("[药柜] T11.2 九扇门不再一致")
	var cab: Node = _scene.get_node_or_null("Main/Cabinet")
	if cab == null:
		_expect(false, "存在 Cabinet")
		return

	var leaves: Array[Node] = []
	var glasses: Array[Node] = []
	var handles := 0
	var labels := 0
	var hinges := 0
	for c in cab.get_children():
		var n := String(c.name)
		if n.begins_with("DoorLeaf"):
			leaves.append(c)
		elif n.begins_with("DoorGlass"):
			glasses.append(c)
		elif n.begins_with("DoorHandle"):
			handles += 1
		elif n.begins_with("DoorLabel"):
			labels += 1
		elif n.begins_with("DoorHinge"):
			hinges += 1

	# 9 个格位、3 组对开 → 12 块门板
	_expect(leaves.size() == 12, "门板 12 块（9 格，3 组对开）", str(leaves.size()))
	_expect(glasses.size() == leaves.size(), "每块门板都有磨砂嵌板",
		"%d vs %d" % [glasses.size(), leaves.size()])
	_expect(handles == leaves.size(), "每块门板都有把手", "%d vs %d" % [handles, leaves.size()])
	_expect(labels == 3, "只有 3 扇门有标签牌（全都有就又整齐划一）", str(labels))
	_expect(hinges == 0, "没有半开门（半开在无柜内细节时读作「门掉了」）", str(hinges))

	# 非一致性：门宽至少两种、玻璃明度至少三档
	var widths := {}
	for l in leaves:
		widths[snappedf(_mesh_size(l).x, 0.001)] = true
	_expect(widths.size() >= 2, "门宽不止一种（整扇 / 对开）", str(widths.keys()))

	var tones := {}
	for g in glasses:
		tones[_albedo_of(g).to_html(false)] = true
	_expect(tones.size() >= 3, "磨砂玻璃至少三档明度", str(tones.size()))

	# 精细格位不能被动过：3 个格位，各有内衬 / 标签板 / 灯带
	var slots := 0
	for c in cab.get_children():
		if String(c.name).begins_with("FineSlot"):
			slots += 1
			for w in ["Liner", "LabelPlate", "LedStrip"]:
				if c.get_node_or_null(w) == null:
					_expect(false, "%s 缺少 %s" % [c.name, w])
	_expect(slots == 3, "精细格位仍是 3 个", str(slots))


func _check_desk() -> void:
	print("[台面] T11.2 道具密度")
	var props: Node = _scene.get_node_or_null("Main/DeskProps")
	_expect(props != null, "存在 DeskProps 组")
	if props == null:
		return
	var n := props.get_child_count()
	_expect(n >= 12, "台面道具 ≥ 12 件", str(n))

	# 道具必须在台面范围内：台面 x∈[-1.6,1.6]、z∈[-0.95,-0.05]、y≈0.78
	var off := 0
	for c in props.get_children():
		var p: Vector3 = (c as Node3D).position
		if absf(p.x) > 1.58 or p.z < -0.98 or p.z > -0.03 or p.y < 0.77 or p.y > 0.92:
			off += 1
			print("    · %s 越界 %s" % [c.name, str(p)])
	_expect(off == 0, "道具全部落在台面范围内", "越界 %d" % off)

	# 道具不参与交互：不进第 3 层，也不挡射线
	var interactive := 0
	for c in _all_descendants(props):
		if c is Area3D or c is StaticBody3D:
			interactive += 1
	_expect(interactive == 0, "道具没有碰撞体（不参与交互，也不挡射线）", str(interactive))


# ------------------------------------------------------- T11.4 节奏（数值）

func _check_pacing_values() -> void:
	print("[节奏] T11.4 时长在区间内")
	var slide_in := float(_stage.get("slide_in_time"))
	var slide_out := float(_stage.get("slide_out_time"))
	var pick := float(_station.get("pick_time"))
	var place := float(_station.get("place_time"))
	var deliver := float(_station.get("deliver_time"))
	var loop := float(_director.get("loop_delay"))

	_expect(slide_in >= 1.5 and slide_in <= 2.2, "滑入 1.5–2.2 s", "%.2f" % slide_in)
	_expect(slide_out >= 1.2 and slide_out <= 1.8, "滑出 1.2–1.8 s", "%.2f" % slide_out)
	_expect(pick >= 0.45 and pick <= 0.70, "取药飞行 0.45–0.70 s", "%.2f" % pick)
	_expect(place >= 0.30 and place <= 0.55, "归位飞行 0.30–0.55 s", "%.2f" % place)
	_expect(deliver >= 0.55 and deliver <= 0.90, "交付飞行 0.55–0.90 s", "%.2f" % deliver)
	_expect(loop >= 2.5 and loop <= 4.0, "循环间隔 2.5–4.0 s", "%.2f" % loop)

	# 硬约束：患者必须在上一位走出画面之前不被下一位顶掉
	_expect(loop > slide_out, "循环间隔 > 滑出时长（患者先离场）",
		"%.2f > %.2f" % [loop, slide_out])

	# 自动动画合计：这是唯一可机器验证的「节奏量」。
	# 4.5–5.5 min 由讲解停留撑起来，见 docs/POLISH.md §4
	var total := slide_in + pick * 3.0 + place + deliver + loop
	_expect(total >= 6.0 and total <= 10.0,
		"单轮自动动画合计 6–10 s（其余靠讲解停留）", "%.2f s" % total)


# --------------------------------------------------------- T11.3 交互反馈

func _check_feedback() -> void:
	print("[反馈] T11.3 扩散环 / 弹跳 / 行闪烁")
	await _to_pick()

	# --- 取药：环产生、弹跳、行闪烁，三件事的窗口都只有 0.2–0.4 s ---
	# 采样顺序必须按「存活时间从短到长」排：弹跳 0.22 s、环 0.42 s、行闪 0.38 s。
	# 先查环再查弹跳，弹跳早就回弹到 1.0 了（第一版就是这么挂的）。
	var boxes: Array = _station.call("drug_boxes")
	var target: Node3D = boxes[0] as Node3D
	target.set("flight_time", 0.60)

	var before := int(_station.call("pulse_count"))
	await _press_node_pos(target.global_position)
	await process_frame
	var after := int(_station.call("pulse_count"))
	_expect(after > before, "取药产生扩散环", "%d → %d" % [before, after])

	# 药盒弹跳：scale 峰值必须 > 1.05（补间 0.10 s 上去、0.12 s 回落）
	var peak := 1.0
	for i in 12:
		if is_instance_valid(target):
			peak = maxf(peak, target.scale.x)
		await process_frame
	_expect(peak > 1.05, "药盒离柜时放大回弹", "峰值 %.3f" % peak)

	# 清单行闪烁：0.38 s 的提亮回落
	var row: Control = _cl.get_node_or_null("Body/Items/Row_0") as Control
	_expect(row != null, "清单第 1 行存在")
	if row != null:
		_expect(row.modulate.r > 1.05, "勾选时整行提亮", "%.2f" % row.modulate.r)

	# 扩散环扩张 + 自动回收
	var ring := _find_ring()
	_expect(ring != null, "找得到存活的扩散环")
	if ring != null:
		var s0: float = (ring as Node3D).scale.x
		await _wait_seconds(0.10)
		var s1: float = (ring as Node3D).scale.x if is_instance_valid(ring) else s0
		_expect(s1 > s0, "扩散环在扩张", "%.3f → %.3f" % [s0, s1])
		await _wait_seconds(0.45)
		_expect(not is_instance_valid(ring), "扩散环 0.6 s 内自动回收")

	# --- 取完剩下两盒（清单勾满才会进 PLACE_ON_SCANNER）---
	for i in range(1, boxes.size()):
		if is_instance_valid(boxes[i]):
			await _press_node_pos((boxes[i] as Node3D).global_position)
	await process_frame
	_expect(_step() == 5, "三盒取完仍停在取药（等扫描出库）", _step_name())

	# --- 落位：环必须出现在扫描区附近，而不是别处 ---
	# 第三轮「放入扫描区」不再是独立一步：按扫描台 = 扫描出库并打包，
	# 归位动画与落位环都由 `checkout_started` 触发。
	await _press_node("ScannerHit")
	# M27：三段动画演完才迁移
	await _wait_step(7, 4000)
	_expect(_step() == 7, "F · 扫描出库（三段动画后）→ 8 交付", _step_name())
	var scan_area := _anchor("ScanArea")
	var placed_ring := false
	for i in 240:
		if _ring_near(scan_area, 0.5):
			placed_ring = true
			break
		await process_frame
	_expect(placed_ring, "药品落位时在扫描区打扩散环")

	# --- 交付：环必须出现在窗口交付区附近（扫描仪那圈不算）---
	await _press_node("DeliveryHit")
	var delivery := _anchor("DeliveryArea")
	var deliver_ring := false
	for i in 40:
		if _ring_near(delivery, 0.5):
			deliver_ring = true
			break
		await process_frame
	_expect(deliver_ring, "交付时在窗口交付区打扩散环")


func _check_no_auto_advance() -> void:
	print("[节奏] 每一步都等待玩家（M11 把间隔拉长后复验）")
	await _to_pick()
	var step_before := _step()
	var checked_before := int(_cl.call("checked_count"))
	await _wait_seconds(1.2)
	_expect(_step() == step_before and int(_cl.call("checked_count")) == checked_before,
		"取药步静置 1.2 s 不自动推进", "%s / %d" % [_step_name(), int(_cl.call("checked_count"))])


# -------------------------------------------------------------------- helpers

func _to_pick() -> void:
	_director.call("reset")
	await process_frame
	# 时长压短：headless 下 delta 与真实时间脱钩，等真时长会拖到分钟级
	_stage.set("slide_in_time", 0.05)
	_stage.set("slide_out_time", 0.05)
	_station.set("place_time", 0.12)
	_station.set("scan_time", 0.05)
	_station.set("pack_time", 0.06)
	_station.set("deliver_time", 0.12)
	_director.set("loop_delay", 0.10)
	await _press_node("CallPanelHit")
	await _wait_step(STEP_ARRIVE, 3000)
	await _wait_step(STEP_TAKE_RX, 3000)   # 清单落窗台是自动的
	await _press_paper()                   # 取清单 → 4
	await _press_paper()                   # 举起清单（M24 子态，不推进）
	await _press_paper()                   # 放下清单 → 5
	_expect(_step() == STEP_PICK, "（前置）到达取药步", _step_name())


func _find_ring() -> Node:
	for c in _station.get_children():
		if String(c.name).begins_with("PulseRing"):
			return c
	return null


## 是否存在落在 pos 附近 radius 内的扩散环。
## 只数「有环」不够：扫描出库与交付都会打环，位置不同 —— 断言必须区分是哪一个。
func _ring_near(pos: Vector3, radius: float) -> bool:
	for c in _station.get_children():
		if String(c.name).begins_with("PulseRing") and c is Node3D:
			if (c as Node3D).global_position.distance_to(pos) <= radius:
				return true
	return false


func _press_node(n: String) -> void:
	var node: Node3D = _station.get_node_or_null(n) as Node3D
	if node == null:
		_expect(false, "找到代理 %s" % n)
		return
	await _press_node_pos(node.global_position)


func _press_node_pos(pos: Vector3) -> void:
	await physics_frame
	_aim(pos)
	# 相机是平滑转过去的，只等一帧射线还在半路 → 「对准了却按不中」
	for i in 12:
		await process_frame
	_it.call("refresh")
	_it.call("reset_guard")
	_press_raw()
	await physics_frame


## 纸质清单的按键（M24）。举起态下纸在自己的 `_input()` 里消费 F，
## 而 `_press_raw()` 直接调 InputRouter，绕过了视口分发 —— 必须走真实输入链路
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
	e.device = -1
	e.pressed = true
	_router.call("_input", e)


func _step() -> int:
	return int(_director.get("current_step"))


func _step_name() -> String:
	return String(_director.call("step_name"))


func _anchor(n: String) -> Vector3:
	var m: Node3D = _scene.get_node_or_null("Main/Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


## 取节点自身（或它唯一子网格）的材质颜色
func _albedo_of(n: Node) -> Color:
	if n == null:
		return Color.BLACK
	var mi := n as MeshInstance3D
	if mi == null:
		mi = n.get_node_or_null("Mesh") as MeshInstance3D
	if mi == null or mi.material_override == null:
		return Color.BLACK
	var m := mi.material_override as StandardMaterial3D
	return m.albedo_color if m != null else Color.BLACK


func _emission_energy(n: Node) -> float:
	var mi := n as MeshInstance3D
	if mi == null and n != null:
		mi = n.get_node_or_null("Mesh") as MeshInstance3D
	if mi == null or mi.material_override == null:
		return 0.0
	var m := mi.material_override as StandardMaterial3D
	if m == null or not m.emission_enabled:
		return 0.0
	return m.emission_energy_multiplier


func _mesh_size(n: Node) -> Vector3:
	var mi := n.get_node_or_null("Mesh") as MeshInstance3D
	if mi == null or not (mi.mesh is BoxMesh):
		return Vector3.ZERO
	return (mi.mesh as BoxMesh).size


func _count_prefix(parent: Node, prefix: String) -> int:
	var n := 0
	for c in parent.get_children():
		if String(c.name).begins_with(prefix):
			n += 1
	return n


func _all_descendants(n: Node) -> Array[Node]:
	var out: Array[Node] = []
	var stack: Array[Node] = [n]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		for c in cur.get_children():
			out.append(c)
			stack.append(c)
	return out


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


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
