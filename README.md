# MedScene

基于 Godot 4 的医学主题「类 VR」演示场景：第一人称视角的门诊药房发药流程，
用于课程设计成果展示。开发者本人操作 + 同步讲解，单轮约 5 分钟。

| 项 | 内容 |
|---|---|
| 引擎 | Godot 4.7.2.stable（锁定，见 `docs/ENGINE.md`） |
| 平台 | Windows x64 |
| 需求文档 | `REQUIREMENTS.md` v1.0 |
| 技术方案 | `DESIGN.md` v1.1（四层十二模块） |
| 当前阶段 | **M2 空间与锚点（灰盒）—— 已完成**；M1 已完成 |

---

## 目录规范

```
MedScene/
├── project.godot              工程配置（输入映射由 dev/tools 脚本生成）
├── export_presets.cfg         Windows 导出预设（嵌入 PCK，单 exe）
├── scenes/                    正式场景，入口 main.tscn
│   └── main.tscn
├── scripts/
│   ├── autoload/              EventBus（信号总线）、Director（流程导演）
│   ├── interaction/           M5 交互框架
│   └── camera/                M4 视角与输入
├── ui/                        M6 UI 场景与 Theme 资源
├── assets/
│   ├── models/                3D 资产（CC0 优先，见 assets/ASSETS.md）
│   ├── textures/
│   ├── materials/
│   └── hdr/                   Poly Haven HDRI
├── resources/
│   ├── data/                  M7 药品与处方 .tres
│   └── theme/                 UI Theme
├── dev/                       每个模块的独立验收场景 dev_<module>.tscn
│   └── tools/                 一次性脚本（如工程基线写入）
├── docs/                      工程文档
└── build/                     导出产物（已 gitignore）
```

**命名约定**

| 类型 | 约定 | 示例 |
|---|---|---|
| 场景 | 大驼峰 `.tscn` | `main.tscn`、`dev_m1.tscn` |
| 脚本 | 蛇形 `.gd` | `event_bus.gd`、`camera_rig.gd` |
| 资源 | 蛇形 `.tres` | `drug_amoxicillin.tres` |
| 验收场景 | `dev_<模块>.tscn` | `dev_m5.tscn` |
| 信号 | 过去式/被动式 | `step_changed`、`prompt_show` |
| 私有成员 | 下划线前缀 | `_current_step` |

---

## 开发约定（摘要，完整版见 `DESIGN.md` §1.3）

1. **1 unit = 1 m**，视点高度 1.20 m（坐姿）。
2. **节点之间不直接持有引用**，一律走 `EventBus` 信号 + `Director` 状态中枢。
3. **数据驱动**：药品与处方用 `.tres` Resource，改文案不改代码。
4. **交互统一**：所有 3D 物件继承 `Interactable`，「对准 + 提示 + 按 F」，无例外。
5. **鼠标模式**：默认光标可见；按住右键环顾，松开即恢复（决策 A）。
6. **全程等待玩家操作**，不设自动计时推进；5 分钟靠讲解撑起来。
7. **GDScript 全程静态类型注解**（未声明类型按 Error 处理）。
8. **范围以 `REQUIREMENTS.md` §6 为准**——想「顺手加一点」时先回去读那一节。

---

## 快速开始

```bash
cd E:/Code/GoDot/Projects/MedScene
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"

"$GODOT" --headless --path . --import      # 首次 clone 后必跑
"$GODOT" --path . res://dev/dev_m1.tscn    # M1 自检（版本/分辨率/FPS/Autoload）
"$GODOT" --path . res://dev/dev_m2.tscn    # M2 灰盒自检（1–6 切视角，P 截图）
```

详见 `docs/ENGINE.md`。

---

## M1 验收结果

| 验收项 | 结果 |
|---|---|
| 空场景 1080p ≥ 100 fps | ✅ **1537 fps 平均 / 108 fps 最低**（RTX 3050 Ti Laptop，vsync off，5 s 采样） |
| exe 在无 Godot 环境可启动 | ✅ `MedScene.exe --headless --quit` 退出码 0，Autoload 正常，无缺资源报错 |
| `git clone` 后可直接打开 | ✅ 仓库已初始化，LFS 规则已验证生效 |
| 输入映射 | ✅ `interact`(F) / `look_hold`(右键) / `ui_click`(左键) / `debug_reset`(R)，**已持久化到 `project.godot` 且实测可命中** |
| Autoload | ✅ `EventBus`、`Director` 均可访问 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m1.gd`
>
> 首版 M1 有两个静默缺陷，已修：① `InputMap.add_action()` 不写回 `ProjectSettings`，
> 输入动作退出进程即丢失；② `InputEventKey.new()` 默认 `device = 16`（非 -1），
> 导致按键匹配失败。详见 `docs/ENGINE.md` §4–5。

---

## M2 验收结果（灰盒阶段）

| 验收项 | 结果 |
|---|---|
| 三区空间成立、无穿墙 | ✅ 窗口 / 台面 / 药柜在 0°、90°、120°、175°、-90° 五个视角均可见 |
| 尺度比例合理 | ✅ 视点 1.20 / 台面 0.78 / 窗口台面 1.00 / 药柜 2.00，以 1 m 立方体与 1.70 m 占位体比对 |
| 12 个坐标锚点 | ✅ 12/12 存在且与 `docs/SPACE.md` §5 一致（容差 5 mm） |
| 锚点视线无遮挡 | ✅ 逐锚点射线检测，0 处被其他设备遮挡 |
| 静态碰撞 | ✅ 34 个 StaticBody3D 与 34 个 CollisionShape3D 一一对应 |
| 灰盒帧率 | ✅ 501 fps 平均 / 472 fps 最低（1080p，vsync off） |
| 药柜 3 个精细格位 | ⚠️ 体块与格位关系成立；材质与复制感属 M11 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m2.gd`
> 重新截图：`"$GODOT" --path . res://dev/dev_m2.tscn -- --shot`（输出 `dev/shots/`，已 gitignore）
>
> **未决项**：M4 的偏航限位 ±120° 与药柜位置冲突 —— 正后方格位在限位内看不到，
> 「转身取药」做不出来。需在 M4 开工前决策，详见 `docs/SPACE.md` §6。

**M2 交付物**

| 文件 | 说明 |
|---|---|
| `scenes/main.tscn` | 灰盒场景，177 节点（程序化生成） |
| `dev/tools/build_m2_graybox.gd` | 尺寸表 + 几何生成器，**改动后重跑会覆盖 main.tscn 的人工修改** |
| `dev/dev_m2.tscn` / `.gd` | 验收场景：6 个预设视角、尺度参照物、自动截图、帧率实测 |
| `dev/tools/verify_m2.gd` | 锚点坐标 + 视线遮挡 + 碰撞完整性自动检查 |
| `docs/SPACE.md` | 尺度表、坐标约定、锚点清单、偏航冲突分析 |
