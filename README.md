# NOH-AN00 临时 Root + Magisk + LSPosed 等价栈

> 华为 Mate 40 Pro 5G（NOH-AN00，HarmonyOS 4.0.0.136，内核 Linux 5.10.43）上的
> **临时 root** 研究项目：通过 CVE-2026-43499 取得 uid=0，在内存中完成
> **Magisk 31.1 live 安装**，并进一步落地 **Zygisk Next + Vector** 的
> **LSPosed 等价 Xposed 框架**。
>
> ⚠️ **仅限自有设备与经授权的安全研究。** 详见下方《法律与伦理声明》。

## 这是什么

本项目是一套完整的**设备侧无持久化** root 方案：

```
PC(Windows) ──adb──> NOH-AN00
  1. trace_dump 泄漏 KASLR
  2. exploit(CVE-2026-43499) 内核任意读写 → uid=0
  3. 内存中 live 安装 Magisk 31.1（magiskd / su / 模块系统）
  4. Zygisk Next 注入 zygote → Vector(LSPosed 继任) → Xposed 模块生效
  5. PC 侧 watcher 常驻：每次开机自动重做 1-4（约 2-3 分钟）
```

所有改动都在内存中（`/debug_ramdisk` tmpfs），**重启即失效**；持久部分只有
`/data/adb`（Magisk 配置/模块/授权策略）和 `Zygisk Next / Vector` 模块文件。
`autoroot.ps1` watcher 负责每次开机自动恢复整条链。

## 能力矩阵（已在真机验证）

| 能力 | 状态 |
|---|---|
| 临时 root（uid=0，SELinux 行为层 permissive） | ✅ |
| Magisk 31.1 live 安装 + 原生 su | ✅ |
| Magisk 模块系统（systemless overlay，全命名空间传播） | ✅ |
| Zygisk Next 1.5.3 注入（zygote maps 有 libzygisk） | ✅ |
| Vector v2.2 框架（API 102）+ 真实 Xposed 模块 hook | ✅ |
| 交互式 pty root shell（vi/top/Ctrl-C） | ✅ |
| autoroot 自动恢复（成功率 ~90%，中位 155s root / 168s 到 Magisk） | ✅ |
| 崩溃守卫（zygote 注入失败自动禁用模块，防 bootloop） | ✅ |
| 长稳（82min Doze + 5GB 内存压力） | ✅ |
| Zygisk 关闭时的 Magisk 官方 Zygisk | ❌（31.1 已移除内置，用 Zygisk Next） |

## 目录结构

| 路径 | 内容 |
|---|---|
| `HANDOFF.md` | 全程技术记录（§0-§30，含偏移、现象、踩坑、结论） |
| `usage.md` | 使用教程（快速开始 / 日常用法 / Magisk 功能 / FAQ / 卸载清理） |
| `noh-recover.ps1` | 一键恢复（检测 watcher → 重启 adb → 补文件 → 启动 watcher） |
| `autoroot.ps1` | 开机自动 watcher：提权 + Magisk live 安装 + post-boot 守卫标记 |
| `stability_test.ps1` / `pty_accept.ps1` / `autoroot_stats_test.ps1` | 长稳 / pty 验收 / 成功率统计 |
| `tools/` | sym.py（kallsyms 查询）、guard.sh、magisk_chain.sh、zygisk_guard.sh、zygisk_stage_*.sh、su 包装器等 |
| `IonStack-HW/` | exploit 源码（上游 Apache-2.0，含本项目的 NOH target 适配；见 `patches/`） |
| `patches/IonStack-HW-NOH-port.patch` | 本项目对 IonStack-HW 的全部修改 |
| `zygisk/` | Zygisk Next + Vector 研究记录（阶段 A/B/D 证据、管理器截图） |

## 快速开始

### 0) 声明

运行前请确认：**这是你自己的设备**，或你已获得设备所有者与相关代码作者的明确授权，
并了解临时 root / 内核内存利用可能导致的设备损坏风险。详见文末声明。

### 1) 环境

- Windows 10/11 + PowerShell 5.1+ + adb（加入 PATH 或修改脚本内 `$adb`）
- NOH-AN00，HarmonyOS 4.0.x，内核 5.10.43，已开启 USB 调试
- 工作区布局：把本仓库放到某个目录 `<WORKSPACE>`，并按下面第 2 步准备第三方材料

### 2) 第三方材料（本仓库不打包，请从官方来源获取）

按 `usage.md`/`HANDOFF.md` 中的说明放置：

| 材料 | 官方来源 | 放置位置 |
|---|---|---|
| Magisk live 安装适配（LIO-AL00-Proot） | https://github.com/djakh564/LIO-AL00-Proot | `<WORKSPACE>\NOH-Probe\lio-port\` |
| IonStack-EBG 参考脚本 | https://github.com/WM-BT/IonStack-EBG | `<WORKSPACE>\NOH-Probe\ebg\` |
| Magisk（31.1） | https://github.com/topjohnwu/Magisk/releases | 由 LIO 包提供或按脚本放入 |
| Zygisk Next 1.5.3 | https://github.com/Dr-TSNG/ZygiskNext/releases | 设备 `/data/local/tmp/zygisknext-1.5.3.zip` |
| Vector v2.2 | https://github.com/JingMatrix/Vector/releases | 设备 `/data/local/tmp/vector-v2.2-release.zip` |
| NeoZygisk（可选） | https://github.com/JingMatrix/NeoZygisk/releases | 备用 |
| 固件符号表 | 自备固件/内核 | `NOH-firmware/`（本项目不分发） |

### 3) 启动

```powershell
# 一键恢复/启动（推荐）
powershell -NoProfile -ExecutionPolicy Bypass -File .\noh-recover.ps1

# 等 2-3 分钟，看日志出现 ROOT + MAGISK ready
Get-Content .\NOH-Probe\logs\autoroot.txt -Tail 20 -Wait

# 验证
adb shell /debug_ramdisk/magisk -v      # 31.1:MAGISK:R
adb shell /debug_ramdisk/su -c id      # uid=0(root)
adb shell -t -t /dev/.hagisk_dev/hu -t # 交互 pty root shell
```

LSPosed（Zygisk Next + Vector）的安装/启用/scope/管理器用法见 `usage.md` 第 13 节与
`zygisk/README.md`。

## 研究要点（详见 HANDOFF.md）

- **CVE-2026-43499（GhostLock）**：KernelSnitch 页捕获 → rtmutex `remove_waiter` UAF →
  `rb_erase` 任意写 → 劫持 `ashmem_misc.fops` → configfs 实现内核任意读写
- **SELinux 行为层 permissive**：不修改 `getenforce`，通过内核写伪造 policydb 让检查放行
- **Magisk live 安装**：/data/adb 持久 + /debug_ramdisk 临时；模块 post-fs-data 在
  fresh magiskd 序列执行
- **Zygisk Next**：EBG 两遍法（先起 magiskd → 写 zygisk=0 → 再 setup 起 zygiskd 并重启 zygote）
- **Vector**：手装模块 + 启动 vectord + `cli modules enable` / `scope set`
- **崩溃守卫**：boot-id/streak 状态机，连续 2 次注入失败自动禁用模块

## 已知限制

1. 临时性：root/Magisk 重启即失效（watcher 每次开机自动恢复）
2. exploit 成功率 ~90%（page 捕获概率），失败由 watcher 自动重试/重启
3. 需要 PC 侧 watcher 常驻（无纯手机端持久化入口）
4. Zygisk 必须保持关闭（Magisk 31.1 已移除内置；用 Zygisk Next 模块）
5. KernelSU 不可用（该内核无 CONFIG_KPROBES）
6. 管理器 UI 需人工解锁后操作（厂商限制 shell 拉起第三方 Activity）

## 致谢

- [qwe28256/IonStack-HW](https://github.com/qwe28256/IonStack-HW)（Apache-2.0）：
  exploit 主体与本项目适配基础
- [NebuSec/CyberMeowfia](https://github.com/NebuSec)、BuSung-dev、sarabpal-dev 等
  IonStack-HW 上游（见 `IonStack-HW/NOTICE`）
- [djakh564/LIO-AL00-Proot](https://github.com/djakh564/LIO-AL00-Proot)：Magisk live
  安装蓝本（本项目仅引用，不分发）
- [WM-BT/IonStack-EBG](https://github.com/WM-BT/IonStack-EBG)：Zygisk Next 配方与踩坑
  （仅引用，不分发）
- [topjohnwu/Magisk](https://github.com/topjohnwu/Magisk)（GPL-3.0）
- [Dr-TSNG/ZygiskNext](https://github.com/Dr-TSNG/ZygiskNext)（GPL-3.0）
- [JingMatrix/Vector](https://github.com/JingMatrix/Vector)（GPL-3.0）、
  [JingMatrix/NeoZygisk](https://github.com/JingMatrix/NeoZygisk)（GPL-3.0）
- [JingMatrix/LSPlant](https://github.com/JingMatrix/LSPlant)（LGPL-3.0）

## 许可证

本项目原创部分采用 **Apache License 2.0**（见 `LICENSE`）；
`IonStack-HW/` 目录为其上游原样代码（Apache-2.0，保留其 `LICENSE` 与 `NOTICE`），
本项目对其的修改见 `patches/`。
其他引用项目（Magisk / Zygisk Next / Vector / LIO / EBG 等）仅以链接方式引用，
其代码与二进制版权归各自作者所有，遵循各自许可证（GPL-3.0 等）。

## 法律与伦理声明

本项目仅面向**自有设备的兼容性研究、系统定制与安全学习**。使用者必须：
1. 只对自己拥有或获得明确书面授权的设备使用；
2. 遵守所在国家/地区法律（包括但不限于计算机系统安全、逆向工程与出口管制相关法规）；
3. 不将本项目用于未授权设备、他人设备或任何非法用途；
4. 理解内核内存利用可能导致设备不稳定、数据丢失或硬件损坏，风险自负；
5. 漏洞信息（CVE-2026-43499）请遵循负责任披露原则，不要用于大规模攻击。

作者不对任何滥用或由此产生的后果承担责任。
