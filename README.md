# 个人学习仓库

这里保存各主题的学习笔记、实验和可复用的学习方法。Linux 文件系统是第一个系统课程，DFS Service 的源码梳理收在专题笔记中。

## 学习工具

- [文档归档约定](skills/doc/SKILL.md)：对话开头输入 `$doc` 即可加载，后续归档沿用同一套规范。
- [UT 用例约定](skills/ut/SKILL.md)：使用 `$ut` 编写或审查 DFS Service 单元测试。

## Linux 文件系统十课图文教程

| 课时 | 主题 | 读完能够 |
|---|---|---|
| [第 1 课](lessons/01-directory-tree-and-paths.md) | 目录树、路径与链接 | 看懂 Linux 目录树，解释文件名和 inode 的关系 |
| [第 2 课](lessons/02-permissions-and-file-descriptors.md) | 权限与文件描述符 | 判断一次访问为何成功或失败，理解进程如何持有文件 |
| [第 3 课](lessons/03-storage-and-mounting.md) | 存储栈与挂载 | 区分磁盘、分区、文件系统和挂载点 |
| [第 4 课](lessons/04-vfs-and-path-lookup.md) | VFS 与路径查找 | 说清 `open()` 如何经过 dentry、inode 和具体文件系统 |
| [第 5 课](lessons/05-ext4-journal-and-virtual-filesystems.md) | ext4、日志与虚拟文件系统 | 理解 ext4 基本布局、崩溃一致性和常见虚拟文件系统 |
| [第 6 课](lessons/06-page-cache-and-io.md) | 页缓存与文件 I/O | 看懂一次读写如何经过缓存、回写与存储设备 |
| [第 7 课](lessons/07-consistency-and-recovery.md) | 一致性、检查与恢复 | 理解崩溃后的恢复边界，并安全使用检查工具 |
| [第 8 课](lessons/08-overlayfs-and-containers.md) | OverlayFS 与容器存储 | 理解镜像层、可写层、copy-up 和挂载传播 |
| [第 9 课](lessons/09-fuse-hands-on.md) | FUSE 用户态文件系统 | 看懂请求链路，并完成一个最小只读文件系统设计 |
| [第 10 课](lessons/10-observability-and-troubleshooting.md) | 观测与故障排查 | 用一套固定流程定位空间、延迟和占用问题 |

建议按顺序阅读。每课约 30–50 分钟，其中实验部分需要 Linux 或 WSL。

## GitHub 学习仓库档案

- [精选仓库与阅读顺序](resources/github-projects.md)
- [机器可读归档清单](resources/archive-manifest.tsv)
- [本次本地归档的提交锁定表](resources/archive-lock.tsv)
- [本地同步脚本](scripts/sync-learning-repos.ps1)

第三方仓库不会复制进本仓库。清单记录来源和用途，脚本按需浅克隆到被忽略的 `.archives/` 目录，避免混淆许可证和让主仓库膨胀。

## 专题笔记

- [DFS Service 端云同步与端侧文件操作打点初步梳理](notes/dfs-service-telemetry.md)

## 从这里开始

1. 阅读 [学习路线](roadmap.md)，每次只完成一个 20–40 分钟单元。
2. 在 Linux 或 WSL 中照着 [安全实验清单](labs/safe-labs.md) 操作。
3. 每次读完复制 [笔记模板](notes/template.md)，用自己的话回答最后三个问题。
4. 遇到术语先查 [概念速查](glossary.md)，不要立刻钻进内核源码。

## 本地权威资料

当前工作区已有 Linux 6.6 源码，核心文档位于 `../kernel_linux_6.6/Documentation/filesystems/`。建议优先阅读：

- [文件系统文档总目录](../kernel_linux_6.6/Documentation/filesystems/index.rst)
- [VFS 总览](../kernel_linux_6.6/Documentation/filesystems/vfs.rst)
- [路径查找](../kernel_linux_6.6/Documentation/filesystems/path-lookup.rst)
- [挂载 API](../kernel_linux_6.6/Documentation/filesystems/mount_api.rst)
- [文件描述符与 struct file](../kernel_linux_6.6/Documentation/filesystems/files.rst)
- [ext4 磁盘布局总览](../kernel_linux_6.6/Documentation/filesystems/ext4/overview.rst)
- [ext4 索引](../kernel_linux_6.6/Documentation/filesystems/ext4/index.rst)
- [procfs](../kernel_linux_6.6/Documentation/filesystems/proc.rst)
- [sysfs](../kernel_linux_6.6/Documentation/filesystems/sysfs.rst)
- [tmpfs](../kernel_linux_6.6/Documentation/filesystems/tmpfs.rst)
- [OverlayFS](../kernel_linux_6.6/Documentation/filesystems/overlayfs.rst)

这些文档偏技术，不必从头通读。先按路线读指定章节，第一次只求能解释概念。

## 推荐项目与在线入口

- [Linux 内核文件系统官方文档](https://www.kernel.org/doc/html/latest/filesystems/)：最权威，适合查 VFS、路径解析和各文件系统设计。
- [torvalds/linux](https://github.com/torvalds/linux)：源码与 `Documentation/filesystems` 原始仓库；本地已有 6.6 版本。
- [libfuse/libfuse](https://github.com/libfuse/libfuse)：等掌握 inode、目录项和挂载后，用用户态文件系统把抽象串起来；从 `example/passthrough.c` 开始。
- [0xAX/linux-insides](https://github.com/0xAX/linux-insides)：适合作为内核背景读物，不建议当第一本文件系统教材；部分章节仍在跟进新内核。

## 归档规则

- `README.md`：入口与资源清单，只保留高质量链接。
- `roadmap.md`：学习顺序和完成状态。
- `notes/`：自己的笔记，一主题一文件，文件名用 `YYYY-MM-DD-topic.md`。
- `labs/`：只放可重复、安全的实验；涉及分区、格式化、修复磁盘的命令不要直接复制执行。
- 外部资料记录标题、URL、访问日期；涉及版本时注明对应的软件、内核或源码版本。优先链接原始资料。

## 建议节奏

每周 3 次，每次 30 分钟：20 分钟阅读、5 分钟实验、5 分钟写三句话总结。完成前四周后，再决定深入 ext4、容器 OverlayFS，还是 FUSE 开发。
