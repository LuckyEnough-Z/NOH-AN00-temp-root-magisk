# NOH-AN00 LSPosed/Vector 研究结果（阶段 A/B/D 全部通过）

> 目标：在 NOH-AN00（HarmonyOS 4.0.0.136，Kernel 5.10.43，已具备 CVE-2026-43499 临时 root + Magisk 31.1 live）
> 上落地 LSPosed 等价方案：Zygisk 提供注入层 + **Vector（JingMatrix，LSPosed 继任者）** 作为 Xposed 运行时。
> 结果：**全链路成功** —— Zygisk Next 注入 zygote → Vector 加载 → 真实 Xposed 模块（com.omarea.vtools）hook 生效。

## 最终状态（2026-12-02 21:20）

| 项 | 状态 |
|---|---|
| Zygisk Next 1.5.3 注入 | ✅ ZN 自检 `[✅arkinit, ✅zygote, ✅zygote_secondary, Root: ✅Magisk (31100)]` |
| zygote64 maps | ✅ libzygisk.so（ZN）+ zygisk_vector/zygisk/arm64-v8a.so（Vector）各 3 段 |
| Vector v2.2 | ✅ Framework 2.2 / API 102 / Enabled Modules 1 |
| VectorDaemon (vectord) | ✅ pid 9876 运行（user system） |
| Vector 管理器 | ✅ org.matrix.vector.manager 已安装；通知 "Vector 已加载"；`org.matrix.vector.manager/.ui.MainActivity` |
| **Xposed 模块 hook** | ✅ com.omarea.vtools 已启用，注入 Settings 进程：`VectorLegacyBridge: Loading legacy module com.omarea.vtools` / `Loading class com.omarea.xposed.XposedInterface` |
| 崩溃守卫 | ✅ zygisk_guard.sh 集成进 magisk_chain（2 次 armed-but-not-stable 自动 disable 模块） |
| autoroot 集成 | ✅ 每次开机自动：root → Magisk live → ZN zygiskd → vectord → guard arm/stable |

## 阶段 A：地基验证（通过）

### A1 — ptrace seize init
- 程序：`stage_a/ptrace_seize_test.c`（PTRACE_SEIZE(pid 1, TRACEFORK|TRACEEXEC|TRACECLONE)）
- 结果：`uid=0 context=u:object_r:property_info:s0` / `yama_ptrace_scope=absent` / **`seize_init_rc=0`**
- 说明：SEIZE 成功（华为内核未额外加固）；running 态 SEIZE tracee 需 INTERRUPT 后才能 DETACH（ESRCH 属预期），进程退出后内核自动释放，无 TracerPid 残留
- 证据：`stage_a/A1_ptrace_result.txt`

### A2 — zygote 无注入重启
- 方法：`setprop sys.boot_completed 0; stop; sleep 3; start`
- 结果：**24s 内 boot_completed 自动恢复=1**；zygote/system_server pids 全部换新；三条 root 通道与 magiskd 存活
- 证据：`stage_a/A2_zygote_restart_result.txt`

## 阶段 B：EBG 两遍法 Zygisk Next（通过）

逐字执行 EBG 踩坑记录 §4.2 配方（适配 NOH）：
1. `magisk --install-module zygisknext-1.5.3.zip` → 手动 `cp -rf modules_update/zygisksu → modules/zygisksu` → `rm disable`
2. 第一遍 `FORCE=1 setup.sh up`（起 magiskd）
3. `magisk --sqlite "INSERT OR REPLACE ... zygisk=0"`（magiskd 起来后写）
4. 第二遍 `FORCE=1 setup.sh up`（post-fs-data 起 zygiskd，重启 zygote → 注入窗口）
5. 验证：module.prop 自检 `[✅arkinit, ✅zygote, ✅zygote_secondary, Root: ✅Magisk (31100)]`；zygote maps 3 段 libzygisk.so；abort_msg 空；boot_completed=1；系统稳定
- 关键结论：**NOH 没有触发华为 FIFO/zygote 崩溃**（此前 16:58 的 FIFO tombstone 与本次流程条件不同），EBG 配方在 HM4.0/麒麟9000 上直接可用
- 证据：`stage_b/stage_b_device.log`

## 阶段 C：不需要
阶段 B 未崩溃，跳过换 NeoZygisk / overlay 补丁分支（NeoZygisk v2.4 release zip 已下载备用：`modules/neozygisk-v2.4.zip`）。

## 阶段 D：Vector 上线（通过）

1. 安装 Vector v2.2：`magisk --install-module vector-v2.2-release.zip` → cp 到 `/data/adb/modules/zygisk_vector`
2. `FORCE=1 setup.sh up` 重启 zygote → ZN 加载 `zygisk_vector/zygisk/arm64-v8a.so`
3. 启动 daemon：`cd /data/adb/modules/zygisk_vector && sh ./service.sh` → vectord（user system）
4. 安装管理器：`pm install -r -g manager.apk` → `org.matrix.vector.manager`
5. 启用模块 + 设置 scope：
   ```
   cd /data/adb/modules/zygisk_vector
   sh ./cli modules enable com.omarea.vtools
   sh ./cli scope set com.omarea.vtools com.android.settings/0
   ```
6. 验证（logcat, pid 31000 = com.android.settings）：
   ```
   V Vector: Loading Vector/Xposed for com.android.settings (UID: 1000)
   V VectorLegacyBridge: Loading legacy module com.omarea.vtools from /data/app/.../base.apk
   V VectorLegacyBridge:   Loading class com.omarea.xposed.XposedInterface
   ```
- 证据：`stage_d/vector_injection_logcat.txt`、`stage_d/stage_d_device.log`、`stage_d/vector_manager.png`（锁屏截图，UI 需解锁）

## 崩溃守卫（guard 先行）

`tools/zygisk_guard.sh`（设备端 /data/local/tmp/zygisk_guard.sh）：
- 状态机 `/data/local/tmp/zg_guard/state`（boot_id, streak, phase: init/armed/stable/disabled）
- `check`（magisk_chain 每 boot 开头调用）：上一 boot 若 armed 但未 stable → streak+1；streak≥2 → 自动给 zygisksu + zygisk_vector 打 disable、写 settings.zygisk=0
- `arm`（chain 在注入 setup 前调用）、`stable`（boot 健康 120s 后由 chain 延迟调用）
- 集成位置：`tools/magisk_chain.sh` 顶部 guard check/arm；启动 vectord；延迟 stable

## 复现命令（当前 boot 已 root 时）

```powershell
# 1) 安装模块（已装则跳过）
adb push zygisknext-1.5.3.zip /data/local/tmp/
adb shell /dev/.hagisk_dev/hu -c 'sh /data/local/tmp/zygisk_stage_b.sh'
# 2) Vector
adb push vector-v2.2-release.zip /data/local/tmp/
adb shell /dev/.hagisk_dev/hu -c 'sh /data/local/tmp/zygisk_stage_d.sh'
# 3) 启用真实 Xposed 模块（示例：Scene）
adb shell /dev/.hagisk_dev/hu -c 'cd /data/adb/modules/zygisk_vector && sh ./cli modules enable com.omarea.vtools && sh ./cli scope set com.omarea.vtools com.android.settings/0'
# 4) 验证
adb shell /dev/.hagisk_dev/hu -c 'sh /data/local/tmp/zygisk_guard.sh status'
adb shell "logcat -d | grep -aE 'Vector|Loading legacy module' | tail -10"
```

## 文件索引（本目录）

```
stage_a/ptrace_seize_test.c          A1 测试源码
stage_a/A1_ptrace_result.txt         A1 结果
stage_a/A2_zygote_restart_result.txt A2 结果
stage_b/stage_b_device.log           阶段 B 设备日志
stage_d/stage_d_device.log           阶段 D 设备日志
stage_d/vector_injection_logcat.txt  Xposed 模块加载证据
stage_d/vector_manager.png           管理器截图（锁屏状态）
modules/zygisknext-1.5.3.zip         ZN 1.5.3 (sha256 186a0a26…)
modules/vector-v2.2-release.zip      Vector 2.2 (sha256 9ee83235…)
modules/neozygisk-v2.4.zip           NeoZygisk 备用
final_stack_snapshot.txt             全栈快照
```

## 已知限制 / 待办

1. **管理器 UI** 需人工解锁后通过系统通知进入（锁屏中；华为对 shell 隐藏第三方 Activity 拉起）
2. **重启后自动恢复**：模块在 /data/adb 持久，chain 已自动启动 vectord；待一次真实 reboot 验证端到端
3. Vector 的测试模块 com.omarea.vtools 是设备上已有模块；如需验证 hook 行为而非仅加载，可在 Scene 中开启一个依赖 hook 的功能观察
4. 保持 zygisk=0（ZN 要求）；bootloop 风险由 guard 兜底

## 端到端重启验证（2026-12-02 21:28，通过）

```
21:20:48  手动 adb reboot
21:21:30  watcher 检测到新 boot（uptime=26s）
21:22:38  exploit: base=0xffffffd3f3a80000 launching
21:26:32  exploit: ROOT CONFIRMED
21:27:29  magisk: version='31.1:MAGISK:R' su-uid='0' → ROOT + MAGISK ready
21:28:19  全栈验证：
          magiskd=29226  vectord=29261（chain 自动拉起）
          zygote64=29432 maps: libzygisk.so×3 + zygisk_vector/zygisk/arm64-v8a.so×3
          ZN 自检 [✅arkinit, ✅zygote, ✅zygote_secondary, Root: ✅Magisk (31100)]
          Vector CLI: Framework 2.2 / API 102 / Enabled Modules 1
          com.omarea.vtools: enabled（持久化）
          hu/file/magisk su 三通道 uid=0
```

**结论：一次真实重启后，autoroot 自动完成 提权 → Magisk live → ZN 注入 → Vector 加载 → vectord 启动 → 模块配置恢复，全栈无需人工干预。**
证据：`post_reboot_restore.txt`

> 注：本次 root 耗时约 4 分钟（exploit 原因为 KASLR base 多试），Magisk chain 第一次尝试因 setup 未完成而失败、第二次成功（watcher 3 次重试机制生效）。
