class_name RoundIdentity
extends RefCounted
## 本轮患者身份（M23 · T23.1）
##
## 每轮进入 `CALL` 的那一刻掷一次（需求 §4.1）。为什么不是每个患者一个静态资源：
## 第三轮要求「模型 / 姓名 / 年龄各自随机 + 1/2 概率身份不符」，
## 静态 `.tres` 只能表达固定值；而身份又必须能在 R 之后重掷。
##
## 为什么是 `RefCounted` 而不是 Node：它不参与场景树，也不发信号。
## 广播由 `Director` 负责（`EventBus.round_identity_ready`）——
## 与 `RoundRecord` 同一个理由：RefCounted 去 connect Autoload 会被持有 Callable，
## 跨轮次泄漏。
##
## **系统名与纸面名是两个字段，不是「名字 + 是否相符」两个状态。**
## 需求 §3.2 的拦截分支要求玩家把纸上的名字和屏幕上的名字对上；
## 若只存一个名字加一个 bool，M24 的纸面渲染就得在 UI 层反推「不符时该显示谁」——
## 那是把内容逻辑塞进界面。两个字段各自都是「可以直接印出来的字符串」。

## 模型下标（0..model_count-1）。M30 之前没有模型可加载，只做选择与记录；
## M30 用它去 `patient_models.tres` 查节点路径。
var model_index := 0
## 系统名（叫号面板显示的那个）。姓 + 名
var name := ""
## 纸面名（处方单上印的那个）。相符时等于 `name`，不符时是另一个名字
var paper_name := ""
## 年龄。落在该模型的年龄带内（A7）
var age := 0
## 纸面名与系统名是否一致。拦截动作的守卫读它
var name_match := true
## 处方编号（与 `Prescription.patient_id` 同源），面板与复盘页都用它对齐轮次
var rx_no := ""


## 数据是否可用。缺任何一个都说明掷点没跑或姓名池为空 ——
## 面板宁可回落到 waiting，也不要显示半条身份。
func is_valid() -> bool:
	return not name.is_empty() and not paper_name.is_empty() and age > 0 \
		and model_index >= 0


## 面板契约（沿用 M7「数据层做适配」的约定：UI 不直接读字段）
func to_identity() -> Dictionary:
	return {
		"id": rx_no,
		"name": name if not name.is_empty() else rx_no,
		"age": age,
	}


## 纸面契约（M24 用）：处方单上该印的那一行
func to_paper() -> Dictionary:
	return {
		"id": rx_no,
		"name": paper_name,
		"age": age,
	}


## 身份不符时，把纸面名改成「另一个名字」。
## 掷点与调试钩子共用这一处 —— 免得两处各自决定「不符时纸上写谁」。
func set_paper_name_other(other: String) -> void:
	paper_name = other
	name_match = paper_name == name


func _to_string() -> String:
	return "RoundIdentity(model=%d, name=%s, paper=%s, age=%d, match=%s)" % [
		model_index, name, paper_name, age, str(name_match)]
