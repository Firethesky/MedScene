extends Node
## 流程导演（Autoload: Director）
##
## 8 步流程的唯一定义处。任何模块都不自行判断「现在该做什么」，统一询问 Director。
##
## M1 阶段：空壳 —— 只定义步骤枚举与当前状态，迁移表与 on_enter/on_exit 钩子
## 由 M8 实现（T8.1–T8.5）。此处提前定义枚举是为了让 M5/M6/M9 的信号签名稳定。

## 事件链 8 个环节（对应 REQUIREMENTS.md §5）
enum Step {
	IDLE = 0,            ## 0 待机：等待叫号
	CALL_PATIENT = 1,    ## 1 叫号
	PATIENT_ARRIVE = 2,  ## 2 患者滑入窗口前
	SCAN_RX = 3,         ## 3 接单扫描 -> 屏幕显示处方
	PICK_DRUGS = 4,      ## 4 转身取药，清单逐项打勾（2-3 次）
	PLACE_ON_SCANNER = 5,## 5 药品放入扫描区
	CHECKOUT_SCAN = 6,   ## 6 扫描出库
	DELIVER = 7,         ## 7 交付患者
}

## 当前步骤
var current_step: Step = Step.IDLE

## 步骤展示名，供 UI 与调试输出使用（M6/M8 使用）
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


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	print("[Director] ready, step=%s" % STEP_NAMES.get(current_step, "?"))


## 全状态复位（M8 的 T8.4 实现）
## 循环演示中 90% 的现场翻车来自「第二轮状态没清干净」：
## 上一轮的药盒还躺在扫描区、清单还勾着、患者还站着。
## 因此 reset() 从 M1 就是一等公民，不允许留到最后补。
func reset() -> void:
	current_step = Step.IDLE
	print("[Director] reset() —— 具体实现见 M8")
