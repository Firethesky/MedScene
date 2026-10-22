class_name PatientModel
extends Resource
## 一个患者角色的接入参数（M30）
##
## 为什么这些数字不进代码：8 个角色是「并排站」的原始资产布局，
## 骨骼根横跨 −2.24 … +2.07 m，朝向从 −87.8° 到 +77.2°。
## 直接实例化会站到窗口外、有人背对玩家。偏移与朝向必须逐角色量，
## 量出来的值写死在 `match` 里，改一次资产就要重算一次，而且必然有算错的那一天
## （与 M18 的标识表同一条理由）。
##
## 生成方式：`godot --headless --path . --script res://dev/tools/measure_patient.gd -- --write`
## 读骨骼位置算出，见该脚本的 `_metrics()`。

## 角色名（与 gltf 里的节点名一致，去掉末尾下划线）
@export var id: String = ""

## rig 节点名（gltf 里 8 个 `rig_CharRoot*` 之一）
@export var node_path: String = ""

## 水平补偿（米）：把「脚中心」平移到模型原点。**是补偿量，不是原始坐标**
@export var offset_x: float = 0.0
@export var offset_z: float = 0.0

## 朝向补偿（度）：抵消角色在资产里的初始朝向，使 0° = 正对 +Z（窗口方向）
@export var yaw_offset: float = 0.0

## 身高（米，脚底到头顶）。胶囊体与「头部屏幕位置」都按它算
@export var height: float = 1.70


## 一条记录是否可用。缺 node_path 的记录会在 `_spawn()` 里被跳过，
## 而不是让演员实例化出一个空壳
func is_valid() -> bool:
	return not id.is_empty() and not node_path.is_empty() and height > 1.0
