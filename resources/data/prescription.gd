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
## 身份字段（姓名 / 年龄）在 M23 迁到 `RoundIdentity`：每轮独立掷一次，
## 静态资源承载不了随机；而处方回答的是「这一单发什么药」，与「这一轮是谁」是两条轴。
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


## 适配交代面板（M19）的契约：按药分组的一行一条。
##
## 返回 `{name, spec, code, source, points}`，其中 `points` 是 `Array[String]`。
## 与 `to_items()` 同样放在数据层：面板不认识 `Drug` / `MedicationCounsel`，
## 将来换成「从网络取处方 + 交代」，面板仍然不用改。
##
## 缺 counsel 的药**照样返回一行**（points 为空、source 为空），而不是跳过 ——
## 跳过会让面板的条数与处方药品数对不上，观众看到「三种药只列了两条」，
## 而真正的问题（数据缺文案）反而被藏起来。缺文案由 `counsels_complete()` 暴露。
func to_counsel_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for d in drugs:
		if d == null:
			continue
		var points: Array[String] = []
		var code := ""
		var source := ""
		if d.counsel != null:
			points.assign(d.counsel.points)
			code = d.counsel.code
			source = d.counsel.source
		out.append({
			"name": d.name,
			"spec": d.spec,
			"code": code,
			"source": source,
			"points": points,
		})
	return out


## 处方内每种药是否都带齐了有效交代。M13 的验收断言与 M19 的兜底都看这一条。
##
## 空处方返回 false 而不是 true：`for` 空转的「全体满足」是真空真，
## 会让「一条数据都没有」被误判成「交代齐全」—— 这是最不该放过的一种错。
func counsels_complete() -> bool:
	if drugs.is_empty():
		return false
	for d in drugs:
		if d == null or d.counsel == null or not d.counsel.is_valid():
			return false
	return true


func is_valid() -> bool:
	if patient_id.is_empty() or drugs.is_empty():
		return false
	for d in drugs:
		if d == null or not d.is_valid():
			return false
	return true


## 身份不再由处方提供（M23）。叫号面板改读 `Director.identity`，
## 每轮在进入 CALL 时掷出 —— 换处方不再等于换人。
