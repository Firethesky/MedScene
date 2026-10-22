extends Node3D
## 显示器 3D 承载（M6 · T6.5；M28 改为运行时贴合）
##
## 一块 QuadMesh + 一个 SubViewport，运行时把视口纹理贴到面片上。
## 材质用 UNSHADED：屏幕是自发光的显示设备，不该被房间灯光「压暗」——
## 用 PBR 材质会让它在暗处变成一块灰板，恰好毁掉它作为视觉焦点的作用。
##
## **M28 修的是「面片歪着 / 浮在外面」**（需求 §7.1 的缺陷修正）。
## 真实成因不是面片没对齐外壳，而是整块显示器偏航了 40° 没对着人：
## 从 40° 斜看一块屏幕，屏幕自然「歪着」；面片又比外壳薄、前移 6.5 mm，
## 斜看时先看到面片的侧边 —— 这就是「浮在外面」。
## 所以修法有两半：几何偏航在 `build_scene.gd`（+34°），
## 而面片的**位置改由运行时求**（本文件），与 M17 的 `CallPanelFace` 同一做法。
##
## 为什么不把位置写死在 build_scene 里：屏幕厚度是尺度表决定的，
## 写死一个 +0.0215 之后，改一次 `MonitorScreen` 的厚度就要重算一次，而且必然有算错的那天。
## 现在「间隙」是唯一的手工量（`SURFACE_GAP`），厚度从 BoxMesh 现读。

## 面片尺寸（米）。比 MonitorScreen（0.52×0.29）小一圈，
## 留出边框，看起来像屏幕嵌在显示器外壳里
const QUAD_SIZE := Vector2(0.50, 0.27)

## 面片与屏幕表面的间隙（米）。太近会 z-fighting，太远会看出「悬浮」。
## 需求 §7.1 的判据是「间隙 ≤ 2 mm」，这里取 1.5 mm。
const SURFACE_GAP := 0.0015

## 承载面片的节点名（build_scene 里的屏幕体块）
const SCREEN_NODE := "MonitorScreen"

@onready var _screen: MeshInstance3D = $Screen
@onready var _viewport: SubViewport = $Viewport

var _snapped := false


func _ready() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = _viewport.get_texture()
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_screen.material_override = mat

	_snap_to_screen()


## 贴到 MonitorScreen 的**正面**：继承它的旋转（−3° 俯角 + 34° 偏航），
## 沿它的局部 +Z 前移「半深 + 间隙」。
##
## 用 `global_transform` 而不是本地坐标：面片与屏幕体块是兄弟节点（同在 Equipment 下），
## 只有全局变换能一次继承「外壳的旋转」。本地坐标要自己算旋转，改了外壳角度就会错位。
func _snap_to_screen() -> void:
	var parent: Node = get_parent()
	if parent == null:
		return
	var scr: Node3D = parent.get_node_or_null(SCREEN_NODE) as Node3D
	if scr == null:
		push_warning("[M28] 找不到 %s，面片使用场景内的默认位置" % SCREEN_NODE)
		return
	var half_depth := 0.002
	var mi: MeshInstance3D = scr.get_node_or_null("Mesh") as MeshInstance3D
	if mi != null and mi.mesh is BoxMesh:
		half_depth = (mi.mesh as BoxMesh).size.z * 0.5
	global_transform = scr.global_transform.translated_local(
		Vector3(0.0, 0.0, half_depth + SURFACE_GAP))
	_snapped = true


# ------------------------------------------------------------------ 对外查询

## 供验收脚本读取当前视口纹理是否已挂上
func has_texture() -> bool:
	var m: Material = _screen.material_override
	if m is StandardMaterial3D:
		return (m as StandardMaterial3D).albedo_texture != null
	return false


func is_unshaded() -> bool:
	var m: Material = _screen.material_override
	if m is StandardMaterial3D:
		return (m as StandardMaterial3D).shading_mode \
			== BaseMaterial3D.SHADING_MODE_UNSHADED
	return false


## 是否已贴到外壳（找不到 MonitorScreen 时为 false）
func is_snapped() -> bool:
	return _snapped


## 面片的世界法线（验收量「法线与视线夹角 < 5°」）
func face_normal() -> Vector3:
	return global_transform.basis.z.normalized()


## 屏幕体块节点。验收用它量「面片与外壳平行」「间隙 ≤ 2 mm」
func screen_node() -> Node3D:
	var parent: Node = get_parent()
	if parent == null:
		return null
	return parent.get_node_or_null(SCREEN_NODE) as Node3D


## 面片到屏幕表面的间隙（米）。沿外壳局部 +Z 量，不是直线距离 ——
## 平行时两者相同，不平行时这个数才有诊断价值
func gap_to_screen() -> float:
	var scr: Node3D = screen_node()
	if scr == null:
		return INF
	var mi: MeshInstance3D = scr.get_node_or_null("Mesh") as MeshInstance3D
	var half := 0.002
	if mi != null and mi.mesh is BoxMesh:
		half = (mi.mesh as BoxMesh).size.z * 0.5
	var local := scr.global_transform.affine_inverse() * global_position
	return local.z - half


func screen_viewport() -> SubViewport:
	return _viewport


func quad_size() -> Vector2:
	return QUAD_SIZE
