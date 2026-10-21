class_name ReviewRuleSet
extends Resource
## 复盘规则表（M13 · T13.3）
##
## 为什么需要这一层容器：DESIGN_V2 §M13 的输出写的是「`ReviewRule` Resource +
## `review_rules.tres`」，但一个 `.tres` 只能是一个 Resource 实例，
## 装不下 3 条规则。补一个 `rules: Array[ReviewRule]` 的容器，
## 让「一张规则表 = 一个文件」成立 —— 换规则表 = 换一个路径，不改代码。
##
## 求值也放在这里，而不是 `Director`：`evaluate()` 是纯函数（事实字典进、违规规则出），
## 不碰节点、不碰信号，可以在 headless 里被直接断言。
## `Director` 只负责「把 RoundRecord 摊成字典、调用它、广播结果」。
## DESIGN_V2 §3.1 说「规则数据驱动 + 代码只做求值」，这一层就是那个「只做求值」的地方。

## 规则列表。顺序即复盘页显示顺序：先漏项，后灰色。
@export var rules: Array[ReviewRule] = []


## 可评估规则（计入失误）
func assessable() -> Array[ReviewRule]:
	var out: Array[ReviewRule] = []
	for r in rules:
		if r != null and r.is_assessable():
			out.append(r)
	return out


## 未覆盖项（灰色、不计入失误）
func not_covered() -> Array[ReviewRule]:
	var out: Array[ReviewRule] = []
	for r in rules:
		if r != null and r.is_not_covered():
			out.append(r)
	return out


func find_rule(id: String) -> ReviewRule:
	for r in rules:
		if r != null and r.id == id:
			return r
	return null


func ids() -> Array[String]:
	var out: Array[String] = []
	for r in rules:
		if r != null:
			out.append(r.id)
	return out


## 求值：返回**未满足**的可评估规则。
##
## `facts` 是 `RoundRecord` 摊成的字典，如 `{"counseled": true, "picked": 3, ...}`。
## 只遍历 ASSESSABLE —— NOT_COVERED 没有 fact_key，`facts.get("")` 恒为 null，
## 即便有人误加了键也不会被误判成「漏做」。
##
## 缺键按 `false` 处理（宁可显示漏项，也不要把「没记录」当成「做对了」）。
func evaluate(facts: Dictionary) -> Array[ReviewRule]:
	var out: Array[ReviewRule] = []
	for r in rules:
		if r == null or not r.is_assessable():
			continue
		if not bool(facts.get(r.fact_key, false)):
			out.append(r)
	return out


func is_valid() -> bool:
	if rules.is_empty():
		return false
	var seen: Dictionary = {}
	for r in rules:
		if r == null or not r.is_valid():
			return false
		if seen.has(r.id):
			return false
		seen[r.id] = true
	return true
