# 第 10 课：文件系统观测与故障排查

预计用时：50 分钟　｜　难度：进阶实战

## 本课目标

- 建立从现象到证据的固定排查流程；
- 区分容量、inode、打开文件、延迟和设备错误问题；
- 会组合 `findmnt`、`df`、`du`、`lsof`、`iostat`、`strace`；
- 知道什么时候停止操作并转向备份/恢复。

## 1. 先分类，不要一上来就修复

```mermaid
flowchart TD
    symptom["文件系统相关现象"] --> space{"空间不足?"}
    symptom --> slow{"访问变慢?"}
    symptom --> busy{"无法卸载/文件被占用?"}
    symptom --> errors{"I/O 错误或只读重挂载?"}
    space --> dfdu["df / du / inode / deleted-open"]
    slow --> latency["iostat / pidstat / pressure / trace"]
    busy --> holders["findmnt / lsof / fuser / cwd"]
    errors --> safety["停止写入，查内核日志与设备健康"]
```

在有硬件错误、文件系统自动变只读或大量校验错误时，优先保护数据，不要继续做压力测试。

## 2. “磁盘满了”的四种常见原因

```mermaid
flowchart TD
    full["报 No space left on device"] --> blocks{"df -h 有空闲块?"}
    blocks -- 否 --> visible{"du 找到大目录?"}
    visible -- 是 --> normal["可见文件占满"]
    visible -- 否 --> deleted["lsof +L1: 已删除但仍打开"]
    blocks -- 是 --> inodes{"df -i inode 用完?"}
    inodes -- 是 --> tiny["大量小文件"]
    inodes -- 否 --> quota["配额/预留/文件系统特有限制"]
```

建议命令：

```sh
findmnt -T /problem/path
df -hT /problem/path
df -i /problem/path
du -xhd1 /problem/path 2>/dev/null | sort -h
lsof +L1
```

`du -x` 限制在同一文件系统，避免不小心跨入其他挂载点。

## 3. “很慢”要拆成延迟路径

```mermaid
flowchart LR
    app["应用等待"] --> syscall["系统调用"]
    syscall --> lock["锁/目录并发"]
    syscall --> cache["缓存命中或缺页"]
    cache --> fs["文件系统分配/日志"]
    fs --> block["块层队列"]
    block --> device["设备/网络存储"]
```

| 问题 | 首选观察 |
|---|---|
| 哪个进程在做 I/O | `pidstat -d 1`、`iotop` |
| 设备延迟与队列 | `iostat -xz 1` |
| 系统 I/O 压力 | `cat /proc/pressure/io` |
| 某进程卡在哪个调用 | `strace -p PID`（短时、谨慎） |
| 文件级热点 | eBPF/BCC 的 `filetop`、`fileslower` |

单一指标不能直接定罪。例如高设备利用率在并行设备上不一定代表饱和，要结合延迟、队列和应用体验。

## 4. 无法卸载时谁还在使用

```mermaid
flowchart TD
    umount["umount: target is busy"] --> mount["findmnt 确认目标和子挂载"]
    mount --> sub{"存在子挂载?"}
    sub -- 是 --> child["先处理子挂载"]
    sub -- 否 --> proc["lsof/fuser 查打开文件、cwd、root"]
    proc --> service["正常停止相关服务或离开目录"]
    service --> retry["再次正常卸载"]
```

不要把 `umount -l` 或强制卸载当成第一反应。懒卸载只是从当前命名空间分离挂载，引用可能仍存在；网络文件系统强制卸载还可能影响正在运行的进程。

## 5. 一个可重复的调查记录

```text
时间：
现象与影响范围：
首次出现时间：
目标路径与 findmnt 结果：
文件系统类型与挂载选项：
df -hT / df -i：
内核日志中的相关错误：
设备或网络存储状态：
正在写入的进程：
已经采取的动作：
备份与回滚点：
```

记录先于修改。这样既能避免重复试错，也便于判断某个动作是否让情况恶化。

## 6. 综合演练：`df` 满但 `du` 不大

调查路径：

```mermaid
sequenceDiagram
    participant O as 操作者
    participant M as 挂载信息
    participant S as 空间统计
    participant P as 进程
    O->>M: findmnt -T 目标路径
    O->>S: df -hT 与 du -xhd1
    S-->>O: df 很满，du 较小
    O->>P: lsof +L1
    P-->>O: 服务仍打开已删除日志
    O->>P: 按服务流程 reopen/restart
    O->>S: 再次验证 df
```

不要直接删除 `/proc/PID/fd/N`，也不要贸然截断未知进程的 fd；先识别服务和日志轮转方式。

## 7. 结课后的三条路线

- **运维与 SRE**：深入 `iostat`、eBPF、存储队列、故障恢复和备份演练；
- **内核与文件系统开发**：阅读 VFS、iomap、writeback、锁与 xfstests；
- **容器平台**：深入 OverlayFS、挂载命名空间、CSI、快照和卷生命周期。

## 复习题

1. `df` 满而 `du` 很小时，最值得优先检查什么？
2. 为什么无法卸载时要先查看子挂载？
3. 哪些现象意味着应该停止写入而不是继续测试？

完成后前往：[GitHub 学习仓库档案](../resources/github-projects.md)
