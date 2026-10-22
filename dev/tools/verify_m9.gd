extends SceneTree
## M9 验收检查：患者演出与循环
##
## 验收项（DESIGN M9）：
##   1. 患者沿固定世界路径滑入至窗口前（M30 起站立时有 gltf 循环动画）
##   2. 停留期间完全静止
##   3. 滑出后模型与碰撞被正确移除
##   4. 连续 3 轮不出现模型叠加
##   5. 患者不在画面内时的边缘引导（T9.4）
##
## 用 main.tscn 的完整场景，直接驱动 PatientStage 与 Director。
## 只有「玩家按 F」这一环不在这里验 —— 那由 verify_m8 覆盖。
##
## ⚠️ 同 verify_m5–m8：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m9.gd

const SCENE_PATH := "res://dev/dev_m9.tscn"
const ACTOR_PATH := "res://scenes/patient_actor.tscn"

const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_VERIFY_ID := 4
const STEP_PICK := 5
const STEP_DELIVER := 7

## 位置比较容差（米）
const EPS := 0.001

var _fail := 0
var _scene: Node3D
var _stage: Node
var _station: Node
var _rig: Node
var _bus: Node
var _director: Node
var _hud: Node
var _guidance_label: Label

var _elapsed := 0.0
var _started := false
var _max_actors := 0

## 信号捕获
var _guide_active := false
var _guide_side := 0
var _guide_events := 0


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M9] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_stage = _scene.get_node_or_null("Main/PatientStage")
	_rig = _scene.get_node_or_null("Main/CameraRig")
	_hud = _scene.get_node_or_null("Main/HUD")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	if _stage == null or _rig == null or _hud == null or _bus == null or _director == null:
		push_error("[M9] 场景或单例缺失：stage=%s rig=%s hud=%s bus=%s director=%s"
			% [str(_stage), str(_rig), str(_hud), str(_bus), str(_director)])
		_fail += 1
	_bus.connect("patient_offscreen_changed", Callable(self, "_on_guidance"))


func _process(delta: float) -> bool:
	_elapsed += delta
	if _stage != null:
		_max_actors = maxi(_max_actors, int(_stage.call("actor_count")))
	if _started:
		return false
	_started = true
	_run()
	return false


func _on_guidance(active: bool, side: int) -> void:
	_guide_active = active
	_guide_side = side
	_guide_events += 1


func _run() -> void:
	await physics_frame
	await physics_frame
	_guidance_label = _hud.get_node_or_null("Root/Guidance") as Label

	# 动画压到最短：headless 下 delta 走得比真实时间慢
	_station = _scene.get_node_or_null("Main/Station")
	if _station == null:
		_expect(false, "主场景存在 Station")
	else:
		_station.set("place_time", 0.02)
		_station.set("scan_time", 0.02)
		_station.set("pack_time", 0.03)
	_stage.set("slide_in_time", 0.03)
	_stage.set("slide_out_time", 0.03)
	_director.set("loop_delay", 0.02)

	print("=== M9 验收检查 ===")
	_check_wiring()
	await _check_variants()
	await _check_slide_in()
	await _check_still()
	_check_collision()
	await _check_slide_out()
	await _check_guidance()
	await _check_three_rounds()
	_check_no_overlap()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# -------------------------------------------------------------------- 装配

func _check_wiring() -> void:
	print("[装配] PatientStage 与锚点")
	_expect(_stage != null, "main.tscn 挂了 PatientStage")
	var anchors: Node = _scene.get_node_or_null("Main/Anchors")
	_expect(anchors != null and anchors.has_node("PatientEntry"), "有 PatientEntry 锚点")
	_expect(anchors != null and anchors.has_node("PatientStop"), "有 PatientStop 锚点")
	_expect(int(_stage.call("actor_count")) == 0, "初始没有患者")


# ------------------------------------------------------------ 模型（M30 改写）

## V2 这里验的是「3 个程序化变体只换配色与身高、无骨骼、无面部」。
## M30 换成了 7 个 gltf 成品角色，三条断言全部反转：
##   - 变体表 → `patient_models.tres`（7 条）
##   - 无骨骼 → **必须有** Skeleton3D 与 AnimationPlayer，且动画在播
##   - 无面部 → **必须有**面部（需求 §7.3 明确采用成品模型自带面部）
func _check_variants() -> void:
	print("[模型] M30：7 个 gltf 角色，每个只显示 1 副骨架")
	var packed: PackedScene = load(ACTOR_PATH)
	var ids: Array[String] = []
	var with_anim := 0
	var single := 0
	var faces := 0

	for v in 7:
		var a: Node3D = packed.instantiate() as Node3D
		a.call("configure", v)
		root.add_child(a)
		await process_frame

		ids.append(String(a.call("get_model_id")))
		if int(a.call("visible_rig_count")) == 1:
			single += 1
		var ap: AnimationPlayer = a.call("anim_player")
		if ap != null and ap.is_playing():
			with_anim += 1
		# 面部：头部是**骨骼**不是节点（网格统一叫 Object_N），
		# 所以查骨架里的 head 骨 —— 有头骨就有头部蒙皮几何
		if _has_head_bone(a):
			faces += 1
		a.queue_free()
		await process_frame

	_expect(ids.size() == 7, "7 个角色都能构建", str(ids.size()))
	var uniq := {}
	for id: String in ids:
		uniq[id] = true
	_expect(uniq.size() == ids.size(), "7 个角色互不相同", str(ids))
	_expect(not ids.has("little_boy_B"), "不含 little_boy_B", str(ids))
	_expect(single == 7, "每个角色只显示 1 副骨架（其余 7 个不可见）", "%d / 7" % single)
	_expect(with_anim == 7, "每个角色的站立动画都在播", "%d / 7" % with_anim)
	_expect(faces == 7, "每个角色都有头部几何（成品模型自带面部）", "%d / 7" % faces)


func _has_head_bone(actor: Node) -> bool:
	for c in _all_descendants(actor):
		if c is Skeleton3D:
			var sk := c as Skeleton3D
			for b in sk.get_bone_count():
				if sk.get_bone_name(b).to_lower().contains("head"):
					return true
	return false


func _actor_constants() -> Dictionary:
	var packed: PackedScene = load(ACTOR_PATH)
	var inst: Node = packed.instantiate()
	var map: Dictionary = (inst.get_script() as Script).get_script_constant_map()
	inst.free()
	return map


# ---------------------------------------------------- 滑入路径（T9.1 / T9.2）

func _check_slide_in() -> void:
	print("[滑入] 世界空间固定路径 PatientEntry → PatientStop")
	var entry: Vector3 = _anchor("PatientEntry")
	var stop: Vector3 = _anchor("PatientStop")

	# 拉长滑入时长，好在半路采样
	_stage.set("slide_in_time", 0.4)
	_stage.call("debug_spawn", 0)
	var actor: Node3D = _stage.call("get_current_actor")
	_expect(actor != null, "生成成功")
	if actor == null:
		return
	_expect(actor.global_position.distance_to(entry) < EPS, "起点 = PatientEntry",
		str(actor.global_position))

	# 半路：位置必须落在 entry→stop 的线段上
	await _wait_seconds(0.2)
	var mid: Vector3 = actor.global_position
	var seg := stop - entry
	var t: float = (mid - entry).dot(seg) / seg.length_squared()
	var on_line := (entry + seg * clampf(t, 0.0, 1.0)).distance_to(mid) < 0.01
	_expect(t > 0.05 and t < 0.95, "中途确实在移动", "t=%.2f" % t)
	_expect(on_line, "中途点落在线段上（无侧移）")

	# 朝向：M30 起 gltf 角色的正面是 +Z，`facing_deg` 直接就是「相对正面的偏角」
	# （V2 的 196° 是给正面朝 −Z 的程序化人形用的，那个基准已经不存在了）
	var yaw: float = actor.rotation_degrees.y
	var off: float = absf(fposmod(yaw + 180.0, 360.0) - 180.0)
	_expect(off <= 30.0, "朝向在正面 ±30° 内（不背对玩家）", "%.1f°" % off)

	await _wait_until(func() -> bool: return bool(_stage.call("is_arrived")), 4000)
	_expect(actor.global_position.distance_to(stop) < EPS, "终点 = PatientStop",
		str(actor.global_position))
	_expect(bool(_stage.call("is_arrived")), "is_arrived = true")


# ------------------------------------------------------------ 停留静止（T9.1）

func _check_still() -> void:
	print("[静止] 停留期间位置与朝向不变")
	var actor: Node3D = _stage.call("get_current_actor")
	if actor == null:
		_expect(false, "有患者在場")
		return
	var p0: Vector3 = actor.global_position
	var r0: Vector3 = actor.rotation_degrees
	await _wait_seconds(0.3)
	_expect(actor.global_position.distance_to(p0) < EPS, "位置未变",
		str(actor.global_position - p0))
	_expect(actor.rotation_degrees.is_equal_approx(r0), "朝向未变", str(actor.rotation_degrees))


# ------------------------------------------------------------------ 碰撞

func _check_collision() -> void:
	print("[碰撞] 患者有碰撞体且不在交互层")
	var actor: Node = _stage.call("get_current_actor")
	if actor == null:
		_expect(false, "有患者在場")
		return
	var body: Node = actor.get_node_or_null("Body")
	_expect(body is StaticBody3D, "有 StaticBody3D")
	_expect(body != null and body.get_node_or_null("Shape") != null, "有 CollisionShape3D")
	# 第 3 层是 interactable：患者一旦落在这层，中心射线就会命中他
	var layer := int(body.get("collision_layer")) if body != null else 0
	_expect((layer & (1 << 2)) == 0, "不在交互层（否则会被射线命中）", "layer=%d" % layer)


# ------------------------------------------------------------ 滑出移除（T9.2）

func _check_slide_out() -> void:
	print("[滑出] 离场后模型与碰撞一并移除")
	var actor: Node = _stage.call("get_current_actor")
	if actor == null:
		_expect(false, "有患者在場")
		return
	var exit_target: Vector3 = _anchor("PatientEntry") + (_stage.get("exit_offset") as Vector3)
	_stage.call("debug_leave")
	# 用 stage 的实例计数而不是捕获 actor 变量：节点被 free 之后，
	# lambda 里那个捕获会变成「已释放对象」，Godot 会刷一条 ERROR 日志
	await _wait_until(func() -> bool: return int(_stage.call("actor_count")) == 0, 4000)
	_expect(not is_instance_valid(actor), "演员节点已释放")
	_expect(int(_stage.call("actor_count")) == 0, "场景里没有残留患者",
		str(_stage.call("actor_count")))
	_expect(_stage.call("get_current_actor") == null, "stage 已清空引用")
	_expect(exit_target.x > _anchor("PatientEntry").x, "滑出方向越过入口（不会原地消失）")


# ------------------------------------------------------- 边缘引导（T9.4）

func _check_guidance() -> void:
	print("[引导] T9.4 患者不在画面内时给边缘提示")
	var cam: Camera3D = _rig.call("get_camera")
	var entry: Vector3 = _anchor("PatientEntry")

	# 1 侧向判定：叉积符号（不依赖相机朝向的数值巧合）
	var right: int = int(_stage.call("_side_of", cam, Vector3(entry.x, 1.6, entry.z)))
	var left: int = int(_stage.call("_side_of", cam, Vector3(-entry.x, 1.6, entry.z)))
	_expect(right == 1, "目标在右侧 → side = +1", str(right))
	_expect(left == -1, "目标在左侧 → side = -1", str(left))

	# 2 投影判定：正对窗口时患者在画面内，转身后不在
	_station = _scene.get_node_or_null("Main/Station")
	if _station == null:
		_expect(false, "主场景存在 Station")
	else:
		_station.set("place_time", 0.02)
		_station.set("scan_time", 0.02)
		_station.set("pack_time", 0.03)
	_stage.set("slide_in_time", 0.03)
	_stage.call("debug_spawn", 0)
	await _wait_until(func() -> bool: return bool(_stage.call("is_arrived")), 4000)
	_rig.call("set_view_deg", 0.0, 0.0)
	await _wait_seconds(0.25)
	var actor: Node = _stage.call("get_current_actor")
	_expect(bool(_stage.call("is_head_on_screen", cam, actor.call("get_head_position"))),
		"正对窗口 → 患者在画面内")
	_expect(not _guide_active, "画面内时不出提示")

	# 3 转身 180°：患者到身后，提示亮起且指向左侧
	_guide_events = 0
	_rig.call("set_view_deg", 180.0, 0.0)
	await _wait_until(func() -> bool: return _guide_active, 4000)
	_expect(_guide_active, "转身后提示亮起")
	_expect(_guide_side == -1, "提示在左侧（转身后患者落在左后方）", str(_guide_side))
	_expect(_guide_events > 0, "patient_offscreen_changed 已发射", str(_guide_events))
	await process_frame
	_expect(_guidance_label != null and _guidance_label.text.contains("◀"),
		"HUD 文案指向左侧", _guidance_label.text if _guidance_label != null else "null")

	# 4 转回来：提示熄灭
	_rig.call("set_view_deg", 0.0, 0.0)
	await _wait_until(func() -> bool: return not _guide_active, 4000)
	_expect(not _guide_active, "转回窗口后提示熄灭")

	# 5 复位：提示必须一起收起
	_rig.call("set_view_deg", 180.0, 0.0)
	await _wait_until(func() -> bool: return _guide_active, 4000)
	_director.call("reset")
	await process_frame
	_expect(not _guide_active, "复位后提示立即熄灭")
	_rig.call("set_view_deg", 0.0, 0.0)
	await _wait_seconds(0.2)


# ------------------------------------------- 连续 3 轮不叠加（T9.2 验收第 4 条）

func _check_three_rounds() -> void:
	print("[循环] 连续 3 轮，每轮只有一位患者")
	_max_actors = 0
	for r in 3:
		await _drive_round(r + 1)


func _drive_round(idx: int) -> void:
	if int(_director.get("current_step")) != STEP_IDLE:
		_director.call("reset")
		await process_frame

	_director.call("request", &"call")
	await _wait_step(STEP_ARRIVE, 4000)
	_expect(int(_stage.call("actor_count")) == 1, "第 %d 轮：患者就位且有且仅有一个" % idx,
		str(_stage.call("actor_count")))

	# 第三轮 8 步：清单落窗台（自动）→ 取清单 → 放下 → 取药 → 扫描出库 → 交付
	_director.call("request", &"rx_placed")
	await process_frame
	_director.call("request", &"receive_rx")
	_director.call("request", &"paper_down")
	await process_frame
	var station: Node = _scene.get_node_or_null("Main/Station")
	for b in station.call("drug_boxes"):
		if is_instance_valid(b):
			(b as Node).call("execute")
	await process_frame
	_director.call("request", &"checkout")
	# M27：扫描打包要演完三段才迁移，不能按下即交付
	await _wait_step(STEP_DELIVER, 6000)
	_director.call("request", &"deliver")
	await _wait_step(STEP_IDLE, 4000)
	_expect(int(_stage.call("actor_count")) == 0, "第 %d 轮结束：患者已移除" % idx,
		str(_stage.call("actor_count")))


func _check_no_overlap() -> void:
	print("[叠加] 全过程峰值实例数")
	_expect(_max_actors <= 1, "任意时刻最多 1 个患者实例", "峰值 %d" % _max_actors)


# -------------------------------------------------------------------- helpers

func _anchor(n: String) -> Vector3:
	var m: Node3D = _scene.get_node_or_null("Main/Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _all_descendants(n: Node) -> Array[Node]:
	var out: Array[Node] = []
	for c in n.get_children():
		out.append(c)
		out.append_array(_all_descendants(c))
	return out


func _wait_step(target: int, max_frames: int) -> void:
	var n := 0
	while int(_director.get("current_step")) != target and n < max_frames:
		await process_frame
		n += 1


func _wait_until(cond: Callable, max_frames: int) -> void:
	var n := 0
	while not bool(cond.call()) and n < max_frames:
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
