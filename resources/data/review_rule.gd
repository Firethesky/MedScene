class_name ReviewRule
extends Resource
## 复盘规则（M13 · T13.3）
##
## 一条规则 = 一个复盘条目。需求 §5.3 把条目分成两类，这里用 `kind` 表达，
## 而不是用两个不同的资源类 —— 复盘页（M19）需要按顺序混合渲染，
## 两个类会逼出一个「先合并再排序」的多余步骤。
##
##   ASSESSABLE   真实漏做的项。计入失误，正常强调（红 ✗ + 加粗）。
##   NOT_COVERED  本演示未覆盖的能力。灰色显示「本演示未涉及」，**不计入**。
##
## 「不计入失误」不是靠 UI 记得住，而是靠 `fact_key` 为空 ——
## 没有绑定事实的规则，`ReviewRuleSet.evaluate()` 永远不会返回它。
## 这样「灰色条目不进失误计数」是一条结构性保证，不是一句注释。

enum Kind {
	ASSESSABLE = 0,   ## 可评估：有对应事实，漏了就是漏了
	NOT_COVERED = 1,  ## 本演示未涉及：只说明真实药房还有这一步
}

## 规则 id，英文短名。`Director` 的 `RoundRecord` 与验收脚本按 id 断言，
## 不要用中文标题当主键 —— 标题会被改，id 不该跟着改。
@export var id: String = ""

## 条目类型。默认 ASSESSABLE：新加的规则若忘了设类型，
## 会以「计入失误」的强样式出现，而不是悄悄变成灰色免责条目 ——
## 后者是更糟的错误方向。
@export var kind: Kind = Kind.ASSESSABLE

## 条目文案。漏项写「未告知用药方法」，不写「你漏掉了」——
## 需求 §5.1 要求不判错、不惩罚，措辞是这条要求的落点（见 docs/CONTENT.md §4）。
@export var title: String = ""

## 正确做法。可评估项写成三药要点汇总（DESIGN_V2 §M19 的取舍），
## 让复盘页成为整场演示的信息落点，而不是一句「应该告知患者用药方法」。
@export_multiline var correct_action: String = ""

## 绑定的事实键，对应 `Director.RoundRecord` 的字段名，如 `counseled`。
## ASSESSABLE 必填；NOT_COVERED 必须为空 —— 空键意味着「永远不参与求值」，
## 这正是「灰色条目不进失误计数」的实现方式。
@export var fact_key: String = ""


func is_assessable() -> bool:
	return kind == Kind.ASSESSABLE


func is_not_covered() -> bool:
	return kind == Kind.NOT_COVERED


func is_valid() -> bool:
	if id.is_empty() or title.is_empty() or correct_action.is_empty():
		return false
	if is_assessable() and fact_key.is_empty():
		return false
	if is_not_covered() and not fact_key.is_empty():
		return false
	return true
