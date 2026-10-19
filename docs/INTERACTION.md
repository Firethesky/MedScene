# MedScene 交互框架契约

| 项 | 内容 |
|---|---|
| 文档版本 | v1.0 |
| 日期 | 2026-10-19 |
| 对应模块 | M5 通用交互框架（T5.1–T5.5） |
| 权威实现 | `scripts/interaction/interactable.gd`、`scripts/interaction/interactor.gd` |
| 验收场景 | `dev/dev_m5.tscn` |
| 自动验收 | `dev/tools/verify_m5.gd`（16 项断言） |

> 本文是 M10 的接口说明书：M10 只往 `on_interact` 里填业务，不回来改框架。

---

## 1. 一句话

**所有 3D 物件统一「对准 → 提示 → 按 F」，无例外。** 物件继承 `Interactable`，相机中心发一条只查第 3 层的射线，命中即高亮并出提示，F 键由 `InputRouter` 转发、`Interactor` 执行。

---

## 2. 两个关键决定

### 2.1 代理碰撞体：交互物自己就是 Area3D

药盒在 2 m 外只有几厘米宽，屏幕中心射线很难对准（DESIGN M5 的关键细节）。
因此 `Interactable` 直接继承 `Area3D`，挂一个**比模型大一圈**的 `BoxShape3D` 作为不可见代理体：

| 物件 | 模型尺寸 | 代理尺寸 | 距离 | 结果 |
|---|---|---|---|---|
| `tiny` | 3 cm | 24 cm | 2.55 m | 正对命中；偏 2°（横向 8.9 cm）仍命中 |

偏 2° 这一条是判据：模型半宽仅 1.5 cm，只靠模型必然打不中；代理半宽 12 cm，所以能打中。

**为什么不做成「模型碰撞 + 一个额外隐藏体」**：代理体就是节点本身，少一层同步关系，也不会出现「模型动了代理没动」。

### 2.2 射线只查第 3 层

`Interactor` 的查询掩码固定为 `1 << 2`（第 3 层，已在工程设置里命名为 `interactable`）。

不查全部几何的理由：代理体比模型大一圈，如果射线也查普通静态几何，台面边缘、玻璃隔断、柜门会先挡住射线，出现「明明对准了却打不中」。限定层之后，命中集合里只可能有交互物，代理体的大小才有意义。

**代价**：墙与设备不再遮挡交互物。本项目三个交互区（台面、窗口、药柜）之间没有互相遮挡的几何，可接受；若将来加了遮挡物，需要改为「先查全部、再判断首个命中是不是 Interactable」。

---

## 3. `Interactable` 契约

| 成员 | 类型 | 说明 |
|---|---|---|
| `id` | `StringName` | 唯一标识，M10 用它判断「这一步操作的是哪个物件」 |
| `prompt_text` | `String` | 动作名，只写动作（「取药」），不写操作方式 |
| `required_step` | `int` | 允许交互的 `Director.Step`；`-1` = 任何步骤 |
| `blocked_text` | `String` | 门禁提示文案，默认「现在不需要操作这个」 |
| `enabled` | `bool` | 物件本身是否失效（药盒已取走）。与 `required_step` 是两回事 |
| `on_interact` | `Callable` | 执行回调，可运行时赋值；也可由子类覆盖 `_on_interact()` |
| `interacted` | `signal(id)` | 执行成功后发射 |
| `is_available()` | `bool` | 当前是否可交互；子类可覆盖 `_extra_available()` 追加条件 |
| `execute()` | `bool` | 执行一次；返回 `false` 时保证状态无变化 |
| `get_prompt()` | `String` | 返回「按 F · <动作名>」 |

**为什么给 `on_interact` 一个 Callable 口子**：M10 有 6 个交互点，若每个都建一个脚本文件，改一次交互手感要改 6 处。用 Callable 可以把「哪个物件、做什么」集中在一处。

---

## 4. 门禁规则（DESIGN §5.1-3）

只做两种反馈，都不改变状态：

| 情形 | 表现 |
|---|---|
| 对准了不在当前步骤的物件 | 仍显示提示；按 F 只出 toast「现在不需要操作这个」 |
| 清单未勾完就想放入扫描区 | 由 `_extra_available()` 返回 false，同上 |

**不做「取错药退回」**：那会实质引入错误分支，与需求 6.3 冲突。从源头杜绝 —— 不在处方内的药盒不挂 `Interactable`，玩家根本没有「取错」的机会。

---

## 5. 高亮：自发光脉冲，不做描边

T5.3 要求「描边或自发光二选一，不叠加」。选自发光的理由：

- 描边需要额外 pass + 法线外扩，灰盒阶段收益抵不上成本；
- 自发光对 `StandardMaterial3D` 通用，M11 换成真实材质后仍然可用。

实现：`_ready` 时把自身及所有子 `MeshInstance3D` 的材质**复制一份**（共享材质改一处会全场景一起亮），设 `emission_enabled`，对准时按正弦呼吸 0 → 0.55。

**代价**：每个交互物多一份材质实例，失去材质合批。交互物总数 ≤ 10，可接受。**不要**把这个基类挂到整排药柜上。

**限制**：`ShaderMaterial` 不做处理 —— 换成 Standard 会改变外观，宁可这个物件没有高亮。

---

## 6. 提示 UI 契约

> **M6 已落地**：`ui/interaction_prompt.tscn` 被 `ui/hud.tscn` 取代并删除。
> 四个信号的语义一字未改，因此 `Interactor` 与 `Interactable` 一行没动 ——
> 这正是当初把提示 UI 做成「只订阅信号」的收益。当前 HUD 结构见 `docs/UI.md` §3。

`ui/hud.tscn`（CanvasLayer）只订阅 `EventBus`，不持有任何其他节点引用：

| 信号 | 表现 |
|---|---|
| `prompt_show(text)` | 屏幕中下方淡入「按 F · 动作名」 |
| `prompt_hide()` | 淡出 |
| `toast(text)` / `step_blocked(reason)` | 屏幕中上方淡入，停留 1.6 s 后淡出 |

**替换边界已验证**：M6 把整套提示 UI 换成了 `ui/hud.tscn`（含正式准星、步骤条、面板），
只保持四个信号的语义，M5 的代码一行没改。以后 M11 再改视觉，同样只动 HUD 场景。
---

## 7. 防重入

`Interactor.reentry_guard`（默认 0.15 s）。**只有真的执行成功才占用窗口。**

这一条是实施时修正的设计：若「被门禁拦下的按 F」也占用窗口，玩家先按错一次、再按对，正确的那次会被静默吞掉 —— 演示时表现为「按了没反应」，比多弹一次 toast 严重得多。

T10.8 会把它扩展成完整的状态守卫；`reset_guard()` 留给验收脚本与演示应急复位。

---

## 8. 验收结果（2026-10-19，16 项断言全通过）

| 验收项 | 结果 |
|---|---|
| 5 个测试物件全部挂在 interactable 层 | ✅ 0 异常 |
| 对准 cube_a → 命中、`prompt_show`、文案「按 F · 取药 A」 | ✅ |
| 转身 180° → target 为空、`prompt_hide` | ✅ |
| 按 F → 回调执行一次（0 → 1） | ✅ |
| cube_b（`required_step = PICK_DRUGS`，当前 IDLE）→ 仍可对准、`is_available()=false`、只出 toast、状态不变 | ✅ 4/4 |
| tiny（模型 3 cm / 代理 24 cm / 2.55 m）正对命中 | ✅ |
| tiny 偏 2° 仍命中（代理体生效的判据） | ✅ |
| far（4.55 m > 上限 3.0 m）无响应 | ✅ |
| 同一帧连按两次 F 只执行一次 | ✅ |

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://dev/tools/verify_m5.gd
```

---

## 9. 实施中踩到的两个坑

### 9.1 新增 `class_name` 后必须先扫描一次

新写的 `interactable.gd` / `interactor.gd` 带 `class_name`，但 `.godot/global_script_class_cache.cfg` 不会自动更新，
首次生成场景时报 `Identifier "Interactable" not declared in the current scope`。

**处理**：新增带 `class_name` 的脚本后，先跑一次 `--headless --path . --import`（会触发编辑器扫描并重建类缓存）。

### 9.2 `--script` 模式下 autoload 全局标识符不可用

`verify_m5.gd` 最初写了 `var _it: Interactor` 和 `EventBus.prompt_show.connect(...)`，编译直接失败：

```
Parse Error: Identifier "EventBus" not found
Parse Error: Could not find type "Interactable" in the current scope
```

原因有两层：

1. `--script` 的脚本在 autoload 注册**之前**编译，所以脚本自身不能引用 `EventBus` / `Director` 全局标识符 —— 必须 `root.get_node("EventBus")`。
2. 更隐蔽的一层：**类型注解会把被引用脚本拉进同一次编译**。`var _it: Interactor` 使 `interactor.gd` 提前编译，而它引用了 `EventBus` → 级联失败，连累 `dev_m5.gd` 里的 `Interactable.new()` 变成「在 GDScript 上找 new」。

**处理**：验收脚本一律用 `Node` + `call()` 的鸭子类型写法（`verify_m4.gd` 早就是这么做的，只是原因没写下来）。业务脚本不受影响 —— 它们在场景实例化时才编译，那时 autoload 已就绪。

### 9.3 headless 下 `SceneTreeTimer` 不跟真实时间走

防重入用例原本用 `await create_timer(0.2).timeout` 等过守卫窗口，实测 **200 ms 的计时器只走了 54 ms** 就返回，导致两次按 F 都被吞掉、断言间歇性失败。

**处理**：给 `Interactor` 加 `reset_guard()`，验收脚本显式清空守卫，不用 sleep。

---

## 10. 交给后续模块

| 事项 | 归属 |
|---|---|
| HUD 视觉、字体、步骤状态条、准星正式化 | M6 |
| 业务动作填进 `on_interact`、药品飞行、清单联动 | M10 |
| 0.3 s 输入锁 + 状态守卫（完整版） | M10（T10.8） |
| 真实材质下的高亮观感、发光脉冲调参 | M11 |
| 交互距离上限按实际资产复核（当前 3.0 m） | M10 联调时 |
