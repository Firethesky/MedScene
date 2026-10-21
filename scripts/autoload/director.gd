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

## 阶段（M14）。与 `Step` **正交**：步骤回答「走到哪一步」，阶段回答「流程在不在跑」。
##
## 为什么复盘不做成第 9 步：需求 §4.1 要求 8 步不删不改，做成 Step.REVIEW 会让
## 步骤条变 9 格，`verify_m8/m10/m12` 的「8 步不重复、走完回 IDLE」当场失效，
## 观众还会以为「9/9 之后还有操作」。
##
## 复盘的时机是**回到待机之后**（DESIGN_V2 §6-11）：患者已离场、药盒已回柜、
## 屏幕已复位。所以复盘期间 `current_step` 是 IDLE，步骤条显示 1/8 —— 这不是瑕疵，
## 是「本轮已结束」的正确表达。Phase 的作用也从「保住 8/8」变成
## 「防止在复盘页背后开始下一轮」。
enum Phase {
	RUNNING = 0,  ## 正常流程，交互按 required_step 门禁
	REVIEW = 1,   ## 复盘页接管：所有流程动作失效，只接受 dismiss_review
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
## M14 新增 `in_place`：**接受但不迁移**的动作。交付步有两个可做的事 ——
## 告知用药（可选）与交付（必做）。告知做完了仍停在 DELIVER，
## 所以它不能写进 `accept`；但「哪一步能做什么」仍然只写在迁移表里，
## 不会散到业务层去（第一轮「流程只走 request()」的约定保住了）。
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
		"in_place": [&"counsel"],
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
	&"counsel": "告知用药",
	&"dismiss_review": "关闭复盘",
}

const DEFAULT_RX_PATH := "res://resources/data/rx_demo.tres"

## 复盘规则表路径（M19 起由本文件持有）。
##
## 放在 Director 而不是让复盘页自己 load：与 `DEFAULT_RX_PATH` 同一理由 ——
## 「换一张规则表 = 换一个路径」，这个路径只该有一处。
## 面板不认识 Resource 类型，只读 `review_rules` 的三个查询方法。
const REVIEW_RULES_PATH := "res://resources/data/review_rules.tres"

## 交付完成后的循环间隔（秒），T8.5 的「间隔可调」就是这一项。
## 留这段时间给患者滑出；调成 0 就是立刻开始下一轮。
##
## M11 校准：2.5 → 3.0。约束是 **必须大于 PatientStage.slide_out_time（1.5 s）**，
## 否则患者还没走出画面，下一轮已经开始叫号 —— 验收里有一条断言专门盯这个。
##
## M14：**保持 3.0 不降**。DESIGN_V2 初稿曾打算把它降到 0.6（理由：复盘页接管了
## 收尾时间），但复盘改成「回到待机之后才开」之后，这段间隔重新变成患者滑出的唯一窗口，
## 降下去就会在患者走到一半时 round_reset 把他抹掉。§5.3-C2 因此整条作废。
const LOOP_DELAY := 3.0

## 回到待机后延迟多久打开复盘页（秒）。
##
## 不是 0：`round_reset` 会重建药盒、清清单、让屏幕复位，这些都在同一帧发生。
## 立刻开页会让观众看到「画面跳了一下 + 卡片已经盖上来」，0.4 s 让复位落定。
const REVIEW_DELAY := 0.4

## 复盘页最短停留（毫秒）。只做防抖，不再承担「等患者走完」——
## 那件事已经由 LOOP_DELAY 保证。0.3 s 挡住「连按两下 F」的第二下。
const MIN_REVIEW_MS := 300

## 当前步骤
var current_step: Step = Step.IDLE

## 当前阶段（M14）。RUNNING 时按迁移表走；REVIEW 时流程冻结
var phase: Phase = Phase.RUNNING

## 本轮处方（M7）。进入 PICK_DRUGS 时广播给清单与显示器。
## 换处方走 set_prescription()，不要把路径写死在业务代码里。
var prescription: Prescription

## 复盘规则表（M13 数据，M19 消费）。复盘页只读它，不自己加载 ——
## 规则表是「内容」，不是「面板配置」。
var review_rules: ReviewRuleSet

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

## 本轮事实记录（M14）。由本文件写入，**不自己连信号**（理由见 RoundRecord 注释）
var _record := RoundRecord.new()

## 上一轮已定格的记录，复盘页读它。
## 必须与 `_record` 分开：否则下一轮一开始就把复盘页要看的数据覆盖了 ——
## 表现是「复盘页内容在下一次叫号后突然清空」，而那一刻页面可能还开着。
var _last_record: RoundRecord

## 本轮正常结束、复盘尚未打开。reset() 会清掉它，
## 避免「复位后 0.4 s 又弹出上一轮的复盘」。
var _review_pending := false

## 复盘页打开的毫秒时刻，用于最小停留防抖
var _review_opened_msec := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	EventBus.checklist_toggled.connect(_on_checklist_toggled)
	# M12：R 键复位。演示现场讲错一步或想重来时用，不必重启程序
	EventBus.reset_requested.connect(reset)
	prescription = load(DEFAULT_RX_PATH) as Prescription
	if prescription == null:
		push_error("[Director] 无法加载默认处方 %s" % DEFAULT_RX_PATH)
	review_rules = load(REVIEW_RULES_PATH) as ReviewRuleSet
	if review_rules == null:
		push_error("[Director] 无法加载复盘规则表 %s" % REVIEW_RULES_PATH)
	print("[Director] ready, step=%s, rx=%s" % [
		String(STEP_NAMES.get(current_step, "?")),
		prescription.patient_id if prescription != null else "null"])


# ------------------------------------------------------------------ 对外接口

## 提交一个动作，由 Director 裁决是否推进流程。
##
## 返回值语义（M14 起）：
##   true  = **动作被接受**（可能迁移、可能原地生效、可能排入延迟迁移）
##   false = 被拒绝，调用方不该假设世界发生了变化
##
## 三种结果的分辨看 `current_step` 与 `is_pending()`，不要看返回值 ——
## 告知是「接受但不迁移」，返回值必然为 true 而步骤不动。
##
## 唯一的推进入口。M10 的业务回调、M9 的滑入完成、验收脚本都走这里。
func request(action: StringName) -> bool:
	# 复盘阶段：流程冻结，只接受关闭复盘。
	# 注意 current_step 此时是 IDLE —— 没有这道闸，复盘页背后按 F 会直接叫下一位患者，
	# 观众还在看复盘，场景已经开始了下一轮。
	if phase == Phase.REVIEW:
		if action == &"dismiss_review":
			return dismiss_review()
		EventBus.step_blocked.emit("请先关闭本轮复盘")
		return false

	if _pending:
		# 延迟迁移进行中：此时任何动作都不该推进流程。
		# 否则「交付后连按 F」会让下一轮提前开始，讲解节奏被打断。
		EventBus.step_blocked.emit("正在切换，请稍候")
		return false

	var row: Dictionary = FLOW.get(current_step, {})
	if row.is_empty():
		return false

	var accept: Array = row["accept"]
	if accept.has(action):
		if action == &"deliver":
			_record.delivered = true
		_advance_to(int(row["next"]))
		return true

	# 第二分支：接受但不迁移（M14）。先查 accept 再查 in_place，
	# 「结束这一步」的优先级永远高于「在一步之内做点别的」。
	var in_place: Array = row.get("in_place", [])
	if in_place.has(action):
		return _apply_in_place(action)

	EventBus.step_blocked.emit(_blocked_text(action))
	return false


## 原地生效的动作。当前只有「告知用药」一条。
##
## 记录事实 + 广播，**不认识任何 UI** —— 交代面板由 M19 订阅 `counsel_requested` 打开。
## 重复请求是安全的：面板会被再次打开（讲解时想再看一遍是合理动作），
## `counseled` 已经是 true，不会重复计数。
func _apply_in_place(action: StringName) -> bool:
	match action:
		&"counsel":
			_record.counseled = true
			EventBus.counsel_requested.emit()
			return true
		_:
			return false


## 当前步骤允许的动作集合（T8.2 的「可用交互集」）
##
## 复盘期间返回空：不是「不让推进」那么简单 —— `StepProxy._extra_available()`
## 用它决定要不要显示「按 F · xxx」。复盘页开着时屏幕上还飘着「按 F · 叫号」，
## 比按下去被拒更糟。
func allowed_actions() -> Array:
	if phase == Phase.REVIEW:
		return []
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
	# 复盘页开着时按 R：关页、丢记录、回待机。
	# 面板订阅 review_dismissed 自行关闭 —— Director 不持有它的引用。
	_last_record = null
	_review_pending = false
	_close_review()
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

	# 只有「交付 → 待机」这一条是正常结束，才可能开复盘。
	# 写在 _advance_to 而不是 _go_to：_go_to 也会被 reset()/jump_to() 调用，
	# 那两个入口都不该弹出复盘页。
	if current_step == Step.DELIVER and next == Step.IDLE:
		_review_pending = true

	# 唯一的延迟迁移：交付 → 待机。其余迁移都在按下 F 的那一帧完成。
	var delay: float = loop_delay if next == Step.IDLE else 0.0
	if delay <= 0.0:
		if next == Step.IDLE:
			_archive_round()
		_go_to(next)
		return

	_pending = true
	var gen := _gen
	var timer := get_tree().create_timer(delay)
	timer.timeout.connect(func() -> void:
		if gen != _gen:
			return  # 这段时间里有人 reset() 过，本次迁移作废
		_pending = false
		if next == Step.IDLE:
			# **先定格再清场**。顺序反过来，`_cleanup_round` 之后 `_record` 已是新的空记录，
			# 复盘页会读到「什么都没做」——表现为永远显示「本轮全部合规」。
			_archive_round()
		_go_to(next)
	)


## 把本轮记录定格为「上一轮」，并起一条新记录。
##
## 定格点必须在「进入待机」这一刻：更早（交付按下时）会漏掉交付飞行期间的事实，
## 更晚（复盘打开时）记录已经被下一轮污染。
func _archive_round() -> void:
	_last_record = _record
	_record = RoundRecord.new()


func _go_to(step: int, force: bool = false) -> void:
	var prev: Step = current_step
	if prev == step and not force:
		return

	# 复盘页开着时发生非待机迁移 —— 只可能是 jump_to/reset 这类调试入口
	# （正常流程被 request() 的 Phase 闸拦住，进不来）。直接收页：
	# 否则 phase 停在 REVIEW，InputRouter 会一直不转发 F，看起来像「键盘坏了」。
	if step != Step.IDLE and phase == Phase.REVIEW:
		_last_record = null
		_close_review()

	_exit_hooks(prev)
	current_step = step

	if current_step == Step.IDLE:
		# 待机 = 干净状态。进入待机就意味着上一轮的一切必须已经清空。
		# 把清理绑在「进入待机」而不是「交付完成」上，是为了让 reset()
		# 与正常循环走同一条代码路径 —— 两条路径迟早会走岔。
		_cleanup_round()

	_enter_hooks(current_step)
	EventBus.step_changed.emit(int(current_step), {"from": int(prev)})

	# 复盘在**回到待机之后**才开（DESIGN_V2 §6-11）：此刻患者已滑出、药盒已回柜、
	# 屏幕已复位。延迟 REVIEW_DELAY 是为了让 round_reset 的画面变化落定再盖卡片。
	# `_gen` 在 _cleanup_round 里已经递增，所以复位会自然作废这个协程。
	if current_step == Step.IDLE and _review_pending and _last_record != null:
		_review_pending = false
		_schedule_review()


func _cleanup_round() -> void:
	_gen += 1
	_pending = false
	_checked_idx.clear()
	# 本轮记录也要换新。正常循环里 `_archive_round()` 已经在 `_go_to(IDLE)` 之前
	# 把它定格到 `_last_record`，这里换新是空操作式的保险；
	# **`reset()` 不走归档**（记录被直接丢弃），少了这一行，复位后的新一轮会
	# 继承上一轮的 `counseled / picked / delivered` ——
	# 表现是「复位后跳过告知，复盘仍显示本轮全部合规」。
	# 这条是 M19 验收发现的（M14 的断言没覆盖复位后的记录状态）。
	_record = RoundRecord.new()
	EventBus.round_reset.emit()


# ---------------------------------------------------------------- 复盘（M14）

## 复盘页是否接管中。M19 与验收脚本用它判断，不要直接读 `phase` 的整数
func is_review_open() -> bool:
	return phase == Phase.REVIEW


## 本轮已定格的记录（复盘页读这个）。没有则为 null
func last_record() -> RoundRecord:
	return _last_record


## 当前进行中的记录（调试与验收用）
func current_record() -> RoundRecord:
	return _record


## 打开复盘页。正常路径由 `_schedule_review()` 调；验收脚本可直接调来跳过等待。
##
## 没有定格记录时不开 —— 那种情况只可能是「复位后硬开」，
## 打开一个空的复盘页比不开更糟。
func enter_review() -> void:
	if phase == Phase.REVIEW or _last_record == null:
		return
	phase = Phase.REVIEW
	_review_opened_msec = Time.get_ticks_msec()
	EventBus.review_requested.emit(_last_record)


## 关闭复盘页。返回 false 表示没关（不在复盘阶段，或还在最小停留窗口内）。
##
## 最小停留只做防抖：玩家连按两下 F，第二下不该把刚打开的页面关掉。
## 0.3 s 足够挡住手速，又不影响真实阅读（讲解要几十秒）。
func dismiss_review() -> bool:
	if phase != Phase.REVIEW:
		return false
	if Time.get_ticks_msec() - _review_opened_msec < MIN_REVIEW_MS:
		EventBus.step_blocked.emit("先看一眼本轮复盘")
		return false
	_last_record = null
	_close_review()
	return true


## 无条件关闭（reset 走这条）。不发 blocked 提示 —— 复位是应急动作，不该再教育玩家
func _close_review() -> void:
	if phase != Phase.REVIEW:
		return
	phase = Phase.RUNNING
	EventBus.review_dismissed.emit()


## 延迟 REVIEW_DELAY 后开页。
##
## 用 `_gen` 作废而不是持有 Timer 节点：复位会递增 `_gen`，
## 这条协程醒来发现代数变了就直接退出 —— 与 `_advance_to` 的延迟迁移同一套闸。
##
## 还要校验 `current_step == IDLE`：玩家可能在 0.4 s 内就叫了下一轮
## （验收脚本与「快速演示」都会这样）。此时复盘页不该再冒出来盖住第二步，
## 而且它一旦打开，Phase 闸会把整轮后续动作全部拒掉 —— 表现为「第二轮交付按不动」。
func _schedule_review() -> void:
	var gen := _gen
	await get_tree().create_timer(REVIEW_DELAY).timeout
	if gen != _gen or phase == Phase.REVIEW or current_step != Step.IDLE:
		return
	enter_review()


## M14 过渡兜底：复盘页还没有面板（M19 未落地）时，让 F 能关掉它。
##
## M19 的面板会 push_ui_lock 并在自己的 `_unhandled_input` 里消费 F，
## 那时 `is_ui_locked()` 为真、且事件已被标记处理，这段不会生效。
## 保留它是为了让 dev 场景与验收脚本在没有面板的阶段也能跑完一轮又一轮。
##
## 为什么不用 EventBus.interact_requested：那条路是「转发给 Interactor」，
## 没有消费语义，同一个 F 会既关页又触发交互（顺序还不可控）。
func _unhandled_input(event: InputEvent) -> void:
	if phase != Phase.REVIEW:
		return
	if not event.is_action_pressed("interact"):
		return
	if InputRouter.is_ui_locked():
		return
	if dismiss_review():
		get_viewport().set_input_as_handled()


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
			# M21 集成验收补：**M8 接流程时漏了这一行**。
			#
			# 显示器靠 `prescription_updated` 也能切到处方态（MonitorScreen 的
			# `_on_prescription` 直接调 `_show_prescription`），所以画面看起来是对的 ——
			# 但 `screen_content_changed` 这条「态」通道少了 `prescription`，
			# 于是任何订阅态变化的模块都会漏掉接单扫描这一次。M20 的扫描音效就漏了。
			#
			# 为什么 M6 没发现：它直接 `emit_signal("screen_content_changed", &"prescription")`
			# 来验显示器的响应，测的是「显示器认得这个 id」，不是「流程真的发了这个 id」。
			# 部件级断言与系统级断言的差别，就在这一行上。
			EventBus.screen_content_changed.emit(&"prescription")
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

	# 事实记录跟着走：取了几盒 = 勾了几项。
	# 用 size 而不是自增 —— 「勾了又取消」时自增会算多（M8 的同一个坑）。
	_record.picked = _checked_idx.size()

	if current_step != Step.PICK_DRUGS or prescription == null:
		return
	if _checked_idx.size() >= prescription.drug_count():
		request(&"pick_done")


func _blocked_text(action: StringName) -> String:
	var label := String(ACTION_LABELS.get(action, String(action)))
	return "现在不需要「%s」，当前是「%s」" % [label, step_name()]
