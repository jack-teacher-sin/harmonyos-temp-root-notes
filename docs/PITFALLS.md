# 踩坑记录（Pitfalls）

按发生顺序记录**真实踩过的坑**与解决方式。每条都附现象与根因，便于后来者少走弯路。

---

## P1. 用久了自动重启（最核心的问题）

**现象**：root 生效后运行几小时，设备自动重启；pstore 里能看到
`symtab_search` 相关的 Oops。

**根因**：伪造的 SELinux policydb 被放在内核 `.bss` 的临时页上。
开机约 310 秒后内核写自己的 `.bss`，伪造页被覆盖 → 后续 SELinux 上下文解析
走进野指针 → `panic_on_oops=1` → 重启。

**解决**：把伪造 policydb 迁到利用程序**自己持有**的页
（skb fragment + keeper 进程钉住）。日志应出现
`fake policydb in owned payload page ... (stable)`。

**何以免踩**：不要相信「内核里看起来没人用的页」——它只是**暂时**没人用。

---

## P2. `panic_on_oops=0` 的副作用：卡死

**现象**：把 `panic_on_oops` 改成 0 后，不再自动重启，但设备**卡死**（需要长按电源）。

**根因**：Oops 杀掉了出错的任务，但它持有的内核锁没有释放，其他进程排队等锁 → 系统僵住。

**结论**：`panic_on_oops=0` 只是把「重启」换成「卡死」，**不是修复**。
真正的修复是让故障不发生（见 P1）。

---

## P3. Magisk live 安装 + Zygisk 的时序陷阱

**现象**：Magisk 装好了，但 Zygisk 一直显示未启用，
`/debug_ramdisk/.magisk/zygisk` 不存在。

**根因**：`magiskd` **只在启动时读一次** `settings.zygisk`。
在它已经运行之后才写 `zygisk=1`，引擎永远不会重建。

**解决**：`zygisk=1` 必须在 **magiskd 首次启动之前**写入数据库。

---

## P4. LSPosed 1.9.2 显示「未安装」

**现象**：管理器长期显示「框架版本：未安装」，日志里是
`skipped system server`。

**根因**（源码级）：`magisk_loader.cpp` 里必须拿到
`RequestApplicationBinderFromSystemServer()` 的 binder 才做初始化；
HarmonyOS 的 system_server 不提供它 → 直接跳过。

**解决**：改用 **Vector 2.2（LSPosed 2.x）**，独立 daemon 架构，
`cli status` 显示 `API Version: 102` 即正常。

---

## P5. 装了模块却「没生效」

**现象**：模块显示 enabled、scope 也正确，但用户找不到功能入口。

**排查要点**：
1. 先看框架日志（`cli log cat`）确认模块真的注入了目标进程；
2. 很多模块的入口藏在**长按/二级菜单**里，不是主界面；
   例如 WXEntry 的入口是**长按微信首页右上角「+」**。

**教训**：日志里出现了目标包的 hook 记录 = 已经生效；
「看不到入口」通常是 UI 层级问题，不是注入失败。

---

## P6. 中断 Magisk 安装导致开机进 eRecovery（真实翻车）

**现象**：连续跑了两次 live 安装，第二次在
`[1/7] 停止 magiskd 与 zygote` 之后 adb 掉线，脚本被中断。
之后开机反复失败，最终进入 eRecovery。

**根因**：安装中断留下「magiskd 已停 + zygote 未启 + 安装未完成」的中间态，
开机时框架起不来 → 连续启动失败 → 触发 eRecovery 保护。

**解决**：
1. 安装必须用**分离进程**（`setsid ... &`）运行，adb 掉线也不影响；
2. 任何中断之后，第一件事是确认 `getprop init.svc.zygote` 是 `running`，
   不是就 `start`。

**教训**：`stop` 之后一定要保证能 `start` 回来，这是所有框架类操作的红线。

---

## P7. PowerShell 读 `.ps1` 出现中文乱码

**现象**：脚本里 `adb` 路径含中文（`搞机工具箱11.0.1`），
执行时报「找不到 adb」，错误信息里路径是乱码。

**根因**：Windows PowerShell 5.1 默认按 ANSI 读取 `.ps1`，
UTF-8 中文被错误解码。

**解决**：
- `.ps1` 脚本**只用 ASCII**（注释也用英文）；
- 或把路径参数化，运行时传入；
- 或保存为 UTF-8 with BOM。

---

## P8. `hu` 通道不传参数

**现象**：`hu -c "cat /proc/uptime"` 无输出、`hu -c "nsenter -t 1 -m true"` 报
`nsenter: Needs 1 argument`。

**根因**：`hu -c` 只把整串当命令传给 daemon，daemon 侧对参数的解析会丢失。

**解决**：改用 **stdin 模式**：

```sh
echo "cat /proc/uptime" | /dev/.hagisk_dev/hu
```

注意 stdin 模式**只执行第一行**，不支持 `;` / `&&` 串联，
需要多步时写成一个脚本再 `echo "sh /path/script.sh" | hu`。

---

## P9. SELinux 标签导致 exec/mount 被拒

**现象**：把脚本放到 overlay 的 `/system/bin` 后，zygote 起不来
（`Unable to start service 'zygote'`）。

**根因**：overlay 新建的文件默认标签是 `shell_data_file`，
而 init/zygote 只能执行 `zygote_exec` 标签的文件。

**解决**：`chcon u:object_r:zygote_exec:s0 <file>`；
库文件则参照 `liblog.so` 用 `u:object_r:system_lib_file:s0`。

---

## P10. live 安装的重启边界

**现象**：以为「软重启不掉 Magisk」，但有时重启后全没了。

**根因**：live 安装的根在 tmpfs（`/debug_ramdisk`）。
**软重启**（`stop; start`）保留内核与 tmpfs ✓；
**整机重启**会失去一切 ✗。

**结论**：区分两种重启，文档里要写清楚。
