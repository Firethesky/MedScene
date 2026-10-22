class_name Hud
extends CanvasLayer
## HUD 总装（M6 · T6.2）
##
## 一个 CanvasLayer 里放全部 2D 界面：准星、步骤条、操作提示、toast、两个面板。
## 只订阅 EventBus，不持有 3D 节点引用 —— M8 接上 step_changed 之后，
## 步骤条会自动跟着流程走，不需要再改这个文件。
##
## 面板的开关与鼠标模式联动（T6.6）由面板自己负责（open/close 里 push/pop UI 锁），
## 这里只负责「谁来触发」：Tab 键与右上角按钮。

const FADE_IN := 0.12
const FADE_OUT := 0.10
const TOAST_HOLD := 1.6
## 边缘引导的淡入淡出比提示慢一点：它是个「余光可见」的静态标记，不该抢注意力
const GUIDE_FADE_IN := 0.22
const GUIDE_FADE_OUT := 0.18

## 两条边缘引导的纵向位置（视口高度比例）。必须错开：
## 患者引导 62%、步骤指引 50%，两者同时出现时上下分开、互不覆盖。
## 步骤指引放 50% 是因为它与准星同高 —— 眼睛不必离开画面中心就能读到「该转身了」。
## 字幕默认停留时长（秒）。广播是「一句话」，2.6 s 够读完
const SUBTITLE_HOLD := 2.6
## 字幕淡入淡出（秒）。比 toast 慢一点：广播的语气本来就慢
const SUBTITLE_FADE := 0.22

const PATIENT_GUIDE_ANCHOR := 0.62
const STEP_GUIDE_ANCHOR := 0.50

@onready var _prompt: Label = $Root/Prompt
@onready var _toast: Label = $Root/Toast
@onready var _subtitle: Label = $Root/Subtitle
@onready var _guidance: Label = $Root/Guidance
@onready var _step_guide: Label = $Root/StepGuide
@onready var _step_num: Label = $Root/StepBar/HBox/Num
@onready var _step_name: Label = $Root/StepBar/HBox/Name
@onready var _toggle_btn: Button = $Root/Toolbar/ChecklistBtn
@onready var _checklist: ChecklistPanel = $ChecklistPanel
@onready var _drug_info: DrugInfoPanel = $DrugInfoPanel
@onready var _counsel: CounselPanel = $CounselPanel
@onready var _review: ReviewPanel = $ReviewPanel

## Tab 清单面板是否挂载（M24）。第三轮的清单是 3D 纸，面板只剩调试用途 ——
## 两套清单必然不同步，而且 V3 明确「清单不打勾」，面板的勾选语义已经失效。
## 判据用 `OS.is_debug_build()`：验收脚本跑在编辑器/调试版上，面板还在；
## 导出的正式演示版里它根本不存在，观众不会看到右边那张卡片。
var dev_checklist := OS.is_debug_build()

var _prompt_tween: Tween
var _toast_tween: Tween
var _subtitle_tween: Tween
var _guide_tween: Tween
var _step_tween: Tween

## 两条边缘引导的「逻辑状态」。**是否显示由 `_apply_guides()` 统一裁决**，
## 不在各自的回调里直接淡入淡出 —— 优先级规则需要同时看见两条信号。
var _patient_active := false
var _patient_side := 0
var _step_active := false
var _step_side := 0
var _step_text := ""
var _step_patient := false


func _ready() -> void:
	_prompt.modulate.a = 0.0
	_toast.modulate.a = 0.0
	_subtitle.modulate.a = 0.0
	_guidance.modulate.a = 0.0
	_step_guide.modulate.a = 0.0
	# 纵向位置以常量为准（.tscn 里的值只是编辑器预览）：
	# 两条引导的高度关系是契约，不能靠场景文件里两个手改的数字维持
	_guidance.anchor_top = PATIENT_GUIDE_ANCHOR
	_guidance.anchor_bottom = PATIENT_GUIDE_ANCHOR
	_step_guide.anchor_top = STEP_GUIDE_ANCHOR
	_step_guide.anchor_bottom = STEP_GUIDE_ANCHOR
	EventBus.prompt_show.connect(_on_prompt_show)
	EventBus.prompt_hide.connect(_on_prompt_hide)
	EventBus.toast.connect(show_toast)
	# M26：喇叭广播的字幕（喇叭本身只出电子音）
	EventBus.subtitle.connect(show_subtitle)
	EventBus.step_blocked.connect(show_toast)
	EventBus.step_changed.connect(_on_step_changed)
	# M8：处方只有一条数据通道 —— Director 广播 prescription_updated，
	# HUD 负责渲染清单，显示器自己订阅同一个信号。
	# 这样 Director 不需要认识 HUD，M10 也不需要「先渲染再广播」地重复调用。
	EventBus.prescription_updated.connect(_on_prescription_updated)
	EventBus.round_reset.connect(_on_round_reset)
	# M9：患者不在画面里时的边缘引导
	EventBus.patient_offscreen_changed.connect(_on_patient_offscreen)
	# M16：步骤指引（目标在画面外时由这里画箭头，在画面内时 StepGuide 自己画 3D 标记）
	EventBus.step_guide_changed.connect(_on_step_guide_changed)
	# M10：流程驱动面板开关（取药步自动展开清单）
	EventBus.panel_requested.connect(_on_panel_requested)
	# M19：复盘页与交代面板的互斥裁决。HUD 是唯一同时持有两个面板引用的地方，
	# 让两个面板互相认识等于在 UI 层造一条耦合 —— 规则集中在这里，与 _apply_guides() 同一思路。
	EventBus.review_requested.connect(_on_review_requested)
	_toggle_btn.pressed.connect(toggle_checklist)
	_checklist.row_clicked.connect(_on_row_clicked)
	if not dev_checklist:
		# 不 queue_free：`get_checklist()` 是验收与药品信息面板的取数入口，
		# 释放掉会让调试版之外的调用方拿到已释放对象。隐藏 + 拒绝打开就够了
		_toggle_btn.visible = false
		_checklist.visible = false
	_on_step_changed(Director.current_step, {})


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var k := event as InputEventKey
	if k.keycode == KEY_TAB:
		toggle_checklist()
		get_viewport().set_input_as_handled()
		return
	if k.keycode == KEY_ESCAPE:
		# 先关最上层（药品信息），再关清单。InputRouter 的 ESC 已清空 UI 锁，
		# 这里再 pop 不会把计数压成负数（pop_ui_lock 内部有 maxi）。
		if _drug_info.visible:
			_drug_info.close()
		elif _checklist.visible:
			_checklist.close()


# ------------------------------------------------------------------ 对外接口

func toggle_checklist() -> void:
	if not dev_checklist:
		return
	_checklist.toggle()


func set_prescription(patient: String, items: Array[Dictionary]) -> void:
	_apply_prescription(patient, items)
	EventBus.prescription_updated.emit({"patient": patient, "items": items})


## 数据驱动入口（M7/M8）：直接从 Prescription Resource 渲染。
## 改 .tres 里的药名，界面随之变化、不需要碰代码 —— 这是 M7 验收的核心。
##
## M8 起它只负责「广播」，渲染由 _on_prescription_updated 统一完成：
## 一个入口两条路径（直接渲染 + 订阅渲染）迟早会渲染两次或漏一次。
func set_prescription_resource(rx: Prescription) -> void:
	if rx == null:
		EventBus.toast.emit("处方数据为空")
		return
	EventBus.prescription_updated.emit(rx)


func _on_prescription_updated(payload: Variant) -> void:
	# 两种载荷都收：Prescription 是正式路径，Dictionary 是 set_prescription 的
	# 低层通道（它已经自己渲染过，这里不能再渲染一次，否则行会被重建两遍）
	if payload is Prescription:
		var rx := payload as Prescription
		_apply_prescription(rx.patient_id, rx.to_items())


func _apply_prescription(patient: String, items: Array[Dictionary]) -> void:
	_checklist.set_prescription(patient, items)


## 一轮结束：药品信息面板持有的是上一轮的药名，必须关掉。
## 清单自己订阅 round_reset 清理，这里不重复处理。
func _on_round_reset() -> void:
	_drug_info.close()
	_patient_active = false
	_step_active = false
	_step_patient = false
	_step_text = ""
	_apply_guides()


## 流程驱动的面板开关（M10）。被动模式只显示、不占 UI 锁。
func _on_panel_requested(panel: StringName, open: bool, passive: bool) -> void:
	match String(panel):
		"checklist":
			if not dev_checklist:
				return
			if open:
				_checklist.open(passive)
			else:
				_checklist.close()
		"drug_info":
			if not open:
				_drug_info.close()


## 复盘页与交代面板互斥（M19）。
##
## **主路径不在这里**：`round_reset`（进入待机时）已经让 `CounselPanel` 自己关了，
## 而复盘页要到 `REVIEW_DELAY`（0.4 s）之后才开，所以正常情况下这一刻交代面板早已不可见。
## 这行是兜底：万一交代面板在复盘开页时还开着（将来若改成被动面板、或不订阅 round_reset），
## 复盘页是全屏背板 —— 两个卡片叠在一起比任何一个单独出现都糟。
##
## 反向（开交代时关复盘）刻意不做：`counsel` 动作在 REVIEW 阶段会被 Phase 闸拒掉，
## 反向路径不存在；而 `force_close()` 只改可见性、不改 phase，
## 硬关会把 Director 留在 REVIEW，表现为「键盘坏了」。
func _on_review_requested(_record: Variant) -> void:
	_counsel.force_close()


# ---------------------------------------------------------------- 边缘引导

## 患者不在画面里时，在屏幕左/右边缘给一条静态提示（M9 · T9.4）。
## 无音效（需求 6.4），无动画箭头 —— 只是一个会淡入的标签，
## 因为演示时讲解正在说话，屏幕上不该再出现一个抢注意力的动效。
func _on_patient_offscreen(active: bool, side: int) -> void:
	_patient_active = active
	_patient_side = side
	_apply_guides()


## 步骤指引（M16）。`side == 0` 表示目标在画面内 —— 那时 3D 标记已经在指了，
## 边缘箭头再出现一次等于同一句话说两遍。
func _on_step_guide_changed(active: bool, side: int, text: String,
		target_is_patient: bool) -> void:
	_step_active = active
	_step_side = side
	_step_text = text
	_step_patient = target_is_patient
	_apply_guides()


## 两条边缘引导的唯一裁决处。
##
## 优先级规则（DESIGN_V2 §M16）：
##   **当前步骤的目标就是患者时，M9 的「患者在此」不显示。**
## 理由：两条引导会指向同一个方向，叠在一起既重复又分不清哪条是「现在该做的事」。
## 其余步骤两者共存，纵向错开（62% / 50%）。
##
## 为什么规则放在 HUD：它是唯一同时看得见两条信号的地方。
## 让 StepGuide 去压 M9，等于一个模块替另一个模块决定它的输出。
func _apply_guides() -> void:
	var show_step: bool = _step_active and _step_side != 0
	var show_patient: bool = _patient_active and not (_step_active and _step_patient)

	if show_step:
		_place_edge(_step_guide, _step_side, _step_text, true)
	_fade_edge(_step_guide, show_step, true)
	if show_patient:
		_place_edge(_guidance, _patient_side, "患者在此", false)
	_fade_edge(_guidance, show_patient, false)


## 把标签贴到左/右边缘。`action_style` 决定文案形态：
##   步骤指引 → 「◀ 转身 · 扫描处方」（先给动作，方位词只做方向）
##   患者引导 → 「◀ 患者在此」（M9 的原文，不改）
func _place_edge(label: Label, side: int, text: String, action_style: bool) -> void:
	if side < 0:
		label.anchor_left = 0.0
		label.anchor_right = 0.0
		label.offset_left = 30.0
		label.offset_right = 250.0
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.text = ("◀ 转身 · %s" % text) if action_style else ("◀ %s" % text)
	else:
		label.anchor_left = 1.0
		label.anchor_right = 1.0
		label.offset_left = -250.0
		label.offset_right = -30.0
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		label.text = ("转身 · %s ▶" % text) if action_style else ("%s ▶" % text)


func _fade_edge(label: Label, on: bool, action_style: bool) -> void:
	var tw: Tween = _step_tween if action_style else _guide_tween
	if tw != null and tw.is_valid():
		tw.kill()
	tw = create_tween()
	tw.tween_property(label, "modulate:a", 1.0 if on else 0.0,
		GUIDE_FADE_IN if on else GUIDE_FADE_OUT)
	if action_style:
		_step_tween = tw
	else:
		_guide_tween = tw


# ------------------------------------------------------- 引导状态查询（验收用）

## 步骤指引的边缘箭头此刻是否该显示（逻辑状态，不是淡入进度）
func is_step_guide_visible() -> bool:
	return _step_active and _step_side != 0


func step_guide_side() -> int:
	return _step_side


func step_guide_text() -> String:
	return _step_guide.text


func step_guide_action_text() -> String:
	return _step_text


## 患者引导此刻是否该显示（已应用优先级规则）
func is_patient_guidance_visible() -> bool:
	return _patient_active and not (_step_active and _step_patient)


## 两条引导的纵向位置（视口高度比例）。验收断言「错开且步骤在上」用。
func guide_anchor_ratio(which: String) -> float:
	var l: Label = _guidance if which == "patient" else _step_guide
	return l.anchor_top


func get_checklist() -> ChecklistPanel:
	return _checklist


func get_drug_info() -> DrugInfoPanel:
	return _drug_info


func get_counsel() -> CounselPanel:
	return _counsel


func get_review() -> ReviewPanel:
	return _review


# -------------------------------------------------------------------- 提示

func _on_prompt_show(text: String) -> void:
	_prompt.text = text
	if _prompt_tween != null and _prompt_tween.is_valid():
		_prompt_tween.kill()
	_prompt_tween = create_tween()
	_prompt_tween.tween_property(_prompt, "modulate:a", 1.0, FADE_IN)


func _on_prompt_hide() -> void:
	if _prompt_tween != null and _prompt_tween.is_valid():
		_prompt_tween.kill()
	_prompt_tween = create_tween()
	_prompt_tween.tween_property(_prompt, "modulate:a", 0.0, FADE_OUT)


func show_toast(text: String) -> void:
	_toast.text = text
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_property(_toast, "modulate:a", 1.0, FADE_IN)
	_toast_tween.tween_interval(TOAST_HOLD)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, FADE_OUT)


## 屏幕字幕（M26）。`seconds` 是停留时长，0 用默认值。
##
## 与 toast 的区别是**语义**，不是位置：toast 是系统对玩家说话（「现在不需要取药」），
## 字幕是场景里的广播内容（「请到窗口核对信息」）。所以字幕带引号、字号更大、
## 位置更低 —— 观众一眼分得清哪句是剧情、哪句是提示。
func show_subtitle(text: String, seconds: float = 0.0) -> void:
	if text.is_empty():
		return
	_subtitle.text = "「%s」" % text
	if _subtitle_tween != null and _subtitle_tween.is_valid():
		_subtitle_tween.kill()
	_subtitle_tween = create_tween()
	_subtitle_tween.tween_property(_subtitle, "modulate:a", 1.0, SUBTITLE_FADE)
	_subtitle_tween.tween_interval(SUBTITLE_HOLD if seconds <= 0.0 else seconds)
	_subtitle_tween.tween_property(_subtitle, "modulate:a", 0.0, SUBTITLE_FADE)


## 当前字幕（验收读它；空字符串 = 没有字幕）
func subtitle_text() -> String:
	if _subtitle.modulate.a <= 0.01:
		return ""
	return _subtitle.text


# ------------------------------------------------------------------ 步骤条

func _on_step_changed(step: int, payload: Dictionary) -> void:
	var total := Director.STEP_NAMES.size()
	# 并发格（第三轮）：第 8 步 current 时第 7 步也活跃。
	# 步骤条是文字式的（N / 8），没有格子可点亮，所以把并发的编号一起写进数字位：
	# 「7·8 / 8」读作「第七、第八步同时亮」。这比只显示 8 更接近设计意图 ——
	# 否则观众永远不会看到「告知用法」作为一个步骤存在过。
	var nums: Array[int] = [step + 1]
	for c: int in payload.get("concurrent", []):
		nums.append(int(c) + 1)
	nums.sort()
	var parts: PackedStringArray = []
	for n: int in nums:
		parts.append(str(n))
	_step_num.text = "%s / %d" % ["·".join(parts), total]
	_step_name.text = String(Director.STEP_NAMES.get(step, "—"))


# -------------------------------------------------------------------- 面板

func _on_row_clicked(index: int) -> void:
	var item: Dictionary = _checklist.get_item(index)
	if item.is_empty():
		return
	_drug_info.show_item(String(item.get("name", "")), String(item.get("spec", "")))
