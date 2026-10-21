extends SceneTree
## M15 验收检查：视角与交互手感（360° / 准星吸附 / 名称标签）
##
## 验收项（DESIGN_V2 §M15）：
##   1. 同向连续输入偏航单调递增、越过 180° 不被裁剪、到 360° 仍连续
##   2. 偏 3° 对准 3 cm 小物件仍命中（吸附生效）
##   3. 不吸附「当前步骤不可用」的目标
##   4. 两个目标交界处不抖动（滞回生效）
##   5. 对准显示名称、移开消失
##
## 复用 dev_m5.tscn 的 5 个测试物件（cube_a/b/c、tiny 2.55 m、far 4.55 m）：
## 它们已经把「代理体大小 / 步骤门禁 / 距离上限」这三件事隔离好了，
## 再建一套只会多一份要维护的几何。
##
## ⚠️ 同 verify_m5：不写 Interactor / Interactable 的类型注解，全部用 call()/get()。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m15.gd

const SCENE_PATH := "res://dev/dev_m5.tscn"
const CAM_POS := Vector3(0.0, 1.2, 0.25)
## Interactable.LAYER_MASK
const INTERACT_MASK := 1 << 2

## tiny 的代理半宽 0.12 m，距离 2.55 m → 半角约 2.7°。
## 4.0° 在代理之外（近面半角约 2.8°）、吸附环覆盖范围内，是「只靠吸附才能命中」的窗口。
const OFF_SNAP := 4.0
## cube_b 距离 1.5 m，代理半宽 0.15 m → 半角约 5.7°；8° 才能保证中心射线真的打空
const OFF_GATE := 8.0

var _fail := 0
var _scene: Node3D
var _rig: Node
var _it: Node
var _director: Node
var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M15] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)
	_rig = _scene.get_node_or_null("CameraRig")
	_it = _scene.get_node_or_null("Interactor")
	_director = root.get_node_or_null("Director")
	if _rig == null or _it == null or _director == null:
		push_error("[M15] 场景或单例缺失：rig=%s it=%s director=%s"
			% [str(_rig), str(_it), str(_director)])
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
	# cube_c 原本在 tiny 的相邻角度上（相差约 10°，代理半角 5.7°），
	# 偏 3.2° 的测试会先打中它 —— 这不是吸附的问题，是测试布局没隔离干净。
	# 挪到 -64° 一侧，让「tiny 窗口」里只有 tiny。
	var cube_c: Node3D = _scene.get_node_or_null("TestObjects/cube_c") as Node3D
	if cube_c != null:
		cube_c.position = Vector3(3.0, 1.20, -1.20)
		# 改完位置必须等一个物理帧：Area3D 的碰撞形状要重新进空间，射线才查得到新位置
		await physics_frame
	print("=== M15 验收检查 ===")
	_check_yaw_360()
	_check_snap_acquire()
	_check_snap_only_available()
	_check_snap_hysteresis()
	_check_snap_layer()
	_check_label()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ------------------------------------------------------------- 360° 连续旋转

func _check_yaw_360() -> void:
	print("[视角] 同向连续输入，越过 180° / 360° 均不裁剪")
	_rig.call("set_view_deg", 0.0, 0.0)
	_rig.call("apply_look_delta", Vector2(-2000, 0))     # 左甩，偏航增大
	var single: float = _state()["target_yaw_raw_deg"]
	_expect(single > 180.0, "单次大幅左甩越过 +180°", "%.1f°" % single)

	_rig.call("set_view_deg", 0.0, 0.0)
	var reversed := false
	var max_step := 0.0
	var last := 0.0
	for i in 200:
		_rig.call("apply_look_delta", Vector2(-30, 0))
		_rig.call("_process", 1.0 / 60.0)
		var cur: float = _state()["yaw_raw_deg"]
		var step: float = cur - last
		max_step = maxf(max_step, absf(step))
		if step < -0.001:
			reversed = true
		last = cur
	_expect(last > 360.0, "累计转过一圈以上（360° 无边界）", "%.1f°" % last)
	_expect(not reversed, "全程单调，无反向回退")
	_expect(max_step < 90.0, "单帧步进有上界（无 wrap 跳变）", "%.1f°" % max_step)

	var disp: float = absf(float(_state()["yaw_deg"]))
	_expect(disp <= 180.0, "显示值取模到 (-180, 180]", "%.1f°" % disp)

	# 反向同理
	_rig.call("set_view_deg", 0.0, 0.0)
	_rig.call("apply_look_delta", Vector2(2000, 0))      # 右甩，偏航减小
	var neg: float = _state()["target_yaw_raw_deg"]
	_expect(neg < -180.0, "反向单次大幅右甩越过 -180°", "%.1f°" % neg)
	_rig.call("reset_view")


# ---------------------------------------------------------------- 吸附：获取

func _check_snap_acquire() -> void:
	print("[吸附] tiny：模型 3 cm，代理 24 cm，距离 2.55 m，偏 %.1f°" % OFF_SNAP)
	# 先关吸附，确认这个角度确实打不中 —— 否则「吸附生效」这条断言是假的
	_it.set("snap_enabled", false)
	_aim_off(1.10, -2.05, OFF_SNAP)
	_expect(_it.call("get_target") == null, "关闭吸附时偏 %.1f° 未命中" % OFF_SNAP,
		"实际 %s" % String(_target_id()))

	_it.set("snap_enabled", true)
	_aim_off(1.10, -2.05, OFF_SNAP)
	_expect(_target_id() == &"tiny", "开启吸附后命中 tiny", "实际 %s" % String(_target_id()))
	_expect(bool(_it.call("is_snapped")), "标记为吸附命中")

	# 中心正对时不吸附：玩家已经对准了，再拽反而是干扰
	_aim_off(1.10, -2.05, 0.0)
	_expect(_target_id() == &"tiny", "正对时命中")
	_expect(not bool(_it.call("is_snapped")), "正对时不是吸附命中")
	_expect(int(_it.call("snap_probe_count")) == 0, "中心命中时不跑环采样（0 条辅助射线）",
		"%d 条" % int(_it.call("snap_probe_count")))


# -------------------------------------------------------- 吸附：只吸附可用的

func _check_snap_only_available() -> void:
	print("[吸附] cube_b 的 required_step = PICK_DRUGS，当前 IDLE")
	var cube_b: Node = _scene.get_node_or_null("TestObjects/cube_b")
	_expect(cube_b != null, "存在 cube_b")
	if cube_b == null:
		return
	_expect(not bool(cube_b.call("is_available")), "cube_b 当前不可用")

	_aim_off(-0.40, -1.20, OFF_GATE)
	var t: Node = _it.call("get_target")
	_expect(t == null, "偏 %.1f° 时未被吸附到不可用目标" % OFF_GATE,
		"实际 %s" % String(_target_id()))

	# 正对仍然能看到它（M5 的契约：不可用 ≠ 不可见）
	_aim_off(-0.40, -1.20, 0.0)
	_expect(_target_id() == &"cube_b", "正对仍能对准不可用物件")
	_expect(not bool(_it.call("is_snapped")), "正对不可用物件也不算吸附")


# ------------------------------------------------------------ 吸附：滞回

func _check_snap_hysteresis() -> void:
	print("[滞回] 已吸附目标偏离 %.1f° 才释放" % (2.4 * 1.4))
	_aim_off(1.10, -2.05, OFF_SNAP)
	_expect(_target_id() == &"tiny", "先吸附到 tiny")

	_aim_off(1.10, -2.05, 4.8)
	_expect(_target_id() == &"tiny", "偏 4.8°（脱离量 < 释放角 3.36°）仍保持",
		"实际 %s" % String(_target_id()))

	_aim_off(1.10, -2.05, 6.8)
	_expect(_it.call("get_target") == null, "偏 6.8°（脱离量 > 释放角）已释放",
		"实际 %s" % String(_target_id()))

	# 释放后回到窗口内应能重新吸附，否则滞回把目标「锁死」了
	_aim_off(1.10, -2.05, OFF_SNAP)
	_expect(_target_id() == &"tiny", "回到窗口内可重新吸附")


# ------------------------------------------------------------ 吸附：层级

func _check_snap_layer() -> void:
	print("[层级] 吸附只查交互层")
	var tiny: Node = _scene.get_node_or_null("TestObjects/tiny")
	_expect(tiny != null and int(tiny.get("collision_layer")) == INTERACT_MASK,
		"吸附目标挂在 interactable 层")
	# far 在 4.55 m 外，超出 max_distance；环射线也受同一上限约束
	_aim_off(0.0, -4.30, OFF_SNAP)
	_expect(_it.call("get_target") == null, "超出交互距离的物件不会被吸附")


# ---------------------------------------------------------------- 名称标签

func _check_label() -> void:
	print("[标签] 对准显示名称，移开消失")
	var tiny: Node = _scene.get_node_or_null("TestObjects/tiny")
	if tiny == null:
		_fail += 1
		print("  ✗ 缺少 tiny")
		return

	# 默认不建标签：没有 label_text 的物件不该凭空多一个名字牌
	_expect(tiny.call("get_label") == null, "未设 label_text 时不建标签")

	tiny.set("label_text", "测试物 · 小件")
	tiny.call("build_label")
	var lbl: Node = tiny.call("get_label")
	_expect(lbl != null, "设 label_text 后可建标签")
	if lbl == null:
		return

	_aim_off(1.10, -2.05, 0.0)
	_expect(bool(lbl.get("visible")), "对准时标签可见")
	_expect(String(lbl.get("text")) == "测试物 · 小件", "标签文本正确",
		String(lbl.get("text")))

	_rig.call("set_view_deg", 180.0, 0.0)
	_it.call("refresh")
	_expect(not bool(lbl.get("visible")), "移开后标签消失")

	# 字体必须与 UI 同源：Label3D 默认字体在裸机导出时可能缺字
	var font: Object = lbl.get("font")
	_expect(font is SystemFont, "标签字体是 SystemFont（与 UI 同源）")
	if font is SystemFont:
		_expect((font as SystemFont).font_names.size() > 0, "字体回退链非空",
			str((font as SystemFont).font_names))

	# 标签不能变成新的交互点：Label3D 不是 CollisionObject3D，也不在交互层
	_expect(not (lbl is CollisionObject3D), "标签不是碰撞体（不参与射线）")
	_rig.call("reset_view")


# -------------------------------------------------------------------- helpers

func _state() -> Dictionary:
	return _rig.call("get_view_state")


func _target_id() -> StringName:
	return _it.call("get_target_id")


func _yaw_to(x: float, z: float) -> float:
	var d: Vector3 = Vector3(x, CAM_POS.y, z) - CAM_POS
	return rad_to_deg(atan2(-d.x, -d.z))


## 对准 (x,z) 并额外偏 off 度（正值向左）
func _aim_off(x: float, z: float, off: float) -> void:
	_rig.call("set_view_deg", _yaw_to(x, z) + off, 0.0)
	_it.call("refresh")


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
