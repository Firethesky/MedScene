class_name Drug
extends Resource
## 药品定义（M7 · T7.1）
##
## 字段严格对应 DESIGN M7：名称 / 规格 / 模型引用 / 格位 ID。
## 刻意只有这四项（M13 另加一个**引用**，见 `counsel`）—— 需求 3.4 明确不显示
## 适应症、用法用量、禁忌，所以这些字段在数据层就**不存在**，而不是「有但不显示」。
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

## 用药交代（M13）。**只有引用，没有文本** —— 这是 M7 红线能保住的前提。
##
## 交代文案本身在 `MedicationCounsel` 里（`resources/data/counsel/*.tres`），
## 面板只认那个资源，清单与药品信息面板不认它，两条通道天然分开。
## 若以后有人想在清单里「顺手显示用法」，改的是面板而不是这里 ——
## 数据层不提供文本，误用就无从发生。
##
## 允许为 null：M7 的三份数据在 M13 之前就存在，且将来可能出现
## 「无交代文案的占位药」。缺文案由 `Prescription.counsels_complete()` 统一暴露，
## 不在 `is_valid()` 里拦 —— 否则老数据一加载就被判非法，报错点离现场太远。
@export var counsel: MedicationCounsel

## 形似药（M18）。同通用名、不同剂型或规格，摆在目标药旁边的那个「本来可以拿错」的东西。
##
## 为什么放在 `Drug` 里而不是另建资源：它是**一对一的展示属性**，
## 没有独立生命周期、不需要出处追溯、也不参与任何流程判断。
## 另建一个 Resource 类 + 生成器 + 验收，换来的是同一份数据要维护两处引用。
##
## 与 `counsel` 的区别要看清：counsel 单独成资源是因为**界面不许读到用法**
## （M7 红线的直接后果）；形似药的名字与规格本来就是要给人看的，
## 不存在「被误读」的口子，所以可以挂在 Drug 上。
@export var decoy_name: String = ""
@export var decoy_spec: String = ""

## 第二个形似药（M29 内容扩充：每味药摆三盒，柜面不再空旷）。
##
## 每味药配两个形似药，**一个同名不同规格、一个不同剂型**：
## 只防住「名字」或只防住「剂型」都不够 —— 观众必须同时看两项才能挑对，
## 这才是「药名 + 规格双核对」这句口号的实物依据。
@export var decoy2_name: String = ""
@export var decoy2_spec: String = ""


## 是否配置了形似药。空则不摆 —— 允许留空，免得给「还没想好」的药品
## 逼出一个占位名字，那种占位名字最后一定会被当成真的。
func has_decoy() -> bool:
	return not decoy_name.is_empty() and not decoy_spec.is_empty()


func has_decoy2() -> bool:
	return not decoy2_name.is_empty() and not decoy2_spec.is_empty()


## 形似药的展示契约（与 `to_item()` 同形，供 M18 的摆放与验收使用）
func decoy_item() -> Dictionary:
	return {"name": decoy_name, "spec": decoy_spec}


func decoy2_item() -> Dictionary:
	return {"name": decoy2_name, "spec": decoy2_spec}


## 全部形似药（0–2 个）。摆放方只认这个接口，
## 不关心是「一个」还是「两个」—— 以后再加第三个不用改 Station。
func decoy_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if has_decoy():
		out.append(decoy_item())
	if has_decoy2():
		out.append(decoy2_item())
	return out


## 适配 UI 契约：ui/checklist_panel.gd 只认 {name, spec}。
## 放在数据层做转换，是为了让 UI 不依赖 Resource 类型 —— M10 若改用别的数据源，
## 面板仍然不用改。
func to_item() -> Dictionary:
	return {"name": name, "spec": spec}


## 供验收与调试使用：一眼看出这条数据是否完整
func is_valid() -> bool:
	return not name.is_empty() and not spec.is_empty() and cabinet_slot >= 1
