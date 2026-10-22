extends SceneTree
## M28 验收检查：显示器 8 态与警示牌
##
## 判据（DESIGN_V3 §2-M28 / REQUIREMENTS_V3 §7.1、§6.6）：
##   ① 8 态文案与 §7.1 逐条一致
##   ② 叫号后立即切到「正在呼叫 + 姓名」，接单后立即切到处方明细（不停留在「等待患者」）
##   ③ 面片与外壳平行（夹角 < 1°）、间隙 ≤ 2 mm
##   ④ 屏幕法线与视线夹角 < 5°
##   ⑤ 第 6 步不显示已取数量
##   ⑥ 警示牌无碰撞、不在交互层、不可被射线命中
##
## ② 的「立即」是**同帧**：`Director.request()` 里 `_advance_to()` → `_go_to()` →
## `step_changed` 是同步发射的，所以 `request()` 返回时屏幕就该已经换过内容。
## 断言里不 `await`，正是为了让「晚一帧才刷新」这种实现当场失败。
##
## ④ 的夹角用「屏幕法线 vs 视点方向」直接算，不量截图：
## 截图里 5° 的偏差看不出来，而它决定的是「屏幕是否正对玩家」这个需求原文。
##
## ⚠️ 同 verify_m5–m29：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m28.gd

## 全局类名在 `--script` 下不可靠（与 verify_m29 同一条经验），工具类一律 preload
const TM := preload("res://scripts/util/text_metrics.gd")
const SP := preload("res://scripts/util/screen_probe.gd")

const SCENE_PATH := "res://scenes/main.tscn"

const STEP_IDLE := 0
const STEP_CALL := 1
const STEP_ARRIVE := 2
const STEP_TAKE_RX := 3
const STEP_VERIFY := 4
const STEP_PICK := 5
const STEP_DELIVER := 7

## 屏幕面片的世界高度（米），与 `monitor_display.gd` 的 QUAD_SIZE.y 同源
const QUAD_H := 0.27
## 1080p 判据（DESIGN_V3 §2-M28：正文屏上 ≥ 14 px）
const VIEWPORT_H_PX := 1080
const MIN_BODY_PX := 14.0
## 视口上下边距之和（`ui/monitor_screen.tscn` 的 Pad）
const PAD_Y := 36.0

## 8 步的期望文案（需求 §7.1 原文的关键词）。
## 写成表而不是散在断言里：需求改了只改这张表，改漏了会当场红。
const EXPECTED := [
	{"step": 0, "id": "idle", "title": "等待患者", "status": "请叫号", "body": ""},
	{"step": 1, "id": "calling", "title": "正在呼叫", "status": "", "body": ""},
	{"step": 2, "id": "arrived", "title": "患者已就位", "status": "", "body": ""},
	{"step": 3, "id": "rx", "title": "处方明细", "status": "取药", "body": "items"},
	{"step": 4, "id": "verify", "title": "处方明细", "status": "请核对患者身份", "body": "items"},
	{"step": 5, "id": "picking", "title": "处方明细", "status": "", "body": "items"},
	{"step": 6, "id": "counsel", "title": "用药交代", "status": "", "body": "counsel"},
	{"step": 7, "id": "done", "title": "发药完成", "status": "请取药", "body": "counsel"},
]

## 文案红线（与 verify_m6 的 BANNED_WORDS 同一口径）
const BANNED_WORDS: Array[String] = ["适应症", "用法用量", "禁忌", "不良反应", "剂量"]

var _fail := 0
var _scene: Node3D
var _director: Node
var _bus: Node
var _mon: Node3D
var _vp: Node
var _signs: Node
var _cam: Camera3D

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M28] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_director = root.get_node_or_null("Director")
	_bus = root.get_node_or_null("EventBus")
	_mon = _scene.get_node_or_null("Equipment/MonitorDisplay") as Node3D
	_signs = _scene.get_node_or_null("Signs")


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	# Station 在 `_ready()` 里建子节点，`_ready()` 要等第一次空闲帧
	await physics_frame
	await physics_frame
	print("=== M28 显示器 8 态与警示牌 ===")
	# 相机是 `@onready`，要等 `_ready()` 跑过才能取（与 Station 的子节点同一条时序）
	var rig: Node = _scene.get_node_or_null("CameraRig")
	_cam = rig.call("get_camera") as Camera3D if rig != null else null
	if _fail > 0 or _mon == null or _signs == null or _cam == null:
		print("场景加载失败，终止")
		quit(1)
		return
	_vp = _mon.get_node_or_null("Viewport")
	_director.set("loop_delay", 0.02)
	_director.call("set_rng_seed", 20261022)

	_check_table()
	await _check_sync()
	_check_geometry()
	_check_signs()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------------ ① 8 态表

func _check_table() -> void:
	print("\n[8 态] 文案与需求 §7.1 逐条一致")
	var table: Array = _vp.call("state_table")
	_expect(table.size() == 8, "表有 8 行", str(table.size()))

	var steps := {}
	var ids := {}
	for row: Dictionary in table:
		steps[int(row["step"])] = true
		ids[String(row["id"])] = true
	_expect(steps.size() == 8, "覆盖 0..7 全部步骤", str(steps.keys()))
	_expect(ids.size() == 8, "8 个状态 id 互不相同", str(ids.keys()))

	var bad := 0
	for exp: Dictionary in EXPECTED:
		var row: Dictionary = _vp.call("state_for_step", int(exp["step"]))
		if String(row["id"]) != String(exp["id"]):
			bad += 1
			print("    step %d: id=%s，期望 %s" % [exp["step"], row["id"], exp["id"]])
			continue
		if not String(row["title"]).contains(String(exp["title"])):
			bad += 1
			print("    step %d: 标题=%s，期望含 %s" % [exp["step"], row["title"], exp["title"]])
		if String(exp["status"]) != "" and not String(row["status"]).contains(String(exp["status"])):
			bad += 1
			print("    step %d: 页脚=%s，期望含 %s" % [exp["step"], row["status"], exp["status"]])
		if String(exp["body"]) != "" and String(row["body"]) != String(exp["body"]):
			bad += 1
			print("    step %d: 正文=%s，期望 %s" % [exp["step"], row["body"], exp["body"]])
	_expect(bad == 0, "8 行文案逐条对齐 §7.1", "%d 处不符" % bad)

	# 第 3 步要「姓名 + 年龄」，第 2 步只要姓名 —— 用模板字段钉住
	_expect(String(_vp.call("state_for_step", STEP_ARRIVE).get("patient", "")) == "name_age",
		"第 3 步显示姓名 + 年龄")
	_expect(String(_vp.call("state_for_step", STEP_CALL).get("patient", "")) == "name",
		"第 2 步只显示姓名")


# ------------------------------------------------------ ② 内容与步骤同步

func _check_sync() -> void:
	print("\n[同步] 叫号 / 接单后同帧切换")
	_director.call("reset")
	await process_frame

	_expect(_id() == "idle", "复位后回到「等待患者」", _id())
	_expect(_text().contains("请叫号"), "待机页脚提示叫号", _status())

	# 叫号：进入 CALL 的那一帧就掷身份并换屏（需求 §7.1「内容同步」）
	_director.call("request", &"call")
	_expect(_step() == STEP_CALL, "进入叫号", _step_name())
	_expect(_id() == "calling", "叫号后立即切到「正在呼叫」（不停留在等待患者）", _id())
	var ident: Variant = _director.get("identity")
	var nm := String(ident.get("name")) if ident != null else ""
	_expect(not nm.is_empty() and _patient().contains(nm), "屏幕显示患者姓名", _patient())

	# 患者就位：姓名 + 年龄
	_director.call("request", &"patient_arrived")
	_expect(_step() == STEP_ARRIVE, "进入患者就位", _step_name())
	_expect(_patient().contains(nm) and _patient().contains("岁"), "显示姓名与年龄", _patient())

	# 接单：处方明细必须在同一帧出现
	_director.call("request", &"rx_placed")
	_expect(_step() == STEP_TAKE_RX, "进入取清单", _step_name())
	_expect(_id() == "rx", "接单后立即切到处方明细", _id())
	_expect(_title().contains("处方明细"), "标题为处方明细", _title())
	_expect(_patient().contains(nm), "明细页保留患者姓名", _patient())

	var rows: Array = _vp.call("body_rows")
	_expect(rows.size() == 3, "正文三味药各一行", str(rows.size()))
	var joined := "\n".join(rows)
	var rx: Variant = _director.get("prescription")
	var names := 0
	var specs := 0
	for it: Dictionary in rx.call("to_items"):
		if joined.contains(String(it.get("name", ""))):
			names += 1
		if joined.contains(String(it.get("spec", ""))):
			specs += 1
	_expect(names == 3, "三味药名都在屏幕上", "%d / 3" % names)
	_expect(specs == 3, "三条规格都在屏幕上", "%d / 3" % specs)

	# 核对姓名步：屏幕要在明细后面追加「请核对患者身份」
	_director.call("request", &"receive_rx")
	_expect(_step() == STEP_VERIFY, "进入核对姓名", _step_name())
	_expect(_id() == "verify", "核对姓名态为 verify", _id())
	_expect(_status().contains("请核对患者身份"), "页脚提示核对身份", _status())
	_expect(_vp.call("body_rows").size() == 3, "核对页仍显示三味药")

	# 放下清单 → 取药
	_director.call("request", &"paper_down")
	_expect(_step() == STEP_PICK, "放下清单进入取药", _step_name())

	# 取药步：仍是处方明细，且**不显示已取数量**（判据 ⑤）
	_director.call("jump_to", STEP_PICK, "verify_m28")
	await process_frame
	_expect(_id() == "picking", "取药步为 picking", _id())
	_expect(_vp.call("body_rows").size() == 3, "取药步仍显示三味药")
	var t := _text()
	_expect(not t.contains("已取"), "取药步不显示「已取」字样", t.replace("\n", " / "))
	_expect(not t.contains("1/3") and not t.contains("2/3"), "取药步不显示取药进度")

	# 交付步：第 8 态 + 并发第 7 步的三条交代标题
	_director.call("jump_to", STEP_DELIVER, "verify_m28")
	await process_frame
	_expect(_id() == "done", "交付步为 done", _id())
	_expect(_title().contains("发药完成"), "标题「发药完成」", _title())
	_expect(_status().contains("请取药"), "页脚「请取药」", _status())
	var counsel: Array = _vp.call("body_rows")
	var hit := 0
	for c: String in counsel:
		if c.contains("餐前") or c.contains("整粒") or c.contains("过敏"):
			hit += 1
	_expect(hit == 3, "并发第 7 步的三条交代标题在屏上", str(hit))

	# 回到待机：屏幕复位，且不残留上一位患者
	_director.call("request", &"deliver")
	await _wait_until(func() -> bool: return _step() == STEP_IDLE, 2.0)
	_expect(_step() == STEP_IDLE, "交付后回到待机", _step_name())
	_expect(_id() == "idle", "屏幕复位为「等待患者」", _id())
	_expect(_patient().is_empty(), "复位后不残留上一位患者姓名", _patient())


# ------------------------------------------------------------------ ③④ 几何

func _check_geometry() -> void:
	print("\n[几何] 面片贴合 / 朝向 / 可读性")
	_expect(bool(_mon.call("is_snapped")), "面片已贴到外壳（运行时求位置）")

	var scr: Node3D = _mon.call("screen_node") as Node3D
	_expect(scr != null, "找得到 MonitorScreen")
	if scr == null:
		return
	var gap := float(_mon.call("gap_to_screen"))
	_expect(gap > 0.0 and gap <= 0.002, "面片间隙 ≤ 2 mm 且不穿插", "%.4f m" % gap)

	var n := (_mon.call("face_normal") as Vector3).normalized()
	var nb := scr.global_transform.basis.z.normalized()
	var par := rad_to_deg(n.angle_to(nb))
	_expect(par < 1.0, "面片与外壳平行（夹角 < 1°）", "%.3f°" % par)

	var to_cam := (_cam.global_position - _mon.global_position).normalized()
	var look := rad_to_deg(n.angle_to(to_cam))
	_expect(look < 5.0, "屏幕法线指向视点（夹角 < 5°）", "%.2f°" % look)

	# 面片在屏幕的局部 +Z 侧（不是背面）
	var local := scr.global_transform.affine_inverse() * _mon.global_position
	_expect(local.z > 0.0, "面片在屏幕正面（局部 +Z）", "z=%.4f" % local.z)

	# 位置右移：−0.80 → −0.65（需求 §7.1「略向右移，仍偏左」）
	var mx := _mon.global_position.x
	_expect(mx > -0.70 and mx < -0.60, "显示器右移到 x ≈ −0.65", "x=%.3f" % mx)
	_expect(mx < 0.0, "仍偏左（不居中）", "x=%.3f" % mx)

	var vp_size: Vector2i = _vp.get("size")
	_expect(vp_size.x >= 768 and vp_size.y >= 416, "视口 ≥ 768×416", str(vp_size))

	# 正文屏上像素：世界高度 → 1080p 像素 → 视口缩放
	var d := _cam.global_position.distance_to(_mon.global_position)
	var ppm := TM.px_per_meter(d, _cam.fov, VIEWPORT_H_PX)
	var quad_px := QUAD_H * ppm
	var ratio := quad_px / float(vp_size.y)
	var body_px := float(int(_vp.call("min_body_font"))) * ratio
	_expect(body_px >= MIN_BODY_PX, "正文屏上 ≥ 14 px",
		"%.1f px（%.2f m / %.0f px·m⁻¹）" % [body_px, d, ppm])

	# 排版不溢出：溢出在 3D 屏上表现为文字被裁掉
	var min_h := float(_vp.call("content_min_height"))
	_expect(min_h <= float(vp_size.y) - PAD_Y, "内容不溢出视口",
		"%.0f ≤ %.0f" % [min_h, float(vp_size.y) - PAD_Y])

	# 屏幕在正常站位下应当完整落在画面内（不是「要低头才看得见」）
	_expect(SP.is_on_screen(_scene.get_viewport(), _cam, _mon.global_position),
		"屏幕中心在画面内")

	# 视点射线打在屏幕上（而不是穿过去打到后墙）。
	# 目标必须取**外壳体心**：屏幕与面片都浮在外壳表面之外，
	# 射线到那两个点就结束了，永远打不到外壳（M28 第一版断言因此恒假）
	var panel := _scene.get_node_or_null("Equipment/MonitorPanel") as Node3D
	var hit := _ray_from_cam(panel.global_position) if panel != null else ""
	_expect(hit == "MonitorPanel", "视点射线命中显示器外壳", hit)


# ------------------------------------------------------------------ ⑥ 警示牌

func _check_signs() -> void:
	print("\n[警示牌] 右侧墙静态标识")
	var count := int(_signs.call("sign_count"))
	_expect(count == 3, "3 个静态标识（M28 新增警示牌）", str(count))
	var ids: Array = _signs.call("sign_ids")
	_expect(ids.has("safety_notice"), "含 safety_notice", str(ids))

	var n: Node3D = _signs.call("sign_node", "safety_notice") as Node3D
	_expect(n != null, "警示牌节点存在")
	if n == null:
		return
	_expect(n.global_position.x > 2.9, "贴在右侧墙（x > 2.9）",
		"x=%.3f" % n.global_position.x)

	# 结构判据：整棵子树没有碰撞体、没有交互方法 —— 需求 §6.6「不可交互」
	var bad := 0
	var stack: Array[Node] = [n]
	while not stack.is_empty():
		var c: Node = stack.pop_back()
		if c is CollisionObject3D or c is CollisionShape3D:
			bad += 1
		if c.has_method("execute"):
			bad += 1
		for ch in c.get_children():
			stack.append(ch)
	_expect(bad == 0, "无碰撞体、无交互方法", "%d 处" % bad)

	# 行为判据：从视点射向牌面，命中的不是它自己
	var hit := _ray_from_cam(n.global_position)
	_expect(hit != "safety_notice" and not hit.begins_with("safety_notice/"),
		"射线不被警示牌挡住（不进交互层）", hit)

	var txt := String(_signs.call("sign_text", "safety_notice"))
	_expect(txt.contains("核对") and txt.contains("药名"), "文案含核对姓名与药名",
		txt.replace("\n", " / "))
	var banned: Array[String] = []
	for w: String in BANNED_WORDS:
		if txt.contains(w):
			banned.append(w)
	_expect(banned.is_empty(), "警示牌文案无红线词", ", ".join(banned))

	# 可读性：按这块牌自己的字高算（三块牌的距离不同，不能用全局最小值）
	var glyph := float(_signs.call("sign_glyph_min", "safety_notice"))
	var ds := _cam.global_position.distance_to(n.global_position)
	var spx := glyph * TM.px_per_meter(ds, _cam.fov, VIEWPORT_H_PX)
	_expect(spx >= 14.0, "警示牌字高在 1080p 下 ≥ 14 px", "%.1f px（%.2f m）" % [spx, ds])


# -------------------------------------------------------------------- 工具

## 从相机沿视线射向目标，返回命中节点的名字（无命中返回 ""）
func _ray_from_cam(target: Vector3) -> String:
	var from := _cam.global_position
	var to := target
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = true
	q.collide_with_bodies = true
	var hit: Dictionary = _scene.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return ""
	return String((hit["collider"] as Node).name)


func _id() -> String:
	return String(_vp.call("state_id"))


func _title() -> String:
	return String(_vp.call("title_text"))


func _patient() -> String:
	return String(_vp.call("patient_text"))


func _status() -> String:
	return String(_vp.call("status_text"))


func _text() -> String:
	return String(_vp.call("all_text"))


func _step() -> int:
	return int(_director.get("current_step"))


func _step_name() -> String:
	return String(_director.call("step_name"))


func _wait_until(pred: Callable, timeout: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout * 1000.0):
		if bool(pred.call()):
			return true
		await create_timer(0.03).timeout
	return bool(pred.call())


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
