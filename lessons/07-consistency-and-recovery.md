# 第 7 课：一致性、检查与恢复

预计用时：45 分钟　｜　难度：进阶

## 本课目标

- 区分应用一致性、文件系统一致性和介质可靠性；
- 理解日志重放与离线检查工具的边界；
- 建立“先保全、后分析、再修复”的恢复顺序；
- 能在镜像文件上安全练习 ext4 检查。

## 1. 三层问题，不要混为一谈

```mermaid
flowchart TD
    app["应用一致性\n业务记录是否完整"] --> fs["文件系统一致性\n目录、inode、位图是否自洽"]
    fs --> media["介质可靠性\n设备是否正确保存与返回数据"]
    media --> backup["备份/副本\n是否能恢复历史版本"]
```

journal 主要帮助文件系统元数据恢复自洽；它不知道一笔业务转账由哪些文件组成。SMART 健康信息也不能证明某个文件内容逻辑正确。

## 2. 崩溃后可能发生什么

```mermaid
stateDiagram-v2
    [*] --> Clean: 正常卸载
    [*] --> NeedsRecovery: 写入中崩溃
    NeedsRecovery --> JournalReplay: 挂载时发现日志
    JournalReplay --> Clean: 重放完整事务
    JournalReplay --> CheckNeeded: 日志/结构异常
    CheckNeeded --> Clean: 离线检查与修复
```

日志重放速度通常比扫描整个文件系统快，因为它只处理尚未 checkpoint 的事务。若底层介质损坏或关键结构不一致，仍可能需要 `fsck` 家族工具。

## 3. 工具与对象必须匹配

| 对象 | 观察工具 | 修复工具示例 | 关键限制 |
|---|---|---|---|
| ext2/3/4 | `dumpe2fs -h`、`debugfs -R stats` | `e2fsck` | 通常应离线运行 |
| XFS | `xfs_info`、`xfs_db` | `xfs_repair` | 工具与 ext4 不通用 |
| Btrfs | `btrfs filesystem show`、`btrfs scrub status` | 按官方流程处理 | 不要把 `btrfs check --repair` 当首选 |
| 块设备 | `lsblk`、`smartctl` | 依设备与故障而定 | 先判断硬件是否还在恶化 |

切勿仅凭 `/dev/sdX` 的名字执行修复；先核对设备序列、容量、UUID、挂载状态和备份。

## 4. 推荐恢复顺序

```mermaid
flowchart TD
    symptom["发现损坏/大量 I/O 错误"] --> stop["停止写入，记录时间与现象"]
    stop --> identify["确认设备、文件系统、挂载状态"]
    identify --> failing{"介质疑似继续恶化?"}
    failing -- 是 --> image["优先制作只读镜像/克隆"]
    failing -- 否 --> backup["确认可恢复备份"]
    image --> workcopy["只在副本上分析"]
    backup --> unmount["卸载或进入维护环境"]
    workcopy --> inspect["先只读检查"]
    unmount --> inspect
    inspect --> repair["明确风险后再修复"]
    repair --> validate["校验文件与业务数据"]
```

修复工具的目标常是恢复结构一致性，可能会丢弃无法归属的元数据；因此“修复成功”不等于“所有文件内容正确”。

## 5. 安全实验：只在镜像文件上操作

需要 Linux、`e2fsprogs`，不要把设备路径替换成真实磁盘。

```sh
workdir=$(mktemp -d)
image="$workdir/ext4.img"
truncate -s 128M "$image"
mkfs.ext4 -F "$image"
dumpe2fs -h "$image" 2>/dev/null | head -30
e2fsck -fn "$image"
rm -r -- "$workdir"
```

参数含义：

- `-F` 明确允许在普通镜像文件中创建文件系统；
- `e2fsck -f` 强制检查；
- `-n` 对所有修复问题回答“否”，用于只读练习。

## 6. 备份要验证恢复

```mermaid
flowchart LR
    source["生产数据"] --> backup1["本地版本化备份"]
    source --> backup2["异地/离线副本"]
    backup1 --> test["定期恢复演练"]
    backup2 --> test
    test --> verify["校验权限、内容、应用可用性"]
```

只有成功恢复过的备份，才真正回答了“出问题时能不能回来”。

## 复习题

1. 文件系统恢复一致后，为什么业务数据仍可能不一致？
2. 为什么介质疑似损坏时应优先镜像而不是反复 `fsck`？
3. `e2fsck -fn` 在本课实验中为什么更安全？

下一课：[OverlayFS 与容器存储](08-overlayfs-and-containers.md)
