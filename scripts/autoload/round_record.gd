class_name RoundRecord
extends RefCounted
## 本轮事实记录（M14 · T14.3）
##
## **只存事实，不存判断。** 这里没有「合规 / 失误」字段，也没有分数 ——
## 判断交给 `ReviewRuleSet.evaluate(facts)`，它读的是 `to_facts()` 摊出来的字典。
## 把判断塞进记录会带来两个后果：加一条规则要改这个类；复盘页与规则表可能各判一套。
##
## 为什么是 `RefCounted` 而不是 Node / Resource：
##   - 不需要进场景树，也不需要序列化（每轮重建，不跨轮次）；
##   - 由 `Director` 创建与写入，**自己不连任何信号**。
##     若它自己去 `connect(EventBus.xxx)`，Autoload 会持有它的 `Callable`，
##     对象永远不被释放，跨轮次累积 —— 要么显式 disconnect，要么干脆不连。
##     后者少一个生命周期问题，代价是 `Director` 多几行赋值，可接受。
##
## 三个字段都是「发生过没有 / 发生了几次」，没有一个是派生量：
##   counseled  ← DELIVER 步的 in_place 动作被接受
##   picked     ← 清单勾选累计（等于已取盒数）
##   delivered  ← deliver 动作被接受
## `picked` 与 `delivered` 目前不参与复盘展示，只用于异常检测
## （比如「一盒没取就交付了」应该是不可能的，真发生了要看这里）。

## 是否做过用药告知。M32 起对应复盘第 6 项（`counsel`）
var counseled := false

## 已取药盒数。正常一轮应等于处方药品数
var picked := 0

## 是否已交付
var delivered := false

# ---------------------------------------------------------------- v2 字段（M23）
#
# 第三轮的复盘是「6 项三色」，判断依据全部来自下面这些事实。
# 它们与 v1 的三个字段并存而不是替换：v1 的 `counseled / picked / delivered`
# 仍被 `review_rules.tres`（V2 的两条灰条）读着，M32 换规则表时再一起清。

## 第 5 步「放下清单」被接受 = 核对过姓名（M22 的守卫读它）
var id_checked := false

## 是否**举起过**清单（M32 新增，需求 §5.1 黄条「未核对患者姓名」的反面）。
##
## 与 `id_checked` 的区别：`id_checked` 在「放下」那一刻才为真，
## 而拦截轮**不会放下**（玩家举着纸发现名字不对，直接按喇叭）。
## 复盘要判的是「有没有看过」，所以取「举起」这个更早、更本质的事实。
var paper_lifted := false
## 本轮纸面名与系统名是否一致（叫号掷点写入）。红条「未发现身份不符」读它
var name_match := true
## 取到的**真药**下标（M25 起形似药可取，取错不进这里）
var picked_correct: Array[int] = []
## 取到的形似药数量（取错药）。M25 落地前恒为 0
var picked_wrong := 0
## 放回柜台的次数（取错后是否纠正）
var returned := 0
## 交付前曾被对准过的药盒下标（黄条「未核对药品名」）。
## M25 接上「对准即算核对」之后才会有值
var drug_name_checked: Array[int] = []

## 本轮是否走了第 5 步的拦截分支（M22）。
##
## 为什么必须记在这里，而不是 Director 的一个局部变量：
## 拦截 → 待机 会在同一帧 `_archive_round()` + `_cleanup_round()`，
## 任何 Director 侧的临时标记都会在那两处被清掉 ——
## 表现为「拦截了，但复盘说本轮正常结束」。
## 事实属于轮次，就该活在轮次记录里。
var intercepted := false


## 摊成字典交给规则表求值。
## 键名必须与 `ReviewRule.fact_key` 一致 —— 改名要同时改 `review_rules.tres`，
## `verify_m14` 有一条断言盯着这个契约。
func to_facts() -> Dictionary:
	return {
		"counseled": counseled,
		"picked": picked,
		"delivered": delivered,
		"id_checked": id_checked,
		"paper_lifted": paper_lifted,
		"name_match": name_match,
		"intercepted": intercepted,
		"picked_wrong": picked_wrong,
		"returned": returned,
		"missing": maxi(0, 3 - picked_correct.size()),
	}


## 本轮是否什么都没发生（复位后重建的记录就是这个状态）
func is_empty() -> bool:
	return not counseled and picked == 0 and not delivered \
		and not id_checked and not paper_lifted and picked_correct.is_empty()


func _to_string() -> String:
	return "RoundRecord(counseled=%s, picked=%d/%d, wrong=%d, delivered=%s, match=%s)" % [
		str(counseled), picked_correct.size(), picked, picked_wrong,
		str(delivered), str(name_match)]
