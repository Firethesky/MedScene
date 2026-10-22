extends SceneTree
## M30 验收检查：患者模型接入
##
## 判据（DESIGN_V3 §2-M30 / REQUIREMENTS_V3 §7.3）：
##   ① 7 个角色都能出现，且固定种子跑 40 轮每个都出现 ≥ 1 次
##   ② 偏移补偿后脚中心落在 `PatientStop`（横向偏差 < 2 cm）
##   ③ 站立有动画、循环模式为线性、长度 6.667 s
##   ④ 连续 10 个循环后位移 < 1 cm（无根位移漂移）
##   ⑤ 身高 1.55–1.85 m
##   ⑥ `little_boy_B` 不出现
##   ⑦ 模型与姓名独立（无固定配对）
##   ⑧ 只渲染 1 个角色（其余 7 个不可见）
##
## ②③④ 都必须量**真实的骨骼**，不能读数据表自证：
## 表里的 offset 是我们自己写进去的，拿它和它自己比永远成立。
## 所以这里从 rig 里找 Skeleton3D，取脚骨的世界位置 —— 与
## `measure_patient.gd` 用的是同一个物理量，但走的是运行时路径。
##
## ⚠️ 同 verify_m5–m29：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m30.gd

const SCENE_PATH := "res://scenes/main.tscn"
const MODELS_PATH := "res://resources/data/patient_models.tres"

## 站位容差（米）
const EPS := 0.02
## 漂移容差（米）
const DRIFT_EPS := 0.01
## 固定种子：让「7 个角色都出现」可复现
const SEED := 20261022
## 抽点轮数
const ROLLS := 40

var _fail := 0
var _scene: Node3D
var _stage: Node
var _director: Node
var _bus: Node
var _set: Resource

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M30] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_stage = _scene.get_node_or_null("PatientStage")
	_director = root.get_node_or_null("Director")
	_bus = root.get_node_or_null("EventBus")
	_set = load(MODELS_PATH)


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await physics_frame
	print("=== M30 患者模型接入 ===")
	if _stage == null or _director == null or _set == null:
		print("场景或数据缺失，终止")
		quit(1)
		return
	_stage.set("slide_in_time", 0.02)
	_stage.set("slide_out_time", 0.02)

	_check_table()
	await _check_models()
	await _check_placement()
	await _check_animation()
	await _check_rolls()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------------ ① 数据表

func _check_table() -> void:
	print("\n[表] patient_models.tres")
	var n := int(_set.call("count"))
	_expect(n == 7, "7 个角色", str(n))
	_expect(bool(_set.call("is_valid")), "每条记录都有效")
	var ids: Array = _set.call("ids")
	var uniq := {}
	for id: String in ids:
		uniq[id] = true
	_expect(uniq.size() == n, "id 互不相同", str(ids))
	_expect(not ids.has("little_boy_B"), "不含 little_boy_B（需求 §7.3 排除）", str(ids))
	_expect(String(ids[0]) == "elder_Female_A", "第 0 条是老年（与年龄带顺序一致）", String(ids[0]))

	var bad := 0
	var heights: Array[float] = []
	for i in n:
		var m: Resource = _set.call("model_at", i)
		var h := float(m.get("height"))
		heights.append(h)
		if h < 1.55 or h > 1.85:
			bad += 1
	_expect(bad == 0, "身高全部在 1.55–1.85 m",
		"%.3f – %.3f" % [heights.min(), heights.max()])

	# 与 NamePool 的顺序契约
	var pool: Resource = _director.get("name_pool")
	_expect(int(pool.call("model_count")) == n, "NamePool 的年龄带数量与角色数一致",
		"%d vs %d" % [int(pool.call("model_count")), n])
	var band: Dictionary = pool.call("band_of", 0)
	_expect(int(band.get("age_min", 0)) == 60 and int(band.get("age_max", 0)) == 80,
		"第 0 档是 60–80 岁（老年模型配老年年龄）", str(band))
	_expect(String(band.get("label", "")) == String(ids[0]),
		"年龄带 label 与角色 id 对齐", str(band.get("label")))


# ------------------------------------------------------- ②⑥⑧ 生成与隔离

func _check_models() -> void:
	print("\n[生成] 7 个角色逐个上场")
	var n := int(_set.call("count"))
	var seen := 0
	for i in n:
		var rec: Resource = _set.call("model_at", i)
		_stage.call("debug_spawn", i)
		await _wait_arrive()
		var a: Node = _stage.call("get_current_actor")
		if a == null:
			_expect(false, "角色 %d 生成失败" % i)
			continue
		seen += 1
		var want := String(rec.get("id"))
		_expect(String(a.call("get_model_id")) == want, "第 %d 个角色 = %s" % [i + 1, want],
			String(a.call("get_model_id")))
		_expect(int(a.call("visible_rig_count")) == 1, "%s 只显示 1 副骨架" % want,
			str(int(a.call("visible_rig_count"))))
		_expect(absf(float(a.call("get_height")) - float(rec.get("height"))) < 0.001,
			"%s 身高取自已测量的表" % want, "%.3f" % float(a.call("get_height")))

		# ⑥ little_boy_B 的 rig 必须不可见
		var boy := _find_rig(a, "rig_CharRoot006")
		_expect(boy == null or not (boy as Node3D).visible, "%s 未显示 little_boy_B" % want)
		_stage.call("_despawn")
		await process_frame
	_expect(seen == n, "7 个角色都能上场", str(seen))


# ------------------------------------------------------------ ② 站位与朝向

func _check_placement() -> void:
	print("\n[站位] 脚中心落在 PatientStop")
	var stop := _anchor("PatientStop")
	var n := int(_set.call("count"))
	for i in n:
		_stage.call("debug_spawn", i)
		await _wait_arrive()
		var a: Node3D = _stage.call("get_current_actor") as Node3D
		if a == null:
			continue
		var rec: Resource = _set.call("model_at", i)
		var id := String(rec.get("id"))
		_expect(a.global_position.distance_to(stop) < 0.01, "%s 停在 PatientStop" % id,
			"%.3f m" % a.global_position.distance_to(stop))

		var feet := _foot_center(a)
		var flat := Vector2(feet.x - stop.x, feet.z - stop.z).length()
		_expect(flat < EPS, "%s 脚中心横向偏差 < 2 cm" % id, "%.3f m" % flat)
		# 脚骨是**踝关节**，离地 9–15 cm 是正常的；「贴地」看的是演员原点 y=0
		# 与踝高是否落在人体比例内（脚底在模型自身的 y=0 平面上）
		_expect(a.global_position.y < 0.005 and feet.y > 0.05 and feet.y < 0.20,
			"%s 脚底贴地（踝高 %.3f m）" % [id, feet.y], "y=%.3f" % a.global_position.y)

		# 朝向：用左右肩的连线定「右侧」，再与 up 叉乘得正前方。
		# **不能用骨架 basis 的 euler.z**：骨架的局部 Z 轴映射到世界 Y，
		# 父节点的 Y 旋转对它没有影响 —— 那样量出来的永远等于角色自带偏航
		var want_yaw := float(_stage.get("facing_deg"))
		var got := _body_yaw(a)
		var diff := absf(fposmod(got - want_yaw + 180.0, 360.0) - 180.0)
		_expect(diff < 8.0, "%s 正对窗口（偏航 %.1f° ± 8°）" % [id, want_yaw],
			"%.1f°" % got)
		_stage.call("_despawn")
		await process_frame

	# 胶囊随身高变化
	_stage.call("debug_spawn", 3)  # casual_Male_G 1.837
	await _wait_arrive()
	var tall := _capsule_height(_stage.call("get_current_actor"))
	_stage.call("_despawn")
	await process_frame
	_stage.call("debug_spawn", 0)  # elder 1.607
	await _wait_arrive()
	var short := _capsule_height(_stage.call("get_current_actor"))
	_expect(tall > short + 0.15, "胶囊高度随角色身高变化",
		"%.2f vs %.2f" % [tall, short])

	var a: Node = _stage.call("get_current_actor")
	var body: Node = a.get_node_or_null("Body") if a != null else null
	_expect(body != null and int(body.get("collision_layer")) == 1,
		"碰撞体在世界层（不进交互层）",
		str(int(body.get("collision_layer"))) if body != null else "null")
	_stage.call("_despawn")
	await process_frame


# ------------------------------------------------------------ ③④ 动画与漂移

func _check_animation() -> void:
	print("\n[动画] 站立循环与根位移")
	_stage.call("debug_spawn", 2)
	await _wait_arrive()
	var a: Node = _stage.call("get_current_actor")
	if a == null:
		_expect(false, "有患者在场")
		return
	var ap: AnimationPlayer = a.call("anim_player")
	_expect(ap != null, "找到 AnimationPlayer")
	if ap == null:
		return
	var name := String(ap.current_animation)
	_expect(name == "Take 001", "播放 Take 001", name)
	_expect(ap.is_playing(), "正在播放")
	var anim := ap.get_animation(name)
	_expect(absf(anim.length - 6.667) < 0.01, "动画长度 6.667 s", "%.3f" % anim.length)
	_expect(anim.get_track_count() >= 400, "轨道数 ≥ 400（8 副骨架共用一条动画）",
		str(anim.get_track_count()))
	_expect(anim.loop_mode == Animation.LOOP_LINEAR, "循环模式为线性",
		str(anim.loop_mode))

	# ④ 10 个循环后无漂移：用 advance 快进，量脚中心
	var p0 := _foot_center(a)
	ap.seek(0.0, true)
	await process_frame
	var q0 := _foot_center(a)
	ap.advance(anim.length * 10.0)
	await process_frame
	var q1 := _foot_center(a)
	var drift := Vector2(q1.x - q0.x, q1.z - q0.z).length()
	_expect(drift < DRIFT_EPS, "连续 10 个循环后位移 < 1 cm", "%.4f m" % drift)
	_expect(Vector2(p0.x - q1.x, p0.z - q1.z).length() < 0.05,
		"循环回到起点附近（无累计走偏）", "%.3f m" % Vector2(p0.x - q1.x, p0.z - q1.z).length())

	# 站立时确实在动（否则「有动画」是空话）：
	# 用全身骨骼位置的签名，不看单根骨头 —— 呼吸只动胸/肩，骨盆几乎不动
	ap.seek(0.0, true)
	await process_frame
	var sig0 := _pose_signature(a)
	ap.seek(anim.length * 0.5, true)
	await process_frame
	var sig1 := _pose_signature(a)
	_expect(absf(sig1 - sig0) > 0.002, "骨骼姿态随时间变化（呼吸/重心）",
		"%.4f vs %.4f" % [sig0, sig1])

	_stage.call("_despawn")
	await process_frame


# -------------------------------------------------------- ①⑦ 独立随机

func _check_rolls() -> void:
	print("\n[随机] 固定种子 40 轮：角色覆盖与独立性")
	_director.call("set_rng_seed", SEED)
	var counts := {}
	var pairs := {}
	var name_models := {}
	var bad_band := 0
	var pool: Resource = _director.get("name_pool")
	for i in ROLLS:
		_director.call("reset")
		_director.call("request", &"call")
		var ident: Variant = _director.get("identity")
		if ident == null:
			continue
		var mi := int(ident.get("model_index"))
		var nm := String(ident.get("name"))
		counts[mi] = int(counts.get(mi, 0)) + 1
		pairs["%d|%s" % [mi, nm]] = true
		if not name_models.has(nm):
			name_models[nm] = {}
		(name_models[nm] as Dictionary)[mi] = true
		# 年龄与模型带一致
		var band: Dictionary = pool.call("band_of", mi)
		var age := int(ident.get("age"))
		if age < int(band.get("age_min", 0)) or age > int(band.get("age_max", 99)):
			bad_band += 1
		_director.call("reset")
		# `queue_free()` 是延迟释放：不等一帧，下一轮的 `_spawn()` 会在同一帧
		# 看到一个「已排队但还在树上」的旧演员，40 轮后会数出 40 个孩子
		await process_frame

	_expect(counts.size() == 7, "40 轮里 7 个角色都出现过", str(counts.keys()))
	var min_c := 999
	for k: int in counts.keys():
		min_c = mini(min_c, int(counts[k]))
	_expect(min_c >= 1, "每个角色至少 1 次", "最少 %d 次" % min_c)
	_expect(bad_band == 0, "年龄全部落在对应年龄带内", "%d 次越界" % bad_band)

	# 独立性：至少有一个名字跨 ≥2 个模型出现（名字不绑定模型）
	var multi := 0
	for nm: String in name_models.keys():
		if (name_models[nm] as Dictionary).size() >= 2:
			multi += 1
	_expect(multi >= 1, "同一姓名出现过 ≥2 个模型（名字与模型独立）",
		"%d 个名字跨模型" % multi)
	_expect(pairs.size() > 20, "模型×姓名组合足够分散", "%d 种" % pairs.size())

	# 复位后清场
	_director.call("reset")
	await process_frame
	await process_frame
	_expect(int(_stage.call("actor_count")) == 0, "复位后演员被清空",
		str(int(_stage.call("actor_count"))))


# -------------------------------------------------------------------- 工具

## 等演员滑到位（滑入时长在 `_run()` 里压到 20 ms）
func _wait_arrive() -> void:
	var t0 := Time.get_ticks_msec()
	while not bool(_stage.call("is_arrived")) and Time.get_ticks_msec() - t0 < 2000:
		await process_frame
	await process_frame


func _anchor(n: String) -> Vector3:
	var m: Node3D = _scene.get_node_or_null("Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _find_rig(actor: Node, rig_name: String) -> Node3D:
	for c in actor.find_children(rig_name, "Node3D", true, false):
		return c as Node3D
	return null


## 当前**选中角色**的骨架。
##
## 不能直接 `find_children("*", "Skeleton3D")` —— 资产里 8 副骨架全在树上，
## 只是被隐藏了。那样量到的永远是第一个（casual_Female_G），
## 于是 7 个角色报出同一组偏移与偏航（M30 第一版就是这样假失败的）。
func _skeleton(actor: Node) -> Skeleton3D:
	var rig: Node3D = actor.call("rig_node") as Node3D
	if rig == null:
		return null
	for c in rig.find_children("*", "Skeleton3D", true, false):
		return c as Skeleton3D
	return null


## 两只脚骨的中点（世界坐标）。y 取较低的脚 —— 「贴地」看的是低的那只
func _foot_center(actor: Node) -> Vector3:
	var sk := _skeleton(actor)
	if sk == null:
		return Vector3.ZERO
	var lf := Vector3.ZERO
	var rf := Vector3.ZERO
	var has_l := false
	var has_r := false
	for b in sk.get_bone_count():
		var n := sk.get_bone_name(b).to_lower()
		var p: Vector3 = sk.global_transform * sk.get_bone_global_pose(b).origin
		if n.contains("l foot"):
			lf = p
			has_l = true
		elif n.contains("r foot"):
			rf = p
			has_r = true
	if has_l and has_r:
		return Vector3((lf.x + rf.x) * 0.5, minf(lf.y, rf.y), (lf.z + rf.z) * 0.5)
	return lf if has_l else rf


## 全身骨骼位置的签名（米）。任意两帧之间差值 > 2 mm 就说明姿态真的在变
func _pose_signature(actor: Node) -> float:
	var sk := _skeleton(actor)
	if sk == null:
		return 0.0
	var sum := 0.0
	for b in sk.get_bone_count():
		var p: Vector3 = sk.global_transform * sk.get_bone_global_pose(b).origin
		sum += p.x + p.y + p.z
	return sum


## 身体的朝向（度，0 = 正对 +Z）。
##
## 用左右肩连线定「右侧」：forward = right × up。
## **不能用骨架 basis 的 euler.z** —— 骨架的局部 Z 轴映射到世界 Y，
## 父节点的 Y 旋转对它没有影响，量出来的永远等于角色自带偏航（M30 第一版踩过）。
func _body_yaw(actor: Node) -> float:
	var sk := _skeleton(actor)
	if sk == null:
		return 0.0
	var l := Vector3.ZERO
	var r := Vector3.ZERO
	var has_l := false
	var has_r := false
	for b in sk.get_bone_count():
		var n := sk.get_bone_name(b).to_lower()
		var p: Vector3 = sk.global_transform * sk.get_bone_global_pose(b).origin
		if n.contains("l clavicle"):
			l = p
			has_l = true
		elif n.contains("r clavicle"):
			r = p
			has_r = true
	if not (has_l and has_r):
		return 0.0
	# 角色的「左」在观众右侧：右向量 = L − R（与 measure_patient.gd 同一口径，
	# 反过来会让所有角色报出「差 180°」——M30 第二版就错在这里）
	var right := (l - r)
	right.y = 0.0
	if right.length_squared() < 0.000001:
		return 0.0
	right = right.normalized()
	var fwd := right.cross(Vector3.UP)
	return rad_to_deg(atan2(fwd.x, fwd.z))


func _capsule_height(actor: Variant) -> float:
	if actor == null:
		return 0.0
	var body: Node = (actor as Node).get_node_or_null("Body")
	if body == null:
		return 0.0
	var cs: CollisionShape3D = body.get_node_or_null("Shape") as CollisionShape3D
	if cs == null or not (cs.shape is CapsuleShape3D):
		return 0.0
	return (cs.shape as CapsuleShape3D).height


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
