extends Node3D
## 第一人称相机（M4 / M15）
##
## 位置固定，不提供任何位移接口 —— 需求 6.3 明确不做第一人称行走。
## 只允许旋转：
##   偏航 **无限制**（M15 起 360° 连续旋转，需求 §6）
##   俯仰 ±60°（抬头看天花板、低头看地板都没有信息量，反而容易失去方向感）
##
## 节点结构 Yaw → Pitch → Camera3D 分两层：
## 单节点用欧拉角时，俯仰与偏航会在同一组旋转里耦合，转到接近 ±90° 时出现滚转。
## 分层之后偏航只影响 Y，俯仰只影响 X，数学上不可能产生滚转。
##
## 手感设计：
##   鼠标增量先累加到 target，实际角度用指数平滑追过去。
##   好处是既不会抖（原始增量直接赋值会有帧间抖动），也不会回弹（平滑无过冲）。
##   松开右键后目标不再变化，角度平滑停在原地，不产生任何跳变。
##
## M15 取消 ±180° 限位时的唯一陷阱：**不要**对平滑后的 `_yaw` 做 `wrapf`。
## 目标连续而实际值在 ±π 处跳变，指数平滑会拉出一条穿过整个圆周的插值线，
## 表现为「转到 180° 突然甩头」。所以内部角度一律不取模，
## 只在 `get_view_state()` 输出给界面时才 wrap。

## 偏航**没有限位**（M15）。保留这个常量只为了让验收脚本读到一个明确的数值，
## 不要再用它裁剪 —— 需求 §6 要求 360° 连续旋转、任意方向可达。
## 删掉变量而不是留着不用：留一个「看起来还能限位」的旋钮，
## 下一个人会以为调它有用。
const YAW_FREE := true

## 俯仰限位（度）
@export var pitch_min_deg: float = -60.0
@export var pitch_max_deg: float = 60.0

@onready var _yaw_node: Node3D = $Yaw
@onready var _pitch_node: Node3D = $Yaw/Pitch
@onready var _camera: Camera3D = $Yaw/Pitch/Camera3D

## 弧度/像素
var _sensitivity: float = 0.0022
## 越大越跟手，越小越顺滑
var _damping: float = 12.0

var _target_yaw: float = 0.0
var _target_pitch: float = 0.0
var _yaw: float = 0.0
var _pitch: float = 0.0


func _ready() -> void:
	# 灵敏度与阻尼从工程设置读，M4 的 T4.3 调参不必改代码
	_sensitivity = float(ProjectSettings.get_setting("medscene/input/look_sensitivity", 0.0022))
	_damping = float(ProjectSettings.get_setting("medscene/input/look_damping", 12.0))
	_camera.current = true
	reset_view()


func _input(event: InputEvent) -> void:
	if not InputRouter.is_looking():
		return
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		apply_look_delta(mm.relative)


func _process(delta: float) -> void:
	# 指数平滑：k = 1 - e^(-damping·dt)，与帧率无关
	var k := 1.0 - exp(-_damping * delta)
	_yaw = lerpf(_yaw, _target_yaw, k)
	_pitch = lerpf(_pitch, _target_pitch, k)
	_yaw_node.rotation.y = _yaw
	_pitch_node.rotation.x = _pitch


## 施加一次视角增量（像素）。公开出来是为了让 verify_m4.gd 能确定性地测限位，
## 不依赖真实鼠标事件。
##
## M15：偏航不再裁剪。`Node3D.rotation.y` 接受任意角度，不需要 wrapf ——
## 一旦在这里取模，转满一圈就会从 +180 跳回 -180，平滑层会拉出一条反向的插值线。
func apply_look_delta(rel: Vector2) -> void:
	var pitch_lo := deg_to_rad(pitch_min_deg)
	var pitch_hi := deg_to_rad(pitch_max_deg)
	# 鼠标右移 → 视角右转（yaw 减小）；鼠标上移（rel.y 为负）→ 抬头（pitch 增大）
	_target_yaw -= rel.x * _sensitivity
	_target_pitch = clampf(_target_pitch - rel.y * _sensitivity, pitch_lo, pitch_hi)


## 直接设定视角（度）。仅供验收场景与自动化测试使用，不参与运行时输入路径。
## 俯仰仍然走限位裁剪；偏航不裁剪（M15）。
func set_view_deg(yaw_deg: float, pitch_deg: float) -> void:
	_target_yaw = deg_to_rad(yaw_deg)
	_target_pitch = clampf(deg_to_rad(pitch_deg), deg_to_rad(pitch_min_deg),
		deg_to_rad(pitch_max_deg))
	_yaw = _target_yaw
	_pitch = _target_pitch
	_yaw_node.rotation.y = _yaw
	_pitch_node.rotation.x = _pitch


## 回到正前方。M8 的循环复位会用到；不自动触发，因为演示中途突然转正会很突兀。
func reset_view() -> void:
	_target_yaw = 0.0
	_target_pitch = 0.0
	_yaw = 0.0
	_pitch = 0.0
	_yaw_node.rotation.y = 0.0
	_pitch_node.rotation.x = 0.0


## 供 M5 的 Interactor 取射线起点
func get_camera() -> Camera3D:
	return _camera


## 当前视角状态，度制。verify_m4/m15 与调试 HUD 用。
##
## 两套偏航值并存，是为了让「连续旋转」这件事既可断言又可显示：
##   `yaw_raw_deg`  —— 不取模的真实角度，连续旋转时单调增长（转两圈就是 720）
##   `yaw_deg`      —— 取模到 (-180, 180]，给调试 HUD 与任何「朝哪边看」的显示用
## 只留一套会出事：只留 raw，HUD 会显示 12605°；只留 wrapped，
## 「转满一圈」与「原地不动」在数值上无法区分，验收断言写不出来。
func get_view_state() -> Dictionary:
	return {
		"yaw_deg": wrapf(rad_to_deg(_yaw), -180.0, 180.0),
		"yaw_raw_deg": rad_to_deg(_yaw),
		"pitch_deg": rad_to_deg(_pitch),
		"target_yaw_deg": wrapf(rad_to_deg(_target_yaw), -180.0, 180.0),
		"target_yaw_raw_deg": rad_to_deg(_target_yaw),
		"target_pitch_deg": rad_to_deg(_target_pitch),
	}
