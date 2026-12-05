# 6 周学习路线

## 第 1 周：先会用目录树

- [ ] 理解 `/`、`/home`、`/etc`、`/var`、`/tmp`、`/proc`、`/sys`、`/dev`
- [ ] 区分绝对路径、相对路径、`.`、`..`
- [ ] 练习 `pwd`、`ls -lah`、`cd`、`find`、`file`、`stat`
- [ ] 理解硬链接与符号链接，练习 `ln` 和 `ln -s`
- [ ] 阅读 `man 7 hier`、`man 1 stat`、`man 2 stat`

目标：能说清“目录不是文件夹图标，而是名字到 inode 的映射”这一近似模型。

## 第 2 周：权限、所有者与文件描述符

- [ ] 理解 `rwx` 对普通文件和目录的不同含义
- [ ] 练习 `chmod`、`chown`、`umask`、`namei -l`
- [ ] 理解进程、文件描述符、打开文件表之间的关系
- [ ] 用 `lsof` 或 `/proc/<pid>/fd` 观察打开的文件
- [ ] 选读本地 `Documentation/filesystems/files.rst`

目标：能解释为什么“有文件读权限”不一定“能进入它所在目录”。

## 第 3 周：块设备、分区、文件系统与挂载

- [ ] 区分磁盘、分区、块设备、文件系统、挂载点
- [ ] 练习只读命令 `lsblk -f`、`findmnt`、`df -hT`、`du -sh`
- [ ] 理解 `/etc/fstab` 的用途，但暂不修改真实机器的条目
- [ ] 在临时目录用 `tmpfs` 完成一次挂载与卸载实验
- [ ] 阅读 `man 8 mount`、`man 5 fstab`

目标：能画出“设备 → 文件系统 → 挂载点 → 目录树”的关系。

## 第 4 周：VFS 核心对象

- [ ] 阅读本地 `vfs.rst` 的 Introduction、Superblock、Inode、File、Dentry
- [ ] 阅读本地 `path-lookup.rst` 的 Introduction
- [ ] 理解 superblock、inode、dentry、file 的职责
- [ ] 理解页缓存和 `sync` 的基本意义
- [ ] 用 `strace -e trace=%file` 观察一个简单命令

目标：看到 `open/read/write/close` 时，能指出它们如何穿过 VFS。

## 第 5 周：ext4 与一致性

- [ ] 阅读本地 `ext4/overview.rst`
- [ ] 理解 block group、inode table、extent、journal 的作用
- [ ] 区分元数据与文件数据
- [ ] 理解日志文件系统为什么仍不能替代备份
- [ ] 仅在临时镜像文件上观察 `mkfs.ext4`、`dumpe2fs`、`debugfs`

目标：能解释突然断电时，日志主要保护什么、不保护什么。

## 第 6 周：虚拟文件系统与小项目

- [ ] 比较 procfs、sysfs、tmpfs 与磁盘文件系统
- [ ] 阅读 OverlayFS 文档的概念部分
- [ ] 选择一个方向：容器存储、ext4、网络文件系统或 FUSE
- [ ] FUSE 方向阅读 `libfuse/example/passthrough.c`
- [ ] 写一篇“一次路径查找发生了什么”的总结

目标：完成一个可展示的小成果，例如画图、实验记录或只读 FUSE 示例。
