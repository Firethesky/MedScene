class_name Drug
extends Resource
## 药品定义（M7 · T7.1）
##
## 字段严格对应 DESIGN M7：名称 / 规格 / 模型引用 / 格位 ID。
## 刻意只有这四项 —— 需求 3.4 明确不显示适应症、用法用量、禁忌，
## 所以这些字段在数据层就**不存在**，而不是「有但不显示」。
## 数据里没有的东西，代码再怎么写错也漏不到界面上。
##
## 为什么用 Resource 而不是 JSON / 字典常量：
##   1. 检查器里可视化编辑，改药名不用碰代码（M7 的验收项就是这个）；
##   2. 类型安全，`drug.name` 拼错在编译期就报；
##   3. .tres 是文本，可以 diff、可以 code review。

## 药品通用名（只写名称，不带剂型后缀之外的修饰）
@export var name: String = ""
## 规格，形如「0.25g × 24 粒」。只写规格，不写用法
@export var spec: String = ""

## 药柜格位编号，1..3，对应 main.tscn 的 CabinetSlot_1..3 锚点。
## 用整数而不是 NodePath：数据不该知道场景结构，M10 用编号去查锚点即可。
##
## 默认值刻意取 0（未分配）而不是 1：ResourceSaver 会省略「等于默认值」的字段，
## 若默认是 1，槽位 1 的药品在 .tres 里根本看不到这一行 ——
## 改默认值或复制文件时会出现静默错位。0 同时让 is_valid() 能抓出漏填。
@export_range(0, 3, 1) var cabinet_slot: int = 0

## 药盒模型。M2 的资产精细化（T2.4–T2.8）尚未进行，当前为 null；
## M10 在模型为空时回退到程序化方块，因此这里允许留空而不是塞占位资源。
@export var model_scene: PackedScene


## 适配 UI 契约：ui/checklist_panel.gd 只认 {name, spec}。
## 放在数据层做转换，是为了让 UI 不依赖 Resource 类型 —— M10 若改用别的数据源，
## 面板仍然不用改。
func to_item() -> Dictionary:
	return {"name": name, "spec": spec}


## 供验收与调试使用：一眼看出这条数据是否完整
func is_valid() -> bool:
	return not name.is_empty() and not spec.is_empty() and cabinet_slot >= 1
