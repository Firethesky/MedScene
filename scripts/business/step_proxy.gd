class_name StepProxy
extends Interactable
## 步骤代理（M10 · T10.1–T10.7）
##
## 一个物件在不同步骤做不同的事 —— 扫描仪先扫处方、后扫出库，
## 但「对准 + 提示 + 按 F」的契约必须完全一致（需求 8：所有 3D 交互无例外）。
## 所以不给扫描仪挂两个碰撞体（那样射线会命中不可用的那个，按 F 只弹 toast），
## 而是让**一个**代理持有「步骤 → 动作」的表，按当前步骤查表。
##
## 为什么不是每个物件一个脚本：8 个动作里有 5 个只是「提交一个动作名」。
## 写成 5 个文件只会让「这一步到底做什么」散落在五处；表放在 station.gd 里，一眼看完。

## 按下（无论 Director 是否接受）。M31 用它出「咔哒」——
## 按键音属于「手指按下去」这个动作，不属于「广播开始」，所以发射点在 request 之前。
signal pressed

## step:int -> StringName，交给 Director.request() 的动作名
var actions: Dictionary = {}
## step:int -> String，HUD 上「按 F · xxx」的后半句
var prompts: Dictionary = {}

## 高亮作用在**设备本身的材质**上，而不是代理体自己的面片 ——
## 代理体是不可见的，让它自己发光等于没有反馈。观众该看到「扫描仪在亮」，
## 而不是「扫描仪上贴了张会亮的纸」。
var glow_material: StandardMaterial3D

## 基准亮度。station 按步骤设置（待机时叫号面板亮、叫过之后暗），
## 扫描时用 Tween 打上去形成闪光。
##
## 用 setter 而不是直接暴露字段：Tween 写的是这个属性，
## 而材质是否立刻跟着变取决于「此刻有没有被对准」——
## 没对准时没有 _process 在写材质，必须由 setter 补上。
var base_energy := 0.0:
	set(v):
		base_energy = v
		if glow_material != null and not _highlighted:
			glow_material.emission_energy_multiplier = v


## 可用 = 「这一步有这个物件的动作」**且**「这个动作此刻被允许」。
##
## 第二个条件不是多余的：`intercept` 在迁移表里存在，但姓名相符时被
## `Director._guard()` 拒掉（M22）。只看第一步的话，相符轮次里喇叭照样会亮、
## 照样被吸附、照样显示「按 F · 劝离」—— 玩家按下去才被告知「现在不需要」。
## 需求 §6.2 / 验收 ① 要的正是「相符时它根本不出现」，所以必须问同一个守卫。
##
## 走 `is_action_allowed()` 而不是自己判断 `name_match`：守卫只有一处定义，
## 物件侧加第二份判断就等着两边不一致。
func _extra_available() -> bool:
	var step: int = int(Director.current_step)
	if not actions.has(step):
		return false
	return Director.is_action_allowed(actions[step])


## 名称标签默认取物件名（"处方单"），而提示取动作名（"按 F · 接单"）——
## 这两句在 StepProxy 里刚好分别对应 prompt_text 与 get_prompt()。
## 不在这里赋值的话，每个代理都要在 station 里重复写一次 label_text。
func _ready() -> void:
	if label_text.is_empty():
		label_text = prompt_text
	super()


## 当前步骤用不到这个物件时，只显示物件名，**不显示「按 F」** ——
## 让人以为能按、按下去却弹「现在不需要」，比直接不提示更糟。
##
## M26：判断条件从「这一步有没有映射」收紧到「这个动作此刻允不允许」。
## 喇叭在 `VERIFY_ID` 有映射，但姓名相符时 `intercept` 被守卫拒掉 ——
## 只看映射的话，相符轮次里它会理直气壮地显示「按 F · 劝离患者」，
## 玩家按下去才被告知「现在不需要」。验收 ① 要的正是「根本不出现」。
func get_prompt() -> String:
	var step: int = int(Director.current_step)
	if prompts.has(step) and is_available():
		return "按 F · %s" % String(prompts[step])
	return prompt_text


func _on_interact() -> void:
	var step: int = int(Director.current_step)
	if actions.has(step):
		# 先发声再裁决：按下的那一下已经发生了，被守卫拒掉也不该「没响」
		pressed.emit()
		Director.request(actions[step])


## 覆盖基类的脉冲实现：基类改的是代理体自己的材质，这里改的是设备材质。
## 脉冲叠在基准亮度上，脉冲归零时设备回到基准值，而不是全黑。
func _apply_energy(e: float) -> void:
	if glow_material == null:
		return
	glow_material.emission_energy_multiplier = base_energy + e
