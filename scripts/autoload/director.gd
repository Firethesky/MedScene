extends Node
## 流程导演（Autoload: Director）—— M8 · T8.1–T8.5
##
## 8 步流程的唯一定义处。任何模块都不自行判断「现在该做什么」，统一问 Director；
## 任何模块也不自行改 current_step，一律走 request()。
##
## 三个概念必须分清，混起来就是后面所有 bug 的来源：
##   步骤 Step       玩家此刻所在的位置。只有本文件能改。
##   动作 action     完成当前步骤所需的那件事。由 Interactable 的 on_interact
##                   或 M10 的业务逻辑发起，经 request() 提交裁决。
##   迁移 transition  步骤之间的唯一通路。全部写在 FLOW 表里：单线、无分支、无跳过。
##
## 为什么不用 FSM 插件 / 行为树：8 步单线、无并行、无中断恢复。
## 引进来的是插件，付出去的是调试时间。一个 200 行的 Director 足够。

## 事件链 8 个环节（对应 REQUIREMENTS.md §5）
##
## IDLE 也是 8 步之一（步骤条显示 1/8）：它是每一轮的起点与终点 ——
## 交付完成 → 患者滑出 → 回到待机 → 等下一次叫号。
## 需求 5 明确「流程无终点，循环执行」，所以「回到第 1 步」指回到 IDLE，
## 而不是回到 CALL_PATIENT：只有回到待机，第二轮的起点才和第一轮完全一致。
enum Step {
	IDLE = 0,            ## 0 待机：等待叫号（每轮起点/终点）
	CALL_PATIENT = 1,    ## 1 叫号
	PATIENT_ARRIVE = 2,  ## 2 患者滑入窗口前
	SCAN_RX = 3,         ## 3 接单扫描 -> 屏幕显示处方
	PICK_DRUGS = 4,      ## 4 转身取药，清单逐项打勾（2-3 次）
	PLACE_ON_SCANNER = 5,## 5 药品放入扫描区
	CHECKOUT_SCAN = 6,   ## 6 扫描出库
	DELIVER = 7,         ## 7 交付患者
}

## 步骤展示名，供 UI 与调试输出使用
const STEP_NAMES := {
	Step.IDLE: "待机",
	Step.CALL_PATIENT: "叫号",
	Step.PATIENT_ARRIVE: "患者就位",
	Step.SCAN_RX: "接单扫描",
	Step.PICK_DRUGS: "取药",
	Step.PLACE_ON_SCANNER: "放入扫描区",
	Step.CHECKOUT_SCAN: "扫描出库",
	Step.DELIVER: "交付",
}

## 迁移表（T8.1）。每行 = 当前步骤 → { 接受的动作, 下一步 }。
##
## 「接受的动作」不是「这一步能交互的所有物件」—— 那是 Interactable.required_step 的事。
## 这里回答的是另一个问题：**哪一件事做完了，这一步才算结束**。
## 一个步骤可以有多个可交互物件（取药步有 3 个药盒），但只有一件事能结束它。
##
## 8 步里只有两处不由玩家按 F 触发：
##   CALL_PATIENT  → 患者滑入动画结束（M9 发 patient_arrived）
##   PICK_DRUGS    → 清单勾满（Director 自己盯 checklist_toggled，见 _on_checklist_toggled）
## 其余全部等玩家操作，符合需求「不设自动计时推进」。
const FLOW := {
	Step.IDLE: {
		"accept": [&"call"],
		"next": Step.CALL_PATIENT,
	},
	Step.CALL_PATIENT: {
		"accept": [&"patient_arrived"],
		"next": Step.PATIENT_ARRIVE,
	},
	Step.PATIENT_ARRIVE: {
		"accept": [&"receive_rx"],
		"next": Step.SCAN_RX,
	},
	Step.SCAN_RX: {
		"accept": [&"scan_rx"],
		"next": Step.PICK_DRUGS,
	},
	Step.PICK_DRUGS: {
		"accept": [&"pick_done"],
		"next": Step.PLACE_ON_SCANNER,
	},
	Step.PLACE_ON_SCANNER: {
		"accept": [&"place_drugs"],
		"next": Step.CHECKOUT_SCAN,
	},
	Step.CHECKOUT_SCAN: {
		"accept": [&"checkout"],
		"next": Step.DELIVER,
	},
	Step.DELIVER: {
		"accept": [&"deliver"],
		"next": Step.IDLE,
	},
}

## 动作的中文名，只用于拒绝时的提示文案
const ACTION_LABELS := {
	&"call": "叫号",
	&"patient_arrived": "患者入场",
	&"receive_rx": "接单",
	&"scan_rx": "扫描处方",
	&"pick_done": "取药",
	&"place_drugs": "放入扫描区",
	&"checkout": "扫描出库",
	&"deliver": "交付",
}

const DEFAULT_RX_PATH := "res://resources/data/rx_demo.tres"

## 交付完成后的循环间隔（秒），T8.5 的「间隔可调」就是这一项。
## 留这段时间给患者滑出与讲解收尾；调成 0 就是立刻开始下一轮。
##
## M11 校准：2.5 → 3.0。约束是 **必须大于 PatientStage.slide_out_time（1.5 s）**，
## 否则患者还没走出画面，下一轮已经开始叫号 —— 验收里有一条断言专门盯这个。
const LOOP_DELAY := 3.0

## 当前步骤
var current_step: Step = Step.IDLE

## 本轮处方（M7）。进入 PICK_DRUGS 时广播给清单与显示器。
## 换处方走 set_prescription()，不要把路径写死在业务代码里。
var prescription: Prescription

## 运行时循环间隔，覆盖 LOOP_DELAY。演示前可在调试面板里改。
var loop_delay: float = LOOP_DELAY

## 延迟迁移进行中（只有「交付 → 待机」这一条会用上）
var _pending := false

## 复位代数。每次 reset() 递增，让在途的延迟迁移失效 ——
## 少了这道闸，现场按 R 复位后 2.5 s 会「幽灵推进」一次，第二轮直接错位。
var _gen := 0

## 本轮已勾选的清单下标。用字典而不是计数器：
## 计数器在「勾了又取消」或同一项被重复通知时会算错。
var _checked_idx: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	EventBus.checklist_toggled.connect(_on_checklist_toggled)
	# M12：R 键复位。演示现场讲错一步或想重来时用，不必重启程序
	EventBus.reset_requested.connect(reset)
	prescription = load(DEFAULT_RX_PATH) as Prescription
	if prescription == null:
		push_error("[Director] 无法加载默认处方 %s" % DEFAULT_RX_PATH)
	print("[Director] ready, step=%s, rx=%s" % [
		String(STEP_NAMES.get(current_step, "?")),
		prescription.patient_id if prescription != null else "null"])


# ------------------------------------------------------------------ 对外接口

## 提交一个动作，由 Director 裁决是否推进流程。
## 返回 true 表示这次动作被接受且流程已迁移（或已排入延迟迁移）。
##
## 唯一的推进入口。M10 的业务回调、M9 的滑入完成、验收脚本都走这里。
func request(action: StringName) -> bool:
	if _pending:
		# 延迟迁移进行中：此时任何动作都不该推进流程。
		# 否则「交付后连按 F」会让下一轮提前开始，讲解节奏被打断。
		EventBus.step_blocked.emit("正在切换，请稍候")
		return false

	var row: Dictionary = FLOW.get(current_step, {})
	if row.is_empty():
		return false

	var accept: Array = row["accept"]
	if not accept.has(action):
		EventBus.step_blocked.emit(_blocked_text(action))
		return false

	_advance_to(int(row["next"]))
	return true


## 当前步骤允许的动作集合（T8.2 的「可用交互集」）
func allowed_actions() -> Array:
	var row: Dictionary = FLOW.get(current_step, {})
	if row.is_empty():
		return []
	return row["accept"]


func is_action_allowed(action: StringName) -> bool:
	return allowed_actions().has(action)


## 迁移表里当前步骤的下一步（DELIVER 的下一步是 IDLE，即循环）
func next_step() -> int:
	var row: Dictionary = FLOW.get(current_step, {})
	return int(row.get("next", int(current_step)))


func step_name(step: int = -1) -> String:
	var s: int = int(current_step) if step < 0 else step
	return String(STEP_NAMES.get(s, "?"))


## 是否正在等待一个延迟迁移
func is_pending() -> bool:
	return _pending


func set_prescription(rx: Prescription) -> void:
	prescription = rx


## 全状态复位（T8.4）。任意时刻调用都安全：
## 清本轮状态、作废在途迁移、回到待机并广播一次 step_changed。
##
## Director 自己只清「流程状态」（当前步骤、已勾选记录、在途迁移）。
## 3D 侧的状态（药盒位置、患者模型、清单渲染、屏幕内容）由各自模块订阅
## EventBus.round_reset 自行还原 —— Director 不持有任何节点引用，
## 这是本项目「模块之间不直连」约定的直接后果，也是它能在 headless 下被验收的原因。
func reset() -> void:
	_go_to(Step.IDLE, true)


## 仅验收场景与调试使用：跳过迁移表直接落到某一步。
## 业务代码不得调用 —— 它会让 FLOW 表的约束失效。
## 会走同一套 enter/exit 钩子与 round_reset，所以状态仍然是干净的。
func jump_to(step: int, reason: String = "") -> void:
	print("[Director] jump_to → %s（%s）" % [String(STEP_NAMES.get(step, "?")), reason])
	_go_to(step, true)


# ------------------------------------------------------------------ 迁移内核

func _advance_to(next: int) -> void:
	# 「已确认离开这一步」先于延迟广播：交付后的 loop_delay 是留给患者滑出的，
	# 滑出必须从按下 F 的那一刻开始，而不是等间隔结束（那时已经在待机了）。
	EventBus.step_leaving.emit(int(current_step))

	# 唯一的延迟迁移：交付 → 待机。其余迁移都在按下 F 的那一帧完成。
	var delay: float = loop_delay if next == Step.IDLE else 0.0
	if delay <= 0.0:
		_go_to(next)
		return

	_pending = true
	var gen := _gen
	var timer := get_tree().create_timer(delay)
	timer.timeout.connect(func() -> void:
		if gen != _gen:
			return  # 这段时间里有人 reset() 过，本次迁移作废
		_pending = false
		_go_to(next)
	)


func _go_to(step: int, force: bool = false) -> void:
	var prev: Step = current_step
	if prev == step and not force:
		return

	_exit_hooks(prev)
	current_step = step

	if current_step == Step.IDLE:
		# 待机 = 干净状态。进入待机就意味着上一轮的一切必须已经清空。
		# 把清理绑在「进入待机」而不是「交付完成」上，是为了让 reset()
		# 与正常循环走同一条代码路径 —— 两条路径迟早会走岔。
		_cleanup_round()

	_enter_hooks(current_step)
	EventBus.step_changed.emit(int(current_step), {"from": int(prev)})


func _cleanup_round() -> void:
	_gen += 1
	_pending = false
	_checked_idx.clear()
	EventBus.round_reset.emit()


# ---------------------------------------------------------------- 步骤钩子

## 进入某一步时要发生的事（T8.3）
func _enter_hooks(step: int) -> void:
	match step:
		Step.IDLE:
			# 屏幕回到「等待患者」。清单与药盒由 round_reset 处理。
			EventBus.screen_content_changed.emit(&"idle")
		Step.PATIENT_ARRIVE:
			# 这一步不是玩家按出来的，需要一个提示告诉他患者到了
			EventBus.toast.emit("患者已就位 · 请接单")
		Step.PICK_DRUGS:
			# 需求 5-3：接单并扫描 → 屏幕显示处方。
			# 处方在「扫描完成」这一刻才广播，而不是接单那一刻 ——
			# 清单与屏幕同时出现，观众看到的是因果，不是两件先后无关的事。
			_checked_idx.clear()
			_publish_prescription()
			EventBus.toast.emit("请转身取药")
		Step.DELIVER:
			EventBus.screen_content_changed.emit(&"checkout")
		_:
			pass


## 离开某一步时要发生的事。
##
## M8 阶段这里是空的，而且是有意的：退出某一步的后果已经由两处承担 ——
##   Interactable.required_step 让上一步的物件自动失效（不需要谁去关）；
##   M9 订阅 step_changed，在离开 DELIVER 时让患者滑出。
## 保留这个调用点，是为了 M11 的节奏校准（比如退出取药时补 0.2 s 停顿）有地方落，
## 不用回头改迁移内核。
func _exit_hooks(_step: int) -> void:
	pass


func _publish_prescription() -> void:
	if prescription == null:
		push_error("[Director] 处方为空，取药步骤无法初始化清单")
		EventBus.toast.emit("处方数据缺失")
		return
	EventBus.prescription_updated.emit(prescription)


# ------------------------------------------------------------ 清单联动（T8.3）

## 取药步的结束条件是「清单勾满」，不需要玩家额外按一次 F。
## 把这条规则放在 Director 而不是 M10，是因为它属于流程定义（第 4 步怎么算完），
## 不是业务动作（某一盒药怎么飞）。M10 只负责发 checklist_toggled。
func _on_checklist_toggled(index: int, checked: bool) -> void:
	if checked:
		_checked_idx[index] = true
	else:
		_checked_idx.erase(index)

	if current_step != Step.PICK_DRUGS or prescription == null:
		return
	if _checked_idx.size() >= prescription.drug_count():
		request(&"pick_done")


func _blocked_text(action: StringName) -> String:
	var label := String(ACTION_LABELS.get(action, String(action)))
	return "现在不需要「%s」，当前是「%s」" % [label, step_name()]
