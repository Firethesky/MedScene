class_name ReviewPanel
extends Control
## 本轮复盘页（M19 建立 · M32 改为六项三色）
##
## 时机：回到待机之后（M14 定的），患者已离场、药盒已回柜、屏幕已复位。
## 数据：`EventBus.review_requested(record)` 送来**已定格**的 `RoundRecord`，
## 规则表读 `Director.review_rules`。
##
## **本面板不做任何判定**：行与颜色全部来自 `ruleset.rows(record)`。
## 判定在 `ReviewRule.evaluate()`，文案在 `review_rules.tres`，这里只负责画。
##
## 与 V2 的三处结构差别：
##   1. **没有灰色条目**（需求 §5.2）。6 项全部是真实可做的动作，全部参与三色。
##   2. **没有「本轮全部合规」横幅**。「逐条列全」意味着全绿时也是 6 行绿，
##      横幅会把「列全」变成「一句结论」，观众看不到自己哪几项做对了。
##   3. **拦截分支只列 2 项**（身份是否相符 / 是否核对姓名），
##      并在标题下加一行「本轮因身份不符提前结束」。那四项本轮从未发生 ——
##      标红是冤枉，标绿是撒谎。
##
## 「不判错」与「强调漏项」的张力用措辞化解（docs/CONTENT.md §4）：
## 标题是「本轮复盘」不是「操作评价」，红条写「取药是否正确」不是「你取错了」，
## 结尾是「按 F 继续」不是分数。

@onready var _headline: Label = $Center/Card/Body/Headline
@onready var _rows: VBoxContainer = $Center/Card/Body/Rows
@onready var _continue: Button = $Center/Card/Body/Footer/ContinueBtn

var _lock_held := false
## 渲染结果快照，供验收逐条比对（面板不重新求值，只读自己画过的东西）
var _rendered: Array[Dictionary] = []
var _intercept := false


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
	_clear(_rows)
	_rendered.clear()
	_intercept = record != null and bool(record.get("intercepted"))

	if ruleset != null:
		for row: Dictionary in ruleset.rows(record):
			_rendered.append(row)
			_rows.add_child(_build_row(row))

	# 拦截轮：标题下加一行说明。这不是「结论横幅」，是「本轮为什么只有两行」的解释
	_headline.visible = _intercept


func _build_row(row: Dictionary) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = "Row_%s" % String(row.get("id", ""))
	box.add_theme_constant_override("separation", 2)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	box.add_child(head)

	# 标记（红 ✗ / 黄 ! / 绿 ✓）。用固定宽度的 Label 而不是图标：
	# 三种符号在同一字体的同一列上，纵向扫读时对齐
	var mark := Label.new()
	mark.name = "Mark"
	mark.text = String(row.get("mark", "·"))
	mark.custom_minimum_size = Vector2(24, 0)
	mark.add_theme_font_size_override("font_size", 22)
	mark.add_theme_color_override("font_color", row.get("color", Color.WHITE))
	head.add_child(mark)

	var title := Label.new()
	title.name = "Title"
	title.text = String(row.get("title", ""))
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", row.get("color", Color.WHITE))
	head.add_child(title)

	# 正确做法只给非绿条目：绿条目展开「你刚做对的事该怎么做」，读起来像啰嗦
	var verdict := int(row.get("verdict", 0))
	if verdict != ReviewRule.Verdict.GREEN:
		var cap := Label.new()
		cap.name = "Correct"
		cap.text = String(row.get("correct", ""))
		cap.theme_type_variation = "Caption"
		cap.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cap.custom_minimum_size = Vector2(640, 0)
		box.add_child(cap)
	return box


func _clear(box: Node) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


# ------------------------------------------------------------------ 读接口

func is_open() -> bool:
	return visible


func row_count() -> int:
	return _rendered.size()


func row_at(index: int) -> Dictionary:
	if index < 0 or index >= _rendered.size():
		return {}
	return _rendered[index]


## 某一项的判定（按 id 取，不看顺序）。返回 -1 表示这一项本轮没显示
func verdict_of(id: String) -> int:
	for r in _rendered:
		if String(r.get("id", "")) == id:
			return int(r.get("verdict", -1))
	return -1


func count_of(verdict: int) -> int:
	var n := 0
	for r in _rendered:
		if int(r.get("verdict", -1)) == verdict:
			n += 1
	return n


func red_count() -> int:
	return count_of(ReviewRule.Verdict.RED)


func yellow_count() -> int:
	return count_of(ReviewRule.Verdict.YELLOW)


func green_count() -> int:
	return count_of(ReviewRule.Verdict.GREEN)


func is_intercept_round() -> bool:
	return _intercept


func headline_text() -> String:
	return _headline.text if _headline.visible else ""


## 页面上全部可见文字，供文案红线与「不出现分数」的反向断言
func all_text() -> String:
	var lines: Array[String] = []
	for r in _rendered:
		lines.append(String(r.get("title", "")))
		lines.append(String(r.get("correct", "")))
	return "\n".join(lines)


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
