class_name ReviewRuleSet
extends Resource
## 复盘规则表（M13 建立 · M32 改为六项三色）
##
## 为什么需要这一层容器：一个 `.tres` 只能是一个 Resource 实例，装不下 6 条规则。
## 补一个 `rules: Array[ReviewRule]` 的容器，让「一张规则表 = 一个文件」成立 ——
## 换规则表 = 换一个路径，不改代码。
##
## 求值也放在这里而不是 `Director`：`rows()` 是纯函数（记录进、结果出），
## 不碰节点、不碰信号，可以在 headless 里被直接断言。
##
## **拦截分支只列第 1、2 项**（DESIGN_V3 §5.1-A1）。理由不是「省版面」：
## 拦截发生在第 5 步，玩家根本没到取药、告知、交付 —— 那四项**本轮从未发生**。
## 标红是冤枉，标绿是撒谎，标灰又违反「取消灰色条目」。
## 所以这里列的是「本轮**已发生**的检查项」，其余四项不出现。
## 这与「灰条目」语义不同：灰条目是「本演示未提供的能力」，这里是「本轮没走到的事」。

## 规则列表。顺序即复盘页显示顺序（需求 §5.1 的表格顺序）
@export var rules: Array[ReviewRule] = []

## 拦截分支下仍然成立的检查项（只有身份相关的两项）
const INTERCEPT_IDS: Array[String] = ["identity_match", "id_checked"]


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


## 本轮该显示哪些行。返回 `[{id, title, correct, verdict, color, mark}]`。
##
## 拦截轮只返回 `INTERCEPT_IDS` 里那两项；正常轮返回全部 6 项 ——
## **全部**，包括全绿的情况（需求 §5.2「逐条列全」，没有「全部合规」横幅）。
func rows(record: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var intercepted := record != null and bool(record.get("intercepted"))
	for r in rules:
		if r == null:
			continue
		if intercepted and not INTERCEPT_IDS.has(r.id):
			continue
		var v := int(r.evaluate(record))
		out.append({
			"id": r.id,
			"title": r.title,
			"correct": r.correct_action,
			"verdict": v,
			"color": ReviewRule.color_of(v),
			"mark": ReviewRule.mark_of(v),
		})
	return out


## 某一项的判定（验收按 id 取，不看顺序）
func verdict_of(record: Variant, id: String) -> int:
	var r := find_rule(id)
	return int(r.evaluate(record)) if r != null else -1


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
