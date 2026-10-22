extends SceneTree
## M24 验收检查：纸质清单
##
## 判据（DESIGN_V3 §2-M24）：
##   ① 三态迁移（窗台 / 桌面 / 举起）
##   ② 举起时 `is_ui_locked()` 为真、环顾被禁、鼠标回到光标
##   ③ 再点与 ESC 等价，且 ESC 不会同时触发别的动作
##   ④ 举起后纸面法线指向相机（夹角 < 5°）
##   ⑤ 放下后回到桌面原位
##   ⑥ 进入 `PICK` 时自动收起且不可再交互
##   ⑦ `round_reset` 回窗台并清空内容
##   ⑧ 纸面每行文字的屏幕像素高度 ≥ 18 px
##
## 为什么字高要在**举起态**量：纸平放在桌面时被透视压缩（0.22 m 深在 0.69 m
## 处只剩约 0.13 的纵深系数），那个姿态本来就不是给人读的。
## 需求 §6.1 的「细看」就是举起这一步，判据挂在这里才和需求对齐。
##
## ⚠️ 同 verify_m5–m29：不写业务类的类型注解，用 Node + call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m24.gd

const SCENE_PATH := "res://scenes/main.tscn"
const TM := preload("res://scripts/util/text_metrics.gd")

## 1080p 下的字高判据
const LINE_MIN_PX := 18.0
## 纸面尺寸与视口（与 rx_paper.gd 的常量是**契约副本**，故意写死）
const PAPER_W := 0.16
const PAPER_H := 0.22
const VIEW_W := 320
const VIEW_H := 440
## 举起距离
const LIFT_DISTANCE := 0.35
## 容差
const TOL_POS := 0.01
const TOL_ANGLE_DEG := 5.0

var _fail := 0
var _scene: Node3D
var _station: Node
var _paper: Node
var _hit: Node
var _rig: Node
var _router: Node
var _director: Node
var _bus: Node

var _started := false
## 步骤迁移计数（判「ESC 只推进一次」）
var _step_events := 0


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M24] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_station = _scene.get_node_or_null("Station")
	_rig = _scene.get_node_or_null("CameraRig")
	_router = root.get_node_or_null("InputRouter")
	_director = root.get_node_or_null("Director")
	_bus = root.get_node_or_null("EventBus")
	if _station == null or _rig == null or _router == null or _director == null:
		push_error("[M24] 场景或单例缺失")
		_fail += 1
		return
	# 注意：Station 的子节点是它 `_ready()` 里建的，而 `_ready()` 要等第一次
	# 空闲帧才跑 —— 在这里（_initialize）取会拿到 null。所以延到 `_run()` 里取。


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await physics_frame
	print("=== M24 纸质清单 ===")
	_paper = _station.get_node_or_null("RxPaper")
	_hit = _station.get_node_or_null("RxPaperHit")
	if _fail > 0:
		print("场景加载失败，终止")
		quit(1)
		return

	_bus.connect("step_changed", func(_s: int, _p: Dictionary) -> void:
		_step_events += 1)

	_check_nodes()
	_check_geometry()
	await _check_place()
	await _check_take()
	await _check_lift()
	await _check_lower()
	await _check_escape()
	await _check_collapse()
	await _check_reset()
	await _check_text()
	await _check_mismatch()

	print("\n=== 失败 %d 项 ===" % _fail)
	quit(1 if _fail > 0 else 0)


# ------------------------------------------------------------ 节点与几何

func _check_nodes() -> void:
	print("\n[节点] 纸与代理的挂载关系")
	_expect(_paper != null, "Station 下有 RxPaper")
	_expect(_hit != null, "Station 下有 RxPaperHit")
	if _paper == null or _hit == null:
		return
	# 6 个既有脚本按 `Station/RxPaperHit` 取它，挂到纸下面会一起失效
	_expect(_hit.get_parent() == _station, "RxPaperHit 是 Station 的直接子节点",
		str(_hit.get_parent()))
	_expect(_hit.has_method("is_available"), "代理具备 Interactable 契约")
	_expect(String(_hit.get("id")) == "rx_paper", "代理 id 为 rx_paper",
		String(_hit.get("id")))
	# 纸不可见时不该占着「按 F」的提示
	_expect(_paper.call("state_name") == "sill", "初始状态为窗台",
		String(_paper.call("state_name")))
	_expect(not bool(_paper.call("is_visible_paper")), "本轮未开始时纸不可见")


func _check_geometry() -> void:
	print("\n[几何] 纸面尺寸 / 视口 / 材质")
	var mesh_i: MeshInstance3D = _paper.get_node_or_null("Paper") as MeshInstance3D
	var mesh: Mesh = mesh_i.mesh if mesh_i != null else null
	_expect(mesh is QuadMesh, "纸面是 QuadMesh", str(mesh))
	if mesh is QuadMesh:
		var sz: Vector2 = (mesh as QuadMesh).size
		_expect(absf(sz.x - PAPER_W) < 0.001, "纸宽 0.16 m", "%.3f" % sz.x)
		_expect(absf(sz.y - PAPER_H) < 0.001, "纸高 0.22 m", "%.3f" % sz.y)

	var vp: SubViewport = _paper.get_node_or_null("Viewport") as SubViewport
	_expect(vp != null, "纸下有 SubViewport")
	if vp != null:
		_expect(vp.size == Vector2i(VIEW_W, VIEW_H), "视口 320×440", str(vp.size))

	var m: Material = mesh_i.material_override if mesh_i != null else null
	var tex: Texture2D = null
	if m is StandardMaterial3D:
		tex = (m as StandardMaterial3D).albedo_texture
	_expect(tex != null, "纸面材质挂上了视口纹理")
	_expect(bool(_paper.call("is_lock_held")) == false, "初始不持锁")


# ------------------------------------------------------------ 窗台落位

func _check_place() -> void:
	print("\n[窗台] 患者就位时把纸放到窗台")
	_director.call("reset")
	await _wait(0.05)
	_director.call("request", &"call")
	_director.call("request", &"patient_arrived")
	await _wait(0.75)   # RX_PLACE_DELAY 0.5 + 落位动画

	_expect(int(_director.get("current_step")) == 3, "已进入取清单",
		String(_director.call("step_name")))
	_expect(bool(_paper.call("is_visible_paper")), "患者就位后纸出现在窗台")
	_expect(_paper.call("state_name") == "sill", "落位后状态为窗台",
		String(_paper.call("state_name")))

	var anchor: Vector3 = _anchor("DeliveryArea")
	var pos: Vector3 = (_paper as Node3D).global_position
	_expect(absf(pos.x - (anchor.x - 0.60)) < TOL_POS, "窗台落点 x = 交付区左 0.60 m",
		"%.3f" % pos.x)
	_expect(absf(pos.z - anchor.z) < TOL_POS, "窗台落点 z 与交付区同址", "%.3f" % pos.z)
	# 后仰：中心抬高「半高 × cos(55°)」，否则纸的下沿会插进窗台
	var want_y: float = anchor.y + PAPER_H * 0.5 * cos(deg_to_rad(55.0))
	_expect(absf(pos.y - want_y) < TOL_POS, "后仰时下沿落在窗台面上",
		"%.3f vs %.3f" % [pos.y, want_y])

	var nrm: Vector3 = _paper.call("normal")
	var up_dot: float = nrm.dot(Vector3.UP)
	_expect(up_dot > 0.78 and up_dot < 0.86, "窗台态后仰 55°（法线与竖直约 35°）",
		"dot=%.3f" % up_dot)

	_expect(bool(_hit.call("is_available")), "第 3 步纸可交互")
	_expect(String(_hit.call("get_prompt")) == "按 F · 取清单", "提示为「取清单」",
		String(_hit.call("get_prompt")))
	# 落位动画必须在 Director 的 0.5 s 停留内结束，否则「可点」时纸还在飞
	_expect(float(_paper.get("place_time")) <= 0.5, "落位动画 ≤ 0.5 s",
		"%.2f" % float(_paper.get("place_time")))


# ------------------------------------------------------------ 接单飞桌

func _check_take() -> void:
	print("\n[接单] 纸飞到桌面正中")
	_hit.call("execute")
	await _wait(0.6)

	_expect(int(_director.get("current_step")) == 4, "点纸 → 4 核对姓名",
		String(_director.call("step_name")))
	_expect(_paper.call("state_name") == "desk", "接单后状态为桌面",
		String(_paper.call("state_name")))

	var desk: Vector3 = _anchor("PaperDesk")
	var pos: Vector3 = (_paper as Node3D).global_position
	_expect(pos.distance_to(desk) < TOL_POS, "桌面落点 = PaperDesk 锚点",
		"%.3f, %.3f, %.3f" % [pos.x, pos.y, pos.z])
	_expect(absf(pos.x) < 0.02, "落点在桌面正前方中央（|x| < 2 cm）", "%.3f" % pos.x)
	var nrm: Vector3 = _paper.call("normal")
	var up_dot: float = nrm.dot(Vector3.UP)
	_expect(up_dot > 0.99, "桌面态平放（法线朝上）", "dot=%.3f" % up_dot)
	_expect(String(_hit.call("get_prompt")) == "按 F · 举起细看",
		"桌面态提示为「举起细看」", String(_hit.call("get_prompt")))
	_expect(bool(_hit.call("is_available")), "第 4 步纸可交互")


# ------------------------------------------------------------ 举起

func _check_lift() -> void:
	print("\n[举起] 占 UI 锁、纸面正对相机")
	var cam: Camera3D = _rig.call("get_camera")
	var desk_pos: Vector3 = (_paper as Node3D).global_position

	_hit.call("execute")
	await _wait(0.45)

	_expect(_paper.call("state_name") == "lifted", "点纸 → 举起",
		String(_paper.call("state_name")))
	_expect(int(_director.get("current_step")) == 4, "举起不推进步骤",
		String(_director.call("step_name")))

	var pos: Vector3 = (_paper as Node3D).global_position
	var dist: float = pos.distance_to(cam.global_position)
	_expect(absf(dist - LIFT_DISTANCE) < 0.02, "举到眼前 0.35 m", "%.3f m" % dist)

	# 法线指向相机：夹角 < 5°
	var nv: Vector3 = _paper.call("normal")
	var n: Vector3 = nv.normalized()
	var to_cam: Vector3 = (cam.global_position - pos).normalized()
	var ang: float = rad_to_deg(n.angle_to(to_cam))
	_expect(ang < TOL_ANGLE_DEG, "纸面法线指向相机（夹角 < 5°）", "%.2f°" % ang)

	_expect(bool(_router.call("is_ui_locked")), "举起时占 UI 锁")
	_expect(int(_router.get("mode")) == 0, "举起时处于光标模式（环顾被禁）",
		str(_router.get("mode")))
	_expect(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "鼠标回到光标",
		str(Input.mouse_mode))
	_expect(String(_hit.call("get_prompt")) == "按 F · 放下清单",
		"举起态提示为「放下清单」", String(_hit.call("get_prompt")))
	_expect((_hit as Node3D).global_position.distance_to(pos) < 0.01,
		"命中代理跟着纸一起举起来")

	# 举起态下 F 走真实输入链路（视口分发）也能放下 —— 这是「再点」的实现方式
	_expect(_desk_unchanged(desk_pos), "举起期间桌面原位未被改写")


func _desk_unchanged(desk_pos: Vector3) -> bool:
	return (_paper.call("desk_position") as Vector3).distance_to(desk_pos) < 0.001


# ------------------------------------------------------------ 放下

func _check_lower() -> void:
	print("\n[放下] 再点一次 = 核对完成")
	var desk: Vector3 = _anchor("PaperDesk")
	_hit.call("execute")   # 举起态再点
	await _wait(0.7)

	_expect(_paper.call("state_name") == "collapsed", "放下后进入收起（第 5 步已开始）",
		String(_paper.call("state_name")))
	_expect(int(_director.get("current_step")) == 5, "再点 → 5 取药",
		String(_director.call("step_name")))
	_expect(not bool(_router.call("is_ui_locked")), "放下后释放 UI 锁")
	_expect(not bool(_paper.call("is_visible_paper")), "收起后纸不可见")
	_expect((_paper as Node3D).global_position.distance_to(desk) < 0.10,
		"收起位置仍在桌面原位附近（没有飞到别处）",
		"%.3f m" % (_paper as Node3D).global_position.distance_to(desk))


# ------------------------------------------------------------ ESC

func _check_escape() -> void:
	print("\n[ESC] 与再点等价，且不触发别的动作")
	await _to_verify()
	_hit.call("execute")          # 举起
	await _wait(0.45)
	_expect(_paper.call("state_name") == "lifted", "已举起（ESC 前）",
		String(_paper.call("state_name")))

	_step_events = 0
	_send_escape()
	await _wait(0.7)

	_expect(int(_director.get("current_step")) == 5, "ESC → 放下并进入取药",
		String(_director.call("step_name")))
	_expect(_step_events == 1, "ESC 只触发一次步骤迁移", str(_step_events))
	_expect(not bool(_router.call("is_ui_locked")),
		"ESC 之后 UI 锁已释放（没有被 InputRouter 的应急清锁抢先）")
	_expect(not bool(_director.call("is_review_open")), "ESC 没有打开复盘页")
	_expect(int(_director.get("current_step")) != 0, "ESC 没有触发复位",
		String(_director.call("step_name")))

	# 再按一次 ESC：此时已不在举起态，必须什么都不做
	_step_events = 0
	_send_escape()
	await _wait(0.2)
	_expect(_step_events == 0, "非举起态的 ESC 不产生步骤迁移", str(_step_events))
	_expect(int(_director.get("current_step")) == 5, "重复 ESC 不会继续推进",
		String(_director.call("step_name")))


# ------------------------------------------------------------ 收起

func _check_collapse() -> void:
	print("\n[收起] 进入取药后纸让出桌面")
	await _to_verify()
	# 先举起再直接推进到取药（模拟「举起时被 checkout 打断」这种极端情况）
	_hit.call("execute")
	await _wait(0.4)
	_director.call("request", &"paper_down")
	await _wait(0.8)

	_expect(int(_director.get("current_step")) == 5, "直接提交 paper_down 也进取药",
		String(_director.call("step_name")))
	_expect(_paper.call("state_name") == "collapsed", "举起态被打断也会收起",
		String(_paper.call("state_name")))
	_expect(not bool(_paper.call("is_visible_paper")), "收起后不可见")
	_expect(not bool(_hit.call("is_available")), "收起后代理不可交互")
	_expect(not bool(_router.call("is_ui_locked")), "收起后不残留 UI 锁")


# ------------------------------------------------------------ 复位

func _check_reset() -> void:
	print("\n[复位] round_reset 回到窗台并清空")
	_director.call("reset")
	await _wait(0.1)

	_expect(_paper.call("state_name") == "sill", "复位后状态回窗台",
		String(_paper.call("state_name")))
	_expect(not bool(_paper.call("is_visible_paper")), "复位后纸隐藏（等下一次患者就位）")
	_expect(not bool(_router.call("is_ui_locked")), "复位后锁计数为 0")
	var pos: Vector3 = (_paper as Node3D).global_position
	_expect(pos.distance_to(_paper.call("sill_position")) < 0.01,
		"复位后位置回到窗台落点", "%.3f m" % pos.distance_to(_paper.call("sill_position")))
	var screen: Node = _paper.call("screen")
	_expect(int(screen.call("line_count")) == 0, "复位后纸面内容清空",
		str(screen.call("line_count")))
	_expect(bool(_hit.get("enabled")), "复位后代理重新启用")


# ------------------------------------------------------------ 纸面文字

func _check_text() -> void:
	print("\n[文字] 七行内容与可读性")
	await _to_verify()
	_hit.call("execute")
	await _wait(0.45)

	var screen: Node = _paper.call("screen")
	var cam: Camera3D = _rig.call("get_camera")
	var dist: float = cam.global_position.distance_to((_paper as Node3D).global_position)
	var ppm: float = TM.px_per_meter(dist, cam.fov, 1080)
	var m_per_vpx: float = PAPER_H / float(VIEW_H)

	var n: int = int(screen.call("line_count"))
	_expect(n == 7, "纸面 7 行（姓名 + 3 药名 + 3 规格）", str(n))

	var sizes: Array = screen.call("line_font_sizes")
	var worst := 999.0
	var bad := 0
	for fs: int in sizes:
		var px: float = float(fs) * m_per_vpx * ppm
		worst = minf(worst, px)
		if px < LINE_MIN_PX:
			bad += 1
	_expect(bad == 0, "每行字高 ≥ 18 px（1080p / 举起距离）",
		"最差 %.1f px" % worst)
	_expect(int(sizes.min()) >= 20 if not sizes.is_empty() else false,
		"视口字号 ≥ 20 px", str(sizes))

	var texts: Array = screen.call("line_texts")
	var rx: Resource = _director.get("prescription")
	var drugs: Array = rx.get("drugs")
	var joined := " ".join(PackedStringArray(texts))
	var missing := 0
	for d: Resource in drugs:
		if not joined.contains(String(d.get("name"))):
			missing += 1
		if not joined.contains(String(d.get("spec"))):
			missing += 1
	_expect(missing == 0, "三味药的名称与规格都印在纸上", "缺 %d 项" % missing)

	var ident: RefCounted = _director.get("identity")
	var paper_name: String = String(ident.call("to_paper").get("name", ""))
	_expect(String(texts[0]).contains(paper_name), "首行是纸面姓名",
		"%s vs %s" % [String(texts[0]), paper_name])

	# 文案红线：纸面不出现用法 / 剂量 / 禁忌
	var all := String(screen.call("all_text"))
	var banned := ["用法", "用量", "禁忌", "适应症", "不良反应"]
	var hit_banned := ""
	for b: String in banned:
		if all.contains(b):
			hit_banned = b
	_expect(hit_banned.is_empty(), "纸面无用法/禁忌类字样", hit_banned)
	_expect(String(_paper.call("state_name")) == "lifted", "字高在举起态测量",
		String(_paper.call("state_name")))


# ------------------------------------------------------------ 姓名不符

func _check_mismatch() -> void:
	print("\n[身份] 不符轮次纸上印另一个名字")
	_director.call("reset")
	await _wait(0.05)
	_director.call("request", &"call")
	_director.call("debug_set_name_mismatch", true)
	_director.call("request", &"patient_arrived")
	await _wait(0.75)
	_director.call("request", &"receive_rx")
	await _wait(0.6)

	var ident: RefCounted = _director.get("identity")
	var sys_name := String(ident.get("name"))
	var paper_name := String(ident.get("paper_name"))
	_expect(sys_name != paper_name, "不符轮次的系统名与纸面名不同",
		"%s / %s" % [sys_name, paper_name])

	var screen: Node = _paper.call("screen")
	var texts: Array = screen.call("line_texts")
	_expect(not texts.is_empty() and String(texts[0]).contains(paper_name),
		"纸面印的是纸面名，不是系统名", String(texts[0]) if not texts.is_empty() else "空")
	_expect(not texts.is_empty() and not String(texts[0]).contains(sys_name),
		"纸面不出现系统名", String(texts[0]) if not texts.is_empty() else "空")


# -------------------------------------------------------------------- 工具

## 走到「核对姓名」：纸已在桌面、可举起
func _to_verify() -> void:
	_director.call("reset")
	await _wait(0.05)
	_director.call("request", &"call")
	_director.call("request", &"patient_arrived")
	await _wait(0.75)              # 落位 + 自动进入取清单
	_director.call("request", &"receive_rx")
	await _wait(0.6)               # 飞桌
	if int(_director.get("current_step")) != 4:
		_expect(false, "（前置）到达核对姓名", String(_director.call("step_name")))


func _send_escape() -> void:
	var e := InputEventKey.new()
	e.keycode = KEY_ESCAPE
	e.physical_keycode = KEY_ESCAPE
	e.device = -1
	e.pressed = true
	Input.parse_input_event(e)


func _anchor(n: String) -> Vector3:
	var m: Node3D = _scene.get_node_or_null("Anchors/" + n) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
