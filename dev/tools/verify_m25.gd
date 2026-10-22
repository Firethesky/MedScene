extends SceneTree
## M25 验收检查：六格药柜与形似药可取
##
## 判据（DESIGN_V3 §2-M25）：
##   ① 9 盒坐标与标签板不重叠
##   ② 9 个 0.18 m 药盒正视一帧全部可见（最外 40.4° < 半视场 53.8°）
##      且正中药名 ≥ 18 px、最外 ≥ 13 px
##   ③ 形似药可被射线命中、可吸附、按 F 可取
##   ④ 取错后步骤条不动
##   ⑤ 放回后回原格位、可再次取
##   ⑥ `picked_wrong` / `returned` 计数正确
##   ⑦ 真药与形似药色条完全相同、名称不同、规格都印
##
## 为什么「可取」的判据要用真实射线而不是直接调 `execute()`：
## 「能按 F」与「对准时射线打得中」是两件事。M18 当年验的是后者为假，
## 现在要证明它为真 —— 直接调 execute 会绕过射线，等于把要证的东西假设掉了。
## 所以命中/吸附用 `_aim()` + `Interactor.refresh()`，取药动作才用 `execute()`。
##
## ⚠️ 同 verify_m5–m29：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m25.gd

const SCENE_PATH := "res://scenes/main.tscn"
const TM := preload("res://scripts/util/text_metrics.gd")

const STEP_IDLE := 0
const STEP_PICK := 5

## 1080p / FOV 75° / 16:9 的水平半视场
const HALF_FOV_H := 53.8
const NAME_MIN_PX := 18.0
const OUTER_MIN_PX := 13.0
## 盒宽与簇内间距（M29 定案）
const BOX_W := 0.18
const CLUSTER_PITCH := 0.19

var _fail := 0
var _scene: Node3D
var _station: Node
var _director: Node
var _rig: Node
var _it: Node
var _bus: Node

var _started := false
## 清单勾选信号计数（取错不该勾清单）
var _toggles: Array[Vector2i] = []


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M25] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_station = _scene.get_node_or_null("Station")
	_rig = _scene.get_node_or_null("CameraRig")
	_it = _scene.get_node_or_null("Interactor")
	_director = root.get_node_or_null("Director")
	_bus = root.get_node_or_null("EventBus")
	if _station == null or _rig == null or _it == null or _director == null:
		push_error("[M25] 场景或单例缺失")
		_fail += 1


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await physics_frame
	print("=== M25 六格药柜与形似药可取 ===")
	if _fail > 0:
		print("场景加载失败，终止")
		quit(1)
		return

	_bus.connect("checklist_toggled", func(i: int, c: bool) -> void:
		_toggles.append(Vector2i(i, 1 if c else 0)))

	_check_layout()
	_check_visual()
	await _check_hit()
	await _check_wrong_pick()
	await _check_return()
	await _check_real_box()
	await _check_name_checked()
	await _check_guide()
	await _check_gate()
	await _check_reset()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------ 布局与可读性

func _check_layout() -> void:
	print("\n[布局] 9 盒同屏与字高")
	_jump_pick()
	var boxes: Array = _station.call("drug_boxes")
	var decoys: Array = _station.call("decoys")
	_expect(boxes.size() == 3, "三味药各一盒真药", str(boxes.size()))
	_expect(decoys.size() == 6, "每味药两盒形似药（共 6 盒）", str(decoys.size()))

	var cam: Camera3D = _rig.call("get_camera")
	var all: Array = []
	all.append_array(boxes)
	all.append_array(decoys)
	_expect(all.size() == 9, "柜上共 9 盒", str(all.size()))

	# 水平夹角：以相机前向（yaw 180° 面向药柜）为基准
	var worst_deg := 0.0
	var worst_px := 999.0
	var behind := 0
	for b: Node3D in all:
		var d: Vector3 = b.global_position - cam.global_position
		d.y = 0.0
		var deg: float = rad_to_deg(atan2(absf(d.x), absf(d.z)))
		worst_deg = maxf(worst_deg, deg)
		if deg > HALF_FOV_H:
			behind += 1
		var nm: Label3D = b.get_node_or_null("Name") as Label3D
		if nm != null:
			worst_px = minf(worst_px, TM.projected_glyph_px(nm, cam, 1080))
	_expect(behind == 0, "9 盒都在水平半视场内（< 53.8°）", "最外 %.1f°" % worst_deg)
	_expect(worst_deg < 42.0, "最外一盒 ≤ 42°（设计值 40.4°）", "%.1f°" % worst_deg)
	_expect(worst_px >= OUTER_MIN_PX, "最外一盒药名 ≥ 13 px", "%.1f px" % worst_px)

	# 正中药名 ≥ 18 px（取第 2 味药的真药：它在中间格位）
	var center: Label3D = (boxes[1] as Node3D).get_node_or_null("Name") as Label3D
	var cpx: float = TM.projected_glyph_px(center, cam, 1080) if center != null else 0.0
	_expect(cpx >= NAME_MIN_PX, "正中药名 ≥ 18 px", "%.1f px" % cpx)

	# 同簇三盒的 x 间距 ≥ 盒宽：小于盒宽就是「盒子互相压住」
	var overlap := 0
	for i in boxes.size():
		var xs: Array[float] = [(boxes[i] as Node3D).global_position.x]
		for d: Node3D in _station.call("decoys_for", i):
			xs.append(d.global_position.x)
		xs.sort()
		for g in range(1, xs.size()):
			if absf(xs[g] - xs[g - 1]) < BOX_W - 0.001:
				overlap += 1
	_expect(overlap == 0, "同簇相邻两盒不重叠（间距 ≥ 盒宽）", "%d 处重叠" % overlap)

	var gaps_ok := 0
	for i in boxes.size():
		var xs2: Array[float] = [(boxes[i] as Node3D).global_position.x]
		for d: Node3D in _station.call("decoys_for", i):
			xs2.append(d.global_position.x)
		xs2.sort()
		for g in range(1, xs2.size()):
			if absf((xs2[g] - xs2[g - 1]) - CLUSTER_PITCH) < 0.005:
				gaps_ok += 1
	_expect(gaps_ok == 6, "每簇两处 0.19 m 等距", "%d / 6" % gaps_ok)


# ------------------------------------------------------------ 视觉一致

func _check_visual() -> void:
	print("\n[视觉] 同色条、不同名、都印规格")
	var boxes: Array = _station.call("drug_boxes")
	var bad_color := 0
	var full_same := 0
	var name_diff := 0
	var no_spec := 0
	var bad_size := 0
	for i in boxes.size():
		var real: Node3D = boxes[i]
		var r_stripe: MeshInstance3D = real.get_node_or_null("Stripe") as MeshInstance3D
		var r_mat: StandardMaterial3D = null
		if r_stripe != null:
			r_mat = r_stripe.material_override as StandardMaterial3D
		var r_body: MeshInstance3D = real.get_node_or_null("Body") as MeshInstance3D
		var r_size: Vector3 = (r_body.mesh as BoxMesh).size if r_body != null else Vector3.ZERO
		var r_text := String(real.call("box_label_text")).replace("\n", "")
		var r_name := String((real.get("drug") as Resource).get("name"))
		var r_spec := String((real.get("drug") as Resource).get("spec"))

		for d: Node3D in _station.call("decoys_for", i):
			var d_stripe: MeshInstance3D = d.get_node_or_null("Stripe") as MeshInstance3D
			var d_mat: StandardMaterial3D = null
			if d_stripe != null:
				d_mat = d_stripe.material_override as StandardMaterial3D
			if r_mat == null or d_mat == null or not r_mat.albedo_color.is_equal_approx(d_mat.albedo_color):
				bad_color += 1
			var d_body: MeshInstance3D = d.get_node_or_null("Body") as MeshInstance3D
			var d_size: Vector3 = (d_body.mesh as BoxMesh).size if d_body != null else Vector3.ZERO
			if not d_size.is_equal_approx(r_size):
				bad_size += 1
			var d_text := String(d.call("box_label_text")).replace("\n", "")
			# 形似药有两种（M29 内容）：同名不同规格、不同剂型。
			# 「完全一样」才是缺陷 —— 那等于摆了一盒一模一样的货，白占位置
			if d_text.contains(r_name) and d_text.contains(r_spec):
				full_same += 1
			# 形似药的规格必须与真药不同（形似点成立）且必须印出来
			var items: Array = (real.get("drug") as Resource).call("decoy_items")
			var spec := ""
			for it: Dictionary in items:
				if d_text.contains(String(it.get("spec", ""))):
					spec = String(it.get("spec", ""))
			if spec.is_empty() or spec == r_spec:
				no_spec += 1
		if not r_text.contains(r_spec):
			no_spec += 1
		# 每味药至少有一盒是「不同剂型」——需求 §6.4 的「药名看起来很像但不同」
		var diff := false
		for d2: Node3D in _station.call("decoys_for", i):
			var dn := String(d2.call("box_label_text")).split("\n")[0]
			if dn != r_name:
				diff = true
		if diff:
			name_diff += 1
	_expect(bad_color == 0, "形似药与真药的色条完全相同", "%d 盒不同" % bad_color)
	_expect(bad_size == 0, "形似药与真药同尺寸", "%d 盒不同" % bad_size)
	_expect(full_same == 0, "没有一盒与真药「名称 + 规格」完全相同", "%d 盒" % full_same)
	_expect(name_diff == 3, "每味药都有一盒不同剂型的形似药", "%d / 3" % name_diff)
	_expect(no_spec == 0, "真药与形似药都印规格，且形似药规格不同", "%d 处不合" % no_spec)

	# 双面印标签（需求 §6.3）：取药后盒子落在暂存区，玩家看到的是它的背面
	var no_back := 0
	var back_mismatch := 0
	for b: Node3D in _all_boxes():
		var fn: Label3D = b.get_node_or_null("Name") as Label3D
		var bn: Label3D = b.get_node_or_null("NameBack") as Label3D
		var fs: Label3D = b.get_node_or_null("Spec") as Label3D
		var bs: Label3D = b.get_node_or_null("SpecBack") as Label3D
		if fn == null or bn == null or fs == null or bs == null:
			no_back += 1
			continue
		if fn.text != bn.text or fs.text != bs.text:
			back_mismatch += 1
	_expect(no_back == 0, "九盒都有背面标签（NameBack / SpecBack）", "%d 盒缺" % no_back)
	_expect(back_mismatch == 0, "背面文字与正面一致", "%d 盒不一致" % back_mismatch)
	# 背面色条与正面同色（同一 index 取色）
	var stripe_mismatch := 0
	for b: Node3D in _all_boxes():
		var sf: MeshInstance3D = b.get_node_or_null("Stripe") as MeshInstance3D
		var sb: MeshInstance3D = b.get_node_or_null("StripeBack") as MeshInstance3D
		if sf == null or sb == null:
			stripe_mismatch += 1
			continue
		var mf := sf.material_override as StandardMaterial3D
		var mb := sb.material_override as StandardMaterial3D
		if mf == null or mb == null or not mf.albedo_color.is_equal_approx(mb.albedo_color):
			stripe_mismatch += 1
	_expect(stripe_mismatch == 0, "背面色条与正面同色", "%d 盒不合" % stripe_mismatch)


# ------------------------------------------------------------ 命中与吸附

func _check_hit() -> void:
	print("\n[命中] 形似药可被射线命中、可吸附")
	var decoy: Node3D = _station.call("decoy_for", 0) as Node3D
	if decoy == null:
		_expect(false, "存在 1 号形似药")
		return
	_expect(decoy.has_method("execute") and decoy.has_method("is_available"),
		"形似药继承 Interactable 契约")
	_expect(decoy is CollisionObject3D, "形似药有命中体")
	_expect(String(decoy.call("get_prompt")) == "按 F · 取药", "提示为「取药」",
		String(decoy.call("get_prompt")))
	_expect(bool(decoy.call("is_available")), "取药步形似药可用")

	# 关吸附：中心射线直接命中它
	_it.set("snap_enabled", false)
	_aim(decoy.global_position)
	await physics_frame
	_it.call("refresh")
	_expect(_target() == decoy, "中心射线命中形似药本身（不是真药）",
		_name_of(_target()))

	# 开吸附：偏 2° 对准，环采样把它吸回来 —— 「可吸附」的判据。
	#
	# 断言写「目标是一盒形似药」而不是「目标就是刚才那盒」：2.4° 的环射线
	# 在同簇里可能先打到相邻的另一盒形似药（两盒间距 0.19 m ≈ 6.8°，
	# 环半径比它小，但环有 8 个方向，落到哪一盒取决于偏转方向）。
	# 要证的是「吸附能选中形似药」，不是「吸附选中了哪一盒」。
	_it.set("snap_enabled", true)
	_aim(decoy.global_position, 2.0)
	await physics_frame
	_it.call("refresh")
	var t: Object = _target()
	var is_decoy: bool = t != null and String(t.get("name")).begins_with("DrugDecoy")
	_expect(is_decoy, "偏 2° 时吸附到形似药（不是真药）", _name_of(t))


# ------------------------------------------------------------ 取错

func _check_wrong_pick() -> void:
	print("\n[取错] 可取、不推进、记 picked_wrong")
	_jump_pick()
	var decoy: Node3D = _station.call("decoy_for", 0) as Node3D
	var real: Node3D = (_station.call("drug_boxes") as Array)[0] as Node3D
	for b: Node in _all_boxes():
		b.set("flight_time", 0.06)
	_toggles.clear()

	_expect(bool(decoy.call("execute")), "按 F 取走形似药")
	_expect(bool(decoy.call("is_taken")), "形似药标记为已取")
	_expect(not bool(real.call("is_taken")), "同簇真药未被取")
	_expect(_step() == STEP_PICK, "取错后仍停在取药", _step_name())
	_expect(_toggles.is_empty(), "取错不勾清单（清单只有三行真药）", str(_toggles))
	var rec: RefCounted = _director.call("current_record")
	_expect(int(rec.get("picked_wrong")) == 1, "picked_wrong = 1",
		str(rec.get("picked_wrong")))
	_expect(int(rec.get("returned")) == 0, "returned 仍为 0", str(rec.get("returned")))

	await _wait(0.25)
	_expect(bool(decoy.call("is_staged")), "形似药落到暂存区")
	_expect(String(decoy.call("get_prompt")) == "按 F · 放回柜台",
		"暂存区提示为「放回柜台」", String(decoy.call("get_prompt")))
	var staged_pos: Vector3 = _station.call("_staging_slot_pos", 3)
	_expect((decoy as Node3D).global_position.distance_to(staged_pos) < 0.02,
		"形似药落在自己的暂存槽位", "%.3f m" % (decoy as Node3D).global_position.distance_to(staged_pos))


# ------------------------------------------------------------ 放回

func _check_return() -> void:
	print("\n[放回] 回原格位、可再次取")
	var decoy: Node3D = _station.call("decoy_for", 0) as Node3D
	var home: Vector3 = decoy.get("cabinet_pos")
	_expect(bool(decoy.call("execute")), "按 F 放回形似药")
	_expect(_step() == STEP_PICK, "放回不推进步骤", _step_name())
	var rec: RefCounted = _director.call("current_record")
	_expect(int(rec.get("returned")) == 1, "returned = 1", str(rec.get("returned")))
	_expect(int(rec.get("picked_wrong")) == 0, "放回后 picked_wrong 归零（手上没有错药了）",
		str(rec.get("picked_wrong")))

	await _wait(0.25)
	_expect((decoy as Node3D).global_position.distance_to(home) < 0.005,
		"回原格位（误差 < 5 mm）", "%.4f m" % (decoy as Node3D).global_position.distance_to(home))
	_expect(not bool(decoy.call("is_taken")), "放回后标记为未取")
	_expect(bool(decoy.call("is_available")), "放回后可再次交互")
	_expect(String(decoy.call("get_prompt")) == "按 F · 取药", "提示回到「取药」",
		String(decoy.call("get_prompt")))

	# 再取一次，证明「放回 → 再取」是闭环
	_expect(bool(decoy.call("execute")), "放回后可再次取走")
	_expect(int(rec.get("picked_wrong")) == 1, "再取后 picked_wrong 回到 1",
		str(rec.get("picked_wrong")))
	await _wait(0.25)
	_expect(bool(decoy.call("execute")), "再放回一次")
	await _wait(0.25)
	_expect(int(rec.get("returned")) == 2, "returned = 2", str(rec.get("returned")))
	_expect(int(rec.get("picked_wrong")) == 0, "再次放回后 picked_wrong 归零",
		str(rec.get("picked_wrong")))


# ------------------------------------------------------------ 真药

func _check_real_box() -> void:
	print("\n[真药] 勾清单、放回后撤销")
	var real: Node3D = (_station.call("drug_boxes") as Array)[0] as Node3D
	_toggles.clear()
	_expect(bool(real.call("execute")), "取走真药")
	await _wait(0.25)
	_expect(_toggles.size() == 1 and _toggles[0] == Vector2i(0, 1),
		"真药取走时勾清单第 1 行", str(_toggles))
	var rec: RefCounted = _director.call("current_record")
	_expect((rec.get("picked_correct") as Array).has(0), "picked_correct 含第 1 味",
		str(rec.get("picked_correct")))
	_expect(int(rec.get("picked_wrong")) == 0, "取真药不影响 picked_wrong",
		str(rec.get("picked_wrong")))
	_expect(_step() == STEP_PICK, "取真药也不自动推进（出口是扫描出库）", _step_name())

	_toggles.clear()
	_expect(bool(real.call("execute")), "把真药放回")
	await _wait(0.25)
	_expect(_toggles.size() == 1 and _toggles[0] == Vector2i(0, 0),
		"放回真药时取消勾选", str(_toggles))
	rec = _director.call("current_record")
	_expect(not (rec.get("picked_correct") as Array).has(0), "picked_correct 移除该味",
		str(rec.get("picked_correct")))
	_expect(int(rec.get("returned")) == 3, "returned = 3", str(rec.get("returned")))


# ------------------------------------------------------------ 核对药品名

func _check_name_checked() -> void:
	print("\n[核对] 对准即算核对过药品名")
	var boxes: Array = _station.call("drug_boxes")
	var real: Node3D = boxes[1] as Node3D
	var decoy: Node3D = _station.call("decoy_for", 1) as Node3D
	var rec: RefCounted = _director.call("current_record")
	var checked: Array = rec.get("drug_name_checked")
	_expect(not checked.has(1), "核对前第 2 味未记录", str(checked))

	_it.set("snap_enabled", false)
	_aim(real.global_position)
	await physics_frame
	_it.call("refresh")
	_expect((rec.get("drug_name_checked") as Array).has(1),
		"对准真药 → 记入 drug_name_checked", str(rec.get("drug_name_checked")))

	# 形似药的下标与真药相同：记它会让「核对过」变成假事实
	rec = _director.call("current_record")
	var before: int = (rec.get("drug_name_checked") as Array).size()
	_aim(decoy.global_position)
	await physics_frame
	_it.call("refresh")
	rec = _director.call("current_record")
	_expect((rec.get("drug_name_checked") as Array).size() == before,
		"对准形似药不记核对（它没有独立下标）",
		"%d → %d" % [before, (rec.get("drug_name_checked") as Array).size()])

	# 重复对准不重复记
	_aim(real.global_position)
	await physics_frame
	_it.call("refresh")
	var count := 0
	for v: int in (rec.get("drug_name_checked") as Array):
		if v == 1:
			count += 1
	_expect(count == 1, "重复对准同一盒只记一次", str(count))


# ------------------------------------------------------------ 步骤指引

func _check_guide() -> void:
	print("\n[指引] 下一盒未取的真药")
	_jump_pick()
	var boxes: Array = _station.call("drug_boxes")
	var first: Node3D = _station.call("next_pending_box") as Node3D
	_expect(first == boxes[0], "目标指向第 1 味真药", _name_of(first))
	_expect(int(_station.call("pending_box_ordinal")) == 1, "序号 1/3",
		str(_station.call("pending_box_ordinal")))

	# 取走两盒，目标顺延；第三盒取走后没有目标
	for i in 2:
		(boxes[i] as Node).set("flight_time", 0.05)
		(boxes[i] as Node).call("execute")
		await _wait(0.2)
	_expect(_station.call("next_pending_box") == boxes[2], "目标顺延到第 3 味",
		_name_of(_station.call("next_pending_box")))
	(boxes[2] as Node).call("execute")
	await _wait(0.2)
	_expect(_station.call("next_pending_box") == null, "三盒取完 → 无目标")

	# 放回一盒，目标回来（「放回后自行再取」的指引侧表现）
	(boxes[2] as Node).call("execute")
	await _wait(0.25)
	_expect(_station.call("next_pending_box") == boxes[2], "放回后目标重新指向它",
		_name_of(_station.call("next_pending_box")))


# ------------------------------------------------------------ 步骤门禁

func _check_gate() -> void:
	print("\n[门禁] 非取药步不可取")
	_director.call("reset")
	await _wait(0.05)
	_expect(_step() == STEP_IDLE, "复位回到待机", _step_name())
	var decoy: Node3D = _station.call("decoy_for", 0) as Node3D
	_expect(decoy != null and not bool(decoy.call("is_available")),
		"待机时形似药不可用")
	_expect(not bool(decoy.call("execute")), "待机时按 F 被拒")
	_expect(_step() == STEP_IDLE, "被拒后步骤不变", _step_name())


# ------------------------------------------------------------ 复位

func _check_reset() -> void:
	print("\n[复位] 事实与盒子都回到初始")
	_jump_pick()
	var decoy: Node3D = _station.call("decoy_for", 0) as Node3D
	for b: Node in _all_boxes():
		b.set("flight_time", 0.05)
	decoy.call("execute")
	await _wait(0.2)
	var rec: RefCounted = _director.call("current_record")
	_expect(int(rec.get("picked_wrong")) == 1, "复位前 picked_wrong = 1",
		str(rec.get("picked_wrong")))

	# 先把视线从药柜移开：`set_highlight` 会在复位后重新记「核对过」，
	# 那是功能正确（对准即算），不是复位没清 —— 但会让这条断言测不到东西
	_rig.call("set_view_deg", 0.0, 0.0)
	await physics_frame
	_director.call("reset")
	await _wait(0.1)
	rec = _director.call("current_record")
	_expect(int(rec.get("picked_wrong")) == 0, "复位清空 picked_wrong",
		str(rec.get("picked_wrong")))
	_expect(int(rec.get("returned")) == 0, "复位清空 returned", str(rec.get("returned")))
	_expect((rec.get("drug_name_checked") as Array).is_empty(), "复位清空核对记录",
		str(rec.get("drug_name_checked")))
	_expect((_station.call("decoys") as Array).size() == 6, "复位后形似药重建 6 盒",
		str((_station.call("decoys") as Array).size()))
	var fresh: Node3D = _station.call("decoy_for", 0) as Node3D
	_expect(fresh != null and not bool(fresh.call("is_taken")), "重建后的形似药未被取")


# -------------------------------------------------------------------- 工具

## 跳到取药步。**不是协程**：jump_to 是同步的（step_changed 当场发出），
## 需要等物理帧的地方（射线、吸附）由调用方自己 await
func _jump_pick() -> void:
	_director.call("jump_to", STEP_PICK, "M25 验收")


func _all_boxes() -> Array:
	var out: Array = []
	out.append_array(_station.call("drug_boxes"))
	out.append_array(_station.call("decoys"))
	return out


func _target() -> Object:
	return _it.call("get_target")


func _name_of(o: Object) -> String:
	if o == null:
		return "null"
	return String(o.get("name"))


func _step() -> int:
	return int(_director.get("current_step"))


func _step_name() -> String:
	return String(_director.call("step_name"))


## 把视线对准某个世界坐标；yaw_off 是额外偏转（度），用于验吸附
func _aim(pos: Vector3, yaw_off: float = 0.0) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)) + yaw_off,
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
