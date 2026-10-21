extends Node3D
## 叫号面板屏显的 3D 承载（M17 · T17.4）
##
## 与 M6 的显示器同一套范式：QuadMesh + SubViewport + UNSHADED 材质。
## UNSHADED 不是审美选择，是**必须**：受光材质会被房间灯光压暗，
## 面板在台面的阴影里会读成一块灰板（M6 已经踩过这个坑，见 docs/UI.md）。
##
## 位置不写死在场景里，运行时贴到 `CallPanelFace` 的**正面**：
## 面板体是 -30° 倾斜的盒子，正面法线因此朝上前方 —— 正好对着坐姿视点。
## 写死坐标的话，改一次面板尺寸（build_scene 的 0.22×0.10×0.16）就要重算一次。

## 面片尺寸。面板正面是 0.22 × 0.10，这里留约 0.8 cm 边框。
##
## 为什么不按 DESIGN_V2 写的「面宽 0.22、距视点 0.5 m」来定字号：
## 实际视点到面板是 **1.03 m**（坐姿 1.20 m 高、面板在左前 0.80 m 处），
## 角尺寸只有 10.7° 而不是方案估的 25°。字号必须按实测距离重算，
## 否则在 1080p 下面板整块只有 190 px 宽，姓名读不出来。
const QUAD_SIZE := Vector2(0.205, 0.082)
## 面片与面板表面的间隙：太近会 z-fighting，太远会看出「悬浮」
const SURFACE_GAP := 0.0015

## 到位时闪一下的亮度倍数与时长。
## 用 albedo_color 做乘法而不是换贴图：材质是 UNSHADED + 视口纹理，
## albedo_color 就是整块画面的增益，闪一下不改变内容。
const FLASH_PEAK := 1.9
const FLASH_TIME := 0.55

@onready var _screen: MeshInstance3D = $Screen
@onready var _viewport: SubViewport = $Viewport

var _mat: StandardMaterial3D
var _flash_tween: Tween
var _flash_count := 0


func _ready() -> void:
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.albedo_texture = _viewport.get_texture()
	_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_screen.material_override = _mat

	_snap_to_panel()
	_viewport.identity_shown.connect(_flash)


## 贴到面板正面。
##
## 深度从 `CallPanelFace` 的 BoxMesh 里读，不写常量：
## 面板厚度是 build_scene 的尺度表决定的，这里跟着走就不会错位。
func _snap_to_panel() -> void:
	var parent: Node = get_parent()
	if parent == null:
		return
	var face: Node3D = parent.get_node_or_null("CallPanelFace") as Node3D
	if face == null:
		push_warning("[M17] 找不到 CallPanelFace，屏显使用场景内的默认位置")
		return
	var half_depth := 0.08
	var mi: MeshInstance3D = face.get_node_or_null("Mesh") as MeshInstance3D
	if mi != null and mi.mesh is BoxMesh:
		half_depth = (mi.mesh as BoxMesh).size.z * 0.5
	global_transform = face.global_transform.translated_local(
		Vector3(0.0, 0.0, half_depth + SURFACE_GAP))


## 患者到位时闪一次：把「请核对姓名」这件事用视觉暗示表达出来，
## 而不是真的加一个交互点（需求 §9-10 明确禁止）。
func _flash() -> void:
	_flash_count += 1
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	_mat.albedo_color = Color(FLASH_PEAK, FLASH_PEAK, FLASH_PEAK)
	_flash_tween = create_tween()
	_flash_tween.tween_property(_mat, "albedo_color", Color.WHITE, FLASH_TIME)


# ------------------------------------------------------------------ 对外查询

func has_texture() -> bool:
	return _mat != null and _mat.albedo_texture != null


func is_unshaded() -> bool:
	return _mat != null and _mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED


func flash_count() -> int:
	return _flash_count


## 高亮是否已回落（验收等它结束再断言，避免读到中间态）
func is_flash_settled() -> bool:
	return _mat != null and _mat.albedo_color.is_equal_approx(Color.WHITE)


func screen_viewport() -> SubViewport:
	return _viewport


func quad_size() -> Vector2:
	return QUAD_SIZE
