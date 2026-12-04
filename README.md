# 华为 HarmonyOS 4.2 上的临时 root + Magisk/Zygisk + Vector (Xposed) 实践记录

> **项目定位**：安全研究与技术记录。
> **仅适用于作者自有的设备**，用于学习内核漏洞利用、Android root 架构与 Xposed 框架的移植。
> 作者不对任何设备损坏、数据丢失、保修失效或法律后果负责。
> **请勿在其他机型或非自有设备上使用。**

---

## 1. 适用范围（务必先读）

| 项 | 值 |
|---|---|
| 机型 | HUAWEI NOH-AL10（Mate 40 Pro，Kirin 9000） |
| 系统 | HarmonyOS 4.2.0.196 (C00E182R8P6) |
| 内核 | Linux 5.10.43 aarch64 |
| 前提 | 已开启 USB/Wi-Fi 调试；设备为本人所有 |

> ⚠️ 不同机型/固件的内核偏移、SELinux 策略、ART 实现均不同。
> 本仓库只记录**本机**的适配结果，**不保证**可直接用于其他设备。

---

## 2. 本仓库**不包含**什么（重要）

为了避免分发攻击工具与厂商私有内容，以下内容**有意不提供**：

- ❌ 任何**可执行的漏洞利用二进制**（`cve.so`、`exp64` 等）
- ❌ 厂商固件、`boot.img`、未公开的系统库/APK
- ❌ 预打包的 Magisk / LSPosed / Vector 产物
- ❌ 一键「通用 root」工具

你只能获得：**方法论文档、脚本、以及自行复现所需的说明**。

---

## 3. 目标能力

完成后设备拥有（**全部为本次开机内有效**）：

```
临时 root（uid=0）           -- 内核漏洞提权，无需解锁 bootloader
Magisk 31.1（live 安装）     -- tmpfs，不写 boot / system 分区
Zygisk                       -- Magisk 内置引擎
Vector 2.2（Xposed 框架）    -- API 102，模块可正常注入
```

⚠️ **重启后全部失效**，需重新执行一次流程。这是 live 安装的固有特性。

---

## 4. 流程概览

```
① 提权       exploit -> uid=0（root 通道 /dev/.hagisk_dev/hu）
② Magisk     live 安装到 tmpfs（/debug_ramdisk）
③ Zygisk     预置 zygisk=1 -> magiskd 首次启动时构建引擎
④ Vector     安装 Vector 模块 -> 重启 magiskd 让其激活
⑤ 验证       cli status 应显示 API Version: 102
```

脚本分两层：

- **PC 侧**：`setup-all.ps1`（连接、重试、跨重启恢复）
- **设备侧**：`setup-all.sh`、`root-retry.sh`、`start-magisk-detached.sh`

---

## 5. 关键技术发现

这部分是本项目最有价值的内容，独立于具体利用代码。

### 5.1 「用几小时后自动重启」的真正原因

root 生效后若把**伪造的 SELinux policydb** 放在内核 `.bss` 的临时页上：

1. 开机约 **310 秒后**，内核会写自己的 `.bss`，伪造页被覆盖；
2. 后续任何 SELinux 上下文解析都会走进**野指针**（`symtab_search`）；
3. `panic_on_oops=1`（厂商默认）→ **内核 panic → 重启**。

**修复思路**：把伪造 policydb 放进**利用程序自己持有、内核永不写入**的页
（通过 skb fragment 持有，并由 keeper 进程在整个 boot 期间钉住）。

修改后日志应出现：

```
hvc3: fake policydb in owned payload page ffffff80dccec000 (stable)
```

### 5.2 Magisk live 安装的关键时序

`magiskd` **只在启动时读一次** `settings` 表里的 `zygisk` 开关。
如果在 magiskd 已经运行后才写 `zygisk=1`，引擎永远不会重建
（`/debug_ramdisk/.magisk/zygisk` 不会出现）。

正确做法：**在 magiskd 首次启动之前**写入：

```sh
magisk --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES('zygisk',1)"
```

### 5.3 为什么 LSPosed 1.9.2 在这台设备上不可用

`LSPosed-1.9.2/magisk-loader/src/main/jni/src/magisk_loader.cpp`：

```cpp
auto application_binder = instance->RequestApplicationBinderFromSystemServer(env, system_server_binder);
if (application_binder) { /* 完整初始化 */ }
else { LOGI("skipped system server"); }   // ← 卡在这里
```

HarmonyOS 的 `system_server` 不提供该 application binder
→ LSPosed 1.9.2 直接跳过注入 → 管理器永远显示「未安装」。

### 5.4 为什么 Vector 2.2 可以

Vector（LSPosed 2.x）采用**独立 daemon 架构**（`vectord` + CLI socket），
不再依赖 `system_server` 的 application binder：

```
$ cli status
Framework Version: 2.2
API Version: 102        ← 框架正常应答
```

### 5.5 进入 init mount namespace 的技巧

需要把库挂到 `/system/lib64`、`/system/bin` 时，普通 shell 的 mount 只在
自己的 namespace 内可见。可以通过 root 通道进入 init 的 namespace：

```sh
nsenter -t 1 -m sh -c 'mount -t overlay overlay \
  -o lowerdir=/system/lib64,upperdir=/data/local/tmp/ovl/upper,workdir=/data/local/tmp/ovl/work \
  /system/lib64'
```

配合 `chcon` 设置正确的 SELinux 标签（`system_lib_file` / `zygote_exec`）。

### 5.6 一个真实的翻车教训

Magisk live 安装过程中**中断**（adb 掉线、脚本被杀）会留下：
`magiskd` 已停止 + `zygote` 未启动 + 安装未完成 → 开机反复失败 → 触发 eRecovery。

**结论**：安装过程必须**分离进程**运行，任何中断后立刻 `start` 把框架拉起来。

---

## 6. 目录结构（建议）

```
.
├── README.md
├── LICENSE
├── .gitignore
├── scripts/
│   ├── setup-all.ps1              # PC 侧一键：root + Magisk + Vector
│   ├── root-loop.ps1              # PC 侧：只做 root（带重试）
│   ├── setup-all.sh               # 设备侧全流程
│   ├── root-retry.sh              # 设备侧：同 boot 多轮重试
│   └── start-magisk-detached.sh   # 设备侧：分离进程装 Magisk
└── docs/
    ├── ARCHITECTURE.md            # 架构与原理
    ├── PITFALLS.md                # 踩坑记录
    └── RELEASE_CHECKLIST.md       # 发布前检查清单
```

---

## 7. 使用步骤（概要）

```powershell
# 1) 把设备与电脑置于同一网络，确认 adb 可用
adb connect <手机IP>:5555

# 2) 一键执行（会多次重试；设备可能因 poisoned boot 自动重启）
powershell -ExecutionPolicy Bypass -File .\scripts\setup-all.ps1

# 3) 验证
adb shell /data/adb/modules/zygisk_vector/cli status
```

---

## 8. 免责声明与法律提示

- 本项目**仅供安全研究、漏洞分析与学习**使用。
- 请在**自己拥有**的设备上操作；对他人设备使用可能违反法律。
- 修改系统、加载内核模块、提升权限均可能导致**设备损坏、数据丢失、保修失效**。
- 本项目**不提供**任何可执行利用工具，也不针对任何特定厂商发起攻击。
- 使用者需自行确认其行为符合所在地法律法规。
- 本项目作者不对任何直接或间接后果承担责任。

---

## 9. 致谢与引用

- 漏洞编号：**CVE-2026-43499**
- [Magisk](https://github.com/topjohnwu/Magisk)（GPL-3.0）
- [Vector / LSPosed](https://github.com/JingMatrix/LSPosed)
- 公开的 CVE 分析与同平台适配项目（见 `docs/PITFALLS.md`）

---

## 10. 许可证

本项目采用 **GPL-3.0**（见仓库根目录 `LICENSE`，与 Magisk 生态一致）。
使用前请确认所引用上游代码的许可证兼容性。
