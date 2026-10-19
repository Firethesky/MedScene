class_name Prescription
extends Resource
## 处方定义（M7 · T7.2）
##
## 一条处方 = 一个患者编号 + 若干药品。没有剂量、频次、诊断 —— 本项目不做药学内容，
## 处方在这里只是「流程的道具清单」。
##
## 为什么药品用 `Array[Drug]` 而不是内联字段（drug1/drug2/drug3）：
##   需求允许 2–3 种，将来换成 2 种不需要改结构；M10 的「逐项打勾」也天然按数组遍历。

## 患者编号，显示在清单面板与显示器上
@export var patient_id: String = ""
## 处方包含的药品。顺序即清单顺序，也是取药顺序
@export var drugs: Array[Drug] = []


func drug_count() -> int:
	return drugs.size()


## 适配 UI 契约（{name, spec} 数组），返回类型化数组 ——
## ui/checklist_panel.gd 的形参是 Array[Dictionary]，传普通 Array 会在运行时被拒
func to_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for d in drugs:
		if d != null:
			out.append(d.to_item())
	return out


## 药柜格位编号集合，供 M10 校验「数据与格位一一对应」
func cabinet_slots() -> Array[int]:
	var out: Array[int] = []
	for d in drugs:
		if d != null:
			out.append(d.cabinet_slot)
	return out


func is_valid() -> bool:
	if patient_id.is_empty() or drugs.is_empty():
		return false
	for d in drugs:
		if d == null or not d.is_valid():
			return false
	return true
