# 架构与原理（Architecture）

本文说明整个方案的分层，便于移植到其他设备时判断「哪些是通用的、哪些是设备相关的」。

---

## 分层

```
┌─────────────────────────────────────────────────┐
│ 用户界面                                          │
│   Hagisk App（root 授权） / Magisk App / Vector   │
├─────────────────────────────────────────────────┤
│ 框架层                                            │
│   Vector 2.2 (vectord + CLI socket) → Xposed 模块 │
│   Zygisk（Magisk 内置，负责注入 zygote 子进程）     │
├─────────────────────────────────────────────────┤
│ 服务层                                            │
│   magiskd（live 安装于 /debug_ramdisk，tmpfs）     │
│   root 通道 /dev/.hagisk_dev/hu（内核域，uid=0）   │
├─────────────────────────────────────────────────┤
│ 内核态（设备相关 ★）                               │
│   漏洞利用：UAF → 任意内核读写 → 凭据 / SELinux    │
│   伪造 policydb（放在利用程序持有的稳定页上）        │
│   fops 劫持提供 configfs 读写原语                  │
└─────────────────────────────────────────────────┘
```

★ = **移植时必须重新适配的部分**（偏移、结构布局、SELinux 策略都与机型强相关）。

---

## 各层职责

| 层 | 通用性 | 说明 |
|---|---|---|
| 用户界面 | 通用 | 都是现成 App，无需改动 |
| Vector | 通用 | 独立 daemon，不依赖厂商 system_server 细节 |
| Zygisk | 通用 | Magisk 内置，只需 `zygisk=1` 时序正确 |
| magiskd | 通用 | live 安装到 tmpfs，不改分区 |
| root 通道 | 半通用 | 协议通用，daemon 由利用程序部署 |
| 内核利用 | **设备相关** | 偏移、结构体布局、SELinux 状态结构 |

---

## 一次完整执行的时间线

```
T+0      exploit 启动（uid=2000, SELinux Enforcing）
T+1      内核读写原语就绪
T+2      伪造 policydb 写入「自有稳定页」，selinux_state.policy 重定向
T+3      root 通道起来（uid=0），stability 策略应用
T+4      Magisk live 安装：tmpfs + 二进制部署 + zygisk 预置
T+5      magiskd 启动 → post-fs-data → service → boot-complete
T+6      Vector 模块安装 → 重启 magiskd → vectord 启动
T+7      cli status 显示 API Version: 102 → 完成
```

整机重启后回到 T+0；**软重启**（`stop; start`）保留 T+3 之后的一切。

---

## 为什么这样设计

1. **不写分区**：所有改动都在 tmpfs 或 overlay，删除即恢复，降低变砖风险。
2. **不依赖 bootloader 解锁**：纯内核漏洞提权。
3. **图层可替换**：root 通道、Magisk、Vector 各自独立，任何一层出问题都不影响其他层排查。
4. **失败可恢复**：最坏情况整机重启 + eRecovery 恢复系统，用户数据在 `/data` 不受影响。

---

## 移植到新机型需要做什么

1. 重新提取内核符号与结构体偏移（`task_struct`、`cred`、`selinux_state` 等）；
2. 确认 SELinux 加固选项（是否启用 `HKIP_SELINUX_PROT` 等）；
3. 确认 ART 是否支持 Zygisk 注入路径；
4. 若 ART 受限，改用 Vector（独立 daemon）；
5. 逐项验证 `PITFALLS.md` 中的每个坑。
