class_name RxPaperHit
extends Interactable
## 纸质清单的命中代理（M24 · T24.3）
##
## **为什么不是 `StepProxy`**：纸在第 5 步要分辨「桌面」与「举起」两个子态 ——
## 桌面态按 F 是「举起来」，举起态按 F 是「放下」。
## `StepProxy` 的表是「步骤 → 动作」，一步只能映射一个动作，表达不了子态；
## 而给 Director 加一个 `lift_rx` 动作会把纯界面状态塞进迁移表。
## 所以这里是一个薄代理：只做三件事 —— 可用性、提示文案、转交给 RxPaper。
##
## **节点位置**：它必须是 `Station` 的直接子节点、名字固定为 `RxPaperHit`。
## 理由不是洁癖：`verify_m8/m10/m11/m12/m14/m16` 都按
## `Station.get_node_or_null("RxPaperHit")` 取它，StepGuide 也按名字找。
## 挂到 RxPaper 下面会让 6 个既有脚本同时失效。
## 纸移动时由 `RxPaper._sync_hit()` 把它搬过去。

## 纸本体（RxPaper）。由 Station 在建好两边之后调用 bind()
var paper: Node3D

## 基准自发光强度。与 StepProxy 的同名属性对齐：
## 高亮脉冲叠在它上面，脉冲归零时纸回到基准亮度而不是全黑
var base_energy := 0.0:
	set(v):
		base_energy = v
		if paper != null:
			paper.call("set_glow", v)


func _ready() -> void:
	# 代理体本身不可见，也不需要名称标签：纸就在眼前，再挂一个「纸质清单」牌子是噪音
	id = &"rx_paper"
	prompt_text = "取清单"
	blocked_text = "现在不需要操作纸质清单"
	highlight_energy = 0.9
	super()


## 绑定纸本体。双向关系只在这里建立一次 —— 之后代理不持有 Station，
## 纸也不持有 Station：两者都只认 Director 与彼此
func bind(p: Node3D) -> void:
	paper = p


func _extra_available() -> bool:
	if paper == null:
		return false
	return bool(paper.call("can_interact"))


## 文案随子态变：桌面态是「举起来看」，举起态是「放下」。
## 这两句必须在同一个代理上切换，否则玩家不知道该按哪张纸。
func get_prompt() -> String:
	if paper == null:
		return prompt_text
	return "按 F · %s" % String(paper.call("prompt_now"))


func _on_interact() -> void:
	if paper == null:
		return
	paper.call("on_hit")


## 高亮作用在纸的材质上：代理体不可见，让它自己发光等于没有反馈。
## 脉冲由基类的 `_process` 每帧调到这里，基类的 `set_highlight(false)` 会把能量归零，
## 于是「移开视线」时纸回到基准亮度 —— 与 StepProxy 的行为一致。
func _apply_energy(e: float) -> void:
	if paper != null:
		paper.call("set_glow", base_energy + e)
