# MedScene 数据与内容定义

| 项 | 内容 |
|---|---|
| 文档版本 | v1.0 |
| 日期 | 2026-10-20 |
| 对应模块 | M7 数据与内容定义（T7.1–T7.3） |
| 权威实现 | `resources/data/drug.gd`、`resources/data/prescription.gd` |
| 数据实例 | `resources/data/drug_*.tres`、`rx_demo.tres` |
| 自动验收 | `dev/tools/verify_m7.gd`（31 项断言） |

---

## 1. 一句话

药品与处方是**文本可 diff 的 Resource**，不是脚本里的常量。改药名只需要在检查器里改 `.tres`，
界面与显示器自动跟着变 —— 这是 M7 的唯一验收重点。

---

## 2. 为什么用 Resource

| 方案 | 改药名要做什么 | 问题 |
|---|---|---|
| 脚本常量 / 字典 | 改代码、重新导出 | M10 联调时每次调文案都要动逻辑文件 |
| JSON / CSV | 改文件 + 写解析 + 处理字段缺失 | 类型不安全，拼错字段运行时才炸 |
| **Resource（.tres）** | **检查器里改一个字段** | 需要先定义脚本类，一次性成本 |

Resource 的额外收益：类型安全（`drug.name` 拼错编译期报错）、可在检查器里直接看结构、
`Array[Drug]` 能表达「处方包含药品」这层关系而不用手写外键。

---

## 3. Drug（T7.1）

| 字段 | 类型 | 说明 |
|---|---|---|
| `name` | `String` | 药品通用名 |
| `spec` | `String` | 规格，形如「0.25g × 24 粒」 |
| `cabinet_slot` | `int` (0–3) | 药柜格位编号，对应 `CabinetSlot_1..3` 锚点 |
| `model_scene` | `PackedScene` | 药盒模型，当前为 `null`（资产精细化未做） |
| `counsel` | `MedicationCounsel` | 用药交代**引用**（M13 新增），可为空；只存指针，不存文本 |

**没有适应症、用法用量、禁忌字段。** 需求 3.4 要求不显示这些内容，最彻底的做法是
数据层就不存在这些字段 —— 数据里没有的东西，代码怎么写错也漏不到界面上。
验收里同时检查了「无禁用词」和「无隐藏字段」（`indication` / `dosage` / `contraindication`）。

M13 加的是 `counsel` **引用**而不是文本字段，红线仍然成立：引用没有内容，
清单与药品信息面板即便拿到 `Drug` 也读不出用法。交代文案独立在
`resources/data/counsel/*.tres`，只有交代面板认识它。详见 `docs/CONTENT.md`。

### 3.1 为什么 `cabinet_slot` 默认是 0 而不是 1

`ResourceSaver` 会**省略等于默认值的字段**。如果默认值是 1，那么槽位 1 的药品在 `.tres` 里
根本看不到 `cabinet_slot` 这一行：

```
# 默认值 = 1 时的实际产物（槽位信息不可见）
name = "阿莫西林胶囊"
spec = "0.25g × 24 粒"
```

后果是：改默认值、或者复制文件改槽位时，会出现**静默错位** —— 看起来是槽位 2，实际还是 1。
默认取 0（未分配）之后，三个药品都会显式写出 `cabinet_slot`，同时 `is_valid()` 能抓出漏填。

### 3.2 为什么用整数而不是 NodePath

数据不该知道场景结构。M10 拿到 `cabinet_slot = 2`，自己去 `Anchors` 里查 `CabinetSlot_2`；
这样重命名节点、调整锚点层级都不会牵动数据文件。

---

## 4. Prescription（T7.2）

| 字段 | 类型 | 说明 |
|---|---|---|
| `patient_id` | `String` | 患者编号，显示在清单与显示器上 |
| `drugs` | `Array[Drug]` | 处方药品，顺序即清单顺序与取药顺序 |

提供三个方法：

| 方法 | 用途 |
|---|---|
| `to_items() -> Array[Dictionary]` | 适配 UI 契约 `{name, spec}`，**返回类型化数组** |
| `cabinet_slots() -> Array[int]` | 供 M10 校验数据与格位一一对应 |
| `is_valid() -> bool` | 调试与验收用：患者编号非空、药品齐全 |

### 4.1 为什么转换放在数据层

`ui/checklist_panel.gd` 只认 `{name, spec}`，不认识 `Drug`。转换放在数据层的好处是
**UI 不依赖 Resource 类型** —— 将来 M10 若改用别的数据源（比如从网络取处方），面板仍然不用改。

### 4.2 类型化数组的坑

`to_items()` 的返回类型必须是 `Array[Dictionary]`，因为面板形参就是类型化数组。
传普通 `Array` 会在运行时被拒：

```
Invalid type in function 'set_prescription' ... The array of argument 3 (Array)
does not have the same element type as the expected typed array argument.
```

这个报错发生在 `call()` 里，不看日志很难定位 —— M6 已经踩过一次。

---

## 5. 数据流

```
resources/data/drug_*.tres  ──┐
                              ├─→ rx_demo.tres (Prescription)
                              │        │
                              │        ├─ to_items() ──→ ChecklistPanel（清单）
                              │        └─ EventBus.prescription_updated(rx)
                              │                 └─→ MonitorScreen（显示器）
                              │
M10 取药时按 cabinet_slot ──→ Anchors/CabinetSlot_N
```

HUD 有两个入口，都通向同一套渲染：

| 入口 | 用途 |
|---|---|
| `Hud.set_prescription_resource(rx: Prescription)` | **正式路径**（M7 起） |
| `Hud.set_prescription(patient, items)` | 低层渲染接口，给 M10 的临时调用与 M6 验收用 |

---

## 6. 录入内容（T7.3）

| # | 名称 | 规格 | 格位 |
|---|---|---|---|
| 1 | 阿莫西林胶囊 | 0.25g × 24 粒 | 1 |
| 2 | 布洛芬缓释胶囊 | 0.3g × 20 粒 | 2 |
| 3 | 奥美拉唑肠溶胶囊 | 20mg × 14 粒 | 3 |

三组均为常见处方药，只写名称与规格。**刻意不写适应症与用法** —— 写了就要对，
而对的内容属于药理学讲解，本项目明确不做（需求 6.4）。

---

## 7. 生成器与编辑方式

`dev/tools/build_data.gd` 一次性生成 4 个 `.tres`。

**为什么用脚本生成**：`Array[Drug]` 的序列化格式是
`drugs = Array[ExtResource("1_xxx")]([...])`，手写极易写错且不报错（只是加载出空数组）。

**⚠️ 重跑会覆盖 `resources/data/` 下同名文件的编辑结果。** 数据定稿后：

- 改药名 / 规格 → 直接在检查器里改 `.tres`，或改 `build_data.gd` 的 `DRUGS` 表再跑；
- 加一种药 → 新建一个 `drug_xxx.tres`，拖进 `rx_demo.tres` 的 `drugs` 数组，
  并在 `build_scene.gd` 里把对应格位改成精细格位。

---

## 8. 验收结果（31 项断言全通过）

| 分组 | 项数 | 内容 |
|---|---|---|
| 药品资源 | 13 | 三份可加载、名称/规格非空、格位 1–3 且互不重复 |
| 格位对应 | 5 | 3 个 `CabinetSlot` 锚点、药品数 = 格位数、逐条对应 |
| 处方 | 6 | 可加载、患者编号非空、3 种药品、元素是 Drug、`to_items()` 保真 |
| 文案红线 | 1 | 名称/规格无禁用词，且资源里不存在适应症类字段 |
| 数据驱动 | 4 | 改名后界面出现新名称、旧名称消失、条目数不变 |
| 显示器 | 2 | 存在、患者编号同步 |

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://dev/tools/verify_m7.gd
```

**「改药名」这一条怎么自动验**：不能在 CI 里点检查器，所以验收脚本用
`duplicate` 复制资源、改 `name` 字段、再走同一条 `set_prescription_resource` 渲染路径，
断言界面文本变成新名字、旧名字消失、条目数不变。这等价于「在检查器里改了一个字段」。

---

## 9. 交给后续模块

| 事项 | 归属 |
|---|---|
| 按 `cabinet_slot` 把药盒挂到对应锚点 | M10 |
| `model_scene` 为空时回退到程序化方块 | M10 |
| 清单门禁：未勾完不允许放入扫描区 | M10（T10.4） |
| 换真实药盒模型 | M2 精细化（T2.4–T2.8） |
| 多患者 / 多处方轮换 | 超出范围（需求 6.3），演示脚本里说明即可 |
