class_name PulseRing
extends Node3D
## 一次性扩散光环（M11 · T11.3）
##
## 需求 6.4 明确不做音效，所以「操作成功」这件事只能靠画面确认。
## 三处最关键的时刻各补一次扩散环：取药离柜、药品落位、交付出手。
##
## 为什么用环而不是粒子：
##   粒子要配材质、要控生命周期、还要担心 60 fps 下的发射量；一个 TorusMesh
##   加两条补间（缩放 + 透明度）就能表达「从这里、到这么大」，成本约 0.02 ms。
##   演示场景里，能一眼看清的反馈比「高级」的反馈有用。
##
## 为什么用 UNSHADED + 自发光：
##   环是纯视觉信号，不该被场景光照影响 —— 台面偏暗时它必须一样亮，
##   否则「同样的操作，有的地方亮有的地方不亮」。
##
## 生命周期由自己负责：补间结束即 queue_free，调用方不需要记住它。

## 默认青色与 HUD 的高亮同源（0.10, 0.60, 0.70 的提亮版）
const DEFAULT_COLOR := Color(0.32, 0.86, 0.96)

## 实例序号：环必须唯一命名。
## 同一个节点下连续生成两个同名子节点时，Godot 会把第二个改成 "@PulseRing@2"，
## 之后任何按名字前缀查节点的代码（含验收）都会漏掉它 —— 第一版就是这么漏的。
static var _seq := 0

var _mat: StandardMaterial3D


## 在 parent 下、世界坐标 pos 处生成一个扩散环。
## 返回实例本身，方便验收脚本等它消失或读缩放。
##
## normal 为零向量时环躺在水平面上（台面上的扩散，俯视可见）；
## 给定法线时环面垂直于该方向 —— 取药发生在**立着的药柜**前，
## 水平环从平视角度看只是一条线，必须让它正对玩家才读得成「一圈」。
static func spawn(parent: Node3D, pos: Vector3, color: Color = DEFAULT_COLOR,
		start_scale: float = 0.10, end_scale: float = 0.34, duration: float = 0.50,
		normal: Vector3 = Vector3.ZERO) -> PulseRing:
	if parent == null or not is_instance_valid(parent):
		return null

	var ring := PulseRing.new()
	_seq += 1
	ring.name = "PulseRing_%d" % _seq

	var mi := MeshInstance3D.new()
	mi.name = "Ring"
	var mesh := TorusMesh.new()
	# 单位半径的细环：外径 1.0、内径 0.88 → 管径 0.06，缩放后仍是一条细线
	mesh.inner_radius = 0.88
	mesh.outer_radius = 1.0
	mesh.rings = 24
	mesh.ring_segments = 6
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_color = Color(color.r, color.g, color.b, 0.95)
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = 2.0
	mi.material_override = m
	ring._mat = m

	ring.add_child(mi)
	parent.add_child(ring)
	ring.global_position = pos
	if normal.length_squared() > 0.000001:
		# TorusMesh 的轴是局部 Y：把 Y 对准法线，环面自然垂直于法线
		var up: Vector3 = normal.normalized()
		var ref: Vector3 = Vector3.UP if absf(up.dot(Vector3.UP)) < 0.95 else Vector3.FORWARD
		var right: Vector3 = ref.cross(up).normalized()
		var fwd: Vector3 = up.cross(right).normalized()
		ring.basis = Basis(right, up, fwd)
	ring.scale = Vector3.ONE * start_scale

	var tw := ring.create_tween()
	tw.set_parallel(true)
	tw.tween_property(ring, "scale", Vector3.ONE * end_scale, duration) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(m, "albedo_color:a", 0.0, duration).set_ease(Tween.EASE_IN)
	tw.finished.connect(ring.queue_free)
	return ring


## 当前不透明度，供验收断言「环确实在淡出」
func alpha() -> float:
	return _mat.albedo_color.a if _mat != null else 0.0
