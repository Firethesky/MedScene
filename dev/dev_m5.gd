extends Node3D
## M5 验收场景：通用交互框架
##
## 五个测试物件在运行时生成，位置集中在这里，改测试布局只改 _specs：
##   cube_a  常规物件，任何步骤可交互（验证「对准 → 提示 → 按 F → 状态切换」）
##   cube_b  步骤门禁：required_step = PICK_DRUGS，IDLE 下按 F 只出 toast
##   cube_c  防重入目标（连按两次 F 只生效一次）
##   tiny    模型仅 3 cm，靠 24 cm 的不可见代理体在 2.55 m 外仍能对准
##   far     4.55 m，超出 3.0 m 交互上限，应完全无响应
##
## 为什么用「模型 + 更大的代理碰撞体」而不是给模型本身挂碰撞：
##   药盒在 2 m 外只有几厘米宽，屏幕中心射线很难对准（DESIGN M5 的关键细节）。
##   代理体比模型大一圈，视觉上还是小物件，手感上是「能对准的」。
##
## 操作：
##   1–5  对准对应物件     6  转身 180°（无目标）
##   P    截图             R  复位执行计数
##
## 命令行：
##   --shot  依次截 3 个视角后退出

const CAM_POS := Vector3(0.0, 1.2, 0.25)
const SHOT_DIR := "res://dev/shots"
const WARMUP_FRAMES := 8

## 每个物件的执行次数，验收脚本读这里判断「状态有没有真的变」
var counts: Dictionary = {}

var _rig: Node3D
var _dbg: Label
var _specs: Array[Dictionary] = []


func _ready() -> void:
	_rig = $CameraRig
	# 光从右上前方来，让立方体的顶面与侧面有区分，避免看起来像纯色块
	($Sun as DirectionalLight3D).rotation_degrees = Vector3(-50, -32, 0)
	_build_floor()
	_build_objects()
	_build_debug_hud()
	_aim_at(0)
	if "--shot" in OS.get_cmdline_user_args():
		await _capture_all()
		get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	var idx: int = k.keycode - KEY_1
	if idx >= 0 and idx < _specs.size():
		_aim_at(idx)
		return
	if k.keycode == KEY_6:
		_rig.call("set_view_deg", 180.0, 0.0)
		return
	if k.keycode == KEY_P:
		await _capture_one("manual")
		return
	if k.keycode == KEY_R:
		for key: StringName in counts:
			counts[key] = 0
		EventBus.toast.emit("执行计数已复位")


func _process(_delta: float) -> void:
	if _dbg == null:
		return
	var it: Interactor = $Interactor
	var t: Interactable = it.get_target()
	var lines: PackedStringArray = []
	lines.append("M5 交互自检")
	lines.append("")
	lines.append("对准：%s" % ("（无）" if t == null else String(t.id)))
	if t != null:
		lines.append("提示：%s" % t.get_prompt())
		lines.append("可用：%s" % ("是" if t.is_available() else "否 —— 按 F 只出 toast"))
	lines.append("")
	lines.append("执行次数：%s" % str(counts))
	lines.append("")
	lines.append("1–5 对准物件   6 转身 180°   P 截图   R 复位计数")
	_dbg.text = "\n".join(lines)


# ------------------------------------------------------------------ 测试物件

func _build_objects() -> void:
	var holder: Node3D = $TestObjects
	_specs = [
		{"id": &"cube_a", "prompt": "取药 A", "pos": Vector3(-1.10, 1.20, -1.20),
			"size": 0.20, "step": -1, "proxy": 0.30},
		{"id": &"cube_b", "prompt": "扫描处方", "pos": Vector3(-0.40, 1.20, -1.20),
			"size": 0.20, "step": Director.Step.PICK_DRUGS, "proxy": 0.30},
		{"id": &"cube_c", "prompt": "放入扫描区", "pos": Vector3(0.40, 1.20, -1.20),
			"size": 0.20, "step": -1, "proxy": 0.30},
		{"id": &"tiny", "prompt": "小药盒", "pos": Vector3(1.10, 1.20, -2.05),
			"size": 0.03, "step": -1, "proxy": 0.24},
		{"id": &"far", "prompt": "超距物件", "pos": Vector3(0.0, 1.20, -4.30),
			"size": 0.20, "step": -1, "proxy": 0.30},
	]
	for spec: Dictionary in _specs:
		holder.add_child(_make_interactable(spec))


func _make_interactable(spec: Dictionary) -> Interactable:
	var obj := Interactable.new()
	obj.id = spec["id"]
	obj.name = String(spec["id"])
	obj.prompt_text = spec["prompt"]
	obj.required_step = int(spec["step"])
	obj.position = spec["pos"]

	var size: float = float(spec["size"])
	var mesh := BoxMesh.new()
	mesh.size = Vector3(size, size, size)
	# 材质挂在 mesh 上而不是 MeshInstance3D.material_override：
	# material_override 会盖掉 Interactable 复制出来的发光材质，高亮就失效了
	mesh.material = _mat(_color_for(String(spec["id"])), 0.55)

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	obj.add_child(mi)

	var shape := BoxShape3D.new()
	var proxy: float = float(spec["proxy"])
	shape.size = Vector3(proxy, proxy, proxy)
	var cs := CollisionShape3D.new()
	cs.name = "Proxy"
	cs.shape = shape
	obj.add_child(cs)

	counts[obj.id] = 0
	obj.on_interact = _on_object_interacted
	return obj


func _on_object_interacted(o: Interactable) -> void:
	counts[o.id] = int(counts[o.id]) + 1
	EventBus.toast.emit("已执行：%s（第 %d 次）" % [o.prompt_text, counts[o.id]])
	var mi: MeshInstance3D = o.get_node("Mesh")
	var tw := create_tween()
	tw.tween_property(mi, "scale", Vector3(1.18, 1.18, 1.18), 0.07)
	tw.tween_property(mi, "scale", Vector3.ONE, 0.11)


func _color_for(id: String) -> Color:
	match id:
		"cube_a":
			return Color(0.55, 0.60, 0.68)
		"cube_b":
			return Color(0.62, 0.58, 0.50)
		"cube_c":
			return Color(0.50, 0.62, 0.62)
		"tiny":
			return Color(0.78, 0.72, 0.55)
		_:
			return Color(0.35, 0.38, 0.44)


# ---------------------------------------------------------------------- 环境

func _build_floor() -> void:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(14, 0.1, 16)
	mesh.material = _mat(Color(0.19, 0.21, 0.25), 0.9)
	var mi := MeshInstance3D.new()
	mi.name = "Floor"
	mi.mesh = mesh
	mi.position = Vector3(0, -0.05, -2.0)
	add_child(mi)


func _mat(c: Color, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = roughness
	return m


func _build_debug_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "DebugHUD"
	layer.layer = 20
	add_child(layer)

	var panel := ColorRect.new()
	panel.color = Color(0.0, 0.0, 0.0, 0.45)
	panel.position = Vector2(20, 20)
	panel.size = Vector2(460, 210)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(panel)

	_dbg = Label.new()
	_dbg.position = Vector2(34, 32)
	_dbg.size = Vector2(440, 190)
	_dbg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_dbg)


# ---------------------------------------------------------------------- 视角

func _aim_at(idx: int) -> void:
	var p: Dictionary = _specs[idx]
	_aim_pos(p["pos"])


func _aim_pos(pos: Vector3) -> void:
	var d: Vector3 = pos - CAM_POS
	var yaw: float = rad_to_deg(atan2(-d.x, -d.z))
	var pitch: float = rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length()))
	_rig.call("set_view_deg", yaw, pitch)


# ---------------------------------------------------------------------- 截图

func _capture_all() -> void:
	# ① 对准常规物件（提示可见）② 对准 2.55 m 的小物件 ③ 转身 180°（提示应消失）
	for idx: int in [0, 3]:
		_aim_at(idx)
		for f in WARMUP_FRAMES:
			await get_tree().process_frame
		await _capture_one("preset_%d" % (idx + 1))
	_rig.call("set_view_deg", 180.0, 0.0)
	for f in WARMUP_FRAMES:
		await get_tree().process_frame
	await _capture_one("preset_back")


func _capture_one(tag: String) -> void:
	var abs_dir := ProjectSettings.globalize_path(SHOT_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/m5_%s.png" % [SHOT_DIR, tag]
	var err := img.save_png(path)
	print("[M5] 截图 %s err=%d" % [path, err])
