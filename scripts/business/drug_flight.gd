class_name DrugFlight
extends RefCounted
## 药品飞行路径（M10 · T10.3）
##
## 走弧线而不是直线：直线看起来像「瞬移」，弧线才有「被递过去」的错觉。
## 这是零成本提升观感的地方（DESIGN M10）。
##
## 用 Curve3D 而不是手写二次贝塞尔：将来若要加第四个控制点（比如绕开显示器），
## 只需多一个 add_point，采样代码一行不用改。sample_baked 会按弧长参数化，
## 曲线被拉长时速度也不会变快 —— 手写贝塞尔没有这个性质。

## 三点弧：起点、抬高中点、终点。apex 是拱高（米），不是中点高度。
static func make_arc(from: Vector3, to: Vector3, apex: float) -> Curve3D:
	var curve := Curve3D.new()
	curve.add_point(from)
	curve.add_point((from + to) * 0.5 + Vector3.UP * apex)
	curve.add_point(to)
	return curve


## 让 node 沿弧线飞到 to。
##
## 返回 Tween，调用方可以在需要时 kill（复位）。
## Tween 由 node.create_tween() 创建，节点被释放时自动失效 ——
## 这一点很重要：交付时药盒会飞到窗口再 queue_free，若 Tween 绑在别的节点上，
## 下一帧它就会去写一个已释放对象的位置。
static func fly(node: Node3D, to: Vector3, apex: float, duration: float) -> Tween:
	var from: Vector3 = node.global_position
	var curve := make_arc(from, to, apex)
	var length: float = maxf(curve.get_baked_length(), 0.001)
	node.global_position = from

	var tw := node.create_tween()
	tw.tween_method(func(t: float) -> void:
		if is_instance_valid(node):
			node.global_position = curve.sample_baked(t * length),
		0.0, 1.0, maxf(duration, 0.001)).set_trans(Tween.TRANS_SINE)
	return tw
