class_name ReviewRule
extends Resource
## 复盘规则（M13 建立 · M32 改为三色求值）
##
## **V2 的 `kind` 与 `fact_key` 被删掉了**。它们在第二轮解决的是「灰色条目不计入失误」，
## 而 V3 取消了灰色条目（需求 §5.2）：6 个检查项全部是真实可做的动作，
## 每一项要么红、要么黄、要么绿。`fact_key` 那层间接也就失去了意义 ——
## 留着会让「加一条规则」变成「加一个事实字段 + 一条规则」，而不是「加一条规则」。
##
## 现在的形态：**规则资源只装文案，判定在 `evaluate()` 里按 id 分派**。
## 为什么不把求值函数塞进资源：`.tres` 存不了 `Callable`，硬塞只能存方法名再反射调用，
## 调试时看不到「这一条到底怎么判的」。一个 `match` 把所有判定摊在同一个函数里，
## 六条规则的差异一眼可比 —— 这是这个模块最需要被读懂的部分。

enum Verdict {
	GREEN = 0,   ## 正确完成
	YELLOW = 1,  ## 过程遗漏（不一定是错误）
	RED = 2,     ## 实质错误
}

## 规则 id。验收与 `RoundRecord` 的字段名都按它对齐，**不要用中文标题当主键**
@export var id: String = ""

## 条目文案。漏项写「未告知用药方法」，不写「你漏掉了」——
## 需求 §5.1 要求不判错、不惩罚，措辞是这条要求的落点（docs/CONTENT.md §4）
@export var title: String = ""

## 正确做法。非绿条目会展开这一段；绿条目只显示标题（版面留给要做的事）
@export_multiline var correct_action: String = ""


## 求值。`record` 是 `RoundRecord`。
##
## 参数从设计稿的 `(record, identity)` 收成一个：身份相符与否已经由
## M23 写进 `record.name_match`，再传一个 `identity` 等于给同一件事留两个真相。
func evaluate(record: Variant) -> Verdict:
	if record == null:
		return Verdict.GREEN
	match id:
		# 1 患者身份是否相符：不符且没拦截 = 红；相符或已拦截 = 绿
		"identity_match":
			if not bool(record.get("name_match")) and not bool(record.get("intercepted")):
				return Verdict.RED
			return Verdict.GREEN
		# 2 是否核对了患者姓名：举起过清单 = 绿
		"id_checked":
			return Verdict.GREEN if bool(record.get("paper_lifted")) else Verdict.YELLOW
		# 3 是否核对了药品名：三味真药都对准过 = 绿
		"drug_name_checked":
			var checked: Array = record.get("drug_name_checked")
			return Verdict.GREEN if checked.size() >= 3 else Verdict.YELLOW
		# 4 取药是否正确：交付时手上还有形似药 = 红
		"wrong_drug":
			return Verdict.RED if int(record.get("picked_wrong")) > 0 else Verdict.GREEN
		# 5 药品是否齐全：少于三味 = 红
		"missing_drug":
			var correct: Array = record.get("picked_correct")
			return Verdict.RED if correct.size() < 3 else Verdict.GREEN
		# 6 是否告知用法：点过喇叭 = 绿
		"counsel":
			return Verdict.GREEN if bool(record.get("counseled")) else Verdict.YELLOW
		_:
			# 未知 id 一律绿：新增规则忘了写判定时，宁可「不冤枉玩家」，
			# 也不要让整页因为一条没实现的规则变红。真正该拦的是 `is_valid()`
			return Verdict.GREEN


## 颜色（供面板与验收共用一份口径）
static func color_of(v: int) -> Color:
	match v:
		Verdict.RED:
			return Color(0.86, 0.36, 0.34)
		Verdict.YELLOW:
			return Color(0.88, 0.73, 0.32)
		_:
			return Color(0.46, 0.80, 0.58)


## 标记文字（需求 §5.2「每条前置红/黄/绿标记」）
static func mark_of(v: int) -> String:
	match v:
		Verdict.RED:
			return "✗"
		Verdict.YELLOW:
			return "!"
		_:
			return "✓"


func is_valid() -> bool:
	return not id.is_empty() and not title.is_empty() and not correct_action.is_empty()
