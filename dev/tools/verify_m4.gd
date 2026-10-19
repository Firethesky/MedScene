extends SceneTree
## M4 验收检查：相机限位、位置锁定、鼠标模式状态机
##
## 这些项目靠截图看不出来 —— 限位差 2° 画面几乎没区别，但 M10 的取药会失败。
## 因此全部做成确定性断言：直接给相机灌入远超限位的鼠标增量，检查裁剪结果。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m4.gd

const SCENE_PATH := "res://scenes/main.tscn"
## 相机在 main.tscn 中的预期位置，与 docs/SPACE.md §5 的 CameraAnchor 一致
const EXPECTED_POS := Vector3(0, 1.20, 0.25)
const YAW_LIMIT := 180.0
const PITCH_MIN := -60.0
const PITCH_MAX := 60.0
## 角度容差（度）
const TOL := 0.05
## 一次「狂甩鼠标」的像素增量，远大于任何限位所需
const HUGE := 100000.0

var _fail := 0
var _rig: Node3D
var _router: Node
var _frame := 0


func _initialize() -> void:
	# 直接检查 main.tscn 里真实实例化的那份，而不是单独 new 一个 ——
	# 这样「相机有没有被正确装进主场景、位置对不对」也一并验了。
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M4] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	var scene: Node3D = packed.instantiate() as Node3D
	root.add_child(scene)
	_rig = scene.get_node_or_null("CameraRig") as Node3D
	if _rig == null:
		push_error("[M4] main.tscn 中没有 CameraRig")
		_fail += 1
	_router = root.get_node_or_null("InputRouter")
	if _router == null:
		push_error("[M4] InputRouter autoload 未注册")
		_fail += 1


func _process(_delta: float) -> bool:
	_frame += 1
	if _frame < 3:
		return false
	_run()
	quit(0 if _fail == 0 else 1)
	return true


func _run() -> void:
	print("=== M4 验收检查 ===")
	_check_immobile()
	_check_yaw_limit()
	_check_pitch_limit()
	_check_no_overshoot()
	_check_mode_switch()
	_check_ui_lock()
	_check_escape()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])


# ------------------------------------------------------------------ 位置锁定

func _check_immobile() -> void:
	var before: Vector3 = _rig.global_position
	for i in 20:
		_rig.call("apply_look_delta", Vector2(HUGE, HUGE))
		_rig.call("apply_look_delta", Vector2(-HUGE, -HUGE))
	var after: Vector3 = _rig.global_position
	var moved := before.distance_to(after)
	print("[位置] 大幅转视角前后位移 %.6f m" % moved)
	if moved > 0.0001:
		_fail += 1
		print("  ✗ 相机发生了位移")
	if before.distance_to(EXPECTED_POS) > 0.001:
		_fail += 1
		print("  ✗ 相机初始位置 %v 与 CameraAnchor %v 不一致" % [before, EXPECTED_POS])


# -------------------------------------------------------------------- 限位

func _check_yaw_limit() -> void:
	# 鼠标左甩（rel.x 为负）→ 偏航增大
	_rig.call("set_view_deg", 0.0, 0.0)
	_rig.call("apply_look_delta", Vector2(-HUGE, 0))
	var left: float = _state()["target_yaw_deg"]
	# 鼠标右甩 → 偏航减小
	_rig.call("set_view_deg", 0.0, 0.0)
	_rig.call("apply_look_delta", Vector2(HUGE, 0))
	var right: float = _state()["target_yaw_deg"]

	print("[偏航] 左甩 → %.1f° / 右甩 → %.1f°（限位 ±%.0f°）" % [left, right, YAW_LIMIT])
	if absf(left - YAW_LIMIT) > TOL:
		_fail += 1
		print("  ✗ 正向偏航未裁剪到 +%.0f°" % YAW_LIMIT)
	if absf(right + YAW_LIMIT) > TOL:
		_fail += 1
		print("  ✗ 负向偏航未裁剪到 -%.0f°" % YAW_LIMIT)


func _check_pitch_limit() -> void:
	_rig.call("set_view_deg", 0.0, 0.0)
	_rig.call("apply_look_delta", Vector2(0, -HUGE))   # 鼠标上移 → 抬头
	var up: float = _state()["target_pitch_deg"]
	_rig.call("set_view_deg", 0.0, 0.0)
	_rig.call("apply_look_delta", Vector2(0, HUGE))    # 鼠标下移 → 低头
	var down: float = _state()["target_pitch_deg"]

	print("[俯仰] 上抬 → %.1f° / 下压 → %.1f°（限位 %.0f…%.0f°）"
		% [up, down, PITCH_MIN, PITCH_MAX])
	if absf(up - PITCH_MAX) > TOL:
		_fail += 1
		print("  ✗ 抬头未裁剪到 %.0f°" % PITCH_MAX)
	if absf(down - PITCH_MIN) > TOL:
		_fail += 1
		print("  ✗ 低头未裁剪到 %.0f°" % PITCH_MIN)


# -------------------------------------------------------------- 无过冲 / 无回弹

func _check_no_overshoot() -> void:
	# 平滑追值时若用过冲型插值，实际角度会短暂越过目标再回来（回弹）。
	# 这里连续喂增量并逐帧采样，断言实际角度始终不越限、且不反向。
	_rig.call("set_view_deg", 0.0, 0.0)
	var worst := 0.0
	var reversed := false
	var last := 0.0
	for i in 60:
		_rig.call("apply_look_delta", Vector2(-2000, 0))
		_rig.call("_process", 1.0 / 60.0)
		var cur: float = _state()["yaw_deg"]
		worst = maxf(worst, absf(cur))
		if cur < last - 0.001:
			reversed = true
		last = cur
	print("[平滑] 连续转向最大偏航 %.2f°（限位 %.0f°）/ 出现反向回退：%s"
		% [worst, YAW_LIMIT, "是" if reversed else "否"])
	if worst > YAW_LIMIT + TOL:
		_fail += 1
		print("  ✗ 实际角度越过了限位")
	if reversed:
		_fail += 1
		print("  ✗ 角度出现回弹")


# -------------------------------------------------------------- 鼠标模式状态机

func _check_mode_switch() -> void:
	var before: Dictionary = _state()
	_press_rmb(true)
	var in_look: int = int(_router.get("mode"))
	_press_rmb(false)
	var in_cursor: int = int(_router.get("mode"))
	var after: Dictionary = _state()

	print("[模式] 按下右键 → %s / 松开 → %s"
		% [_mode_name(in_look), _mode_name(in_cursor)])
	if in_look != 1:
		_fail += 1
		print("  ✗ 按住右键未进入环顾模式")
	if in_cursor != 0:
		_fail += 1
		print("  ✗ 松开右键未恢复光标模式")

	# 切换过程不得改变视角 —— 这是「无跳变」的判据
	var dyaw: float = absf(after["yaw_deg"] - before["yaw_deg"])
	var dpitch: float = absf(after["pitch_deg"] - before["pitch_deg"])
	print("[跳变] 模式切换前后视角差 偏航 %.4f° / 俯仰 %.4f°" % [dyaw, dpitch])
	if dyaw > TOL or dpitch > TOL:
		_fail += 1
		print("  ✗ 模式切换导致视角跳变")


func _check_ui_lock() -> void:
	_router.call("push_ui_lock")
	_press_rmb(true)
	var locked_mode: int = int(_router.get("mode"))
	_press_rmb(false)
	_router.call("pop_ui_lock")

	print("[UI 锁] 面板打开时按右键 → %s" % _mode_name(locked_mode))
	if locked_mode != 0:
		_fail += 1
		print("  ✗ UI 锁未阻止环顾")


func _check_escape() -> void:
	_router.call("push_ui_lock")
	_press_rmb(true)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	_router.call("_input", esc)
	var mode_after: int = int(_router.get("mode"))
	var locked: bool = _router.call("is_ui_locked")

	print("[ESC] 应急复位后 → %s / UI 锁：%s"
		% [_mode_name(mode_after), "仍锁" if locked else "已清"])
	if mode_after != 0 or locked:
		_fail += 1
		print("  ✗ ESC 未完成应急复位")
	_press_rmb(false)


# -------------------------------------------------------------------- helpers

func _state() -> Dictionary:
	return _rig.call("get_view_state")


func _press_rmb(pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_RIGHT
	ev.pressed = pressed
	_router.call("_input", ev)


func _mode_name(m: int) -> String:
	return "环顾(1)" if m == 1 else "光标(0)"
