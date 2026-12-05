# 第 1 课：目录树、路径与链接

预计用时：35 分钟　｜　难度：入门

## 本课目标

读完后，你应该能：

- 解释为什么 Linux 只有一棵从 `/` 开始的目录树；
- 区分绝对路径和相对路径；
- 理解“文件名属于目录项，inode 才代表文件对象”这一基本模型；
- 区分硬链接与符号链接。

## 1. 一棵树，而不是多个盘符

Linux 把所有可访问内容组织为一棵目录树。磁盘分区、U 盘和网络存储不会获得类似 `C:`、`D:` 的独立盘符，而是被接入某个目录；这个动作叫“挂载”，第 3 课会详细讲。

```mermaid
flowchart TD
    root["/ 根目录"] --> etc["/etc 配置"]
    root --> home["/home 用户数据"]
    root --> var["/var 经常变化的数据"]
    root --> tmp["/tmp 临时文件"]
    root --> proc["/proc 进程与内核信息"]
    root --> sys["/sys 设备与内核对象"]
    root --> dev["/dev 设备入口"]
    home --> alice["/home/alice"]
    var --> log["/var/log"]
```

几个容易混淆的目录：

- `/etc` 通常存系统级配置，不是程序本体；
- `/var` 存日志、缓存、队列等会变化的数据；
- `/tmp` 是临时空间，不能假设重启后仍存在；
- `/proc`、`/sys` 通常不是磁盘上的普通文件，而是内核提供的视图；
- `/dev` 中的条目是访问设备的入口，不等于设备本身。

## 2. 路径就是查找说明书

绝对路径从 `/` 开始，例如 `/home/alice/report.txt`。相对路径从进程的当前工作目录开始，例如当前位于 `/home/alice` 时，`notes/todo.md` 指向 `/home/alice/notes/todo.md`。

特殊名字：

- `.` 表示当前目录；
- `..` 表示父目录；
- `~` 是 shell 展开的用户主目录，不是内核路径语法的一部分。

```sh
pwd
ls -lah
cd /var/log
cd ..
realpath .
```

提示：文件名区分大小写，`Report.txt` 和 `report.txt` 可以是两个不同名字。

## 3. 文件名、目录项与 inode

可以先使用下面这个简化模型：目录保存“名字 → inode”的映射；inode 保存文件类型、权限、所有者、大小、时间戳和数据位置等信息。文件名通常不在 inode 中。

```mermaid
flowchart LR
    path["路径 /work/report.txt"] --> dir["目录 /work"]
    dir --> dent["目录项 report.txt"]
    dent --> inode["inode 4821"]
    inode --> meta["权限、所有者、大小"]
    inode --> data["文件数据块"]
```

这能解释一个反直觉事实：重命名同一文件系统内的文件，很多时候只需改变目录中的名字映射，无须搬动文件内容。

用 `ls -i` 或 `stat` 可以观察 inode 号：

```sh
printf 'hello\n' > demo.txt
ls -li demo.txt
stat demo.txt
```

inode 号只需在同一个文件系统内唯一，不能脱离文件系统单独比较。

## 4. 两种链接

```mermaid
flowchart LR
    a["名字 original.txt"] --> i["同一个 inode"]
    b["名字 hard-link.txt"] --> i
    s["symbolic-link.txt"] --> si["符号链接自己的 inode"]
    si --> text["内容: original.txt"]
```

硬链接是另一个名字直接指向同一 inode。删除其中一个名字，不会影响另一个名字访问数据。硬链接通常不能跨文件系统，也通常不允许普通用户给目录创建硬链接。

符号链接是一个特殊文件，其内容是目标路径。它可以跨文件系统，也可能在目标消失后成为“悬空链接”。

## 动手实验

在 Linux 或 WSL 的临时目录运行：

```sh
workdir=$(mktemp -d)
cd "$workdir"
printf 'hello\n' > original.txt
ln original.txt hard-link.txt
ln -s original.txt symbolic-link.txt
ls -li
stat original.txt hard-link.txt symbolic-link.txt
rm original.txt
cat hard-link.txt
cat symbolic-link.txt
```

预期现象：硬链接仍能读取；符号链接因为目标名字已经消失而失败。

## 常见误区

1. **“目录只是装文件的容器。”** 更准确地说，目录也是一种文件，核心内容是名字映射。
2. **“删除文件就是立即擦掉数据。”** `rm` 首先删除目录项；只有没有链接且没有进程继续打开它时，空间才可回收。
3. **“符号链接和 Windows 快捷方式完全相同。”** 用途相似，但符号链接参与系统调用级别的路径解析。

## 复习题

1. 为什么同一文件系统内重命名大文件通常很快？
2. 删除原文件名后，硬链接为何仍然有效？
3. `/proc` 看起来像文件，为什么不一定真的存储在磁盘上？

下一课：[权限与文件描述符](02-permissions-and-file-descriptors.md)
