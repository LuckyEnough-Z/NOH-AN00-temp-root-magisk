# NOH-AN00 临时 root + Magisk 31.1 使用教程（usage.md）

> 目标设备：华为 Mate 40 Pro 5G（NOH-AN00），HarmonyOS 4.0.0.136，内核 Linux 5.10.43
> 漏洞：CVE-2026-43499（GhostLock，rtmutex remove_waiter UAF）
> 产出：**临时 root（uid=0）** + Magisk 31.1 live 安装（magiskd / su / 管理器 / 模块系统）+ 交互 pty root shell
> 性质：**RAM 临时性**，重启即失效；由 PC 侧 watcher 在每次开机后自动恢复（约 2–3 分钟）

---

## 目录

1. [它是怎么工作的（30 秒版）](#1-它是怎么工作的30-秒版)
2. [环境要求](#2-环境要求)
3. [一次性准备](#3-一次性准备)
4. [快速开始（3 步拿到 root）](#4-快速开始3-步拿到-root)
5. [日常使用（root 命令 / 交互 shell）](#5-日常使用root-命令--交互-shell)
6. [Magisk 功能使用（管理器 / 模块 / 授权）](#6-magisk-功能使用管理器--模块--授权)
7. [高级技巧（符号表 / iomem / 守卫 / 长稳）](#7-高级技巧符号表--iomem--守卫--长稳)
8. [常见问题 FAQ](#8-常见问题-faq)
9. [安全边界与已知限制](#9-安全边界与已知限制)
10. [文件地图](#10-文件地图)
11. [命令速查表](#11-命令速查表)
12. [卸载与清理](#12-卸载与清理)

---

## 1. 它是怎么工作的（30 秒版）

```
PC(Windows) ──adb──> 手机
  │
  ├─(1) trace_dump  读调度器 tracepoint 推 KASLR base
  ├─(2) 运行 exploit(cve.so)：KernelSnitch 页捕获 → GhostLock UAF →
  │      rb_erase 任意写 → 劫持 ashmem_misc.fops → CFI 任意读写
  ├─(3) rootsvc/fk3 提权：uid=0（shell 域）+ hvc3 伪造 policydb（行为层 permissive）
  ├─(4) 起三个常驻通道：
  │      · 文件通道  /data/local/tmp/su            （/data/local/tmp/su -c '...'）
  │      · pty relay  /dev/.hagisk_dev/hu           （hu -t 交互 shell）
  │      · Magisk live 安装（magiskd + 原生 su）     （/debug_ramdisk/su）
  └─(5) watcher 常驻：检测到手机重启 → 自动重跑 (1)-(4)
```

一切通过 **PC 侧 PowerShell 脚本**驱动，手机端无需任何 App（管理器是可选 UI）。
Magisk 是 **live 安装**（写在 /debug_ramdisk 的 tmpfs 上），重启会丢；但 `/data/adb` 里的
magisk.db / 模块 / 授权策略会保留，watcher 每次开机重装 Magisk 即可继续用。

---

## 2. 环境要求

| 项 | 要求 |
|---|---|
| 手机 | NOH-AN00（Mate 40 Pro 5G），HarmonyOS 4.0.x，内核 5.10.43，**已开启 USB 调试** |
| PC | Windows 10/11 + PowerShell 5.1+ ；adb 可用（默认路径 `adb`） |
| 连接 | USB 数据线；`adb devices` 能看到设备（首次需在手机上允许调试） |
| 权限 | 无需解锁 bootloader、无需 root、无需安装 App |
| 资料 | 工作区（base）含 `autoroot.ps1`、`noh-recover.ps1`、`IonStack-HW\build\...\cve-2026-43499`、`NOH-Probe\` |

> 若把项目拷到新电脑：解压 `NOH-Probe\backup\FINAL_20261202_2022.7z`，按包内 README 恢复；
> 只需把脚本里 `$adb` 路径改成你机器上的 adb.exe（或加进 PATH）。

---

## 3. 一次性准备

### 3.1 确认 adb
```powershell
adb devices          # 应显示 "<序列号>  device"
adb shell getprop sys.boot_completed   # 开机完成应为 1
```

### 3.2 检查工作区关键文件
```powershell
$ws = "<WORKSPACE>"
Test-Path "$ws\autoroot.ps1"                                  # True
Test-Path "$ws\IonStack-HW\build\WLZ-AN00\bin\cve-2026-43499" # True
Test-Path "$ws\NOH-Probe\lio-port\bin\Magisk-31.1.apk"        # True（管理器 APK，可选）
```

### 3.3 设备端文件（watcher 会自动推送，无需手动）
```
/data/local/tmp/cve.so              exploit
/data/local/tmp/trace_dump          KASLR base 探测
/data/local/tmp/su                  文件通道 su 包装
/data/local/tmp/hu                  relay/hu root 客户端
/data/local/tmp/guard.sh            写保护守卫
/data/local/tmp/magisk-adb/         Magisk live 安装 payload + setup.sh
```
> 这些文件第一次运行时由 `noh-recover.ps1` / `autoroot.ps1` 从归档/构建目录自动 push。

---

## 4. 快速开始（3 步拿到 root）

> 全程在 PC 的 PowerShell 里执行；手机保持息屏/锁屏都行（管理器 UI 才需要解锁）。

### 第 1 步：启动一键恢复（推荐）
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$ws\noh-recover.ps1"
```
它会：
- 检测是否已有 watcher 在跑（有则只打印状态，不会重复启动）
- 重启 adb server、等设备
- 补齐设备端缺失文件
- 启动 watcher（持续监听每一次开机）

### 第 2 步：等 2–3 分钟，看日志
```powershell
Get-Content "$ws\NOH-Probe\logs\autoroot.txt" -Tail 8 -Wait
```
成功标志（出现两行）：
```
[+] exploit: ROOT CONFIRMED
[+] boot: ROOT + MAGISK ready (su -c '...' works, magiskd up)
```

### 第 3 步：验证 root
```powershell
adb shell /debug_ramdisk/magisk -v      # 31.1:MAGISK:R
adb shell /debug_ramdisk/su -c id      # uid=0(root) ...
adb shell /dev/.hagisk_dev/hu -c 'id -u'   # 0
```

> 只修一次（处理后退出，不常驻）：给 `noh-recover.ps1` / `autoroot.ps1` 加 `-Once`。
> 失败会自动重启手机重试（最多 8 次）；成功率约 90%，中位耗时 ~2.5 分钟。

---

## 5. 日常使用（root 命令 / 交互 shell）

### 5.1 单条 root 命令（三种方式任选）
```powershell
# A. Magisk 原生 su（推荐，策略已授权 shell uid 2000）
adb shell /debug_ramdisk/su -c 'id'
adb shell /debug_ramdisk/su -c 'ls /data/system | head'

# B. hu relay（pty relay 提供）
adb shell /dev/.hagisk_dev/hu -c 'id'

# C. 文件通道（最老、最稳）
adb shell /data/local/tmp/su -c 'id'
```

### 5.2 交互式 pty root shell（vi / top / Ctrl-C 均可用）
```powershell
adb shell -t -t /dev/.hagisk_dev/hu -t
```
进入后是真正的 pty（提示符 `HWNOH:/data/local/tmp #`）：
```
id              # uid=0(root) gid=0(root) groups=0(root),1000(system),2000(shell)
top -n 1        # 全屏渲染
vi /data/x      # busybox vi 全屏编辑（系统无 /system/bin/vi）
sleep 120 然后 Ctrl-C   # 正常中断
```

### 5.3 常用 root 示例
```powershell
adb shell /debug_ramdisk/su -c 'cat /proc/1/comm'
adb shell /debug_ramdisk/su -c 'dd if=/dev/block/by-name/boot bs=1M count=1 2>/dev/null | sha256sum'
adb shell /debug_ramdisk/su -c 'mount -t tmpfs none /data/local/tmp/m && umount /data/local/tmp/m'
adb shell /debug_ramdisk/su -c 'ls /data/data | wc -l'
```

---

## 6. Magisk 功能使用（管理器 / 模块 / 授权）

### 6.1 打开管理器
1. **解锁手机屏幕**（锁屏后管理器 UI 才能操作；adb 自动化无法拉起第三方 Activity，这是华为解析限制）
2. 桌面打开 **Magisk** 图标（包名 `com.topjohnwu.magisk`，需已安装；安装命令见 6.5）
3. 主页应显示：`Magisk 31.1 (31100)`、`Zygisk 禁用`、`Ramdisk 是`

### 6.2 授权管理（su 授权）
- 新应用请求 root 时会弹窗/通知；也可以在 **超级用户** 页手动勾选/撤销
- 勾选 = 写 allow 策略 → 该应用之后直接拿到 root
- 命令行管理策略：
```powershell
# 列出现有授权
adb shell /debug_ramdisk/su -c '/debug_ramdisk/magisk --sqlite "SELECT uid,policy FROM policies"'
# 授权某个 uid（例：2000 shell）
adb shell /debug_ramdisk/su -c '/debug_ramdisk/magisk --sqlite "INSERT OR REPLACE INTO policies(uid,policy,until,logging,notification) VALUES(2000,2,0,1,1)"'
# 撤销
adb shell /debug_ramdisk/su -c '/debug_ramdisk/magisk --sqlite "DELETE FROM policies WHERE uid=2000"'
```

### 6.3 安装模块（systemless）
```powershell
# 推送模块 zip 并安装
adb push .\my_module.zip /data/local/tmp/my_module.zip
adb shell /debug_ramdisk/su -c '/debug_ramdisk/magisk --install-module /data/local/tmp/my_module.zip'

# 让它生效：模块要在"全新 magiskd 的 boot 序列"里挂载
#   - 方式 A（推荐）：重启手机，等 watcher 自动重跑（会整链重装 Magisk → 自动挂载模块）
#   - 方式 B：手动跑链（不重启整机，会停/起 zygote）：
adb shell /dev/.hagisk_dev/hu -c 'sh /data/local/tmp/magisk_chain.sh'

# 验证模块挂载（看 system_server 的命名空间，而不是 shell 自己的）
$SS = (adb shell pidof system_server).Trim().Split()[0]
adb shell /debug_ramdisk/su -c "grep -m2 hosts /proc/$SS/mountinfo"
```
> 注意：`/data/adb/modules` 持久；模块文件保留，挂载由每次 live 重装时完成。
> `magisk --post-fs-data` 在已运行的 magiskd 上是 no-op（见 FAQ Q6）。

### 6.4 Magisk 开关（Zygisk 必须保持禁用）
```powershell
adb shell /debug_ramdisk/su -c '/debug_ramdisk/magisk --sqlite "SELECT key,value FROM settings"'
# 期望：zygisk|0、bootloop|0、su_auto_response|0、su_request_timeout|10000、su_mnt_ns|0
```
> NOH 上不要开 `zygisk=1`：Magisk 31.1 已无内置 Zygisk，开启会导致 zygote 崩溃重启（详见 HANDOFF §20.5）。

### 6.5 安装管理器 APK（如果没装）
```powershell
adb install -r -g "$ws\NOH-Probe\lio-port\bin\Magisk-31.1.apk"
# 装完取 uid 并授权（一般管理器自己会被 magiskd 自动识别，可选）
```
> 首次 `adb install` 后管理器 APK 会显示在桌面；"状态页识别 magiskd"即验收通过。

---

## 7. 高级技巧（符号表 / iomem / 守卫 / 长稳）

### 7.1 runtime 符号表（ground truth）
```powershell
# kallsyms_full.txt = 240,795 个符号（dump 时 _text=0xffffffd3d6680000）
py tools\sym.py init_task                 # 地址/类型/相对 _text 偏移
py tools\sym.py 0x1a2654                  # 偏移反查符号
py tools\sym.py --grep ashmem             # 搜索
py tools\sym.py --diff                    # 与固件 nm 表交叉校验
```
> 在设备上临时看符号：先 `echo 0 > /proc/sys/kernel/kptr_restrict`（watcher 已设 0）。

### 7.2 /proc/iomem 真实物理地址
```powershell
adb shell /debug_ramdisk/su -c 'head -12 /proc/iomem'
# 读取真实物理布局（kptr_restrict=0 + permissive 才可见地址）
```

### 7.3 写保护守卫（防砖，工具链级）
```powershell
# 设备端加载守卫（在 root shell 里）：
adb shell -t -t /dev/.hagisk_dev/hu -t
. /data/local/tmp/guard.sh
guard_dd if=/dev/zero of=/dev/block/by-name/boot bs=1 count=1   # 默认拒绝 rc=90
guard_mount -o rw,remount /                                     # 默认拒绝 rc=91
guard_backup_system                                             # 备份 /data/system 关键文件
guard_cleanup                                                   # 清理临时文件
# 需要放行时：GUARD_ALLOW_BLOCK_WRITE=1 / GUARD_ALLOW_RW_MOUNT=1（会留审计日志）
```

### 7.4 长稳测试（82 分钟 Doze + 内存压力）
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$ws\stability_test.ps1" -Polls 8 -IntervalMin 10
# 输出：NOH-Probe\logs\STABILITY_TEST.txt
```

### 7.5 成功率统计
```powershell
py tools\autoroot_stats.py
# 输出：每 boot 的 root/总耗时、成功率、median/min/max
```

### 7.6 pty 交互验收
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$ws\pty_accept.ps1"
# 输出：NOH-Probe\logs\PTY_TEST.txt（id/tty/stty/top/Ctrl-C/vi）
```

---

## 8. 常见问题 FAQ

**Q1：重启手机后 root 没了？**
正常（RAM 临时性）。watcher 在跑 → 等 2–3 分钟自动恢复；watcher 没跑 → 执行 4.1 的
`noh-recover.ps1`。日志看 `NOH-Probe\logs\autoroot.txt`。

**Q2：adb 掉线/`no devices`？**
```powershell
adb kill-server; adb start-server; adb devices
```
仍不行：换线/换 USB 口；确认手机 USB 调试开启。`noh-recover.ps1` 已内置这几步。

**Q3：root 在，但 Magisk 没了（magiskd 不存在）？**
```powershell
# 优先用仍然存活的 relay 通道跑重装链
adb shell /dev/.hagisk_dev/hu -c 'sh /data/local/tmp/magisk_chain.sh'
# 验证
adb shell /debug_ramdisk/su -c 'id'
```
两条通道都挂了：直接跑 `noh-recover.ps1`（会重启手机重来）。

**Q4：`/debug_ramdisk/su -c id` 报 Permission denied？**
授权策略被改过。用任一根通道重新授权：
```powershell
adb shell /data/local/tmp/su -c '/debug_ramdisk/magisk --sqlite "INSERT OR REPLACE INTO policies(uid,policy,until,logging,notification) VALUES(2000,2,0,1,1)"'
```

**Q5：管理器显示 Zygisk 禁用，能否开启？**
不能（NOH 上会崩 zygote）。保持 `zygisk=0`。真要 Zygisk 需 zygisksu 模块（独立课题，未做）。

**Q6：装了模块但 `/system` 里看不到？**
已运行的 magiskd 上 `magisk --post-fs-data` 是 no-op，模块需要在"全新 magiskd 的 boot 序列"
挂载：重启等 watcher 自动重装，或手动 `magisk_chain.sh`。验证方法见 6.3（看 system_server 的 mountinfo）。

**Q7：设备反复重启 / 成功率低？**
属 page 捕获概率 + 偶发 BBOX 重置，watcher 会自动重试（8 次上限）。让手机连 PC、保持 watcher。
连续失败可让设备"冷"10–15 分钟再试。

**Q8：管理器 UI 打不开/自动启动不了？**
管理器是第三方 App，华为对 shell 隐藏了第三方 Activity 解析（`am start` 无法拉起），
只能在手机上解锁后点桌面图标；adb 自动化不可行。

**Q9：怎么确认整套都在线？**
```powershell
adb shell /debug_ramdisk/magisk -v; pidof magiskd
adb shell /debug_ramdisk/su -c 'id -u'          # 0
adb shell /dev/.hagisk_dev/hu -c 'id -u'        # 0
adb shell /data/local/tmp/su -c 'id -u'         # 0
```

**Q10：电脑重启后怎么恢复 watcher？**
跑 `noh-recover.ps1`；或设开机自启计划任务（见 8.1）。

### 8.1 开机自启（可选，推荐长期使用）
```powershell
schtasks /Create /SC ONLOGON /TN NOH-AutoRoot /F /TR "powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"<WORKSPACE>\autoroot.ps1\" -AutoRebootOnFail"
```

---

## 9. 安全边界与已知限制

| 限制 | 说明 |
|---|---|
| 临时性 | root/Magisk 全在 RAM；硬重启丢失，由 watcher 每 boot 重装（PC 需在线且 adb 连通） |
| 成功率 | 约 90%（10 次可解析引导中 9 次成功）；最慢一轮 ~9 分钟（多 attempt） |
| Zygisk | NOH 不可用（libzygisk 注入导致 zygote FD8 FIFO abort→重启），保持关闭 |
| KernelSU | 不可用（内核无 CONFIG_KPROBES，LKM 不匹配）；Magisk 是唯一管理器 |
| 管理器 UI | 需人工解锁手机操作；华为限制 shell 拉起第三方 Activity |
| SELinux 显示 | `getenforce` 仍显示 Enforcing（行为层 permissive），深层检测面存在 |
| 模块挂载时机 | 模块在下次 live 重装/软重启时挂载（见 Q6） |
| 系统风险 | 内核 page 捕获 / BBOX 可能导致偶发重启；别做裸块写/`rw` 重挂载（用 guard.sh） |
| 设备安全 | 不要清除锁屏密码、不要动 /data/system 关键文件（守卫已默认拦截写操作） |

> 本项目为**授权范围内的设备研究**产物，仅用于自有设备；请勿用于未授权设备。

---

## 10. 文件地图

### PC 工作区（`$ws = <WORKSPACE>`）
| 路径 | 说明 |
|---|---|
| `noh-recover.ps1` | **一键恢复**（检测 watcher→重启 adb→补文件→启动 watcher） |
| `autoroot.ps1` | watcher：每 boot 自动提权 + Magisk live 安装（`-AutoRebootOnFail` / `-Once`） |
| `stability_test.ps1` / `pty_accept.ps1` / `autoroot_stats_test.ps1` | 长稳/pty/统计脚本 |
| `IonStack-HW\` | exploit 源码（含 NOH 适配，commit `0e39dcb`） |
| `IonStack-HW\build\WLZ-AN00\bin\cve-2026-43499` | exploit 构建（= 归档 bin/cve.so） |
| `tools\` | sym.py / autoroot_stats.py / guard.sh / magisk_chain.sh / magisk_setup_patched.sh |
| `NOH-Probe\backup\FINAL_20261202_2022\` | **最终归档**（bin/scripts/tools/evidence/refs/source） |
| `NOH-Probe\backup\FINAL_20261202_2022.7z` | 单文件归档（15.2MB，含全部 308 files） |
| `NOH-Probe\logs\` | autoroot / 长稳 / pty / 守卫 / extras / Magisk / Zygisk 等证据日志 |
| `NOH-Probe\dumps\` | kallsyms_full.txt（240,795 符号）、iomem、meta/analysis |
| `NOH-Probe\lio-port\` / `NOH-Probe\ebg\` | LIO / EBG 参考移植包（Magisk live 安装蓝本） |
| `HANDOFF.md` | 全程技术记录（§0–§29） |
| `usage.md` | 本文档 |

### 手机端
| 路径 | 说明 |
|---|---|
| `/data/local/tmp/` | exploit、su、hu、trace_dump、guard.sh、magisk-adb payload |
| `/dev/.hagisk_dev/hu` | relay 部署的 hu（运行时） |
| `/debug_ramdisk/` | Magisk live MAGISKTMP（magisk/magiskd/su 等，运行时，重启丢失） |
| `/data/adb/` | 持久：magisk.db、modules/、magisk 二进制副本 |

---

## 11. 命令速查表

```powershell
# —— 恢复/启动 ——
powershell -NoProfile -ExecutionPolicy Bypass -File "$ws\noh-recover.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "$ws\autoroot.ps1" -AutoRebootOnFail
# —— 验证 ——
adb shell /debug_ramdisk/magisk -v
adb shell /debug_ramdisk/su -c id
adb shell /dev/.hagisk_dev/hu -c 'id -u'
# —— 交互 shell ——
adb shell -t -t /dev/.hagisk_dev/hu -t
# —— 模块 ——
adb push my_module.zip /data/local/tmp/
adb shell /debug_ramdisk/su -c '/debug_ramdisk/magisk --install-module /data/local/tmp/my_module.zip'
adb shell /dev/.hagisk_dev/hu -c 'sh /data/local/tmp/magisk_chain.sh'   # 使其挂载
# —— 授权 ——
adb shell /debug_ramdisk/su -c '/debug_ramdisk/magisk --sqlite "SELECT uid,policy FROM policies"'
# —— 日志 ——
Get-Content "$ws\NOH-Probe\logs\autoroot.txt" -Tail 20
adb shell cat /data/local/tmp/chain.log
# —— 统计 ——
py "$ws\tools\autoroot_stats.py"
```

---

## 12. 卸载与清理

### 12.1 停止 watcher
```powershell
# 找到并结束 autoroot.ps1 进程（或直接关掉启动它的窗口）
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match 'autoroot\.ps1' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
```

### 12.2 让 Magisk 从内存里消失（不重启）
```powershell
# 先切回 root 通道
adb shell /debug_ramdisk/su -c '/debug_ramdisk/magisk --stop'
# 注意：--stop 会卸载 /debug_ramdisk 并结束 magiskd，root 通道随后失效
```

### 12.3 恢复干净状态
- **最彻底**：重启手机（live Magisk + root 全部消失，内核状态复位；/data/adb 内容保留）
- 删除设备端工具（可选）：
```powershell
adb shell rm -f /data/local/tmp/cve.so /data/local/tmp/hu /data/local/tmp/trace_dump \
  /data/local/tmp/su /data/local/tmp/guard.sh /data/local/tmp/magisk_chain.sh /data/local/tmp/final_clean.sh
adb shell rm -rf /data/local/tmp/magisk-adb /data/local/tmp/guard_backups
```
- 删除 Magisk 持久数据（可选，彻底卸载 Magisk 痕迹）：
```powershell
adb shell /debug_ramdisk/su -c 'rm -rf /data/adb/magisk /data/adb/magisk.db /data/adb/modules /data/adb/post-fs-data.d /data/adb/service.d'
adb uninstall com.topjohnwu.magisk
```
- 删除测试模块（如还在）：`rm -rf /data/adb/modules/noh_overlay_test`

### 12.4 卸载后验证
```powershell
adb shell id -u          # 应为 2000（shell），即 root 已消失
adb shell ls /debug_ramdisk/magisk 2>&1   # 应为不存在（或重启后）
```

---

## 附：版本与归档

| 项 | 值 |
|---|---|
| exploit | `cve.so` sha256 `2c6a04cf7030cca586b9f97284780a1e7f8b3456f8d240c3f0ce94ecfddc1573` |
| 源码 | IonStack-HW commit `0e39dcb`（+ `source/IonStack-HW-NOH-port.patch`） |
| 最终归档 | `NOH-Probe\backup\FINAL_20261202_2022\`（308 files / ~43.8MB） |
| 单文件包 | `NOH-Probe\backup\FINAL_20261202_2022.7z`（15.2MB，sha256 `8f272326b0955528164a7ad0d75b34322ee05735005c06abf4bf6a7166617549`） |
| 支持库 | Magisk 31.1（`refs/lio-port/bin/Magisk-31.1.apk` + payload） |
| 技术记录 | `HANDOFF.md`（§29 最终交付状态） |

---

## 13. LSPosed 等价栈（Zygisk Next + Vector）

> 2026-12-02 已在本机落地并验证（阶段 A/B/D 全通过，详见 `NOH-Probe/zygisk/README.md`）。
> 结构：SELinux permissive 层 → Magisk 31.1 live → **Zygisk Next 1.5.3**（注入 zygote）→ **Vector v2.2**（Xposed 运行时 + LSPlant）→ Xposed 模块。

### 13.1 组件与文件
| 组件 | 设备端位置 |
|---|---|
| Zygisk Next 1.5.3 | `/data/adb/modules/zygisksu`（+ `zn_magisk_compat`） |
| Vector v2.2 | `/data/adb/modules/zygisk_vector`（daemon/apk/manager） |
| Vector 配置 | `/data/adb/lspd/config/modules_config.db` |
| 崩溃守卫 | `/data/local/tmp/zygisk_guard.sh`（状态 `/data/local/tmp/zg_guard/`） |

### 13.2 当前状态（重启后自动恢复）
- ZN 自检：`[✅arkinit, ✅zygote, ✅zygote_secondary, Root: ✅Magisk (31100)]`
- zygote64 maps：`libzygisk.so` + `zygisk_vector/zygisk/arm64-v8a.so` 各 3 段
- `vectord` 由 magisk_chain 自动启动；Vector CLI：Framework 2.2 / API 102
- 已启用模块示例：`com.omarea.vtools`（Scene，legacy Xposed API）

### 13.3 常用命令
```powershell
# 框架状态
adb shell /dev/.hagisk_dev/hu -c 'cd /data/adb/modules/zygisk_vector && sh ./cli --json status'
# 模块列表 / 启用 / 禁用
adb shell /dev/.hagisk_dev/hu -c 'cd /data/adb/modules/zygisk_vector && sh ./cli modules ls'
adb shell /dev/.hagisk_dev/hu -c 'cd /data/adb/modules/zygisk_vector && sh ./cli modules enable <pkg>'
# scope（作用于哪些 App；格式 pkg/uid）
adb shell /dev/.hagisk_dev/hu -c 'cd /data/adb/modules/zygisk_vector && sh ./cli scope set <pkg> com.android.settings/0'
# 验证注入（目标 App 启动后）
adb shell "logcat -d | grep -aE 'Vector|Loading legacy module' | tail -10"
# 崩溃守卫状态 / 手动禁用
adb shell /dev/.hagisk_dev/hu -c 'sh /data/local/tmp/zygisk_guard.sh status'
adb shell /dev/.hagisk_dev/hu -c 'sh /data/local/tmp/zygisk_guard.sh disable'
```

### 13.4 管理器 UI
- 已安装 `org.matrix.vector.manager`；系统通知显示 "Vector 已加载"
- **需解锁手机后**从通知或桌面图标进入（华为对 shell 隐藏第三方 Activity，adb 无法拉起）

### 13.5 故障处理 / 回滚
| 症状 | 处理 |
|---|---|
| zygote 注入后设备重启循环 | guard 在连续 2 次 "armed 未 stable" 后自动 disable zygisksu+zygisk_vector；也可手动 `zygisk_guard.sh disable` |
| Vector 模块加载失败 | `adb shell "logcat -d | grep -aE 'Vector|LSPosed'"`；检查 `/data/adb/lspd/config/modules_config.db` 与 scope |
| 想临时关闭 Zygisk | `touch /data/adb/modules/zygisksu/disable` + `magisk --sqlite "…zygisk=0"`，重启 |
| 完全移除 | 删 `/data/adb/modules/{zygisksu,zn_magisk_compat,zygisk_vector}`、`pm uninstall org.matrix.vector.manager`，重启 |
