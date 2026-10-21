class_name ScreenProbe
extends RefCounted
## 屏幕空间判定（M16 从 `patient_stage.gd` 抽出）。
##
## 为什么必须共用一份：M9 的「患者边缘引导」和 M16 的「步骤指引」问的是
## 同一个问题 ——「这个世界坐标此刻在不在画面里」。两处各写一份，
## 一处改了余量、另一处没改，屏幕上就会出现两个箭头互相矛盾：
## 一个说「患者在左边」、另一个说「已经在画面里」。
##
## 判定方式用**投影**而不是角度阈值：玩家可能低头看台面、也可能抬头看灯，
## 横向角度算不出「目标此刻到底在不在画面里」。这个坑在 M9 已经踩过一次
## （`patient_stage.gd` 原注释）。
##
## 全部是 static：headless 下不需要实例化，验收脚本可以直接调。

## 视口短边小于这个值就认为「还没初始化」（窗口最小化 / 首帧前），
## 此时一律判定为「在画面内」—— 宁可不出箭头，也不要指一个错方向。
const MIN_VIEWPORT := 8.0


## 世界坐标是否落在画面内。
##
## margin_ratio 按视口**短边**内缩：用比例而不是固定像素，
## 100×100 的 headless 视口与 1080p 窗口才会得出同一个结论。
static func is_on_screen(vp: Viewport, cam: Camera3D, world: Vector3,
		margin_ratio: float = 0.06) -> bool:
	if vp == null or cam == null:
		return true
	var rect: Rect2 = vp.get_visible_rect()
	if rect.size.x < MIN_VIEWPORT or rect.size.y < MIN_VIEWPORT:
		return true
	if cam.is_position_behind(world):
		return false
	var margin: float = minf(rect.size.x, rect.size.y) * margin_ratio
	return rect.grow(-margin).has_point(cam.unproject_position(world))


## 目标在视线的左侧（-1）还是右侧（+1）。
##
## 用叉积而不是 `signed_angle_to`：后者「正方向是顺时针还是逆时针」
## 在不同版本文档里表述绕，叉积的符号是确定的 —— fwd × to 的 y 分量为负即目标在右。
##
## 目标在正后方时（to 与 fwd 反向），叉积接近零向量，返回 +1（右侧）作为默认，
## 与「向左转一圈也能到」的体感一致。
static func side_of(cam: Camera3D, world: Vector3) -> int:
	if cam == null:
		return 1
	var fwd: Vector3 = -cam.global_transform.basis.z
	fwd.y = 0.0
	var to: Vector3 = world - cam.global_position
	to.y = 0.0
	if fwd.length_squared() < 0.000001 or to.length_squared() < 0.000001:
		return 1
	var c: Vector3 = fwd.cross(to)
	return 1 if c.y < 0.0 else -1
