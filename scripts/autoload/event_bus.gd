extends Node
## 全局信号总线（Autoload: EventBus）
##
## 模块之间唯一的通信方式。除 EventBus 与 Director 外，任何节点都不得直接持有
## 其他模块节点的引用 —— 12 个模块互相直连是单人项目最常见的失控点。
##
## M1 阶段：仅建立空壳并声明信号。信号的具体发射方由以下模块接入：
##   - step_changed / step_blocked .... M8 流程导演
##   - prompt_show / prompt_hide ...... M5 交互框架
##   - toast ......................... M5 交互框架 + M6 UI
##   - prescription_updated .......... M7/M8 数据
##   - checklist_toggled ............. M6 UI / M10 业务动作
##   - screen_content_changed ........ M6 UI（显示器 SubViewport）
##   - round_reset ................... M8 流程导演（一轮结束/复位）
##   - step_leaving .................. M8 流程导演（离开某步，早于延迟）
##   - patient_offscreen_changed ..... M9 患者调度（边缘引导）

## 流程步骤发生迁移时发射（M8 接入）
## step: Director.Step 枚举值
## payload: Dictionary，步骤相关的附加数据，无数据时传 {}
signal step_changed(step: int, payload: Dictionary)

## 流程走了分支（第三轮 · 第 5 步的拦截出口）。
##
## 为什么要单独一条信号而不是从 step_changed 里猜：拦截会回到 IDLE，
## 与「正常交付回到待机」在 step_changed 上完全一样。
## 复盘（M32）与音效（M31）都需要知道「这一轮是被拦下来的」。
## 玩家在取药步按了扫描台（`checkout`）。M22 起「放入扫描区」不再是独立步骤，
## 药盒的归位与落位音必须由这个动作触发 —— 否则流程能走完，但三盒药会一直留在暂存区。
## M27 会把这里扩成「飞行 → 扫描 → 打包」三段。
signal checkout_started

## 打包开始（M27）。药盒已飞到扫描区、扫描完成，纸袋刚张开。
## M31 的「打包」音效订阅它 —— 与 `checkout_started`（玩家按下那一刻）分开：
## 一个动作走三个阶段，声音要落在「打包」这一段，不是按下的那一下。
signal pack_started

## 打包完成（M27）。此刻药盒已进袋、袋口已折，下一步才允许迁移到交付。
signal pack_finished

## 本轮身份已掷出（M23）。叫号面板、处方单（M24）、患者模型（M30）都订阅它。
## 发出时机是**进入 CALL 的那一帧** —— 早于患者出现，晚于处方加载。
signal round_identity_ready(identity)

signal step_branched(branch: StringName)

## 错药放回柜台（第三轮 · M25 消费）。
## Director 只负责「这一步允许放回」，把盒子飞回格位是 Station 的事。
signal drug_returned()

## 已确认离开某一步，但新步骤尚未进入（M8 提供，M9 使用）
##
## 与 step_changed 的区别在「交付」这一步上才看得出来：
## 交付 → 待机之间有 loop_delay 秒的间隔，step_leaving 在按下 F 的瞬间发，
## step_changed 要等间隔结束。需要「开始收尾动画」的模块（患者滑出）订阅前者，
## 需要「按新步骤刷新界面」的模块订阅后者。
signal step_leaving(step: int)

## 玩家对非当前步骤的物件按下 F（门禁式反馈，M5 接入）
## reason: 展示给玩家的提示文案
signal step_blocked(reason: String)

## 视野对准可交互物 / 移开可交互物（M5 接入）
## text: 提示文案，形如「按 F · 叫号」
signal prompt_show(text: String)
signal prompt_hide()

## 屏幕中上方的短提示（M5/M6 接入）
signal toast(text: String)

## 屏幕字幕（M26 接入，HUD 消费）。
##
## 喇叭只出非语义电子音，**不念字句**（需求 §6.2 / §8.3）——
## 「广播说了什么」由这条字幕表达。与 toast 分开：
## toast 是给玩家看的操作反馈（顶部、短、小），字幕是「场景里的广播内容」
## （底部、大、带引号），两者混用会让观众分不清哪句是系统提示、哪句是剧情。
signal subtitle(text: String, seconds: float)

## 鼠标模式变化（M4 接入）。mode 取 InputRouter.Mode 枚举值：
## 0 = 光标可见（默认），1 = 环顾中（光标锁定）。
## M6 的面板打开/关闭、M5 的提示显隐都订阅这一个信号，避免各自判断 Input.mouse_mode。
signal mouse_mode_changed(mode: int)

## 玩家请求交互（M5 接入）。由 InputRouter 在 F 键按下时分发，
## Interactor 订阅后执行当前对准的物件。
## 为什么走信号而不是让 Interactor 自己读 Input：Interactor 只关心「有人要交互了」，
## 不关心是哪个键；将来换键或加手柄，只改 InputRouter 一处。
signal interact_requested()

## 玩家请求复位（M12 接入）。由 InputRouter 在 R 键按下时分发，Director 订阅后 reset()。
##
## 为什么现在才接：R 键在 M1 就写进了输入映射，但一直没人消费 ——
## 直到 M12 写演示脚本要写「按 R 复位」才发现按下去没反应。
## 演示现场需要这个键：讲错一步、或者想重新开始，不该重启程序。
signal reset_requested()

## 处方数据变更（M7/M8 接入）
signal prescription_updated(prescription)

## 处方清单某一项勾选状态变化（M6/M10 接入）
## index: 清单序号；checked: 是否勾上
signal checklist_toggled(index: int, checked: bool)

## 显示器屏幕内容需要刷新（M6 接入）
## content_id: 由 M6 定义的内容标识
signal screen_content_changed(content_id: StringName)

## 一轮流程结束或被 reset() 中断（M8 接入）
##
## 所有持有「本轮状态」的模块必须在这里把自己还原：清单清空、屏幕复位、
## 患者移除、药盒回柜。Director 不持有任何节点引用，清理只能由各模块自己做。
##
## 为什么不让 Director 挨个调 reset：那样 Director 就得认识 HUD、MonitorDisplay、
## PatientActor、DrugStaging 四个节点，12 个模块互相直连的老路又回来了。
signal round_reset()

## 患者不在画面内时的边缘引导（M9 接入）
## active: 是否显示；side: -1 屏幕左侧，+1 屏幕右侧
##
## 由 PatientStage 每帧判定后**仅在状态变化时**发射 —— 每帧发一次会让 HUD
## 每帧重启淡入动画，提示会闪。
signal patient_offscreen_changed(active: bool, side: int)

## 请求开关某个 UI 面板（M10 接入）
## panel: &"checklist" / &"drug_info"
## passive: true = 只显示、不占 UI 锁 —— 环顾仍然可用
##
## 取药步要用被动模式：清单要看得见（观众得看到逐项打勾），
## 但玩家同时得能转身面向药柜。占锁就转不了身，两个需求直接打架。
signal panel_requested(panel: StringName, open: bool, passive: bool)

## 玩家在交付步选择「告知用药」（M14 接入，M19 消费）
##
## 与 `panel_requested` 分开，因为语义不同：前者是「打开某个已有面板」，
## 这里是「一个流程动作被接受，请把交代内容呈现出来」。
## M19 的交代面板订阅本信号；M14 自己只负责记录事实，不认识任何 UI。
signal counsel_requested()

## 本轮复盘页应当打开（M14 接入，M19 消费）
## record: RoundRecord，本轮事实。**已经定格**，不会被下一轮覆盖。
##
## 时机：回到待机之后（不是交付那一下）。患者已经走完、药盒已回柜、
## 屏幕已复位，复盘是「这一轮结束后的事」，不是「交付的后续动画」。
signal review_requested(record)

## 复盘页已关闭（M14 接入，M19 消费）
##
## 两个来源：玩家关页（`dismiss_review`）与按 R 复位（`reset` 强制关页）。
## 面板只认这一个信号收尾，不需要知道是谁触发的。
signal review_dismissed()

## 患者迈出一步（M31 接入）。
##
## 由 `PatientStage` 按「步幅 / 速度」的节拍发射 —— 不是每帧，也不是固定间隔：
## 滑入 1.8 s 走 2.05 m 时是 0.54 s 一步，把 `slide_in_time` 调快，脚步也跟着密。
## 停下（到位 / 离场结束）就不再发，所以「停下即停」是结构保证，不是约定。
signal patient_step

## 拿起一盒药（M31 接入）。
##
## **不带任何「对不对」的参数**（需求 §8.2「拿对拿错同音」）：
## 接口上就没有这个信息，实现的人想加也加不进去。取错药另有一条 `note_wrong_pick`，
## 那条只写事实、不发声。
signal drug_picked

## 纸质清单落到台面上（M31 接入）。窗台、桌面、返还三条路都用它 ——
## 需求 §8.2 明确「返还清单复用落窗台音」。
signal paper_placed

## 纸质清单开始飞向桌面（M31 接入）。文件里是「唰 + 嗒」两段，
## 与 `RxPaper.move_time`（0.42 s）对齐。
signal paper_flying

## 举起清单细看（M31 接入）
signal paper_lifted

## 按下喇叭按键（M31 接入）。**先响「咔哒」，广播/劝离随后** ——
## 需求 §8.2 要求按键音与广播音区分，两者在时长上差两个数量级。
signal speaker_pressed

## 药品落位完成（M20 接入）
##
## 时机是 `place_time` 结束、扩散环打出之后 —— 不是开始飞的那一刻。
## 音效要跟「落定」对齐：飞行途中响，听起来像盒子在空中有声音。
signal drug_placed()

## 药品交付完成（M20 接入）
##
## 时机是 `deliver_time` 结束、药盒销毁**之前**。放在销毁前是因为
## 那一帧之后就没有「交付」这件事的载体了，晚一帧会变成「什么都没有时响一声」。
signal drug_delivered()

## 步骤指引状态变化（M16 接入，HUD 消费）
##
## active: 是否该显示指引（false = 已对准目标 / 复盘阶段 / 本步无目标）
## side:   0 = 目标在画面内（3D 标记已由 StepGuide 自己画）；-1 左 / +1 右 = 目标在画面外，
##         由 HUD 在屏幕边缘画箭头 + text
## text:   动作文案（「扫描处方」「取药（第 2/3 盒）」），HUD 负责补「◀ 转身 · 」这类方位词
## target_is_patient: 本步目标就是患者本人（CALL）
##
## **target_is_patient 是给 HUD 用的优先级依据**：患者不在画面时 M9 也会发
## `patient_offscreen_changed`，两条引导会指同一个方向。规则是「当前步骤目标 == 患者时，
## M9 的引导不显示」——这条规则必须由同时看得见两条信号的一方执行，那就是 HUD。
## 放在 StepGuide 里执行等于让它替 M9 做决定，是模块越界。
##
## 只在状态变化时发射：每帧发一次会让 HUD 每帧重启淡入，箭头会闪。
signal step_guide_changed(active: bool, side: int, text: String, target_is_patient: bool)


func _ready() -> void:
	# Autoload 节点不应被子节点树的变化影响，保持在根节点下即可。
	process_mode = Node.PROCESS_MODE_ALWAYS
	print("[EventBus] ready")
