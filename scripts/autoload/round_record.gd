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

## 是否做过用药告知。**唯一可评估项**，对应规则 `counsel_missing`
var counseled := false

## 已取药盒数。正常一轮应等于处方药品数
var picked := 0

## 是否已交付
var delivered := false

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
	}


## 本轮是否什么都没发生（复位后重建的记录就是这个状态）
func is_empty() -> bool:
	return not counseled and picked == 0 and not delivered


func _to_string() -> String:
	return "RoundRecord(counseled=%s, picked=%d, delivered=%s)" % [
		str(counseled), picked, str(delivered)]
