# MedScene

基于 Godot 4 的医学主题「类 VR」演示场景：第一人称视角的门诊药房发药流程，
用于课程设计成果展示。开发者本人操作 + 同步讲解，单轮约 5 分钟。

| 项 | 内容 |
|---|---|
| 引擎 | Godot 4.7.2.stable（锁定，见 `docs/ENGINE.md`） |
| 平台 | Windows x64 |
| 需求文档 | `REQUIREMENTS.md` v1.0 |
| 技术方案 | `DESIGN.md` v1.1（四层十二模块） |
| 当前阶段 | **M1 工程基座 —— 已完成** |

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
```

详见 `docs/ENGINE.md`。

---

## M1 验收结果

| 验收项 | 结果 |
|---|---|
| 空场景 1080p ≥ 100 fps | **待补** —— 需在目标机（RTX 3050 Ti Laptop）上运行 `dev/dev_m1.tscn` 实测 |
| exe 在无 Godot 环境可启动 | ✅ `MedScene.exe --headless --quit` 退出码 0，Autoload 正常，无缺资源报错 |
| `git clone` 后可直接打开 | ✅ 仓库已初始化，LFS 规则已验证生效 |
| 输入映射 | ✅ `interact`(F) / `look_hold`(右键) / `ui_click`(左键) / `ui_*` / `debug_reset`(R) |
| Autoload | ✅ `EventBus`、`Director` 均可访问 |

> 帧率一项留白是刻意的：当前开发环境不是目标机，在此处测出的数字没有参考价值。
> M1 提供了 `dev/dev_m1.tscn` 作为测量工具，请在 3050 Ti 笔记本上跑一次并回填本表。
