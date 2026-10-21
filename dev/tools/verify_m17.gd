extends SceneTree
## M17 验收检查：患者身份可见
##
## 验收项（DESIGN_V2 §M17）：
##   1. 叫号后（PATIENT_ARRIVE 起）面板显示姓名 / 年龄 / 处方号，与 .tres 一致
##   2. 交付前一直可见（射线不遮、不被设备挡）
##   3. 改 .tres → 面板同步
##   4. 回到待机显示「等待患者」
##
## 另加两组工程约束：
##   5. 3D 承载的材质与朝向（UNSHADED、贴面板正面、法线朝玩家、无碰撞）
##   6. 到位高亮一次，且会自己回落（不是永久发光）
##
## ⚠️ 同 verify_m5–m16：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m17.gd

const SCENE_PATH := "res://dev/dev_m17.tscn"
const RX_PATH := "res://resources/data/rx_demo.tres"

## M22 重排后的 8 步（不引用 Director.Step：--script 下会提前编译 autoload）
const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_VERIFY_ID := 4
const STEP_PICK := 5
const STEP_DELIVER := 7

## 面板红线：只许出现身份信息，不许出现药学内容（与 M6 的清单红线同源）
const FORBIDDEN := ["适应症", "用法用量", "禁忌", "不良反应", "剂量"]

var _fail := 0
var _scene: Node3D
var _vp: Node
var _panel: Node
var _face: Node3D
var _rig: Node
var _it: Node
var _station: Node
var _director: Node

var _elapsed := 0.0
var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M17] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_panel = _scene.get_node_or_null("Main/Equipment/CallPanelDisplay")
	_vp = _scene.get_node_or_null("Main/Equipment/CallPanelDisplay/Viewport")
	_face = _scene.get_node_or_null("Main/Equipment/CallPanelFace") as Node3D
	_rig = _scene.get_node_or_null("Main/CameraRig")
	_it = _scene.get_node_or_null("Main/Interactor")
	_station = _scene.get_node_or_null("Main/Station")
	_director = root.get_node_or_null("Director")
	if _panel == null or _vp == null or _face == null or _director == null:
		push_error("[M17] 场景或单例缺失：panel=%s vp=%s face=%s director=%s"
			% [str(_panel), str(_vp), str(_face), str(_director)])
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

	print("=== M17 验收检查 ===")
	_check_data()
	_check_waiting()
	await _check_identity()
	await _check_persistence()
	await _check_data_sync()
	_check_carrier()
	await _check_ray()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ---------------------------------------------------------------- 数据契约

func _check_data() -> void:
	print("[数据] 身份来自 RoundIdentity，处方只剩编号与药品")
	var rx: Resource = _director.get("prescription")
	_expect(rx != null, "Director 已加载处方")
	if rx == null:
		return

	# M23：身份字段从处方迁走 —— 处方上再出现姓名就是「两套身份」的开始
	_expect(rx.get("patient_name") == null, "处方不再持有 patient_name")
	_expect(rx.get("patient_age") == null, "处方不再持有 patient_age")
	_expect(not String(rx.get("patient_id")).is_empty(), "处方仍有编号",
		String(rx.get("patient_id")))

	var pool: Resource = _director.get("name_pool")
	_expect(pool != null and bool(pool.call("is_valid")), "姓名池已加载且有效")
	if pool != null:
		_expect(int(pool.call("model_count")) == 7, "年龄带 7 档",
			str(pool.call("model_count")))

	# 未叫号时没有身份（面板要显示「等待患者」）
	_director.call("reset")
	_expect(_director.get("identity") == null, "复位后身份为空")

	# 掷一次：三件套齐全，编号与处方一致
	_director.call("set_rng_seed", 1234)
	var id: Variant = _director.call("roll_identity")
	_expect(id != null and bool(id.call("is_valid")), "掷出的身份有效")
	if id != null:
		_expect(String(id.get("rx_no")) == String(rx.get("patient_id")),
			"身份带处方编号", String(id.get("rx_no")))
		var shown: Dictionary = id.call("to_identity")
		_expect(not String(shown.get("name", "")).is_empty()
			and int(shown.get("age", 0)) > 0, "面板契约三件套齐全", str(shown))
	_director.call("reset")


# ------------------------------------------------------------------ 待机态

func _check_waiting() -> void:
	print("[待机] 未叫号时显示「等待患者」")
	_director.call("jump_to", STEP_IDLE, "M17 验收")
	var name: String = String(_vp.call("name_text"))
	_expect(String(_vp.call("state_id")) == "waiting", "状态 = waiting", String(_vp.call("state_id")))
	_expect(name == "等待患者", "姓名位显示「等待患者」", name)

	# 红线：叫号之前没有身份可泄露 —— 身份是进入 CALL 才掷的
	_expect(_director.get("identity") == null, "叫号前身份为空（无可泄露的姓名）")
	_expect(not _has_forbidden(String(_vp.call("all_text"))), "面板无药学内容")


# -------------------------------------------------------------- 身份显示

func _check_identity() -> void:
	print("[身份] 患者到位后显示姓名 / 年龄 / 处方号")
	_director.call("reset")
	_director.call("set_rng_seed", 1234)
	_director.call("jump_to", STEP_CALL, "M17 验收")   # 叫号时掷身份
	await process_frame
	var rid: Variant = _director.get("identity")
	_expect(rid != null, "叫号后已掷出身份")
	if rid == null:
		return
	var id: Dictionary = rid.call("to_identity")
	var before: int = int(_panel.call("flash_count"))

	_director.call("jump_to", STEP_ARRIVE, "M17 验收")
	await process_frame

	_expect(String(_vp.call("state_id")) == "patient", "状态 = patient", String(_vp.call("state_id")))
	_expect(String(_vp.call("name_text")) == String(id["name"]), "姓名与身份一致",
		String(_vp.call("name_text")))
	var meta: String = String(_vp.call("meta_text"))
	_expect(meta.contains(str(int(id["age"]))), "副行含年龄", meta)
	_expect(meta.contains(String(id["id"])), "副行含处方号", meta)
	_expect(String(_vp.call("hint_text")) == "请核对姓名", "提示行为「请核对姓名」",
		String(_vp.call("hint_text")))
	_expect(not _has_forbidden(String(_vp.call("all_text"))), "面板无药学内容")

	var shown: Dictionary = _vp.call("identity")
	_expect(String(shown.get("name", "")) == String(id["name"]), "identity() 与身份一致")

	# 到位时高亮一次，且会自己回落（永久发光会变成「这一步一直没做完」的错觉）
	_expect(int(_panel.call("flash_count")) == before + 1, "到位高亮一次",
		"%d → %d" % [before, int(_panel.call("flash_count"))])
	await _wait_seconds(0.75)
	_expect(bool(_panel.call("is_flash_settled")), "高亮已回落到常态")


# ------------------------------------------------------- 交付前持续可见

func _check_persistence() -> void:
	print("[持续] 从患者到位到交付，身份一直在")
	var rid: Variant = _director.get("identity")
	if rid == null:
		_expect(false, "持续可见：身份存在")
		return
	var id: Dictionary = rid.call("to_identity")
	for step: int in [STEP_TAKE_RX, STEP_VERIFY_ID, STEP_PICK, STEP_DELIVER]:
		_director.call("jump_to", step, "M17 验收")
		await process_frame
		var ok: bool = String(_vp.call("state_id")) == "patient" \
			and String(_vp.call("name_text")) == String(id["name"])
		_expect(ok, "%s 仍显示身份" % _step_name(step), String(_vp.call("name_text")))

	# 回待机 → 复位成等待患者
	_director.call("jump_to", STEP_IDLE, "M17 验收")
	await process_frame
	_expect(String(_vp.call("state_id")) == "waiting", "回到待机 → waiting",
		String(_vp.call("state_id")))
	_expect(String(_vp.call("name_text")) == "等待患者", "回到待机 → 等待患者",
		String(_vp.call("name_text")))


# ------------------------------------------------------------ 改数据同步

func _check_data_sync() -> void:
	print("[数据通道] 改姓名池 → 面板同步，不改代码")
	# M23 起身份的数据源是姓名池，不再是处方。这里把池换成「只有一个名字」的副本，
	# 掷出来必然就是它 —— 与 M17 原来「改 .tres → 面板同步」同一条判据。
	var pool: Resource = _director.get("name_pool")
	var orig: Resource = pool.duplicate(true)
	var copy: Resource = pool.duplicate(true)
	copy.set("surnames", PackedStringArray(["改"]))
	copy.set("given_names", PackedStringArray(["之"]))
	_director.set("name_pool", copy)

	_director.call("reset")
	_director.call("set_rng_seed", 7)
	_director.call("jump_to", STEP_CALL, "M17 验收")
	await process_frame
	_director.call("jump_to", STEP_ARRIVE, "M17 验收")
	await process_frame

	_expect(String(_vp.call("name_text")) == "改之", "新姓名出现", String(_vp.call("name_text")))
	_expect(not _has_forbidden(String(_vp.call("all_text"))), "面板无药学内容")

	# 还原，别把污染留给后面的断言
	_director.set("name_pool", orig)
	_director.call("reset")
	_director.call("set_rng_seed", 1234)
	_director.call("jump_to", STEP_CALL, "M17 验收")
	await process_frame
	_director.call("jump_to", STEP_ARRIVE, "M17 验收")
	await process_frame
	var rid: Variant = _director.get("identity")
	var want := String(rid.get("name")) if rid != null else ""
	_expect(not want.is_empty() and String(_vp.call("name_text")) == want,
		"换回原池 → 恢复原身份", String(_vp.call("name_text")))


# -------------------------------------------------------------- 3D 承载

func _check_carrier() -> void:
	print("[承载] 面片贴在面板正面，朝向玩家，不参与交互")
	_expect(bool(_panel.call("has_texture")), "视口纹理已挂到材质")
	_expect(bool(_panel.call("is_unshaded")), "材质 UNSHADED（不被房间灯光压暗）")

	var disp: Node3D = _panel as Node3D
	var local: Vector3 = _face.global_transform.affine_inverse() * disp.global_position
	# 面板厚 0.16 → 正面在局部 +0.08；面片应当贴在 +0.0815
	_expect(absf(local.z - 0.0815) < 0.004, "面片贴在面板正面（局部 z≈0.0815）",
		"%.4f" % local.z)
	_expect(absf(local.x) < 0.004 and absf(local.y) < 0.004, "面片居中于面板",
		"(%.4f, %.4f)" % [local.x, local.y])

	var cam: Camera3D = _rig.call("get_camera")
	var normal: Vector3 = disp.global_transform.basis.z.normalized()
	var to_cam: Vector3 = (cam.global_position - disp.global_position).normalized()
	_expect(normal.dot(to_cam) > 0.3, "面片法线朝玩家", "%.2f" % normal.dot(to_cam))

	# 无碰撞：面片是显示面，不是交互物。有碰撞会挡住它自己所在面板的代理射线
	var colliders := 0
	var stack: Array[Node] = [disp]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is CollisionShape3D or n is Area3D or n is StaticBody3D:
			colliders += 1
		for c in n.get_children():
			stack.append(c)
	_expect(colliders == 0, "面片不带任何碰撞体", "%d 个" % colliders)

	var mesh: QuadMesh = (_panel.get_node("Screen") as MeshInstance3D).mesh as QuadMesh
	var size: Vector2 = _panel.call("quad_size")
	_expect(mesh != null and mesh.size.is_equal_approx(size), "面片尺寸与 QUAD_SIZE 一致",
		str(mesh.size) if mesh != null else "null")


# ------------------------------------------------- 射线不被屏显挡住

func _check_ray() -> void:
	print("[射线] 屏显不挡叫号交互")
	_director.call("jump_to", STEP_IDLE, "M17 验收")
	await process_frame
	var call: Node3D = _station.get_node_or_null("CallPanelHit") as Node3D
	if call == null:
		_expect(false, "存在叫号代理")
		return
	_aim(call.global_position)
	await physics_frame
	_it.call("refresh")
	var t: Object = _it.call("get_target")
	_expect(t != null and t == call, "对准面板 → 命中叫号代理（没被面片挡住）",
		String(t.get("name")) if t != null else "null")
	_expect(bool(call.call("is_available")), "待机时叫号代理可用")


# -------------------------------------------------------------------- 工具

func _has_forbidden(text: String) -> bool:
	for w: String in FORBIDDEN:
		if text.contains(w):
			return true
	return false


func _step_name(step: int) -> String:
	return String(_director.call("step_name", step))


func _aim(pos: Vector3) -> void:
	var cam: Camera3D = _rig.call("get_camera")
	var d: Vector3 = pos - cam.global_position
	_rig.call("set_view_deg", rad_to_deg(atan2(-d.x, -d.z)),
		rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))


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
