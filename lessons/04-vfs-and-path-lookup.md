# 第 4 课：VFS 与路径查找

预计用时：45 分钟　｜　难度：进阶入门

## 本课目标

- 理解 VFS 为什么存在；
- 区分 superblock、inode、dentry、file 四个核心对象；
- 追踪一次 `open()` 的高层路径；
- 知道缓存、符号链接和挂载点如何影响路径查找。

## 1. VFS 是统一接口层

应用程序使用同一组系统调用访问 ext4、tmpfs、NFS 等不同文件系统。VFS（Virtual File System）在系统调用与具体实现之间提供共同对象模型和操作接口。

```mermaid
flowchart TD
    app["应用程序"] --> api["open / read / write / stat"]
    api --> vfs["VFS 统一对象与操作"]
    vfs --> ext4["ext4"]
    vfs --> tmpfs["tmpfs"]
    vfs --> nfs["NFS"]
    vfs --> overlay["OverlayFS"]
```

VFS 不是一种磁盘格式，也不是“另一个文件系统”。它是内核中的抽象层和公共机制。

## 2. 四个核心对象

```mermaid
flowchart LR
    sb["superblock\n一个已挂载文件系统实例"] --> inode["inode\n一个文件对象的元数据"]
    dent["dentry\n某目录中的名字"] --> inode
    file["file\n一次打开产生的状态"] --> dent
    file --> inode
```

| 对象 | 代表什么 | 典型状态 |
|---|---|---|
| superblock | 一个已挂载文件系统实例 | 类型、块大小、根目录、操作表 |
| inode | 一个文件对象 | 类型、权限、所有者、大小、时间戳 |
| dentry | 路径中的一个名字及查找缓存 | 父目录、名字、关联 inode |
| file | 一次打开的文件状态 | 当前偏移、打开标志、操作表 |

同一个 inode 可以有多个 dentry（硬链接）；同一个 inode 也可以被多次打开，产生多个 file 对象。

## 3. 一次 `open()` 的高层过程

假设进程调用：

```c
open("/home/alice/report.txt", O_RDONLY);
```

```mermaid
sequenceDiagram
    participant A as 应用
    participant S as 系统调用层
    participant V as VFS
    participant D as dentry 缓存/路径查找
    participant F as 具体文件系统
    A->>S: open(path, O_RDONLY)
    S->>V: 解析路径并检查标志
    V->>D: 查找 / → home → alice → report.txt
    D-->>V: 命中缓存或需要继续查询
    V->>F: 查询缺失目录项/inode，检查权限
    F-->>V: 返回具体对象与操作
    V-->>S: 创建 file，安装到 fd 表
    S-->>A: 返回 fd
```

高层步骤：

1. 确定从根目录还是当前工作目录开始；
2. 逐个解析路径分量；
3. 遇到挂载点时切换到相应文件系统；
4. 按规则跟随符号链接，并限制跟随次数；
5. 检查目录穿越和目标访问权限；
6. 创建打开文件对象，把它安装到进程 fd 表中。

真实内核实现还要处理 RCU-walk、并发重命名、缓存一致性、`openat2()` 限制等复杂情况。

## 4. dentry 缓存为什么重要

路径查找非常频繁。若每次访问都读取磁盘目录结构，成本会很高。内核会缓存正向查找结果，也可能缓存“这个名字不存在”的负 dentry。

```mermaid
flowchart TD
    lookup["查找名字 report.txt"] --> cache{"dentry 缓存命中?"}
    cache -- 是 --> fast["复用缓存结果"]
    cache -- 否 --> fs["调用具体文件系统 lookup"]
    fs --> store["结果加入缓存"]
    store --> fast
```

缓存不是永久真相。创建、删除、重命名和网络文件系统一致性规则都会使缓存更新或失效。

## 动手观察

使用 `strace` 观察路径相关系统调用：

```sh
strace -e trace=%file ls -l /tmp 2>&1 | less
```

再观察程序已经打开的 fd：

```sh
sleep 120 &
pid=$!
ls -l "/proc/$pid/fd"
cat "/proc/$pid/fdinfo/0"
kill "$pid"
```

注意：`strace` 展示的是系统调用边界，不会直接列出所有 VFS 内部函数。

## 对照本地内核文档

- `../../kernel_linux_6.6/Documentation/filesystems/vfs.rst`
- `../../kernel_linux_6.6/Documentation/filesystems/path-lookup.rst`
- `../../kernel_linux_6.6/Documentation/filesystems/files.rst`

第一次阅读只看 Introduction，以及 superblock、inode、file、dentry 对象章节即可。

## 复习题

1. 为什么同一个 inode 可以对应多个 dentry？
2. 为什么同一文件被打开两次可能有两个不同的当前偏移？
3. VFS 如何让应用不必为 ext4 和 NFS 分别调用不同的 `open()`？

下一课：[ext4、日志与虚拟文件系统](05-ext4-journal-and-virtual-filesystems.md)
