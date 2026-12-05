# 第 5 课：ext4、日志与虚拟文件系统

预计用时：45 分钟　｜　难度：进阶入门

## 本课目标

- 建立 ext4 磁盘布局的基本图景；
- 理解 extent 与 journal 分别解决什么问题；
- 解释日志文件系统为何不能替代备份；
- 区分 procfs、sysfs、tmpfs 和 OverlayFS 的主要用途。

## 1. ext4 如何组织空间

ext4 会把文件系统划分为多个块组，以便把相关数据放得更近，并让元数据结构可以扩展。下面是教学用简化图，不表示真实比例，也省略了 flex_bg、校验和等细节。

```mermaid
flowchart LR
    volume["ext4 文件系统"] --> g0["块组 0"]
    volume --> g1["块组 1"]
    volume --> gn["更多块组…"]
    g0 --> sb["superblock/备份"]
    g0 --> bm["块与 inode 位图"]
    g0 --> it["inode table"]
    g0 --> db["data blocks"]
```

- 位图记录哪些块或 inode 已使用；
- inode table 保存 inode 结构；
- data blocks 保存文件内容，也可保存目录等数据；
- superblock 记录文件系统整体参数，部分块组可能保存备份。

## 2. extent 描述连续空间

早期的逐块映射在大文件上会产生大量映射项。extent 用“起始逻辑块、起始物理块、连续长度”描述一段连续空间。

```mermaid
flowchart LR
    file["文件逻辑块 0..999"] --> e1["extent A\n逻辑 0..399 → 物理 8200..8599"]
    file --> e2["extent B\n逻辑 400..999 → 物理 12000..12599"]
```

extent 减少大文件的元数据量，但文件反复增长、删除或空间紧张时仍可能碎片化。

## 3. journal 保护一致性

一次操作可能修改多个元数据位置。例如创建文件要更新目录、分配 inode、修改位图。若中途断电，部分更新落盘、部分没有，文件系统可能不一致。

```mermaid
sequenceDiagram
    participant V as VFS/ext4
    participant J as Journal
    participant M as 主文件系统区域
    V->>J: 写入一组待提交的元数据变更
    V->>J: 写 commit 记录
    J-->>V: 事务已完整记录
    V->>M: checkpoint 到最终位置
    Note over J,M: 崩溃后可根据完整事务重放或忽略
```

ext4 有不同数据模式，哪些内容先后落盘会有所差异。最重要的直觉是：journal 主要帮助文件系统在崩溃后恢复到结构一致的状态，它不保证你的最新业务数据一定存在。

### 日志不是备份

```mermaid
flowchart TD
    event{"发生什么问题?"}
    event -->|写入中突然断电| journal["journal 有助于恢复结构一致性"]
    event -->|误删文件| no1["journal 通常不会替你保留旧文件"]
    event -->|磁盘物理损坏| no2["仍需要另一介质上的备份"]
    event -->|勒索软件加密| no3["需要隔离、版本化备份"]
```

## 4. 四种常见“特殊”文件系统

| 文件系统 | 数据主要来自哪里 | 常见用途 |
|---|---|---|
| procfs | 内核动态生成 | 进程和内核运行信息，通常挂载在 `/proc` |
| sysfs | 内核对象模型动态生成 | 设备、驱动和内核对象，通常挂载在 `/sys` |
| tmpfs | 内存与交换空间 | 临时文件、共享内存、运行时目录 |
| OverlayFS | 合并 lower/upper/work 层 | 容器镜像层、可写叠加视图 |

OverlayFS 的基本视图：

```mermaid
flowchart TD
    merged["merged：用户看到的合并目录"]
    upper["upper：可写层"] --> merged
    lower["lower：只读基础层"] --> merged
    work["work：内部工作目录"] --> upper
    write["修改 lower 中的文件"] --> copy["copy-up 到 upper 后修改"]
    copy --> upper
```

这解释了容器常见的“镜像层只读、容器层可写”模型。删除 lower 中可见的文件时，upper 层可以使用 whiteout 表示在合并视图中隐藏它。

## 安全观察实验

```sh
findmnt -t proc,sysfs,tmpfs,overlay
df -hT / /tmp /proc /sys
cat /proc/filesystems
cat /proc/mounts | head
```

如果当前运行在容器中，还可以检查根文件系统是否是 overlay：

```sh
findmnt -no FSTYPE,OPTIONS /
```

不要向不了解的 `/proc/sys` 或 `/sys` 文件写入内容；有些条目是内核控制接口，不只是普通说明文字。

## 结课小项目

选择一个你经常用的文件，画出并解释下面的完整链路：

```mermaid
flowchart LR
    command["命令/程序"] --> syscall["系统调用"]
    syscall --> vfs["VFS"]
    vfs --> path["dentry + inode 路径查找"]
    path --> fs["具体文件系统"]
    fs --> storage["内存或块设备"]
```

建议交付一页笔记，回答：

1. 路径从哪里开始解析？
2. 经过哪个挂载点和文件系统？
3. 哪些信息可能来自缓存？
4. 进程最终持有什么 fd？
5. 数据何时才算可靠地持久化？

## 继续深入

- ext4：阅读本地 `../../kernel_linux_6.6/Documentation/filesystems/ext4/overview.rst`；
- VFS：继续阅读 `vfs.rst` 和 `path-lookup.rst`；
- 容器：继续研究 OverlayFS、挂载命名空间和 cgroup；
- 实作：使用 libfuse 的 `example/passthrough.c` 阅读一个最小可工作的用户态文件系统。

完成后回到：[课程首页](../README.md)
