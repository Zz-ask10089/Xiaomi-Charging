# Xiaomi-Charging

基于 [chase535/turbo-charge](https://github.com/chase535/turbo-charge) v68 的二改模块，增加保留厂商温控配置处理、WebUI、充电状态监测及热区温度伪装等功能。

当前版本：`1.0.1`；版本代码：`1002`；模块 ID：`turbo-charge`。二改作者：酷安@都可以123；原作者：酷安@诺鸡鸭。

## 功能

- WebUI：查看电池温度、电量、电流、电压、功率、进程状态、设备节点和日志；提供 GitHub Release 检查更新。
- 按内核节点提供充电电流、模块温控限流、电量控制、阶梯充电和“伪旁路”应用名单等配置。
- 热区温度伪装脚本支持自动发现或手动指定热区；以真实电池温度阈值关断/恢复，并记录状态、事件和通知。
- 近 2 分钟功率/温度曲线、电池健康卡、配置预设及设备节点探测。

曲线数据仅保存在页面内存，关闭或重载页面后清空。页面功率为电池侧功率，不等于充电器输入功率。“伪旁路”通过降低充电电流模拟，不是真正硬件旁路。

## 温控行为

当前模板配置为 `FORCE_TEMP=0`、`FAKE_TEMP=25`、`FAKE_CUTOFF=45`、`FAKE_RESUME=41`、`FAKE_ZONES=auto`。固定电池温度上报默认关闭，但热区伪装默认配置开启。`fake_charge.sh` 会对识别出的热区尝试 bind mount 伪装温度，并在挂载或移除伪装时尝试终止 `mi_thermald`；设备 ROM 对守护进程重启和温控策略的行为各异。

本仓库的“保留厂商温控配置”表示安装/运行/卸载过程不清空或重建 `/data/vendor/thermal`，并不表示所有厂商温控判断全程不受影响。关闭热区伪装可将生效配置中的 `FAKE_TEMP` 设为 `0`。主程序仍会按配置写充电相关节点，支持情况取决于设备内核和厂商实现。

## 安装与使用

1. 用 Magisk、KernelSU 或 APatch 管理器安装 GitHub Release `v1.0.1` 中的 ZIP，按管理器提示重启。
2. 支持模块详情页 WebUI 的 KernelSU/APatch 管理器可打开 WebUI；普通浏览器没有管理器注入的 root 桥接。
3. 生效配置、旁路名单和日志位于 `/data/adb/turbo-charge/`。
4. 卸载时使用模块管理器；卸载脚本会清理运行数据，重要配置和日志请预先备份。

## 源码与打包

`module/` 是安装包内的模块源码树；`scripts/package.py` 会从该目录在仓库根目录生成 ZIP 和 SHA-256 校验文件。`update.json` 为管理器内置更新清单，GitHub Release 附件独立保存在 Releases 页面，不在代码树中重复存放。

在仓库根目录运行：

```sh
python3 scripts/package.py
```

主程序沿用上游构建产物，未在本仓库重新编译。其 SHA-256：

```text
f1b7247ca56b02fc34d2ba414625b962b867d9721c6fe2dbfd3c85ca14ecbe3c
```

## 管理器内置更新

`module/module.prop` 使用 `updateJson` 指向仓库根目录 `update.json`。已安装的 1.0（1001）没有此字段，需手动安装 1.0.1（1002）一次；此后兼容的模块管理器即可读取清单并检查新版本。

## 校验范围

静态检查可验证脚本语法、版本字段、ZIP 完整性及包内源码一致性；不等于真机刷入、充电测试或完整二进制审计。请按设备实际情况核实节点与温控行为。

## 来源与许可证

上游项目：<https://github.com/chase535/turbo-charge>（原作者：酷安@诺鸡鸭）。二改作者：酷安@都可以123。上游项目使用 AGPLv3；许可文本见仓库根目录 `LICENSE` 和 `module/LICENSE`。
