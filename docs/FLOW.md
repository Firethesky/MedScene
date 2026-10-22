# MedScene 流程导演

| 项 | 内容 |
|---|---|
| 文档版本 | v1.1（补第二轮 M14：告知分支与复盘） |
| 日期 | 2026-10-21 |
| 对应模块 | M8 流程导演（T8.1–T8.5）+ M14 流程扩展（T14.1–T14.5） |
| 权威实现 | `scripts/autoload/director.gd`、`scripts/autoload/round_record.gd` |
| 广播契约 | `scripts/autoload/event_bus.gd`（`step_changed` / `round_reset` / `counsel_requested` / `review_requested` / `review_dismissed`） |
| 自动验收 | `dev/tools/verify_m8.gd`（66 项）、`dev/tools/verify_m14.gd`（60 项） |
| 手工验收 | `dev/dev_m8.tscn`（F 推进 / R 复位 / P 截图） |

---

## 1. 一句话

8 步流程只有一处定义 —— `Director.FLOW` 迁移表。任何模块都不判断「现在该做什么」，
只把动作提交给 `Director.request()`，由它裁决、迁移、广播。

---

## 2. 三层概念

| 概念 | 含义 | 谁能改 |
|---|---|---|
| **步骤 Step** | 玩家此刻所在的位置（8 个枚举值） | 只有 `Director` |
| **动作 action** | 完成当前步骤所需的那一件事（`call` / `receive_rx` / `pick_done` …） | 谁都可以**提交**，裁决权在 Director |
| **迁移 transition** | 步骤之间的唯一通路，写在 `FLOW` 表里 | 只有 `FLOW` 表 |

分清这三层是后面所有调试的前提。「药盒按了没反应」是动作问题，
「按了却跳到下一步」是迁移表问题，「界面文案不对」是钩子问题 —— 三者互不重叠。

---

## 3. 迁移表（T8.1，**第二轮口径**）

> **本节是 V2 的 8 步**（含「接单扫描」「放入扫描区」两步）。第三轮已重排为
> 「待机 / 叫号 / 患者就位 / 取清单 / 核对姓名 / 取药 / 告知 / 交付」，
> 以 **§12.1 为准**；本节保留是为了让 §4–§11 的推导有出处可查。

| # | 步骤 | 接受的动作 | 触发者 | 下一步 |
|---|---|---|---|---|
| 1 | `IDLE` 待机 | `call` | 玩家 F（叫号面板） | `CALL_PATIENT` |
| 2 | `CALL_PATIENT` 叫号 | `patient_arrived` | 患者滑入动画结束（M9） | `PATIENT_ARRIVE` |
| 3 | `PATIENT_ARRIVE` 患者就位 | `receive_rx` | 玩家 F（处方单） | `SCAN_RX` |
| 4 | `SCAN_RX` 接单扫描 | `scan_rx` | 玩家 F（扫描仪） | `PICK_DRUGS` |
| 5 | `PICK_DRUGS` 取药 | `pick_done` | 清单勾满（Director 自己盯 `checklist_toggled`） | `PLACE_ON_SCANNER` |
| 6 | `PLACE_ON_SCANNER` 放入扫描区 | `place_drugs` | 玩家 F（扫描区） | `CHECKOUT_SCAN` |
| 7 | `CHECKOUT_SCAN` 扫描出库 | `checkout` | 玩家 F（扫描仪） | `DELIVER` |
| 8 | `DELIVER` 交付 | `deliver` | 玩家 F（交付区） | `IDLE`（间隔 `loop_delay` 后） |

**8 步里只有两处不由玩家按 F 触发**：第 2 步等动画，第 5 步等清单勾满。
其余全部等玩家操作 —— 符合「不设自动计时推进，节奏靠讲解控制」。

### 3.1 为什么「接单」与「扫描」拆成两步

需求 5-3 写的是「接单并扫描 → 屏幕显示处方」，一个环节。但枚举里 `SCAN_RX` 是一个**驻留状态**：
如果它只是扫描动作的瞬间，步骤条会从 2/8 直接跳到 4/8，3/8 一闪而过。
拆成「接单」（处方到手）与「扫描」（处方读出）两个 F 动作之后，每一步都是真实的停留点，
而且演示时多了一个可讲的动作 —— 观众看得见因果。

处方在**扫描完成**（进入 `PICK_DRUGS`）时才广播，不是接单那一刻：清单与屏幕同时出现，
观众看到的才是「扫了才出清单」。

### 3.2 为什么不用 FSM 插件

8 步单线、无并行、无中断恢复。行为树与 FSM 插件带来的是插件本身，付出去的是调试时间。
`FLOW` 表 + `request()` 一共不到 100 行，改流程只改表。

---

## 4. 动作契约（T8.2）

| 接口 | 用途 |
|---|---|
| `request(action) -> bool` | **唯一推进入口**。返回 false 表示动作不被当前步骤接受（会广播 `step_blocked`） |
| `allowed_actions() -> Array` | 当前步骤接受的动作集合 |
| `is_action_allowed(action) -> bool` | 单点查询，M10 的物件可用性判断可用 |
| `next_step() -> int` | 迁移表里当前步骤的下一步 |
| `step_name(step = -1) -> String` | 展示名，UI 与日志共用 |
| `is_pending() -> bool` | 是否正卡在延迟迁移里 |
| `reset()` | 全状态复位，见 §6 |
| `jump_to(step, reason)` | **仅验收/调试**：跳过迁移表直接落位，仍走 enter 钩子与清理 |

`jump_to` 存在的原因：验收场景需要「直接看某一步的界面」。它会在日志里留痕
（`[Director] jump_to → 取药（dev_m6 · 显示处方）`），业务代码调用它属于违规。

### 4.1 与 `Interactable.required_step` 的分工

两个东西容易混：

- `required_step`（在物件上）：**这个物件在哪几步可交互**。同一步骤可以有很多物件（取药步 3 个药盒）。
- `FLOW.accept`（在 Director 里）：**哪件事做完了这一步才算结束**。一步只有一件事。

所以取药步的 3 个药盒 `required_step` 都是 `PICK_DRUGS`，但 `accept` 里只有一个 `pick_done`。
M10 的写法是：药盒的 `on_interact` 里发 `checklist_toggled`，**不要**直接调 `request(&"pick_done")`。

---

## 5. 步骤钩子（T8.3）

`_enter_hooks()`：

| 步骤 | 动作 |
|---|---|
| `IDLE` | 广播 `screen_content_changed("idle")` |
| `PATIENT_ARRIVE` | toast「患者已就位 · 请接单」（这一步不是玩家按出来的，需要提示） |
| `PICK_DRUGS` | 广播 `prescription_updated(rx)` + toast「请转身取药」 |
| `DELIVER` | 广播 `screen_content_changed("checkout")` |

`_exit_hooks()` 在 M8 阶段是**空的**，而且是有意的：退出某一步的后果已经由两处承担 ——
`required_step` 让上一步的物件自动失效（不需要谁去关），M9 订阅 `step_changed` 让患者滑出。
保留调用点是为了 M11 的节奏校准（比如退出取药时补 0.2 s 停顿）有地方落。

---

## 6. 复位（T8.4）

### 6.1 三条路径，一个终点

```
正常循环：DELIVER --deliver--> 等 loop_delay --> IDLE
应急复位：任意步骤 --reset()--> IDLE
验收跳转：任意步骤 --jump_to(IDLE)--> IDLE
```

三条路径都经过同一个函数 `_go_to(IDLE)`，而 `_go_to` 里有一句：

```gdscript
if current_step == Step.IDLE:
    _cleanup_round()   # 递增 _gen、清已勾选记录、广播 round_reset
```

**把清理绑在「进入待机」而不是「交付完成」上**，是为了让复位与正常循环走同一条代码路径。
两条路径迟早会走岔 —— 岔开的那一次一定发生在演示现场。

### 6.2 谁负责清什么

`Director` 不持有任何节点引用，所以 `round_reset` 只是一声广播，各家自己还原：

| 模块 | 收到 `round_reset` 后做什么 | 状态 |
|---|---|---|
| `ChecklistPanel` | 关面板（先放 UI 锁）、清条目、清勾选、计数归零 | M8 已实现 |
| `MonitorScreen` | 清 `_data`（上一轮患者号）、回 idle 内容 | M8 已实现 |
| `Hud` | 关药品信息面板 | M8 已实现 |
| `PatientActor` | 移除模型与碰撞 | M9 |
| 药盒暂存 | 药盒回柜、飞行 Tween 终止 | M10 |

### 6.3 幽灵推进（最容易翻车的一处）

交付后有 `loop_delay` 秒的延迟迁移。如果这期间玩家按了复位，
那个 `SceneTreeTimer` 还在跑 —— 到期后会把流程自己往前推一步，第二轮直接错位。

实现用**复位代数**而不是取消定时器（`SceneTreeTimer` 没有取消接口）：

```gdscript
var gen := _gen                      # 排迁移时记下当代
timer.timeout.connect(func():
    if gen != _gen: return           # 期间 reset() 过 → 作废
    _go_to(next))
```

`_cleanup_round()` 里 `_gen += 1`，所以任何一次复位都会让在途迁移失效。
验收里专门有一条：间隔中复位，等 2 倍间隔时长，断言仍是待机。

---

## 7. 循环（T8.5）

**回到第 1 步 = 回到 `IDLE`，不是 `CALL_PATIENT`。**

理由有两条：

1. 步骤条按 `STEP_NAMES.size()` 计数，`IDLE` 就是 `1 / 8`。8 步里 `IDLE` 是第一步。
2. 验收要求「第二轮与第一轮完全一致」。第一轮从 `IDLE` 起步（患者不在、清单空、屏幕待机），
   若第二轮从 `CALL_PATIENT` 起步，两者的起始状态不同，「完全一致」不成立。

间隔由 `loop_delay` 控制（默认 2.5 s，`const LOOP_DELAY` 可改，运行时也能改）。
留这段时间给患者滑出与讲解收尾；调成 0 就是立刻开始下一轮。

---

## 8. 实施中的三个坑

1. **`Interactor.refresh()` 在目标未变时不重播提示**。占位交互物在不同步骤显示不同动作，
   `_set_target` 遇到 `t == _target` 直接 return，HUD 于是停在旧文案上（截图里表现为
   「已经到取药步了，底部还写着按 F · 接单」）。已在 `refresh()` 里补一次 `prompt_show`。
2. **改碰撞层要等一个物理帧才对射线生效**。步骤切换时占位物会被移出交互层，
   验收脚本按 F 之前必须 `await physics_frame`，否则会出现「按了没反应」的假失败。
3. **`String(x)` 不是构造函数**。GDScript 里把任意值转字符串用 `str(x)`；
   `String(x)` 只在 x 是 String/StringName 时可用，其余会抛
   `Invalid call. Nonexistent 'String' constructor`，而且报错位置在断言函数里，
   容易误判成「这条断言没过」。

---

## 9. 验收结果（66 项断言全通过）

| 分组 | 项数 | 内容 |
|---|---|---|
| 迁移表 | 4 | 8 条、走 8 步回到 IDLE、8 步不重复、每步都有接受动作与中文名 |
| 初值 | 4 | 待机、清单空、患者不可见、3 盒在柜 |
| 门禁 | 4 | 待机时 `deliver` 被拒、`step_blocked` 有文案、步骤不变 |
| 第一轮 / 第二轮 | 各 26 | 8 步逐条推进、清单 0→3、勾满自动推进、屏幕三态、循环回待机、四项状态复位 |
| 两轮一致性 | 1 | 8 个字段的快照完全相等 |
| 中途复位 | 6 | 取药途中 reset → 待机 / 清单空 / 药盒回柜 / 患者移除 / 屏幕复位 |
| 幽灵推进 | 3 | 间隔中复位、复位立即生效、等 2 倍间隔后仍在待机 |
| 防重入 | 1 | 同一帧连按两次 F 只取走一盒 |

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://dev/tools/verify_m8.gd
"$GODOT" --path . res://dev/dev_m8.tscn              # 手工：F 推进 / R 复位
"$GODOT" --path . res://dev/dev_m8.tscn -- --shot    # 自动截 4 张到 dev/shots/
```

**怎么保证「按 F」是真的**：验收脚本构造 `InputEventKey(F)` 注入 `InputRouter._input`，
之后完全走真实链路（`interact_requested` → `Interactor` 中心射线 → `Interactable.execute`
→ `Director.request`）。不是绕过交互框架直接调 Director。

---

## 10. 交给后续模块

| 事项 | 归属 |
|---|---|
| 患者静态模型、滑入滑出、2–3 个变体、边缘引导 | M9（订阅 `step_changed`，发 `patient_arrived`） |
| 叫号面板 / 处方单 / 扫描仪 / 扫描区 / 交付区的真实 `Interactable` | M10 |
| 药盒按 `cabinet_slot` 摆放、弧线飞行、回柜 | M10（订阅 `round_reset`） |
| 清单门禁：未勾完不许放入扫描区 | M10（`required_step = PLACE_ON_SCANNER` 已经够用） |
| 清单是否在扫描后自动展开 | M10/M11 决策（当前需玩家按 Tab） |
| 每步停留时长、toast 文案与节奏 | M11 |

---

## 11. 第二轮扩展（M14）：告知分支与复盘

> 这一节是 M14 落地后的补充。第 3–7 节描述的 8 步主干**一个字没改**，本节只加两样东西：
> 交付步的第二个动作（`in_place`）与轮次结束后的复盘阶段（`Phase`）。

### 11.1 `request()` 从两分支变三分支

```
request(action)
  ├─ 命中 FLOW[step].accept    → 迁移（_advance_to）
  ├─ 命中 FLOW[step].in_place  → 接受、记录、**不迁移**
  └─ 都不命中                   → 拒绝 + step_blocked
```

`in_place` 只有一条：`DELIVER` 步的 `counsel`（告知用药）。

| 步骤 | accept | in_place | next |
|---|---|---|---|
| DELIVER | `deliver` | `counsel` | IDLE |

**为什么写进迁移表而不是给 Station 加开关**：一旦由业务层判断「这一步还能做什么」，
「哪一步能做什么」就有了两个出处，第一轮「流程只走 `request()`」的约定当场失效。
写进表里，加一条动作就是加一个键，流程规则仍然只有一个出处。

返回值语义也随之变了：`true` = **动作被接受**，不等于「已迁移」。
分辨结果要看 `current_step` 与 `is_pending()`。

### 11.2 复盘时机：回到待机之后

```
交付 F ──→ step_leaving(DELIVER) ──→ 患者滑出 1.5 s
        └─→ loop_delay 3.0 s ──→ step_changed(IDLE) + round_reset
                                   └─→ 0.4 s ──→ Phase.REVIEW + review_requested
```

三个数字各管一件事，不要混：

| 常量 | 值 | 管什么 |
|---|---|---|
| `LOOP_DELAY` | 3.0 s | 患者滑出的唯一窗口。**必须 > `slide_out_time`（1.5 s）** |
| `REVIEW_DELAY` | 0.4 s | 等 `round_reset` 的画面变化落定，再盖复盘卡片 |
| `MIN_REVIEW_MS` | 300 ms | 只做防抖（连按两下 F），不再承担「等患者走完」 |

**为什么不在交付那一下开复盘**：初稿是这么设计的，代价是 `step_leaving` 也被推迟到关页时，
患者会在 `round_reset` 前被抹掉一半；为了盖住这个洞，`loop_delay` 要降到 0.6 并靠
「最小停留 1.8 s > 滑出 1.5 s」兜底，连带 `verify_m11` 三条断言要改写。
改成「回到待机后开」之后，`loop_delay` 保持 3.0，那三条断言原样通过，`MIN_REVIEW_MS`
退回纯防抖。**代价**是复盘时画面已复位（患者离场、药盒回柜），步骤条显示 1/8 ——
这是「本轮已结束」的正确表达，不是瑕疵。

### 11.3 记录：先定格，再清场

`RoundRecord` 只有三个事实字段，**不存判断**（判断在 `ReviewRuleSet.evaluate()`）：

| 字段 | 写入时机 |
|---|---|
| `counseled` | `in_place` 的 `counsel` 被接受 |
| `picked` | `checklist_toggled` 后取已勾选数（用 size 不用自增，勾了又取消会算多） |
| `delivered` | `deliver` 被接受 |

生命周期是这一节最容易写错的地方：

```
_advance_to(IDLE) 的定时器到期
   ├─ _archive_round()   ← 先把 _record 定格成 _last_record，再起一条新记录
   └─ _go_to(IDLE)
        └─ _cleanup_round()  ← 清 _checked_idx、广播 round_reset
```

顺序反过来（先清场再定格）不会报错，只会让复盘页永远显示「本轮全部合规」——
**看起来完全正常的一种错**，比崩溃难查。`verify_m14` 有一条断言专门盯
「`round_reset` 之后 `last_record()` 仍然带着 `counseled / picked / delivered`」。

### 11.4 复盘期间的三道闸

| 闸 | 位置 | 作用 |
|---|---|---|
| `request()` 顶部判 Phase | `director.gd` | 只接受 `dismiss_review`，其余一律拒绝 |
| `allowed_actions()` 返回空 | `director.gd` | 让 `StepProxy` 不再显示「按 F · xxx」 |
| `InputRouter` 不转发 F | `input_router.gd` | 关页那一下的 F 不会同时被 `Interactor` 收到 |

第三道闸是关键：若照常转发，关页的 F 会先被 `Interactor` 用掉，
`request(call)` 在 Phase 刚切回 RUNNING 的瞬间被接受 —— **复盘一关就直接叫了下一位患者**。

关页的输入路径（M14 阶段）：

```
F ──→ InputRouter（REVIEW 时不转发 interact）
   ──→ Director._unhandled_input → dismiss_review() → set_input_as_handled()
```

M19 的复盘面板落地后会 `push_ui_lock()` 并在自己的 `_unhandled_input` 里消费 F，
那时 `is_ui_locked()` 为真、事件已被标记处理，Director 这段兜底自然不再生效。
保留它是为了让 dev 场景与验收脚本在没有面板的阶段也能一轮接一轮地跑。

### 11.5 复位与复盘的关系

| 场景 | 行为 |
|---|---|
| 复盘页开着时按 R | 关页（广播 `review_dismissed`）、丢记录、回待机 |
| 回到待机后 0.4 s 内按 R | 延迟开页的协程发现 `_gen` 变了，直接退出，不弹页 |
| 复盘页开着时 `jump_to(非 IDLE)` | `_go_to` 强制收页 —— 否则 Phase 卡在 REVIEW，F 永远不转发，看起来像键盘坏了 |

### 11.6 验收（60 项）

| 分组 | 项数 | 内容 |
|---|---|---|
| 迁移表 | 7 | 8 条仍在、DELIVER 的 accept / in_place / next、其余步无 in_place、8 步闭合不重复 |
| 交互接线 | 4 | `RxPaperHit` 在 DELIVER 映射 `counsel`、接单映射未破、交付区仍负责 `deliver` |
| 告知 | 6 | 待机拒绝、交付步接受且不迁移、信号发射、记录写入、重复告知安全 |
| 复盘门控 | 22 | 未开页前 RUNNING、定格记录三项事实、payload 是同一对象、REVIEW 冻结、可用动作为空、0.3 s 防抖、关闭后清记录并恢复可用 |
| 求值 | 6 | 跳过告知 → 1 条漏项且 id 正确、告知 → 0 条 |
| 复位 | 4 | 复盘期间 R → 退出 REVIEW + 广播 + 清记录 + 回待机 |
| 延迟窗口 | 3 | 0.4 s 内复位不弹页 |
| 时长契约 | 4 | `LOOP_DELAY` 仍 3.0、> 滑出、`REVIEW_DELAY` 在区间内、最小停留可短于滑出 |

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://dev/tools/verify_m14.gd
```

### 11.7 一个必须承认的过渡状态

M14 阶段**还没有复盘页**（M19 才做）。所以：

- `review_requested` 发出去没有消费者，画面不会出现任何东西；
- 流程仍会进入 REVIEW 并冻结输入，玩家只能按 F 或 R 关掉这个「看不见的复盘」。

这是刻意的分阶段结果，不是遗漏。验收脚本用 `dismiss_review()` 显式关页，
等价于 M19 落地后玩家按 F。**若在 M19 之前要演示**，必须记得每轮结束后按一次 F，
否则第二次叫号按不动 —— 现场排查时先看 `phase`。

---

## 12. 第三轮流程内核（M22）：一步多出口与并发格

第三轮把 8 步的内容重排了，并第一次给流程加了**分支**与**并发**。
本节只讲内核；物件侧（纸、喇叭、打包）分别在 M24 / M26 / M27。

### 12.1 八步与出口

| # | 枚举 | 中文 | 出口动作 → 下一步 |
|---|---|---|---|
| 1 | `IDLE` | 待机 | `call` → 2 |
| 2 | `CALL` | 叫号 | `patient_arrived` → 3 |
| 3 | `ARRIVE` | 患者就位 | `rx_placed` → 4（自动） |
| 4 | `TAKE_RX` | 取清单 | `receive_rx` → 5 |
| 5 | `VERIFY_ID` | 核对姓名 | `paper_down` → 6；`intercept` → 1 |
| 6 | `PICK` | 取药 | `pack_done` → 8；`checkout` / `return_drug` 原地 |
| 7 | `NOTIFY` | 告知用法 | 并发格，无独立出口 |
| 8 | `DELIVER` | 交付 | `deliver` → 1；`counsel` 原地 |

**两处与方案原文不同，都是实施时发现的**：

1. **第 3 步的出口是 `rx_placed`（自动），不是 `receive_rx`。**
   方案表把第 3、4 步的出口都写成 `receive_rx` —— 一个动作不可能结束两步。
   按需求 §3.1「患者走到窗口，把纸质清单放窗台」的语义，第 3 步本来就该自动结束。
2. **第 6 步直接落到第 8 步，不是第 7 步。**
   方案表写 `checkout → 7`，但同一份方案又规定「第 8 步是 current、第 7 步是并发格」。
   按并发声明落地，`checkout` 之后 current 必须是 `DELIVER`。

**M27 把 `checkout` 从「接受即迁移」改成「接受但不迁移」**：一个动作要演三段
（飞行 0.40 / 扫描 0.50 / 打包 0.60），期间步骤必须停在取药 —— 否则玩家按下的瞬间
步骤条就跳到交付，而画面上的药盒还在半空。真正的出口是 `pack_done`，
由 `Station` 在三段动画全部结束后提交。这样「动画没演完就迁移」在结构上不可能发生。
`verify_m10/m11/m12/m21` 的「按下即交付」断言已相应改为「等三段演完」。

**迁移表没变，但按键次数变了（M24）**：第 4 步到第 5 步之间玩家要按 **3 次** F ——
取清单（`receive_rx`）→ 举起（纯界面子态，**不迁移**）→ 放下（`paper_down`）。
举起不进迁移表：它不是流程事件，只是「把纸拿到眼前」这个观察动作。
`RxPaper` 自己持有 `sill / desk / lifted / collapsed` 四态，
`Director` 仍然只知道 `receive_rx` 与 `paper_down` 两个动作（见 `docs/UI.md` §4A）。

### 12.2 `accept` 从数组变成映射

```
V2:  FLOW[DELIVER]  = { accept: [deliver], in_place: [counsel], next: IDLE }
V3:  FLOW[VERIFY_ID] = { accept: { paper_down: PICK, intercept: IDLE } }
```

第 5 步有两个出口，单线结构在这里第一次不成立。
把分支写进迁移表，而不是在业务层写 `if name_mismatch` —— 后者等于把流程规则
复制到 `Station` 或 `Speaker` 里，违反第一轮定下的「流程只走 `request()`」。

`in_place` 保留（M14 起）：取药步的 `return_drug`、交付步的 `counsel` 接受但不迁移。

### 12.3 并发格与步骤条

```gdscript
const CONCURRENT := { Step.DELIVER: [Step.NOTIFY] }
```

`current_step` 仍是单一值 —— 不变式全部保留。第 8 步是 current、第 7 步是并发格：
结束本轮的是交付，告知是可选的。

- `allowed_actions()` = 当前步的 accept + in_place，**再加并发步的**。
  于是交付之前「告知用法」一直可用，不需要先告知再交付。
- `step_changed` 的 payload 多了 `concurrent` 数组。
- 步骤条是文字式的（`N / 8`），没有格子可点亮，所以并发时数字位显示 **`7·8 / 8`**。
  只显示 8 的话，观众永远不会看到「告知用法」作为一个步骤存在过。

### 12.4 守卫：表里写了 ≠ 此刻可用

`_guard(action)` 目前只拦一个动作：`intercept` 在姓名相符时不可用。
守卫加在 `allowed_actions()` 一处，`StepProxy` 的提示、`Interactor` 的吸附、
`StepGuide` 的目标会**同时**跟着变 —— 三者都问这一个接口。

`_name_mismatch` 现在是 `debug_set_name_mismatch()` 驱动的临时开关，
M23 会用 `RoundIdentity.name_match` 替换它。

### 12.5 分支事实记在轮次记录里，不记在 Director 里

拦截 → 待机 会在同一帧 `_archive_round()` + `_cleanup_round()`。
任何 Director 侧的临时标记都会在那两处被清掉 —— 实测表现是
「拦截成功，但 `branch_taken()` 返回空」。所以 `RoundRecord` 现在有 `intercepted` 字段，
`branch_taken()` 同时看 `_record` 与已归档的 `_last_record`。

`step_branched(branch)` 单独一条信号：拦截与正常交付在 `step_changed` 上都回到 IDLE，
分不出来；复盘（M32）与音效（M31）需要知道这一轮是被拦下来的。

### 12.6 过渡状态（M24 / M26 / M27 之前）

| 缺口 | 现在的临时表现 | 由谁补 |
|---|---|---|
| 纸质清单没有三态 | 第 4、5 步各点一次窗台上的同一张纸 | M24 |
| 没有喇叭 | `counsel` 没有物件可发；第 7 步只能由 `request()` 驱动 | M26 |
| 扫描打包没有三阶段 | 按一次扫描仪即完成，盒子在进入交付时归位 | M27 |
| 第 3 步没有放纸动画 | 进入第 3 步后停 0.5 s 自动前进（`RX_PLACE_DELAY`） | M24 |

演示时可以走完整轮（不点喇叭也能交付），但第 5 步的「举起」只是两次点击，
观感是临时的。

### 12.7 验收

`dev/tools/verify_m22.gd` **58 项断言全过**，全部通过 `Director.request()` 直接驱动，
不点 3D 物件 —— 物件级的联调属于 M33。
