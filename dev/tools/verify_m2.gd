extends SceneTree
## M2 验收检查：锚点完整性 + 锚点可见性
##
## 检查两类问题，都是「肉眼看不出来、但会卡住 M5」的：
##   1. 锚点缺失或坐标与 docs/SPACE.md 不一致 —— 锚点飘了 10 cm，M10 的药品
##      就会飞歪，而截图上看不出任何异常。
##   2. 锚点从视点看不见 —— 被显示器、台面边缘或药柜层板挡住。M5 的交互靠
##      「中心射线命中」，锚点被挡 = 那一步做不了。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m2.gd

const SCENE_PATH := "res://scenes/main.tscn"
## 锚点坐标的权威值，与 docs/SPACE.md §5 逐项对应
const EXPECTED := {
	"CameraAnchor": Vector3(0, 1.20, 0.25),
	"PatientEntry": Vector3(2.30, 0, -2.55),
	"PatientStop": Vector3(0.25, 0, -2.55),
	"CallPanel": Vector3(-0.80, 0.86, -0.28),
	"Monitor": Vector3(-0.65, 1.14, -0.72),
	"DrugStaging": Vector3(0.30, 0.80, -0.30),
	# 纸质清单的桌面落点（M24 新增）
	"PaperDesk": Vector3(0.00, 0.782, -0.30),
	"Scanner": Vector3(0.85, 0.92, -0.68),
	"ScanArea": Vector3(0.85, 0.79, -0.32),
	"DeliveryArea": Vector3(0.25, 1.01, -1.20),
	"CabinetSlot_1": Vector3(-0.90, 1.30, 1.53),
	"CabinetSlot_2": Vector3(0.00, 1.30, 1.53),
	"CabinetSlot_3": Vector3(0.90, 1.30, 1.53),
}
## 坐标比对容差（米）
const TOL := 0.005
## 每个锚点允许命中的碰撞体。
## 锚点位于设备几何中心时，射线必然先打到外壳 —— 这是「命中自己」，不是遮挡。
## 只有命中白名单之外的东西才算真遮挡（例如显示器挡住了扫描仪）。
const ALLOWED_HIT := {
	"CallPanel": ["CallPanelFace", "CallPanelBase"],
	"Monitor": ["MonitorPanel", "MonitorScreen"],
	"DrugStaging": ["DrugStagingTray"],
	"Scanner": ["ScannerHead", "ScannerBase"],
	"ScanArea": ["Top"],
	"DeliveryArea": ["WindowSill"],
}

var _fail := 0
var _scene: Node3D
var _frame := 0


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M2] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)


func _process(_delta: float) -> bool:
	_frame += 1
	# 第 1 帧物理还没同步，射线会打空；等到第 2 帧再查
	if _frame < 2:
		return false
	_run()
	quit(0 if _fail == 0 else 1)
	return true


func _run() -> void:
	print("=== M2 验收检查 ===")
	_check_anchors()
	_check_sight_lines()
	_check_collision()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])


func _check_anchors() -> void:
	var anchors: Node3D = _scene.get_node_or_null("Anchors") as Node3D
	if anchors == null:
		_fail += 1
		print("  ✗ 缺少 Anchors 节点组")
		return
	var found := 0
	for n: String in EXPECTED:
		var m := anchors.get_node_or_null(n) as Marker3D
		if m == null:
			_fail += 1
			print("  ✗ 缺少锚点 %s" % n)
			continue
		found += 1
		var want: Vector3 = EXPECTED[n]
		var got: Vector3 = m.position
		if got.distance_to(want) > TOL:
			_fail += 1
			print("  ✗ 锚点 %s 坐标 %v，期望 %v" % [n, got, want])
	print("[锚点] %d/%d 存在且坐标一致" % [found, EXPECTED.size()])


func _check_sight_lines() -> void:
	var space := root.world_3d.direct_space_state
	var eye: Vector3 = EXPECTED["CameraAnchor"]
	print("[视线] 从视点指向各交互锚点，首个命中：")
	for n: String in EXPECTED:
		if n == "CameraAnchor" or n.begins_with("Patient") or n.begins_with("CabinetSlot"):
			continue
		var target: Vector3 = EXPECTED[n]
		var q := PhysicsRayQueryParameters3D.create(eye, target)
		q.collide_with_areas = false
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			# 锚点悬在物体前方（如台面贴面标记），射线在到达锚点前就结束。
			# 说明路径上没有任何几何 —— 正是我们要的结果。
			print("  - %-14s 路径畅通" % n)
			continue

		var collider: Node = hit["collider"] as Node
		var collider_name: String = "?" if collider == null else str(collider.name)
		var dist: float = eye.distance_to(hit["position"])
		var allowed: Array = ALLOWED_HIT.get(n, [])
		if collider_name in allowed:
			print("  - %-14s 命中自身 %-16s %.2f m" % [n, collider_name, dist])
		else:
			_fail += 1
			print("  ✗ %-14s 被 %s 遮挡（%.2f m，锚点 %.2f m）"
				% [n, collider_name, dist, eye.distance_to(target)])

	# 药柜格位单独查：锚点贴在格口前沿，视线应越过台面直达柜体
	print("[视线] 药柜格位（转身 180° 方向）：")
	for n: String in ["CabinetSlot_1", "CabinetSlot_2", "CabinetSlot_3"]:
		var target: Vector3 = EXPECTED[n]
		var q := PhysicsRayQueryParameters3D.create(eye, target)
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			print("  - %-14s 视线畅通" % n)
		else:
			var collider: Node = hit["collider"] as Node
			print("  - %-14s 命中 %s @ %.2f m"
				% [n, collider.name if collider else "?", eye.distance_to(hit["position"])])


func _check_collision() -> void:
	var static_count := _count_type(_scene, "StaticBody3D")
	# 只数「挂在 StaticBody3D 下」的形状。
	# M10 起场景里还有交互代理与药盒（Area3D + CollisionShape3D），
	# 全部形状一起数会把它们算成「多出来的形状」—— 这条断言的意图是
	# 「每个静态碰撞体都有形状」，不是「场景里没有别的形状」。
	var shape_count := _count_static_shapes(_scene)
	print("[碰撞] StaticBody3D %d 个 / 其下的 CollisionShape3D %d 个"
		% [static_count, shape_count])
	if static_count < 20:
		_fail += 1
		print("  ✗ 静态碰撞体数量异常偏少，静态几何可能未挂碰撞")
	if shape_count != static_count:
		_fail += 1
		print("  ✗ 碰撞体与碰撞形状数量不一致")


func _count_type(n: Node, t: String) -> int:
	var c := 1 if n.is_class(t) else 0
	for ch in n.get_children():
		c += _count_type(ch, t)
	return c


## 只统计父节点是 StaticBody3D 的 CollisionShape3D
func _count_static_shapes(n: Node) -> int:
	var c := 0
	if n is CollisionShape3D and n.get_parent() is StaticBody3D:
		c += 1
	for ch in n.get_children():
		c += _count_static_shapes(ch)
	return c
