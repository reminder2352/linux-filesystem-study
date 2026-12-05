# 第 3 课：从磁盘到目录树——存储栈与挂载

预计用时：40 分钟　｜　难度：基础

## 本课目标

- 区分磁盘、分区、块设备、文件系统和挂载点；
- 看懂 `lsblk`、`findmnt`、`df`、`du` 的职责；
- 理解挂载为什么会暂时遮住挂载点原有内容；
- 能进行不触碰真实磁盘的 tmpfs 实验。

## 1. 五个概念不要混在一起

```mermaid
flowchart LR
    disk["物理/虚拟磁盘\n/dev/sda"] --> part["分区\n/dev/sda1"]
    part --> block["块设备接口"]
    block --> fs["文件系统\next4"]
    fs --> mount["挂载到\n/data"]
    mount --> tree["进入统一目录树"]
```

- **磁盘**：保存块数据的硬件或虚拟设备；
- **分区**：磁盘上的一段地址范围；
- **块设备**：内核提供的按块访问接口；
- **文件系统**：在存储空间上组织目录、文件和元数据的结构；
- **挂载点**：目录树中接入某个文件系统的位置。

它们不是严格的一对一关系：一个文件系统可以位于逻辑卷、RAID 或加密设备上；tmpfs 则不依赖普通磁盘分区。

## 2. 常用观察工具

```sh
lsblk -f       # 块设备、文件系统类型、UUID、挂载点
findmnt        # 当前挂载树
df -hT         # 各已挂载文件系统的容量与类型
du -sh ./data  # 目录树中可见文件占用的估算
```

`df` 询问文件系统整体空间，`du` 遍历目录项累计文件大小，因此两者结果可能不同。已删除但仍打开的文件、稀疏文件、快照、预留块都可能造成差异。

```mermaid
flowchart TD
    q{"你想知道什么?"}
    q -->|有哪些块设备| a["lsblk -f"]
    q -->|什么挂载到了哪里| b["findmnt"]
    q -->|文件系统还剩多少空间| c["df -hT"]
    q -->|某目录看得见的内容多大| d["du -sh"]
```

## 3. 挂载是在树上接入新根

假设 `/mnt/demo` 原来有一个文件 `old.txt`。把另一个文件系统挂载到 `/mnt/demo` 后，路径查找会进入新文件系统的根，原来的 `old.txt` 暂时看不见；卸载后它会重新出现，数据并未被自动删除。

```mermaid
flowchart LR
    before["挂载前\n/mnt/demo/old.txt 可见"] --> action["mount 新文件系统到 /mnt/demo"]
    action --> after["挂载后\n显示新文件系统的根"]
    after --> unmount["umount /mnt/demo"]
    unmount --> restored["old.txt 再次可见"]
```

`/etc/fstab` 描述系统希望如何持久挂载。初学阶段先阅读，不要直接修改生产机器的条目。错误的设备、挂载点或选项可能影响启动。

## 4. 挂载命名空间

不同进程可以拥有不同的挂载视图，这叫挂载命名空间。容器因此能看到与宿主机不同的目录树，而无需为每个容器启动一个新内核。

重要直觉：挂载关系是内核维护的运行时拓扑，不只是磁盘上的静态信息。

## 安全实验：使用 tmpfs

下面的实验只使用内存文件系统，不格式化真实设备。需要 Linux、`sudo` 权限，并请确认目录是新建的临时目录。

```sh
workdir=$(mktemp -d)
printf 'under mount\n' > "$workdir/hidden.txt"
sudo mount -t tmpfs -o size=32m tmpfs "$workdir"
findmnt "$workdir"
ls -la "$workdir"
printf 'inside tmpfs\n' | sudo tee "$workdir/in-memory.txt"
df -hT "$workdir"
sudo umount "$workdir"
ls -la "$workdir"
rmdir "$workdir"
```

你应该看到：挂载期间 `hidden.txt` 被遮住；卸载后它重新出现，而 `in-memory.txt` 随 tmpfs 卸载消失。

## 常见误区

- `mount` 不等于“复制文件”；它改变路径查找进入哪个文件系统。
- 文件系统类型不是分区类型；两者有关联，但不是同一个概念。
- 不要根据 `/dev/sdX` 名字猜设备后运行破坏性命令；设备名可能变化，应先核对 `lsblk -f`、UUID 和容量。
- `umount` 拼写没有字母 `n`，但它仍可能因文件正在使用而失败。

## 复习题

1. 为什么 tmpfs 没有对应的普通磁盘分区？
2. `df` 与 `du` 结果明显不同时，你会先检查什么？
3. 挂载到一个非空目录后，目录原有数据发生了什么？

下一课：[VFS 与路径查找](04-vfs-and-path-lookup.md)
