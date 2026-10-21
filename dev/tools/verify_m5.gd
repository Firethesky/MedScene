extends SceneTree
## M5 验收检查：交互框架
##
## 验收项（DESIGN M5）：
##   1. 对准物件 → 出现提示；移开 → 提示消失
##   2. 按 F → 执行回调；状态真的改变
##   3. 不在当前步骤的物件按 F → 只出 toast，状态不变
##   4. 2 m 外的小物件仍能稳定对准（代理碰撞体生效）
##   5. 超出距离上限的物件无响应
##
## 全部是确定性断言：直接设视角再查 Interactor 的命中结果，
## 不依赖鼠标、不依赖截图，可进 CI。
##
## ⚠️ 本文件刻意不写 Interactor / Interactable 的类型注解，全部用 call()：
##   --script 模式下，脚本在 autoload 注册之前编译；一旦出现这些类型注解，
##   GDScript 会把 interactor.gd / interactable.gd 拉进同一次编译，
##   而它们引用了 EventBus / Director 全局标识符 → 报 Identifier not found。
##   同一个原因也解释了 verify_m4.gd 为什么用 root.get_node("InputRouter")。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m5.gd

const SCENE_PATH := "res://dev/dev_m5.tscn"
const CAM_POS := Vector3(0.0, 1.2, 0.25)
const MAX_DIST := 3.0
## Interactable.LAYER_MASK 的值（第 3 层）
const INTERACT_MASK := 1 << 2
## Director.Step.PICK_DRUGS 的枚举值
const STEP_PICK_DRUGS := 4

var _fail := 0
var _scene: Node3D
var _rig: Node
var _it: Node
var _router: Node
var _bus: Node
var _director: Node

## 信号捕获
var _prompt_visible := false
var _prompt_text := ""
var _blocked := ""

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M5] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_rig = _scene.get_node_or_null("CameraRig")
	_it = _scene.get_node_or_null("Interactor")
	_router = root.get_node_or_null("InputRouter")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	if _rig == null or _it == null or _router == null or _bus == null or _director == null:
		push_error("[M5] 场景或单例缺失：rig=%s interactor=%s router=%s bus=%s director=%s"
			% [str(_rig), str(_it), str(_router), str(_bus), str(_director)])
		_fail += 1

	_bus.connect("prompt_show", Callable(self, "_on_prompt_show"))
	_bus.connect("prompt_hide", Callable(self, "_on_prompt_hide"))
	_bus.connect("step_blocked", Callable(self, "_on_step_blocked"))


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _on_prompt_show(text: String) -> void:
	_prompt_text = text
	_prompt_visible = true


func _on_prompt_hide() -> void:
	_prompt_visible = false


func _on_step_blocked(reason: String) -> void:
	_blocked = reason


func _run() -> void:
	# 等两个物理帧：Area3D 的形状要进物理空间之后射线才查得到
	await physics_frame
	await physics_frame
	print("=== M5 验收检查 ===")
	print("[前置] Director.current_step = %d（IDLE=0，PICK_DRUGS=%d）"
		% [int(_director.get("current_step")), STEP_PICK_DRUGS])
	_check_wiring()
	_check_aim_and_prompt()
	_check_prompt_hide()
	_check_execute()
	_check_step_gate()
	_check_small_object()
	_check_distance_limit()
	_check_reentry()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------------------------ 装配检查

func _check_wiring() -> void:
	print("[装配] 测试物件与交互层")
	var holder: Node = _scene.get_node_or_null("TestObjects")
	var total: int = holder.get_child_count() if holder != null else 0
	_expect(total == 5, "5 个测试物件", "实际 %d" % total)
	var bad := 0
	var ids: PackedStringArray = []
	for c in holder.get_children():
		if not c.has_method("execute"):
			bad += 1
			continue
		ids.append(String(c.get("id")))
		if int(c.get("collision_layer")) != INTERACT_MASK:
			bad += 1
	_expect(bad == 0, "全部挂在 interactable 层", "异常 %d 个" % bad)
	print("        id = %s" % ", ".join(ids))


# ------------------------------------------------------- 对准 / 提示（T5.2/5.4）

func _check_aim_and_prompt() -> void:
	print("[提示] 对准 cube_a")
	_aim_at(-1.10, -1.20)
	var id: StringName = _target_id()
	_expect(id == &"cube_a", "中心射线命中 cube_a", "实际 %s" % String(id))
	_expect(_prompt_visible, "prompt_show 已发射")
	_expect(_prompt_text == "按 F · 取药 A", "提示文案正确", "实际「%s」" % _prompt_text)


func _check_prompt_hide() -> void:
	print("[提示] 转身 180°（无目标）")
	_rig.call("set_view_deg", 180.0, 0.0)
	_it.call("refresh")
	_expect(_it.call("get_target") == null, "无目标时 target 为空")
	_expect(not _prompt_visible, "prompt_hide 已发射")


# ---------------------------------------------------------------- 执行（T5.5）

func _check_execute() -> void:
	print("[执行] 对准 cube_a 按 F")
	_it.set("reentry_guard", 0.0)
	_aim_at(-1.10, -1.20)
	var before: int = _count(&"cube_a")
	_press_f()
	var after: int = _count(&"cube_a")
	_expect(after == before + 1, "回调执行一次", "%d → %d" % [before, after])


# -------------------------------------------------------------- 步骤门禁（T5.5）

func _check_step_gate() -> void:
	print("[门禁] cube_b 的 required_step = PICK_DRUGS，当前 IDLE")
	_it.set("reentry_guard", 0.0)
	_aim_at(-0.40, -1.20)
	var t: Node = _it.call("get_target")
	_expect(t != null and t.get("id") == &"cube_b", "仍能对准（物件可见）")
	_expect(t != null and not bool(t.call("is_available")), "is_available() = false")
	_blocked = ""
	var before: int = _count(&"cube_b")
	_press_f()
	var after: int = _count(&"cube_b")
	_expect(_blocked != "", "step_blocked 已发射", "文案「%s」" % _blocked)
	_expect(after == before, "状态未改变", "%d → %d" % [before, after])


# ---------------------------------------------------- 代理碰撞 / 距离上限（T5.2）

func _check_small_object() -> void:
	print("[代理] tiny：模型 3 cm，代理 24 cm，距离 2.55 m")
	_aim_at(1.10, -2.05)
	_expect(_target_id() == &"tiny", "正对时命中")
	# 偏 2°：2.55 m 处横向偏移 8.9 cm。模型半宽仅 1.5 cm，只靠模型必然打不中；
	# 代理半宽 12 cm，应当仍命中 —— 这一条才是「代理体生效」的判据。
	#
	# M15 起必须**关掉吸附**再测：否则命中可能来自准星吸附，
	# 判据就从「代理体够大」悄悄变成「吸附够宽」，这条断言会变成假通过。
	# 吸附本身由 verify_m15 单独验。
	var yaw: float = _yaw_to(1.10, -2.05) - 2.0
	_it.set("snap_enabled", false)
	_rig.call("set_view_deg", yaw, 0.0)
	_it.call("refresh")
	_expect(_target_id() == &"tiny", "偏 2° 仍命中（代理体生效，吸附关闭）",
		"实际 %s" % String(_target_id()))
	_it.set("snap_enabled", true)


func _check_distance_limit() -> void:
	print("[距离] far：4.55 m > 上限 %.1f m" % MAX_DIST)
	_aim_at(0.0, -4.30)
	_expect(_it.call("get_target") == null, "超出上限无响应")


# ------------------------------------------------------------- 防重入（T10.8 前置）

func _check_reentry() -> void:
	print("[防重入] 同一帧连按两次 F")
	_it.set("reentry_guard", 0.15)
	_aim_at(0.40, -1.20)
	# 显式清空守卫，而不是 sleep 等待：
	# headless 下 SceneTreeTimer 只走了 54 ms 就返回（不跟真实时间挂钩），
	# 用它「等过 150 ms」是不可靠的。
	_it.call("reset_guard")
	var before: int = _count(&"cube_c")
	_press_f()
	_press_f()
	var after: int = _count(&"cube_c")
	_expect(after == before + 1, "只执行一次", "%d → %d" % [before, after])


# -------------------------------------------------------------------- helpers

func _count(id: StringName) -> int:
	var d: Dictionary = _scene.get("counts")
	return int(d.get(id, 0))


func _target_id() -> StringName:
	var v: StringName = _it.call("get_target_id")
	return v


func _yaw_to(x: float, z: float) -> float:
	var d: Vector3 = Vector3(x, CAM_POS.y, z) - CAM_POS
	return rad_to_deg(atan2(-d.x, -d.z))


func _aim_at(x: float, z: float) -> void:
	_rig.call("set_view_deg", _yaw_to(x, z), 0.0)
	_it.call("refresh")


func _press_f() -> void:
	var e := InputEventKey.new()
	e.keycode = KEY_F
	e.physical_keycode = KEY_F
	# 与 setup_project_baseline.gd 一致：必须显式 -1，否则匹配不上
	e.device = -1
	e.pressed = true
	_router.call("_input", e)


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
