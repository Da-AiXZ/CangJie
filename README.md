# 仓颉（Cangjie）

面向个人创作的小说 AI Agent 客户端与本地双核引擎工作区（当前聚焦 Android 端），以 Flutter 作为交互前端，在端侧 PRoot (`tawcroot`) Linux 环境中并行托管 DeepSeek Harness (`dsh`) 前台策划大脑与 `PlotPilot` 小说长文引擎。

- 当前版本基线与真机问题清单详见 [PROJECT_STATUS.md](./PROJECT_STATUS.md)。

---

## 目录结构

```text
仓颉/
├── app/                   # Flutter Android 客户端（UI、DSH WebSocket、PlotPilot 客户端、PRoot 宿主服务）
│   ├── lib/
│   │   ├── main.dart
│   │   ├── models/        # cangjie_models.dart（项目、会话、PlanCard、PlotPilot 状态模型）
│   │   ├── screens/
│   │   │   ├── home_shell.dart
│   │   │   └── standalone/ # 6 个独立管理页 + standalone_scaffold.dart
│   │   ├── services/      # cangjie_controller, dsh_client, plotpilot_client, live_cangjie_gateway, runtime_bridge
│   │   ├── theme/         # cangjie_tokens.dart
│   │   └── widgets/       # chat_area, composer_dock, left_drawer, right_drawer, bottom_sheets, fold_box, cangjie_icons
│   ├── android/           # Kotlin PRoot 生命周期服务 (ProotRuntimeService.kt, TarGzExtractor.kt, TawcrootHelper.kt)
│   └── test/              # live_gateway_test.dart, widget_test.dart
├── dsh-cangjie/           # DeepSeek Harness 主体与仓颉扩展插件工作区
│   ├── packages/cangjie/
│   │   ├── cangjie-critic/     # 仓颉前台人格 + 独立红队 story_critic 审校系统提示
│   │   ├── cangjie-lcm/        # 无损记忆（lcm_*）与不可变立项/铁律账本（ledger_*）
│   │   ├── cangjie-plotpilot/  # 本地草稿沙盒（draft_*）、Commit Gate 批量入库、3 级改稿手术、引擎控制
│   │   └── cangjie-skills/     # 4 个策划方法论技能 + 8 个流派技能（craft-* / genre-*）
│   └── packages/bundle/web-app/presets/ # cangjie.patch.yml & cangjie-critic.patch.yml
├── plotpilot-kernel/      # PlotPilot 4.8.1 长篇小说生成与一致性内核（Python / FastAPI / SQLite）
├── runtime-proot/         # Android arm64-v8a PRoot / tawcroot 预编译库、补丁与后端打包脚本
├── env.ps1                # 本地 F 盘构建工具链环境变量脚本（Windows PowerShell）
├── PROJECT_STATUS.md      # 当前开发进度、测试数据与已知未解决项记录
└── .gitignore             # 忽略构建产物、依赖目录、本地数据库、*.cjbin 与 rootfs 载荷
```

---

## 本地构建与测试说明

> [!NOTE]
> `*.cjbin`（如 `app/android/app/src/main/assets/runtime/cangjie-backends.cjbin`）、`app/android/app/src/main/jniLibs/`、`runtime-proot/rootfs/` 以及 `node_modules/` / `build/` 均属于生成产物或大体积运行时载荷，已通过 `.gitignore` 排除。在全新环境构建 Android APK 前，需按本机工具链重新编译并打包后端载荷。

1. **加载构建环境（按本机实际路径调整 `env.ps1`）**
   ```powershell
   . .\env.ps1
   ```
2. **编译与测试 `dsh-cangjie` 扩展**
   ```powershell
   cd dsh-cangjie
   .\node_modules\.bin\tsc.cmd -b packages/cangjie/cangjie-plotpilot packages/cangjie/cangjie-critic packages/cangjie/cangjie-skills packages/cangjie/cangjie-lcm
   .\node_modules\.bin\tsdown.cmd --config-loader native --env.DSH_BUILD_FACE host
   .\node_modules\.bin\vitest.cmd run packages/cangjie
   ```
   > 关键约束：构建 `packages/cangjie/*` 必须使用 `--env.DSH_BUILD_FACE host`；仅传 `client` 不会更新 `lib/index.js` 宿主产物。
3. **测试 `plotpilot-kernel`**
   ```powershell
   cd plotpilot-kernel
   python -m pytest tests/unit/application/ai_invocation/test_autopilot_contracts_and_policy.py tests/unit/engine/test_phase5_delegates.py tests/unit/application/engine/test_autopilot_recovery_policy.py tests/unit/engine/test_context_brief.py -v
   ```
4. **Flutter 静态检查、单测与 Android 构建**
   ```powershell
   cd app
   flutter analyze --no-pub
   flutter test --no-pub
   # 打包 runtime 后构建 APK：
   # python ..\runtime-proot\scripts\pack_backends.py
   # flutter build apk --debug --no-pub
   ```
