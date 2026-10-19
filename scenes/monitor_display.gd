extends Node3D
## 显示器 3D 承载（M6 · T6.5）
##
## 一块 QuadMesh + 一个 SubViewport，运行时把视口纹理贴到面片上。
## 材质用 UNSHADED：屏幕是自发光的显示设备，不该被房间灯光「压暗」——
## 用 PBR 材质会让它在暗处变成一块灰板，恰好毁掉它作为视觉焦点的作用。

## 面片尺寸（米）。比灰盒的 MonitorScreen（0.52×0.29）小一圈，
## 留出边框，看起来像屏幕嵌在显示器外壳里
const QUAD_SIZE := Vector2(0.50, 0.27)

@onready var _screen: MeshInstance3D = $Screen
@onready var _viewport: SubViewport = $Viewport


func _ready() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = _viewport.get_texture()
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_screen.material_override = mat


## 供验收脚本读取当前视口纹理是否已挂上
func has_texture() -> bool:
	var m: Material = _screen.material_override
	if m is StandardMaterial3D:
		return (m as StandardMaterial3D).albedo_texture != null
	return false
