class_name ReviewPanel
extends Control
## 本轮复盘页（M19 · T19.2）
##
## 时机：回到待机之后（M14 定的），患者已离场、药盒已回柜、屏幕已复位。
## 数据：`EventBus.review_requested(record)` 送来**已定格**的 `RoundRecord`，
## 规则表读 `Director.review_rules`（M13 的 `ReviewRuleSet`）。
##
## 本面板**不做任何判定**：漏项来自 `ruleset.evaluate(record.to_facts())`，
## 灰色来自 `ruleset.not_covered()`。判定与展示分开，加一条规则不用碰这个文件。
##
## 三类内容，两类样式：
##   漏项  —— 红 ✗ + 标题 + 「正确做法」多行汇总（视觉强调）
##   合规  —— 一行「本轮全部合规」（Ok 色）
##   灰色  —— 「本演示未涉及」，暗色小字，**始终显示**（需求 §5.3）
##
## 「不判错」与「强调漏项」的张力用措辞化解（docs/CONTENT.md §4）：
## 标题是「本轮复盘」不是「操作评价」，条目写「未告知用药方法」不是「你漏掉了」，
## 结尾是「按 F 继续」不是分数。视觉强调与语气不惩罚并不矛盾。

@onready var _headline: Label = $Center/Card/Body/Headline
@onready var _violations: VBoxContainer = $Center/Card/Body/Violations
@onready var _covered: VBoxContainer = $Center/Card/Body/CoveredList
@onready var _continue: Button = $Center/Card/Body/Footer/ContinueBtn

var _lock_held := false
## 渲染结果快照，供验收逐条比对（面板不重新求值，只读自己画过的东西）
var _missing: Array[Dictionary] = []
var _grey: Array[Dictionary] = []


func _ready() -> void:
	visible = false
	_continue.pressed.connect(_dismiss)
	EventBus.review_requested.connect(_on_review_requested)
	# 面板只认这一个信号收尾：玩家关页与按 R 复位都走它，
	# 于是「谁触发的关闭」不影响面板 —— 与 FLOW.md §11.4 的契约一致。
	EventBus.review_dismissed.connect(_on_review_dismissed)


# ------------------------------------------------------------------ 渲染

func _on_review_requested(record: Variant) -> void:
	_render(record)
	visible = true
	_hold_lock(true)


func _render(record: Variant) -> void:
	var ruleset: ReviewRuleSet = Director.review_rules
	var facts: Dictionary = {}
	if record != null and record.has_method("to_facts"):
		facts = record.to_facts()

	_clear(_violations)
	_clear(_covered)
	_missing.clear()
	_grey.clear()

	# 漏项：只遍历 ASSESSABLE（`evaluate()` 内部保证），灰色条目不可能混进来
	if ruleset != null:
		for r in ruleset.evaluate(facts):
			_missing.append({"id": r.id, "title": r.title, "correct": r.correct_action})
		for r in ruleset.not_covered():
			_grey.append({"id": r.id, "title": r.title, "correct": r.correct_action})

	# 合规态：把第一段换成一行。灰色段照常显示（需求 §5.3「始终显示」）
	_headline.visible = _missing.is_empty()
	if _missing.is_empty():
		_headline.text = "本轮全部合规"
		_headline.theme_type_variation = "Ok"
	# 分隔线：`Sep0` 在标题下、`Sep` 在灰色段前。
	#
	# 合规时藏掉 `Sep0` —— 否则「标题 / 分隔 / 一行合规 / 分隔 / 灰色」是
	# 两个分隔线夹一行字，读起来是碎的。藏掉之后合规横幅紧贴标题，
	# 读作「本轮复盘：本轮全部合规」，`Sep` 正好把结论与灰色段分开。
	# 漏项时两条都留着：标题与漏项之间、漏项与灰色段之间各需要一次视觉断句。
	($Center/Card/Body/Sep0 as HSeparator).visible = not _missing.is_empty()

	for m in _missing:
		_violations.add_child(_build_violation(m))
	for g in _grey:
		_covered.add_child(_build_covered(g))


func _build_violation(m: Dictionary) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = "Violation_%s" % String(m.get("id", ""))
	box.add_theme_constant_override("separation", 2)

	var head := Label.new()
	head.name = "Title"
	head.text = "✗  %s" % String(m.get("title", ""))
	head.theme_type_variation = "Danger"
	box.add_child(head)

	var cap := Label.new()
	cap.name = "CorrectLabel"
	cap.text = "正确做法："
	cap.theme_type_variation = "Caption"
	box.add_child(cap)

	# 三药汇总，一个 Label 装三行（`correct_action` 里就是换行分隔）。
	# 拆成三个 Label 会让「三行是一个整体」这件事在节点结构上看不出来。
	var body := Label.new()
	body.name = "Correct"
	body.text = String(m.get("correct", ""))
	body.theme_type_variation = "Body"
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_constant_override("line_spacing", 6)
	box.add_child(body)
	return box


## 灰色条目合并成一行：「· 身份核对 —— 真实药房发药前核对姓名、年龄与处方号」。
##
## 只显示标题太省，非专业观众不知道「身份核对」是什么意思；
## 拆成两行又会把这一页撑成 100 字以上。一行折中，信息完整且不占版面。
func _build_covered(g: Dictionary) -> Label:
	var row := Label.new()
	row.name = "Covered_%s" % String(g.get("id", ""))
	var title := String(g.get("title", ""))
	var correct := String(g.get("correct", ""))
	row.text = "· %s —— %s" % [title, correct] if not correct.is_empty() else "· %s" % title
	row.theme_type_variation = "Caption"
	row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return row


func _clear(box: Node) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


# ------------------------------------------------------------------ 读接口

func is_open() -> bool:
	return visible


func violation_count() -> int:
	return _missing.size()


func violation_at(index: int) -> Dictionary:
	if index < 0 or index >= _missing.size():
		return {}
	return _missing[index]


func covered_count() -> int:
	return _grey.size()


func covered_at(index: int) -> Dictionary:
	if index < 0 or index >= _grey.size():
		return {}
	return _grey[index]


## 是否处于「本轮全部合规」态。等价于「一条漏项都没有」
func is_compliant() -> bool:
	return _missing.is_empty()


func headline_text() -> String:
	return _headline.text if _headline.visible else ""


# ------------------------------------------------------------------ 关 / 锁

## 关页走 Director：最小停留防抖在那边（MIN_REVIEW_MS），面板不重复实现一遍。
## 成功时 Director 发 `review_dismissed`，本面板在回调里收尾 —— 不在这里 close。
func _dismiss() -> void:
	Director.request(&"dismiss_review")


func _on_review_dismissed() -> void:
	if not visible:
		return
	visible = false
	_hold_lock(false)


func _hold_lock(on: bool) -> void:
	if on == _lock_held:
		return
	_lock_held = on
	if on:
		InputRouter.push_ui_lock()
	else:
		InputRouter.pop_ui_lock()


# -------------------------------------------------------------------- 输入

## F 与 ESC 都关页。
##
## F 能到达这里是因为 InputRouter 在 `_ui_locks > 0` 时不转发 `interact`；
## Director 的 `_unhandled_input` 兜底则被 `is_ui_locked()` 挡住 ——
## 面板持锁期间，关页的唯一消费者就是本函数。这是 FLOW.md §11.4 第三道闸的落地形态。
##
## 必须 `set_input_as_handled()`：否则 F 继续下传，复盘一关就叫了下一位患者。
func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("interact"):
		_dismiss()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
			_dismiss()
			get_viewport().set_input_as_handled()
