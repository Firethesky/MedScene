extends SceneTree
## 患者模型测量工具（M30）
##
## 一次性量出 7 个角色的「脚中心偏移 / 朝向 / 身高」，并写出
## `resources/data/patient_models.tres`。表里的数字全部来自本脚本，不手抄。
##
## 为什么必须量：8 个角色是「并排站」的原始资产布局 —— 骨骼根横跨 −2.24 … +2.07 m，
## 朝向从 −87.8° 到 +77.2°。直接实例化会站到窗口外，有人背对玩家。
##
## 为什么用骨骼位置而不是网格 AABB：蒙皮网格的 AABB 是**绑定姿态空间**里的盒子，
## 要经过 inverse bind 矩阵才到世界。用节点变换去乘会得到一个「躺在地上」的盒子
## （M30 实测：高 0.253 m、宽 2.197 m），而且不报错 —— 这种错会一路带到验收里。
## 骨骼的 `get_bone_global_pose()` 直接就是骨架空间的世界位置，乘一次骨架变换即可。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/measure_patient.gd
##   godot --headless --path . --script res://dev/tools/measure_patient.gd -- --write

const GLTF := "res://resources/models/low_poly_people/scene.gltf"
const OUT_PATH := "res://resources/data/patient_models.tres"

## 全局类名在 `--script` 下不可靠（同 verify_m29 的经验），资源脚本用 preload
const PM := preload("res://resources/data/patient_model.gd")
const PMS := preload("res://resources/data/patient_model_set.gd")

## 表顺序 = `NamePool.model_bands` 的顺序（第 0 个是老年，对应 60–80 岁档）。
## **不是 rig 节点顺序** —— 改这里要同步改 `name_pool.tres`。
const TABLE: Array[Dictionary] = [
	{"id": "elder_Female_A", "rig": "rig_CharRoot005"},
	{"id": "casual_Female_G", "rig": "rig_CharRoot"},
	{"id": "casual_Female_K", "rig": "rig_CharRoot001"},
	{"id": "casual_Male_G", "rig": "rig_CharRoot002"},
	{"id": "casual_Male_K", "rig": "rig_CharRoot003"},
	{"id": "Doctor_Male_B", "rig": "rig_CharRoot004"},
	{"id": "police_Female_A", "rig": "rig_CharRoot007"},
]

## 不使用但留档的角色（需求 §7.3 排除）
const EXCLUDED: Array[Dictionary] = [
	{"id": "little_boy_B", "rig": "rig_CharRoot006"},
]

## 头顶余量（米）：HeadNub 骨在颅骨中心偏上，头发还高出 2–3 cm
const HEAD_MARGIN := 0.03


func _initialize() -> void:
	_run()


func _run() -> void:
	var write := "--write" in OS.get_cmdline_user_args()
	var packed: PackedScene = load(GLTF) as PackedScene
	if packed == null:
		push_error("[M30] 无法加载 %s" % GLTF)
		quit(1)
		return
	var scene: Node3D = packed.instantiate() as Node3D
	root.add_child(scene)
	await process_frame
	await process_frame

	print("\n[动画]")
	var ap: AnimationPlayer = _find_anim(scene)
	if ap == null:
		print("  未找到 AnimationPlayer")
	else:
		for n: String in ap.get_animation_list():
			var a: Animation = ap.get_animation(n)
			print("  %s: 长度 %.3f s / %d 轨道 / 循环=%d" % [
				n, a.length, a.get_track_count(), a.loop_mode])

	print("\n[角色] 脚中心 / 朝向 / 身高（模型空间，米）")
	var measured: Dictionary = {}
	for row: Dictionary in TABLE + EXCLUDED:
		var rig_name := String(row["rig"])
		var rig: Node3D = scene.find_child(rig_name, true, false) as Node3D
		if rig == null:
			print("  %s 缺失" % rig_name)
			continue
		_hide_all_but(scene, rig_name)
		await process_frame
		var m := _metrics(rig, scene)
		measured[String(row["id"])] = m
		print("  %-16s 脚中心(%+.3f, %+.3f) 踝高%.3f 头骨%.3f 高%.3f rig偏航%+.1f° 身体偏航%+.1f°" % [
			String(row["id"]), float(m["cx"]), float(m["cz"]),
			float(m["foot_y"]), float(m["head_y"]), float(m["height"]),
			float(m["yaw"]), float(m["yaw_body"])])

	if not write:
		print("\n（加 `-- --write` 可写入 %s）" % OUT_PATH)
		quit(0)
		return

	var set = PMS.new()
	set.resource_name = "patient_models"
	for row: Dictionary in TABLE:
		var id := String(row["id"])
		if not measured.has(id):
			continue
		var m: Dictionary = measured[id]
		var rec = PM.new()
		rec.id = id
		rec.node_path = String(row["rig"])
		# 补偿量 = 原始位置的相反数：把脚中心平移到模型原点
		rec.offset_x = -float(m["cx"])
		rec.offset_z = -float(m["cz"])
		# 补偿朝向 = 原始偏航的相反数：0° 表示正对 +Z（窗口方向）
		rec.yaw_offset = -float(m["yaw_body"])
		rec.height = float(m["height"])
		set.models.append(rec)

	var err := ResourceSaver.save(set, OUT_PATH)
	print("\n[写入] %s err=%d 条数=%d 有效=%s" % [
		OUT_PATH, err, set.count(), str(set.is_valid())])
	for rec in set.models:
		print("  %-16s %-16s offset(%+.3f, %+.3f) yaw%+.1f° h=%.3f" % [
			rec.id, rec.node_path, rec.offset_x, rec.offset_z, rec.yaw_offset, rec.height])
	quit(0 if err == OK else 1)


# ------------------------------------------------------------------ 度量

## 单个角色的度量：脚中心 / 脚底 / 头骨 / 身高 / 世界偏航
func _metrics(rig: Node3D, space: Node3D) -> Dictionary:
	var sk: Skeleton3D = null
	for mi: MeshInstance3D in _meshes(rig):
		sk = _skeleton_of(mi)
		if sk != null:
			break
	if sk == null:
		return {"cx": 0.0, "cz": 0.0, "foot_y": 0.0, "head_y": 0.0,
			"height": 0.0, "yaw": 0.0}
	var inv := space.global_transform.affine_inverse()
	var foot_y := INF
	var head_y := -INF
	var lf := Vector3.ZERO
	var rf := Vector3.ZERO
	for b in sk.get_bone_count():
		var n := sk.get_bone_name(b).to_lower()
		var p: Vector3 = inv * (sk.global_transform * sk.get_bone_global_pose(b).origin)
		if n.contains("foot"):
			foot_y = minf(foot_y, p.y)
			if n.contains("l foot"):
				lf = p
			elif n.contains("r foot"):
				rf = p
		if n.contains("headnub"):
			head_y = maxf(head_y, p.y)
	# 脚中心 = 两只脚的中点：它才是「人站的位置」。
	# 用骨盆会偏 2–3 cm（骨盆在身体中心，脚不一定对称）
	var cx := (lf.x + rf.x) * 0.5
	var cz := (lf.z + rf.z) * 0.5
	# 世界偏航：骨架的局部 Z 轴映射到世界 Y，所以「绕局部 Z 转」就是「绕世界 Y 转」。
	# `basis.get_euler().y` 会读出 0（旋转被表达在局部坐标系里），必须取 `.z`
	var yaw := rad_to_deg(sk.global_transform.basis.get_euler().z)
	var yaw_body := _rest_body_yaw(sk)
	return {
		"cx": cx, "cz": cz,
		"foot_y": foot_y,
		"head_y": head_y,
		# 身高按「地面到头顶」：模型的脚底在 y=0（资产是站着导出的），
		# 头骨 + 余量才是观众看到的头顶
		"height": head_y + HEAD_MARGIN,
		"yaw": yaw,
		"yaw_body": yaw_body,
	}


## 用**绑定姿态**的左右肩连线定身体朝向（0 = 正对 +Z）。
##
## 为什么不用骨架 basis 的 euler.z：局部 Z 轴映射到世界 Y，
## 父节点的 Y 旋转对它没有影响；而且 euler.z 只是「rig 节点的倾斜角」，
## 对不同角色并不等于身体朝向（医生偏 13°，实测）。
## 肩线是观众真正看到的朝向，且绑定姿态不受动画影响。
func _rest_body_yaw(sk: Skeleton3D) -> float:
	var l := Vector3.ZERO
	var r := Vector3.ZERO
	var has_l := false
	var has_r := false
	for b in sk.get_bone_count():
		var n := sk.get_bone_name(b).to_lower()
		var p: Vector3 = sk.global_transform * sk.get_bone_global_rest(b).origin
		if n.contains("l clavicle"):
			l = p
			has_l = true
		elif n.contains("r clavicle"):
			r = p
			has_r = true
	if not (has_l and has_r):
		return 0.0
	# 角色的「左」在观众右侧：右向量 = L − R
	var right := l - r
	right.y = 0.0
	if right.length_squared() < 0.000001:
		return 0.0
	var fwd := right.normalized().cross(Vector3.UP)
	return rad_to_deg(atan2(fwd.x, fwd.z))


func _hide_all_but(scene: Node3D, keep: String) -> void:
	for row: Dictionary in TABLE + EXCLUDED:
		var rig: Node3D = scene.find_child(String(row["rig"]), true, false) as Node3D
		if rig != null:
			rig.visible = (String(row["rig"]) == keep)


func _meshes(n: Node) -> Array:
	var out: Array = []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		out.append_array(_meshes(c))
	return out


## 网格的骨架在**父链上**（网格节点是 Skeleton3D 的子节点），往下找永远找不到
func _skeleton_of(n: Node) -> Skeleton3D:
	var cur: Node = n
	while cur != null:
		if cur is Skeleton3D:
			return cur as Skeleton3D
		cur = cur.get_parent()
	return null


func _find_anim(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n as AnimationPlayer
	for c in n.get_children():
		var r := _find_anim(c)
		if r != null:
			return r
	return null
