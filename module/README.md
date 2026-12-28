# 充电加速（保留厂商温控配置版）

**版本：1.09**  
二改作者：酷安@都可以123。基于上游 [`chase535/turbo-charge`](https://github.com/chase535/turbo-charge)（原作：酷安@诺鸡鸭）修改。此版本保留厂商温控配置目录，不再按上游原版方式删除并重建 `/data/vendor/thermal`；但模块仍包含充电电流控制、电池温度上报控制和热区温度伪装等功能，不能据名称理解为所有温控判断始终不受影响。

## 功能概览

- 主程序按配置调整充电电流、温控限流、电量控制及阶梯充电相关行为。是否生效取决于设备暴露的 sysfs 节点和厂商实现。
- WebUI 可查看充电状态、温度、电压、电流、节点可用性、日志和配置；支持配置校验及只读真旁路节点探测。
- 页面顶部从仓库根目录 `update.json` 读取最新版及更新日志，避免依赖易触发限流的 GitHub Releases API；需能访问 `raw.githubusercontent.com`。
- 更新清单发布版本为 1.09，新增充电会话历史列表。
- `module.prop` 配置管理器内置更新源 `updateJson`；管理器读取仓库根目录 `update.json` 获取最新版本和安装包链接。
- `fake_charge.sh` 可自动发现或手动指定热区，向匹配热区挂载伪装温度；按真实电池温度阈值关断和恢复伪装，并记录状态、事件及通知。
- “伪旁路”不是电池旁路供电，而是尝试降低充电电流。
- 集成 FreePPS 公版 PPS 支持；模块详情页的“操作”按钮调用 `action.sh`，可在运行中切换 PPS 锁定状态，不需要重启。
- FreePPS 状态卡显示开关、守护进程和 PPS 节点；兼容性诊断只读汇总关键节点。
- 实时状态页以两张独立的历史图显示功率/时间和电池温度/时间；纵轴分别标注功率和温度刻度，横轴显示采样时间。
- 充电历史在本机 WebView 保存会话开始时间、电量变化和持续时长；支持全部、≤20%、≤50%、≤80%筛选，单条删除和清空。
- 配置写入自动快照；配置备份页可手动备份/恢复，恢复前先备份当前配置，最多保留 20 份。
- 更新检查失败会显示清单 URL、HTTP 状态和具体网络/数据错误。配置写入自动保存快照；配置备份页可手动备份/恢复，恢复前自动备份当前配置，最多保留 20 份。

## 温控与默认配置说明

当前模板中 `FORCE_TEMP=0`，即关闭主程序的固定电池温度上报功能；`FAKE_TEMP=25` 且 `FAKE_ZONES=auto`，因此热区伪装功能默认处于启用配置状态。脚本在真实电池温度达到 `FAKE_CUTOFF` 时撤除伪装，低于或等于 `FAKE_RESUME` 时尝试恢复。设备节点、传感器命名和 ROM 行为存在差异，自动识别结果不保证适用于每台设备。

热区伪装会改变被挂载热区的读数；脚本还会在伪装挂载或移除时尝试终止 `mi_thermald`。厂商守护进程是否自动重启及其温控行为由设备系统决定。因此，本版的准确描述是“保留厂商温控配置文件/目录”，不是保证厂商温控链路完全原样运行。若希望关闭新增热区伪装，可将生效配置中的 `FAKE_TEMP` 设为 `0`；若启用了 `FORCE_TEMP`，也会改变电池温度读数，建议确认理解后再使用。

## 安装与文件

通过 Magisk、KernelSU 或 APatch 管理器安装 ZIP，并按管理器提示重启。安装脚本会将模块文件写入管理器模块目录，并在 `/data/adb/turbo-charge/` 保存运行配置和日志。配置文件：

```text
/data/adb/turbo-charge/option.txt
/data/adb/turbo-charge/bypass_charge.txt
/data/adb/turbo-charge/log.txt
```

WebUI 位于支持模块详情页 WebUI 的 KernelSU/APatch 管理器中；不要用普通浏览器直接打开模块 HTML，因为 root 桥接由管理器注入。

卸载时优先使用模块管理器。模块卸载脚本会移除该模块的伪装挂载并删除 `/data/adb/turbo-charge/` 运行数据；需要保留配置或日志时请先自行备份。

## 主要配置项

| 配置 | 作用 |
|---|---|
| `CYCLE_TIME` | 主程序配置循环间隔，秒 |
| `FORCE_TEMP` | 是否启用主程序的固定电池温度上报 |
| `CURRENT_MAX` | 充电电流上限配置，单位 μA；需设备节点支持 |
| `TEMP_CTRL` / `TEMP_MAX` / `HIGHEST_TEMP_CURRENT` / `RECHARGE_TEMP` | 模块自带的温控限流参数 |
| `POWER_CTRL` / `CHARGE_STOP` / `CHARGE_START` | 电量停止与恢复充电控制 |
| `STEP_CHARGING_DISABLED` / `STEP_CHARGING_DISABLED_THRESHOLD` | 阶梯充电控制 |
| `BYPASS_CHARGE` | “伪旁路”功能开关，配合应用包名列表使用 |
| `FAKE_TEMP` | 热区伪装温度；`0` 关闭 |
| `FAKE_CUTOFF` / `FAKE_RESUME` | 真实电池温度关断与恢复阈值 |
| `FAKE_ZONES` | `auto` 自动发现，或逗号分隔的热区编号 |

## FreePPS 开关

模块集成上游 FreePPS 的 ARM64 二进制。服务启动后默认启用 PPS 锁定，模块详情页点击“操作”即可运行 `action.sh`，在启用/暂停之间切换。每次切换会沿用上游原文同步更新主模块 `module.prop` 的描述前缀：启用为 `[✅锁定PPS支持⚡]`，暂停为 `[⏸️PPS已暂停💤]`。管理器刷新模块详情页后即可看到当前状态。WebUI 状态卡会同时显示 `free` 状态、进程和 PPS 节点存在/可写情况。开关状态保存在 `/data/adb/turbo-charge/ps/free`。FreePPS 与部分厂商私有 MIPPS 协议可能存在冲突，请按充电器和机型实际情况切换；集成二进制的来源和许可见 `FreePPS-NOTICES`。

WebUI 的兼容性诊断页只读检查电池、阶梯充电、温控目录及 FreePPS 节点；“存在/可写”不等于协议已经验证。

## 致谢

特别感谢 FreePPS 项目作者 **GitHub@Seyud**、原模块作者 **酷安@瓦力喀**，以及 **酷安@低线阻狂魔**、**酷安@花橋桥** 提供节点与测试经验。本模块只是集成 FreePPS 的发布版本，FreePPS 的原始代码、二进制和 GPLv3 许可归其上游项目所有。

WebUI 对多数配置项设置了白名单与范围校验；直接编辑配置文件时仍应保持整数、范围合理且键名正确。不同机型的单位、节点语义和支持情况可能不同，不要把“节点存在”理解为功能一定生效。

## 修改记录

完整版本说明见 [`Changelog_All.md`](Changelog_All.md)。当前显示版本为 `1.09`；FreePPS 使用上游 ARM64 构建产物，本包未重新编译 turbo-charge 主程序。上游仓库参考快照：`8b855cfbc037a496eff3a9b2144346437a3c83cd`（2026-06-27）。

## 上游与许可

上游项目：<https://github.com/chase535/turbo-charge>  
上游 README 声明程序遵循 AGPLv3。此改版保留上游来源信息；分发时应同时保留适用许可文本及相应源码/修改信息。仓库内 `LICENSE` 文件随包提供。

上游 README 提到的构建组件包括 aarch64-linux-musl-gcc、mimalloc 与 CMake；本定制包还添加 shell/WebUI 文件。上述说明是项目来源信息，不代表本 ZIP 内每个二进制都已由当前源码重新构建。
