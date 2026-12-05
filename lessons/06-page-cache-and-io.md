# 第 6 课：页缓存与文件 I/O

预计用时：45 分钟　｜　难度：进阶

## 本课目标

- 理解 buffered I/O、页缓存、脏页和回写；
- 区分 `write()` 返回、`fsync()` 返回与数据真正持久化；
- 理解顺序读、预读、`mmap()` 和 Direct I/O 的基本取舍；
- 能用安全命令观察缓存与 I/O。

## 1. 普通读取为什么经常不碰磁盘

Linux 通常把文件数据缓存在内存的页缓存中。第一次读取可能需要设备 I/O，后续读取若命中缓存，可以直接复制给进程。

```mermaid
flowchart LR
    app["进程 read()"] --> vfs["VFS"]
    vfs --> cache{"页缓存命中?"}
    cache -- 是 --> copy["复制到用户缓冲区"]
    cache -- 否 --> fs["文件系统定位数据块"]
    fs --> dev["块层/存储设备"]
    dev --> fill["填充页缓存"]
    fill --> copy
```

这意味着“读取文件很快”不等于“磁盘很快”。做性能实验时必须区分冷缓存与热缓存，但不要在生产机器上随意清空系统缓存。

## 2. 普通写入先变成脏页

默认 buffered I/O 中，`write()` 常把数据复制到页缓存并标记为 dirty，然后就可能返回。内核回写线程稍后把脏页写到底层文件系统和设备。

```mermaid
sequenceDiagram
    participant A as 应用
    participant P as 页缓存
    participant W as 回写机制
    participant D as 存储设备
    A->>P: write(data)
    P-->>A: 返回写入字节数
    Note over P: 页面变脏 dirty
    W->>P: 挑选待回写脏页
    P->>D: 写入数据/元数据
    D-->>W: 完成
```

`write()` 成功主要说明数据已被内核接受，不必然说明它已安全落盘。

## 3. `fsync()`、`fdatasync()` 和 `sync`

```mermaid
flowchart TD
    need{"需要什么保证?"}
    need -->|某个文件的数据与必要元数据| fsync["fsync(fd)"]
    need -->|尽量只同步文件数据和必要元数据| fdatasync["fdatasync(fd)"]
    need -->|请求系统范围回写| sync["sync 命令/系统调用"]
    fsync --> device["文件系统提交并等待相关 I/O"]
    fdatasync --> device
    sync --> broad["范围广，但不是应用事务协议"]
```

可靠更新常需要同步文件和父目录。例如创建临时文件、`fsync` 文件、原子 `rename`，再 `fsync` 父目录。具体保证依赖文件系统、挂载选项和硬件是否诚实执行刷新命令。

## 4. 四种常见访问方式

| 方式 | 数据路径 | 适合场景 | 注意点 |
|---|---|---|---|
| `read/write` | 用户缓冲区 ↔ 页缓存 | 普通应用 | 简单、通用 |
| `mmap` | 进程地址空间映射页缓存 | 随机访问、共享映射 | 缺页时才触发读取 |
| 顺序读 + 预读 | 内核猜测后续页面 | 大文件扫描 | 猜错会浪费 I/O 与内存 |
| Direct I/O | 尽量绕过页缓存 | 数据库等自管缓存程序 | 对齐、并发与一致性更复杂 |

```mermaid
flowchart LR
    subgraph Buffered["Buffered I/O"]
      bapp["应用缓冲区"] <--> pc["页缓存"] <--> disk1["设备"]
    end
    subgraph Mapped["mmap"]
      mem["进程虚拟地址"] <--> pc2["页缓存"] <--> disk2["设备"]
    end
    subgraph Direct["Direct I/O"]
      dapp["对齐的应用缓冲区"] <--> disk3["设备"]
    end
```

图中的 Direct I/O 是简化模型；请求仍经过 VFS、具体文件系统和块层，并不等于直接控制硬件。

## 5. 观察实验

```sh
grep -E '^(Cached|Dirty|Writeback):' /proc/meminfo
vmstat 1 5
cat /proc/pressure/io
```

创建一个小文件并显式同步：

```sh
workdir=$(mktemp -d)
dd if=/dev/zero of="$workdir/data.bin" bs=1M count=16 status=progress
sync "$workdir/data.bin"
stat "$workdir/data.bin"
rm -r -- "$workdir"
```

不要把 `dd` 的一次结果当作严谨基准。缓存、文件系统、设备写缓存和后台任务都会影响数值。

## 示例：安全替换配置文件

```text
写入 config.tmp
      │
      ▼
fsync(config.tmp)
      │
      ▼
rename(config.tmp, config)
      │
      ▼
fsync(父目录)
```

这套顺序比“直接截断原文件再写”更能抵抗中途崩溃，但它仍不是跨多个文件的完整事务系统。

## 复习题

1. 为什么 `write()` 返回后突然断电仍可能丢数据？
2. `mmap()` 是否绕过页缓存？
3. 为什么性能测试要区分冷缓存和热缓存？

下一课：[一致性、检查与恢复](07-consistency-and-recovery.md)
