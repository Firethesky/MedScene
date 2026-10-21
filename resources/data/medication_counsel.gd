class_name MedicationCounsel
extends Resource
## 用药交代（M13 · T13.2）
##
## 为什么**不**把交代文本塞进 `Drug`：
##   M7 的设计原则是「数据里没有适应症/用法字段，界面就不可能漏」（docs/DATA.md §3），
##   `verify_m7` 有一条断言专门盯「Drug 资源里不存在 indication/dosage/contraindication」。
##   若给 Drug 加 `counsel_text: String`，那条断言立刻失效，清单面板与药品信息面板
##   重新获得「读到用法」的能力 —— 第一轮堵住的口子又开了。
##
## 正确做法是把用法**隔离在另一个资源里**，Drug 只持一个引用（`Drug.counsel`）：
##   - 引用不是文本，`verify_m7` 的红线仍然成立；
##   - 交代面板（M19）只认本资源，清单与药品信息面板不认，通道天然分开；
##   - 换文案只改 .tres，不改代码（M13 的验收重点）。
##
## 每条交代都必须能指到 `docs/CONTENT.md` 的编号，编号规则为 `<code>/P<序号>`。
## 需求 §10-3 写明「按说明书口径核对，不得编造」，所以出处不是可选装饰：
## 答辩现场最可能被问的就是「你这个说法有依据吗」。

## 出处编号前缀，形如 `C-OM-01`。与 docs/CONTENT.md 的表格首列一一对应。
## 刻意用字符串而不是自增整数：改顺序不会让编号漂移，diff 也更好读。
@export var code: String = ""

## 逐条交代。顺序即面板显示顺序，第一条应是最关键的那条。
## 每条控制在 40 字以内 —— 交代面板是居中卡片（DESIGN_V2 §M19），
## 超过 40 字会换行成三行，6 条文案就把卡片撑满。
@export var points: Array[String] = []

## 说明书出处，写成「《药品说明书》【栏目】」的形式。
## 不写具体厂家与版本年份：本项目没有拿到某一版纸质说明书，
## 写死版本号等于编造；通用名说明书的共同口径才是能站住的说法。
@export var source: String = ""


## 单条交代的追溯编号，供验收断言「每条都能在 CONTENT.md 里找到」
func point_id(index: int) -> String:
	return "%s/P%d" % [code, index + 1]


## 全部追溯编号，供 M19 与验收使用
func point_ids() -> Array[String]:
	var out: Array[String] = []
	for i in points.size():
		out.append(point_id(i))
	return out


## 适配 UI 契约。与 M7 的 `Drug.to_item()` 同一套做法：
## 面板不认识 Resource 类型，数据层负责转换。
func to_item() -> Dictionary:
	var copy: Array[String] = []
	copy.assign(points)
	return {"code": code, "source": source, "points": copy}


func is_valid() -> bool:
	if code.is_empty() or source.is_empty() or points.is_empty():
		return false
	for p in points:
		if p.strip_edges().is_empty():
			return false
	return true
