# GitHub 学习仓库档案

更新时间：2026-12-05

这份清单把第三方仓库当作“教材来源”，而不是无差别收藏。每个项目都标注了最适合的阶段和入口。第三方内容受各自许可证约束，本仓库只保存链接、用途说明和同步清单，不复制其源码。

## 推荐阅读顺序

```mermaid
flowchart TD
    course["先完成本仓库第 1–5 课"] --> labs["Linux Kernel Labs\n做文件系统实验"]
    course --> insides["linux-insides\n补内核背景"]
    labs --> fuse["libfuse\n从用户态实现接口"]
    labs --> simplefs["simplefs\n阅读内核态最小实现"]
    fuse --> trace["perf-tools / BCC\n观察真实 I/O"]
    simplefs --> kernel["torvalds/linux\n回到当前内核文档与源码"]
    trace --> kernel
```

## 核心学习项目

### 1. Linux Kernel Labs

- 仓库：[linux-kernel-labs/linux-kernel-labs.github.io](https://github.com/linux-kernel-labs/linux-kernel-labs.github.io)
- 定位：带实验的 Linux 内核课程；文件系统部分覆盖 VFS 对象、注册文件系统和实现练习。
- 适合阶段：完成第 4 课后。
- 推荐入口：站点中的 Filesystems Part 1、Part 2 与 exercises。
- 阅读方式：先读实验目标，再在虚拟机环境中做练习；不要直接在工作主机加载练习模块。

### 2. libfuse

- 仓库：[libfuse/libfuse](https://github.com/libfuse/libfuse)
- 定位：Linux FUSE 接口的参考实现。
- 适合阶段：第 9 课。
- 推荐入口：`example/passthrough.c` → `include/fuse.h` → `example/passthrough_ll.c` → `include/fuse_lowlevel.h`。
- 学习目标：把 `getattr`、`readdir`、`open`、`read` 等回调与 VFS 操作对应起来。
- 注意：高性能示例涉及缓存、并发和 passthrough，先不要从 `passthrough_hp.cc` 开始。

### 3. sysprog21/simplefs

- 仓库：[sysprog21/simplefs](https://github.com/sysprog21/simplefs)
- 定位：小型 Linux 原生文件系统，包含内核模块和镜像格式，适合阅读完整骨架。
- 适合阶段：第 5、7、9 课之后。
- 推荐入口：README → 磁盘布局定义 → superblock/inode 操作 → 目录与文件操作 → mkfs 工具。
- 注意：内核内部 API 会随版本变化。优先使用仓库声明支持的环境，不要假设它能直接在任意新内核编译。

### 4. linux-insides

- 仓库：[0xAX/linux-insides](https://github.com/0xAX/linux-insides)
- 定位：Linux 内核内部机制的长篇读物，用于补系统调用、内存、同步和数据结构背景。
- 适合阶段：全程按需查阅。
- 推荐方式：不要顺序通读；遇到 RCU、页缓存、系统调用或锁时再查对应章节。
- 注意：项目持续更新不同章节，阅读时核对章节声明的内核版本。

## 观测与性能项目

### 5. Brendan Gregg 的 perf-tools

- 仓库：[brendangregg/perf-tools](https://github.com/brendangregg/perf-tools)
- 定位：基于 ftrace/perf 的性能分析脚本集合。
- 适合阶段：第 10 课。
- 推荐入口：先读 README 和工具说明，再选择与文件系统、块 I/O、延迟有关的脚本。
- 注意：工具对内核配置、权限和 tracing 接口有要求；先在测试机运行。

### 6. BCC

- 仓库：[iovisor/bcc](https://github.com/iovisor/bcc)
- 定位：使用 eBPF 进行内核动态追踪的工具与开发框架。
- 适合阶段：第 10 课之后。
- 推荐工具：`opensnoop`、`filetop`、`fileslower`、`biolatency`、`biosnoop`。
- 学习顺序：先运行现成工具并理解输出，再阅读对应脚本如何选择 tracepoint/kprobe。
- 注意：BCC 的安装和内核能力要求较高；现代发行版也可能提供基于 libbpf/BTF 的替代工具。

## 权威源码与文档

### 7. Linux 内核源码

- 仓库：[torvalds/linux](https://github.com/torvalds/linux)
- 定位：最终权威源码树和 `Documentation/filesystems/` 文档。
- 适合阶段：用来验证概念，不适合新手从 `fs/` 目录漫无目的地阅读。
- 推荐入口：`Documentation/filesystems/index.rst`、`vfs.rst`、`path-lookup.rst`，再进入 `fs/` 中具体实现。
- 归档策略：仓库很大，本清单默认只保留链接；当前工作区已经有 Linux 6.6 源码可离线阅读。

## 如何在本地归档

运行脚本会把标记为 `clone` 的项目浅克隆到 `.archives/`。这个目录被 `.gitignore` 排除，不会把第三方源码重新发布到本仓库。

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\scripts\sync-learning-repos.ps1
```

再次运行时，脚本会抓取默认分支最新提交并以 detached HEAD 检出。本次实际归档的提交记录在 [`archive-lock.tsv`](archive-lock.tsv)；若要修改第三方项目，请在自己的 fork/分支中操作。

## 选择指南

| 你的目标 | 首选项目 | 下一步 |
|---|---|---|
| 通过实验理解 VFS | Linux Kernel Labs | simplefs |
| 快速实现可运行文件系统 | libfuse | passthrough low-level API |
| 阅读最小内核态实现 | simplefs | Linux `fs/` 源码 |
| 定位文件 I/O 延迟 | perf-tools | BCC |
| 补内核通识 | linux-insides | 官方内核文档 |

## 维护规则

1. 每季度检查链接、默认分支和项目是否归档；
2. 优先官方/上游仓库，不收录只有转载内容的镜像；
3. 新项目必须写清用途、适用阶段和风险；
4. 不把 star 数当作质量证明；
5. 第三方代码不直接合并进本仓库。
