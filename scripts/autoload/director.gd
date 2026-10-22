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

## 事件链 8 个环节（第三轮 · REQUIREMENTS_V3 §3.1）
##
## 与 V2 的差别不是「改名」，是**两处结构变化**：
##   1. 第 5 步（核对姓名）有两个出口：放下 → 取药；拦截 → 回待机。
##   2. 第 7、8 步同时活跃：第 8 步是 current，第 7 步是并发格（见 `CONCURRENT`）。
##
## IDLE 仍是 8 步之一（步骤条 1/8）：它是每一轮的起点与终点 ——
## 交付完成 → 患者滑出 → 回到待机 → 等下一次叫号。
enum Step {
	IDLE = 0,        ## 1 待机：等待叫号（每轮起点/终点）
	CALL = 1,        ## 2 叫号：患者开始走向窗口
	ARRIVE = 2,      ## 3 患者就位：走到窗口，把纸质清单放窗台
	TAKE_RX = 3,     ## 4 取清单（即接单）：点窗台上的清单
	VERIFY_ID = 4,   ## 5 核对姓名：举起 → 放下；不符则点喇叭拦截
	PICK = 5,        ## 6 取药：取三盒 → 点扫描台「扫描出库并打包」
	NOTIFY = 6,      ## 7 告知用法（可选，与第 8 步同时亮）
	DELIVER = 7,     ## 8 交付：点患者递药 → 患者离场 → 复盘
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
	Step.CALL: "叫号",
	Step.ARRIVE: "患者就位",
	Step.TAKE_RX: "取清单",
	Step.VERIFY_ID: "核对姓名",
	Step.PICK: "取药",
	Step.NOTIFY: "告知用法",
	Step.DELIVER: "交付",
}

## 并发声明（第三轮 · 关键决定二）。
##
## `current_step` 仍然是**单一值** —— 不变成集合，`request()` / `Phase` /
## `_cleanup_round()` 的全部不变式原样保留。这里只声明「当前步为 K 时，
## 另外哪几步也算活跃」，供 `allowed_actions()` 与步骤条使用。
##
## 第 8 步是 current、第 7 步是并发格：结束本轮的是交付，告知是可选的。
## 反过来写（第 7 步 current、第 8 步并发）会让「没点喇叭就交付不了」或
## 「点完喇叭还要再点一次交付」，两种都不对。
const CONCURRENT := {
	Step.DELIVER: [Step.NOTIFY],
}

## 迁移表（T22.2）。每行 = 当前步骤 → { 动作: 下一步 }。
##
## **`accept` 从「动作数组 + 单一 next」变成「动作 → next 的映射」。**
## 前两轮是单线流程，一个步骤只有一个出口，所以 `accept: [deliver]` + `next: IDLE` 够用。
## 第三轮第 5 步出现了两个出口（正常放下 → 取药；拦截 → 待机），单线结构在这里
## 第一次不成立。把分支写进迁移表，而不是在业务层写 `if name_mismatch`，
## 是保住「流程只走 `request()`」这条铁律的最低成本做法。
##
## 「接受的动作」不是「这一步能交互的所有物件」—— 那是 Interactable.required_step 的事。
## 这里回答的是另一个问题：**哪一件事做完了，这一步才算结束**。
##
## `in_place`：**接受但不迁移**的动作（M14 起）。取药步的「放回柜台」不结束取药，
## 交付步的「告知用药」不结束交付 —— 它们不能写进 `accept`，但「哪一步能做什么」
## 仍然只写在迁移表里，不会散到业务层去。
##
## 两处与方案原文不同，都是实施时发现的（见 DESIGN_V3 §2-M22 实施注）：
##   ① ARRIVE 的出口是 `rx_placed`（清单落窗台，自动），不是 `receive_rx`。
##      方案表把 ARRIVE 与 TAKE_RX 都写成 `receive_rx` —— 一个动作不可能结束两步。
##   ② PICK 的出口直接落到 **DELIVER**，不是 NOTIFY。方案表写「→ 7」，
##      但同一份方案又规定「第 8 步是 current、第 7 步是并发格」，两者矛盾；
##      按并发声明落地，`checkout` 之后 current 必须是 DELIVER。
const FLOW := {
	Step.IDLE: {
		"accept": {&"call": Step.CALL},
	},
	Step.CALL: {
		"accept": {&"patient_arrived": Step.ARRIVE},
	},
	Step.ARRIVE: {
		"accept": {&"rx_placed": Step.TAKE_RX},
	},
	Step.TAKE_RX: {
		"accept": {&"receive_rx": Step.VERIFY_ID},
	},
	Step.VERIFY_ID: {
		"accept": {
			&"paper_down": Step.PICK,
			&"intercept": Step.IDLE,
		},
	},
	# M27：`checkout` 从「接受即迁移」改成「接受但不迁移」。
	#
	# 一个动作要演三段（飞行 0.40 / 扫描 0.50 / 打包 0.60），期间步骤必须还停在
	# 取药 —— 否则玩家按下的瞬间步骤条就跳到交付，而画面上的药盒还在半空。
	# 真正的出口是 `pack_done`：由 Station 在三段动画全部结束后提交。
	# 这样「动画没演完就迁移」在结构上不可能发生，而不是靠时序约定。
	Step.PICK: {
		"accept": {&"pack_done": Step.DELIVER},
		"in_place": [&"return_drug", &"checkout"],
	},
	Step.NOTIFY: {
		# 并发格：没有独立出口。告知用法是 DELIVER 行里的 in_place。
		"accept": {},
	},
	Step.DELIVER: {
		"accept": {&"deliver": Step.IDLE},
		"in_place": [&"counsel"],
	},
}

## 动作的中文名，只用于拒绝时的提示文案
const ACTION_LABELS := {
	&"call": "叫号",
	&"patient_arrived": "患者入场",
	&"rx_placed": "清单落窗台",
	&"receive_rx": "取清单",
	&"paper_down": "放下清单",
	&"intercept": "拦截",
	&"checkout": "扫描出库",
	&"pack_done": "打包完成",
	&"return_drug": "放回柜台",
	&"counsel": "告知用法",
	&"deliver": "交付",
	&"dismiss_review": "关闭复盘",
}

## 清单落窗台到「可点取」之间的间隔（秒）。
##
## M24 会把它换成「患者把清单放到窗台」那段动画的完成回调；
## 在此之前，第 3 步（患者就位）需要一个可见的停留，否则它会在
## `patient_arrived` 的同一帧被跳过，步骤条直接从 2 跳到 4。
const RX_PLACE_DELAY := 0.5

## 姓名池（M23）。与处方分开：处方是「发什么药」，身份是「这一轮是谁」。
const NAME_POOL_PATH := "res://resources/data/name_pool.tres"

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

## 拦截分支的回待机间隔（秒）。比 `LOOP_DELAY` 短，因为这一段没有「交付」：
## 患者只需要滑出画面（1.5 s），然后复盘就该弹出来（需求 §3.2-4「立刻弹复盘页」）。
## 用 3.0 会让观众在空场景前等一秒半，而拦截分支恰恰是最需要「干脆」的一条路。
##
## 取 `minf(loop_delay, 本值)` 而不是直接用它：验收会把 `loop_delay` 压到 0.05，
## 写死 1.8 会让 `verify_m22` 的拦截用例多等 1.75 s × 3 次。
const INTERCEPT_DELAY := 1.8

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

## 姓名池（M23）。掷点用的姓氏/名字/年龄带。
var name_pool: NamePool

## 随机源（M23）。**可注入种子**是这一轮唯一的测试基础设施：
## 1/2 概率意味着任何依赖「本轮姓名不符」的断言，有一半会在正确实现上失败。
## 种子不是洁癖，是让 `verify_m22` 的拦截路径、`verify_m32` 的红条能稳定复现。
var rng := RandomNumberGenerator.new()

## 本轮身份（M23）。进入 CALL 时掷一次，`_cleanup_round()` 清空。
var identity: RoundIdentity

## 打包中（M27）。`checkout` 被接受后置真，`pack_done` 或复位时清掉。
## 放在 Director 而不是 Station：它是**流程状态**（「这一步正在结束中」），
## 与 `_pending` 同一性质；Station 只负责演动画。
var _packing := false

## 本轮正常结束、复盘尚未打开。reset() 会清掉它，
## 避免「复位后 0.4 s 又弹出上一轮的复盘」。
var _review_pending := false

## 复盘页打开的毫秒时刻，用于最小停留防抖
var _review_opened_msec := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	EventBus.checklist_toggled.connect(_on_checklist_toggled)
	# M32：复盘黄条「是否核对了患者姓名」读的是「举起过」，不是「放下过」——
	# 拦截轮不会放下清单（举着纸发现名字不对，直接按喇叭）
	EventBus.paper_lifted.connect(_on_paper_lifted)
	# M12：R 键复位。演示现场讲错一步或想重来时用，不必重启程序
	EventBus.reset_requested.connect(reset)
	prescription = load(DEFAULT_RX_PATH) as Prescription
	if prescription == null:
		push_error("[Director] 无法加载默认处方 %s" % DEFAULT_RX_PATH)
	review_rules = load(REVIEW_RULES_PATH) as ReviewRuleSet
	if review_rules == null:
		push_error("[Director] 无法加载复盘规则表 %s" % REVIEW_RULES_PATH)
	name_pool = load(NAME_POOL_PATH) as NamePool
	if name_pool == null or not name_pool.is_valid():
		push_error("[Director] 姓名池缺失或为空 %s" % NAME_POOL_PATH)
	# 未注入种子时按系统熵初始化；`set_rng_seed()` 会覆盖它
	rng.randomize()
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

	# 第一分支：接受并迁移。`accept` 是「动作 → next」的映射（T22.2），
	# 一步多出口就写在这张表里，业务层不需要知道有几个出口。
	var accept: Dictionary = row.get("accept", {})
	if accept.has(action):
		if not _guard(action):
			EventBus.step_blocked.emit(_blocked_text(action))
			return false
		_apply_facts(action)
		_advance_to(int(accept[action]))
		return true

	# 第二分支：接受但不迁移（M14）。先查 accept 再查 in_place，
	# 「结束这一步」的优先级永远高于「在一步之内做点别的」。
	var in_place: Array = row.get("in_place", [])
	if in_place.has(action):
		if not _guard(action):
			EventBus.step_blocked.emit(_blocked_text(action))
			return false
		return _apply_in_place(action)

	EventBus.step_blocked.emit(_blocked_text(action))
	return false


## 动作守卫（T22.3）：**表里写了，不等于此刻可用。**
##
## 唯一被守卫的动作是 `intercept`（第 5 步的拦截出口）：姓名相符时它不该出现。
## 守卫加在 `allowed_actions()` 这一处，`StepProxy` 的提示、`Interactor` 的吸附、
## `StepGuide` 的目标会同时跟着变 —— 因为它们都问同一个接口。
##
## 不采用「给 Speaker 加 required_round_fact 字段」：那会让「哪一步能做什么」
## 分裂到物件上，第二个人接手时找不到全貌。
func _guard(action: StringName) -> bool:
	match action:
		&"intercept":
			return is_name_mismatch()
		&"checkout":
			# 打包中再按一次扫描台：拒绝（验收 ②）。没有这道闸，
			# 连按会跑两条协程、叠出两个纸袋
			return not _packing
		_:
			return true


## 动作带来的事实记录。与迁移分开：有些动作只记事实不迁移（in_place），
## 有些动作既迁移也记事实（deliver / paper_down）。
func _apply_facts(action: StringName) -> void:
	match action:
		&"paper_down":
			# 放下清单 = 核对过姓名（第三轮没有单独的「核对」按钮）
			_record.id_checked = true
		&"pack_done":
			# 三段动画结束，打包完成 —— 这一下才允许迁移
			_packing = false
		&"deliver":
			_record.delivered = true
		&"intercept":
			# 记在轮次记录里，不记在 Director 的局部变量里：
			# 拦截 → 待机 会在同一帧归档并清场，局部变量活不过那一帧。
			_record.intercepted = true
			EventBus.step_branched.emit(&"intercept")
			# 喇叭只出电子音，说了什么由字幕表达（需求 §6.2）。
			# 文案写在 Director 而不是喇叭里：喇叭是设备，不认识「该说什么」——
			# 与 `_enter_hooks` 里的 toast 同一条理由
			EventBus.subtitle.emit("请这位患者到窗口核对一下信息", 2.6)
		_:
			pass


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
		&"return_drug":
			# 第三轮：错药放回柜台。**不迁移**——取药步还没结束。
			# 具体哪一盒飞回格位由 M25 的 Station 做；Director 只裁决「这一步允许它」。
			EventBus.drug_returned.emit()
			return true
		&"checkout":
			# M27：扫描出库并打包。接受后**不迁移**，只置打包中并广播 ——
			# Station 演完三段动画再提交 `pack_done`。
			# 这里置 `_packing` 是为了让第二次按下被 `_guard()` 拒掉：
			# 否则连按两下会同时跑两条打包协程，纸袋会叠出两个。
			_packing = true
			EventBus.checkout_started.emit()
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
	var out: Array = []
	_collect_actions(int(current_step), out)
	# 并发格也算「此刻能做什么」（T22.3）。第 8 步 current 时第 7 步活跃，
	# 于是「告知用法」在交付之前一直可用，而不是先做完告知才能交付。
	for c: int in CONCURRENT.get(current_step, []):
		_collect_actions(c, out)
	return out


## 把某一步的可接受动作并入集合（去重 + 过守卫）
func _collect_actions(step: int, out: Array) -> void:
	var row: Dictionary = FLOW.get(step, {})
	var accept: Dictionary = row.get("accept", {})
	for a: StringName in accept.keys():
		if _guard(a) and not out.has(a):
			out.append(a)
	for a: StringName in row.get("in_place", []):
		if _guard(a) and not out.has(a):
			out.append(a)


func is_action_allowed(action: StringName) -> bool:
	return allowed_actions().has(action)


## 当前步骤的并发步（没有则为空数组）。步骤条与验收用它表达「两步同时亮」
func concurrent_steps() -> Array:
	var out: Array = []
	for c: int in CONCURRENT.get(current_step, []):
		out.append(int(c))
	return out


## 迁移表里当前步骤的下一步。
##
## 一步多出口时返回**第一个**出口 —— 它只用于调试输出与「下一步大概是哪」的提示，
## 真正的裁决在 `request()` 里按动作查表。需要精确结果时别调它。
func next_step() -> int:
	var accept: Dictionary = FLOW.get(current_step, {}).get("accept", {})
	for a: StringName in accept.keys():
		return int(accept[a])
	return int(current_step)


## 本轮走的分支（&"" = 正常 / &"intercept"）。复盘与验收读它。
##
## 两个来源都要看：本轮进行中读 `_record`，回到待机之后读已归档的 `_last_record`。
## 只看一个的话，复盘页打开时（此时 `_record` 已被换成新记录）永远读到「正常」。
func branch_taken() -> StringName:
	if _record.intercepted:
		return &"intercept"
	if _last_record != null and _last_record.intercepted:
		return &"intercept"
	return &""


## 姓名是否不符。M23 会用 `RoundIdentity.name_match` 替换这个开关；
## 在那之前，验收与 dev 场景靠它驱动第 5 步的拦截出口。
## 本轮纸面名与系统名是否不一致。第 5 步 `intercept` 的守卫读它。
func is_name_mismatch() -> bool:
	return identity != null and not identity.name_match


## 注入随机种子（M23）。同一种子 → 同一串身份，验收靠它复现。
##
## 只改 seed 不改 state：Godot 的 `seed` setter 会同时重置内部状态，
## 所以「设种子后第一次掷点」在任何机器上都相同。
func set_rng_seed(s: int) -> void:
	rng.seed = s


## 掷本轮身份（M23）。进入 `CALL` 的那一刻调用一次。
##
## 三件事各自独立抽：模型 → 年龄（按模型的带）→ 姓名；
## 然后以 1/2 概率决定纸面名是否与系统名一致。
## 「姓名与模型独立」是需求 §7.3 的原文要求，`verify_m23` 有一条断言盯着它。
func roll_identity() -> RoundIdentity:
	var id := RoundIdentity.new()
	id.rx_no = prescription.patient_id if prescription != null else ""
	if name_pool == null or not name_pool.is_valid():
		# 兜底：数据缺失时不崩，但也不会静默给出一个「相符」的假身份
		id.model_index = 0
		id.age = 30
		id.name = "患者"
		id.paper_name = "患者"
		id.name_match = true
		identity = id
		EventBus.round_identity_ready.emit(id)
		push_error("[Director] 姓名池不可用，身份退化为占位值")
		return id

	id.model_index = rng.randi_range(0, name_pool.model_count() - 1)
	var band: Dictionary = name_pool.band_of(id.model_index)
	id.age = rng.randi_range(int(band.get("age_min", 18)), int(band.get("age_max", 65)))
	id.name = _pick_name()
	# 1/2 概率身份不符（需求 §4.1）。用 randf() < 0.5 而不是 randi()%2：
	# 后者在低位随机性差的实现上会出现长串相同值，1000 次抽样会明显偏。
	id.name_match = rng.randf() < 0.5
	id.paper_name = id.name if id.name_match else _pick_name_other(id.name)

	identity = id
	# 复盘要读的是「本轮身份相符吗」，与身份一起落进轮次记录 ——
	# 记录不持有身份对象（RefCounted 不该跨轮次被引用），只留这一个布尔。
	_record.name_match = id.name_match
	EventBus.round_identity_ready.emit(id)
	print("[Director] 身份 model=%d %s %d 岁 · 纸面 %s（%s）" % [
		id.model_index, id.name, id.age, id.paper_name,
		"相符" if id.name_match else "不符"])
	return id


## 抽一个姓名：姓 + 名
func _pick_name() -> String:
	var surname: String = name_pool.surnames[rng.randi_range(0, name_pool.surnames.size() - 1)]
	var given: String = name_pool.given_names[rng.randi_range(0, name_pool.given_names.size() - 1)]
	return surname + given


## 抽一个与 `exclude` 不同的姓名。同名概率 1/192，但重抽一次就能保证不同 ——
## 不重抽的话，「不符」的轮次里纸上可能印着同一个名字，拦截分支就没有依据了。
func _pick_name_other(exclude: String) -> String:
	for i in 8:
		var n := _pick_name()
		if n != exclude:
			return n
	return exclude + "·"   # 极端情况下（池子只有一个名字）也要保证字符串不同


## **仅验收与 dev 场景**：强制本轮姓名是否不符。
## 业务代码不得调用 —— 正式流程里这个值由 `roll_identity()` 掷出来。
##
## ⚠️ 必须同时写 `_record.name_match`。这两处是同一个事实的两个读者：
## `is_name_mismatch()`（守卫与喇叭提示）读身份对象，复盘第 1 项读轮次记录。
## 只改前者会让「强制相符」的轮次在复盘里仍报红 —— M33 的六轮彩排就是这么发现的
## （M26 只断言了守卫，没断言复盘，所以一直没暴露）。
func debug_set_name_mismatch(v: bool) -> void:
	if identity == null:
		roll_identity()
	if v:
		identity.set_paper_name_other(_pick_name_other(identity.name))
	else:
		identity.paper_name = identity.name
		identity.name_match = true
	_record.name_match = identity.name_match


func step_name(step: int = -1) -> String:
	var s: int = int(current_step) if step < 0 else step
	return String(STEP_NAMES.get(s, "?"))


## 是否正在等待一个延迟迁移
func is_pending() -> bool:
	return _pending


## 是否正在打包（M27）。验收与调试读它
func is_packing() -> bool:
	return _packing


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
## 按名字取步骤号（运行期查表）。
##
## 为什么需要它：验收脚本与 dev 场景在 `--script` 模式下**不能写 `Director.Step.PICK`** ——
## 那是编译期常量引用，会强制提前编译 director.gd，而此时 EventBus 等 autoload
## 还没注册，报「Identifier not found: EventBus」，整个 Director 退化成普通 Node，
## 随后满屏的 `Invalid access to property 'current_step'`。
## 走这个方法（运行期 call）既能避免硬编码数字，又不引入编译期依赖。
func step_index(key: String) -> int:
	return int(Step.get(key, -1))


func jump_to(step: int, reason: String = "") -> void:
	print("[Director] jump_to → %s（%s）" % [String(STEP_NAMES.get(step, "?")), reason])
	# 跳步是调试入口，可能从「打包中」跳到别处：不清这个标记，
	# 之后的 `checkout` 会被永远拒掉（表现是「扫描台按不动了」）
	_packing = false
	_go_to(step, true)


# ------------------------------------------------------------------ 迁移内核

func _advance_to(next: int) -> void:
	# 「已确认离开这一步」先于延迟广播：交付后的 loop_delay 是留给患者滑出的，
	# 滑出必须从按下 F 的那一刻开始，而不是等间隔结束（那时已经在待机了）。
	EventBus.step_leaving.emit(int(current_step))

	# 「交付 → 待机」与「拦截 → 待机」都要开复盘（需求 §3.2-4：拦截后立刻弹复盘）。
	# 写在 _advance_to 而不是 _go_to：_go_to 也会被 reset()/jump_to() 调用，
	# 那两个入口都不该弹出复盘页。
	if next == Step.IDLE and (current_step == Step.DELIVER or _record.intercepted):
		_review_pending = true

	# 唯一的延迟迁移：交付 → 待机（拦截也是回待机，但间隔更短）。
	# 其余迁移都在按下 F 的那一帧完成。
	var delay: float = loop_delay if next == Step.IDLE else 0.0
	if next == Step.IDLE and _record.intercepted:
		delay = minf(delay, INTERCEPT_DELAY)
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
	EventBus.step_changed.emit(int(current_step),
		{"from": int(prev), "concurrent": concurrent_steps()})

	# 复盘在**回到待机之后**才开（DESIGN_V2 §6-11）：此刻患者已滑出、药盒已回柜、
	# 屏幕已复位。延迟 REVIEW_DELAY 是为了让 round_reset 的画面变化落定再盖卡片。
	# `_gen` 在 _cleanup_round 里已经递增，所以复位会自然作废这个协程。
	if current_step == Step.IDLE and _review_pending and _last_record != null:
		_review_pending = false
		_schedule_review()


func _cleanup_round() -> void:
	_gen += 1
	_pending = false
	_packing = false
	_checked_idx.clear()
	# 身份随复位清空：每轮叫号时重掷（M23）。清空而不是留着旧值 ——
	# 留着的话，复位后未叫号就能拦截，而且面板会显示上一位患者。
	# 分支事实不在这里清 —— 它在 `RoundRecord` 里，随记录一起归档或丢弃。
	identity = null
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


# ------------------------------------------------------- 取药事实（M25）
#
# 三条都写在 Director 而不是 DrugBox：`RoundRecord` 的唯一写入者必须是一个地方，
# 否则「谁记了什么」要靠翻三个文件才知道。药盒只负责判断「我是不是形似药」。

## 取到一盒形似药（取错）。`picked_wrong` 是**当前手上**的错药数：
## 放回时减一（见 `note_box_returned`）。
##
## 为什么不是「累计取错次数」：需求 §4.2 把「放回后自行再取」写成正常路径，
## 而复盘红条「取错药」针对的是**交付时还拿着错药**。用累计值会让
## 「取错 → 放回 → 取对」这条正确的纠错路径也变红，等于惩罚玩家做对了事。
## 「纠正过几次」由 `returned` 单独记，M32 可以据此给一条非红条目。
func note_wrong_pick() -> void:
	_record.picked_wrong += 1


## 放回柜台（`return_drug` 被接受之后）
func note_box_returned(is_decoy: bool) -> void:
	_record.returned += 1
	if is_decoy:
		_record.picked_wrong = maxi(0, _record.picked_wrong - 1)


## 对准药盒（= 核对过药品名，需求 §4.3 的「可选核对」）。
## 去重：同一盒被反复扫过只算一次
func note_name_checked(index: int) -> void:
	if not _record.drug_name_checked.has(index):
		_record.drug_name_checked.append(index)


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
		Step.CALL:
			# 每轮叫号时掷一次身份（需求 §4.1）。必须在患者出现之前完成 ——
			# 面板在 ARRIVE 才切到患者态，读的是这里掷出来的结果。
			roll_identity()
			EventBus.toast.emit("叫号中 · 患者正在走来")
		Step.ARRIVE:
			# 第 3 步不是玩家按出来的：患者走到窗口，把清单放窗台。
			# M24 之前没有「放纸」动画，用一个 0.5 s 的停留代替 ——
			# 否则这一步会在 patient_arrived 的同一帧被跳过，步骤条从 2 直接跳到 4。
			EventBus.toast.emit("患者已就位 · 请取窗台上的清单")
			_schedule_rx_placed()
		Step.TAKE_RX:
			# 接单 = 处方到手。处方在这一刻广播，而不是取药步：
			# 第三轮的清单是纸，显示器要在接单时就显示处方明细。
			_publish_prescription()
			EventBus.screen_content_changed.emit(&"prescription")
			EventBus.toast.emit("点清单举起 · 核对姓名")
		Step.PICK:
			_checked_idx.clear()
			EventBus.toast.emit("取三盒药 · 点扫描台出库打包")
		Step.DELIVER:
			EventBus.screen_content_changed.emit(&"checkout")
			EventBus.toast.emit("可点喇叭告知用法 · 点患者交付")
		_:
			pass


## 清单落窗台（第 3 步的出口）。M24 会把它换成放纸动画的完成回调。
##
## 用 `_gen` 作废而不是持有 Timer：复位会递增 `_gen`，
## 这条协程醒来发现代数变了就直接退出 —— 与延迟迁移、复盘延迟同一套闸。
func _schedule_rx_placed() -> void:
	var gen := _gen
	await get_tree().create_timer(RX_PLACE_DELAY).timeout
	if gen != _gen or current_step != Step.ARRIVE:
		return
	request(&"rx_placed")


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


## 举起清单 = 看过姓名（M32）。只记事实，不做判断
func _on_paper_lifted() -> void:
	_record.paper_lifted = true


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

	# v2 事实（M23）：取到的是**真药**才进 `picked_correct`。
	# 形似药在 M25 之前不可取，所以这里暂时等价于「取了哪几盒」；
	# M25 会在这个信号之外单独记 `picked_wrong`。
	if checked and not _record.picked_correct.has(index):
		_record.picked_correct.append(index)
	elif not checked:
		_record.picked_correct.erase(index)

	# 第三轮：**勾满不再推进**。第 6 步的结束动作是「扫描出库并打包」（`checkout`），
	# 不是「三盒都拿了」。清单在 V3 里也不打勾（只显示），
	# 这个计数只为复盘与调试面板保留。
	if current_step == Step.PICK and prescription != null \
			and _checked_idx.size() >= prescription.drug_count():
		EventBus.toast.emit("三盒已取 · 点扫描台出库")


func _blocked_text(action: StringName) -> String:
	var label := String(ACTION_LABELS.get(action, String(action)))
	if action == &"checkout" and _packing:
		return "正在打包，请稍候"
	return "现在不需要「%s」，当前是「%s」" % [label, step_name()]
