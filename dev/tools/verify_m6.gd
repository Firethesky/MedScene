extends SceneTree
## M6 验收检查：UI 与信息展示系统
##
## 验收项（DESIGN M6）：
##   1. 用 mock 数据能完整演示：清单从 0 勾到 3，勾选有过渡动画
##   2. 药品信息面板可开可关，只含名称与规格
##   3. 面板打开时鼠标可点击（UI 锁生效）、关闭后恢复环顾
##   4. 显示器内容随流程刷新（SubViewport → 3D 面片）
##
## ⚠️ 同 verify_m5：不写业务类的类型注解，全部 Node + call()。
##   --script 模式在 autoload 注册前编译，类型注解会把被引用脚本拉进同一次编译。
##
## 用法：
##   godot --headless --path . --script res://dev/tools/verify_m6.gd

const SCENE_PATH := "res://dev/dev_m6.tscn"
const THEME_PATH := "res://resources/theme/medscene_theme.tres"
## 需求 3.4 的红线：这些词一旦出现在界面里，答辩时一定会被追问
const BANNED_WORDS: Array[String] = ["适应症", "用法用量", "禁忌", "不良反应", "剂量"]

## 红线豁免的子树（M19 新增）。
##
## docs/CONTENT.md §10 把这件事说得很清楚：**不能把扫描范围收窄到「清单 + 药品信息」
## 两个子树** —— 那会同时放过步骤条、提示、toast、显示器，防线变薄。
## 正确做法是**全树扫描 + 只给新面板开一个有理由的例外**：
##
##   CounselPanel —— 需求 §4.2 要求弹出的用药交代。它的 `source` 字段含
##                   「【用法用量】」「【禁忌】」这类**说明书栏目名**，
##                   那是「说法有依据」的可见证据，不是给观众看的用法用量内容。
##                   条目本身（`points`）由 M13 校验过，不含剂量频次。
##   ReviewPanel  —— 复盘页的「正确做法」来自 `review_rules.tres`（科普文案通道），
##                   与清单/药品信息「只显示名称与规格」不是同一条红线。
##
## 两个面板都是只读展示、不改流程，文案逐条可追溯到 docs/CONTENT.md。
## 例外只在这两个名字上，新增面板不会自动豁免 —— 想豁免必须改这个常量。
const REDLINE_EXEMPT: Array[String] = ["CounselPanel", "ReviewPanel"]

var _fail := 0
var _scene: Node3D
var _hud: Node
var _cl: Node
var _di: Node
var _router: Node
var _bus: Node
var _director: Node
var _monitor: Node

var _started := false


func _initialize() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		push_error("[M6] 无法加载 %s" % SCENE_PATH)
		_fail += 1
		quit(1)
		return
	_scene = packed.instantiate() as Node3D
	root.add_child(_scene)

	_hud = _scene.get_node_or_null("Main/HUD")
	_router = root.get_node_or_null("InputRouter")
	_bus = root.get_node_or_null("EventBus")
	_director = root.get_node_or_null("Director")
	if _hud == null:
		push_error("[M6] main.tscn 中没有 HUD")
		_fail += 1
		return
	_monitor = _scene.find_child("MonitorDisplay", true, false)


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	await physics_frame
	await process_frame
	# HUD 的 @onready 在 _ready 里赋值；_initialize 阶段取会拿到 null
	_cl = _hud.call("get_checklist")
	_di = _hud.call("get_drug_info")
	print("=== M6 验收检查 ===")
	_check_theme()
	_check_hud_skeleton()
	_check_checklist_render()
	_check_checklist_tick()
	_check_panel_lock()
	_check_drug_info()
	_check_text_redline()
	_check_monitor()
	print("=== 结论：%s（失败 %d 项）===" % ["通过" if _fail == 0 else "未通过", _fail])
	quit(0 if _fail == 0 else 1)


# ---------------------------------------------------------------------- 主题

func _check_theme() -> void:
	print("[主题] T6.1")
	var path: String = String(ProjectSettings.get_setting("gui/theme/custom", ""))
	_expect(path == THEME_PATH, "工程默认主题指向 medscene_theme.tres", path)
	var theme: Theme = load(THEME_PATH) as Theme
	_expect(theme != null, "主题资源可加载")
	if theme == null:
		return
	_expect(theme.default_font != null, "设置了默认字体")
	_expect(theme.default_font_size == 18, "正文基准字号 18", str(theme.default_font_size))
	# type_variation 是本项目唯一「一处改全局」的机制，必须真的存在
	_expect(theme.get_type_variation_base("H2") == &"Label", "存在 H2 字号变体")
	_expect(theme.get_font_size("font_size", "H2") == 22, "H2 = 22px",
		str(theme.get_font_size("font_size", "H2")))
	_expect(theme.get_stylebox("panel", "PanelContainer") is StyleBoxFlat, "面板有卡片样式")


# ------------------------------------------------------------------ HUD 骨架

func _check_hud_skeleton() -> void:
	print("[骨架] T6.2")
	for p in ["Root/Crosshair", "Root/StepBar", "Root/Prompt", "Root/Toast", "Root/Toolbar/ChecklistBtn"]:
		_expect(_hud.get_node_or_null(p) != null, "存在 %s" % p)
	# 步骤条初值应与 Director 当前步骤一致
	var num: Label = _hud.get_node("Root/StepBar/HBox/Num")
	var total := 8
	_expect(num.text == "1 / %d" % total, "步骤条显示 1 / 8", num.text)


# ------------------------------------------------------------------ 清单渲染

func _check_checklist_render() -> void:
	print("[清单] T6.3 渲染")
	_hud.call("set_prescription", "患者 P-20261020-01", _mock_items())
	_expect(int(_cl.call("item_count")) == 3, "3 条药品", str(_cl.call("item_count")))
	_expect(int(_cl.call("checked_count")) == 0, "初始 0 勾选")
	var items: Node = _cl.get_node("Body/Items")
	_expect(items.get_child_count() == 3, "渲染出 3 行", str(items.get_child_count()))
	# 每行必须同时有名称与规格
	var row: Node = items.get_child(0)
	_expect(row.get_node_or_null("HBoxContainer") != null or _find_label(row) != null, "行内含标签")
	var texts := _collect_texts(row)
	_expect("阿莫西林胶囊" in texts, "行内显示药名")
	_expect("0.25g × 24 粒" in texts, "行内显示规格")


# ------------------------------------------------------------------ 勾选动画

func _check_checklist_tick() -> void:
	print("[清单] T6.3 勾选与过渡动画")
	_bus.emit_signal("checklist_toggled", 0, true)
	_expect(int(_cl.call("checked_count")) == 1, "勾选后计数 1", str(_cl.call("checked_count")))

	var row: Node = _cl.get_node("Body/Items").get_child(0)
	var tick: Label = row.find_child("Tick", true, false) as Label
	_expect(tick != null and tick.text == "✓", "勾选标记变为 ✓", tick.text if tick != null else "null")
	_expect(row.theme_type_variation == &"RowChecked", "行切换为已勾选样式",
		String(row.theme_type_variation))
	# 过渡动画：起手 scale 被压到 0.55，由 Tween 拉回 1.0
	if tick != null:
		_expect(tick.scale.x < 0.95, "勾选有缩放过渡（起手 scale<1）", "%.2f" % tick.scale.x)

	_bus.emit_signal("checklist_toggled", 1, true)
	_bus.emit_signal("checklist_toggled", 2, true)
	_expect(int(_cl.call("checked_count")) == 3, "勾满 3 项", str(_cl.call("checked_count")))
	_expect(bool(_cl.call("is_complete")), "is_complete() = true")


# -------------------------------------------------------------- 面板与鼠标锁

func _check_panel_lock() -> void:
	print("[联动] T6.6 面板开关与鼠标模式")
	_expect(not bool(_router.call("is_ui_locked")), "初始无 UI 锁")
	_cl.call("open")
	_expect(bool(_cl.get("visible")), "清单面板已打开")
	_expect(bool(_router.call("is_ui_locked")), "打开时持有 UI 锁（可点击、禁环顾）")
	_cl.call("close")
	_expect(not bool(_cl.get("visible")), "清单面板已关闭")
	_expect(not bool(_router.call("is_ui_locked")), "关闭后释放 UI 锁（恢复环顾）")


func _check_drug_info() -> void:
	print("[面板] T6.4 药品信息")
	var item: Dictionary = _cl.call("get_item", 0)
	_di.call("show_item", String(item["name"]), String(item["spec"]))
	_expect(bool(_di.get("visible")), "药品信息面板已打开")
	_expect(bool(_router.call("is_ui_locked")), "打开时持有 UI 锁")
	var texts := _collect_texts(_di)
	_expect("阿莫西林胶囊" in texts, "显示名称")
	_expect("0.25g × 24 粒" in texts, "显示规格")
	_di.call("close")
	_expect(not bool(_di.get("visible")), "可关闭")
	_expect(not bool(_router.call("is_ui_locked")), "关闭后释放 UI 锁")


# ------------------------------------------------------------------ 文案红线

func _check_text_redline() -> void:
	print("[文案] 需求 3.4 只显示名称与规格")
	var exempt: Array[Node] = []
	for name in REDLINE_EXEMPT:
		var node: Node = _hud.get_node_or_null(name)
		if node != null:
			exempt.append(node)
	# 豁免面板必须真的在 HUD 下。少了这条，「面板被改名/被删」会让扫描范围
	# 悄悄变大或变小，而断言仍然通过
	_expect(exempt.size() == REDLINE_EXEMPT.size(), "两个豁免面板都在 HUD 下",
		"%d / %d" % [exempt.size(), REDLINE_EXEMPT.size()])

	var texts := _collect_texts_except(_hud, exempt)
	var bad: Array[String] = []
	for t in texts:
		for w in BANNED_WORDS:
			if t.contains(w):
				bad.append("%s ← %s" % [t, w])
	_expect(bad.is_empty(), "无适应症/用法/禁忌类文案", ", ".join(bad) if not bad.is_empty() else "")
	print("        UI 文本共 %d 条（已排除交代/复盘面板），样例：%s" % [
		texts.size(), ", ".join(texts.slice(0, 4))])

	# M24：第三轮的清单是 3D 纸，红线必须扫到纸面（DESIGN_V3 §5.3）。
	# 纸面内容不在 HUD 子树里（它在 Station 的 SubViewport 中），上面的全树扫描
	# 扫不到它 —— 不补这一段，红线在「真正给观众看的那张纸」上是失守的
	var st: Node = _scene.get_node_or_null("Main/Station")
	var paper: Node = st.get_node_or_null("RxPaper") if st != null else null
	_expect(paper != null, "主场景存在纸质清单")
	if paper == null:
		return
	var screen: Node = paper.call("screen")
	var rx: Resource = _director.get("prescription")
	if int(screen.call("line_count")) == 0 and rx != null:
		# 验收不推进流程也能扫：按当前处方把纸面渲染一次
		screen.call("set_content",
			{"id": rx.get("patient_id"), "name": "示例", "age": 0},
			rx.call("to_items"))
	var paper_text := String(screen.call("all_text"))
	var paper_bad: Array[String] = []
	for w in BANNED_WORDS:
		if paper_text.contains(w):
			paper_bad.append(w)
	_expect(paper_bad.is_empty(), "纸面无适应症/用法/禁忌类文案",
		", ".join(paper_bad) if not paper_bad.is_empty() else "")


# -------------------------------------------------------------------- 显示器

func _check_monitor() -> void:
	print("[显示器] 8 态由步骤驱动（M28 重写）")
	_expect(_monitor != null, "主场景存在 MonitorDisplay")
	if _monitor == null:
		return
	_expect(bool(_monitor.call("has_texture")), "屏幕材质已挂视口纹理")
	var vp: SubViewport = _monitor.get_node_or_null("Viewport") as SubViewport
	_expect(vp != null, "存在 SubViewport")
	if vp == null:
		return
	# M28 前置计算：屏幕只占约 163 px 高，视口必须 ≥ 768×416 才能保证正文 14 px
	_expect(vp.size.x >= 768 and vp.size.y >= 416, "视口 ≥ 768×416", str(vp.size))
	_expect(vp.render_target_update_mode == SubViewport.UPDATE_ALWAYS, "视口持续更新")

	var title: Label = _find_label_named(vp, "Title")
	var patient: Label = _find_label_named(vp, "Patient")
	var status: Label = _find_label_named(vp, "Status")
	_expect(title != null and patient != null and status != null, "屏幕内有标题 / 患者 / 状态标签")
	if title == null or patient == null or status == null:
		return

	# M28：内容改由 `step_changed` 驱动（`screen_content_changed` 只剩「扫描成功」的音效语义），
	# 所以这里逐步骤验证，而不是直接发内容标识 —— 后者在 V3 里已经不会改屏幕了。
	_director.call("jump_to", 0, "verify_m6")
	_expect(title.text.contains("等待患者") and status.text.contains("请叫号"),
		"待机态：等待患者 / 请叫号", "%s | %s" % [title.text, status.text])

	_director.call("jump_to", 1, "verify_m6")
	_expect(title.text.contains("正在呼叫"), "叫号态：正在呼叫", title.text)
	_expect(not patient.text.is_empty(), "叫号态显示患者姓名", patient.text)

	_director.call("jump_to", 3, "verify_m6")
	_expect(title.text.contains("处方明细"), "接单后：处方明细", title.text)
	_expect(not status.text.contains("等待患者"), "不再停留在「等待患者」", status.text)

	_director.call("jump_to", 7, "verify_m6")
	_expect(title.text.contains("发药完成"), "交付态：发药完成", title.text)

	_director.call("reset")


# -------------------------------------------------------------------- helpers

func _mock_items() -> Array[Dictionary]:
	return [
		{"name": "阿莫西林胶囊", "spec": "0.25g × 24 粒"},
		{"name": "布洛芬缓释胶囊", "spec": "0.3g × 20 粒"},
		{"name": "奥美拉唑肠溶胶囊", "spec": "20mg × 14 粒"},
	]


func _collect_texts(n: Node) -> Array[String]:
	var out: Array[String] = []
	if n is Label:
		out.append((n as Label).text)
	for c in n.get_children():
		out.append_array(_collect_texts(c))
	return out


## 与 `_collect_texts` 相同，但整棵 `skip` 子树不进入扫描。
## 用节点引用而不是路径名做排除：面板被改名后仍然排除它，不会因为改名而偷偷纳入红线
func _collect_texts_except(n: Node, skip: Array[Node]) -> Array[String]:
	if skip.has(n):
		return []
	var out: Array[String] = []
	if n is Label:
		out.append((n as Label).text)
	for c in n.get_children():
		out.append_array(_collect_texts_except(c, skip))
	return out


func _find_label(n: Node) -> Label:
	if n is Label:
		return n as Label
	for c in n.get_children():
		var r := _find_label(c)
		if r != null:
			return r
	return null


func _find_label_named(root_node: Node, target: String) -> Label:
	var n: Node = root_node.find_child(target, true, false)
	return n as Label


func _expect(ok: bool, label: String, detail: String = "") -> void:
	var suffix := "" if detail == "" else "（%s）" % detail
	if ok:
		print("  ✓ %s%s" % [label, suffix])
	else:
		_fail += 1
		print("  ✗ %s%s" % [label, suffix])
