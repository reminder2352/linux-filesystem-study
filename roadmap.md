# 10 周学习路线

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

## 第 7 周：页缓存与持久化

- [ ] 完成第 6 课，画出 buffered I/O 的读写路径
- [ ] 区分 dirty、writeback、`fsync()` 和设备完成
- [ ] 用 `/proc/meminfo`、`vmstat`、I/O pressure 做只读观察
- [ ] 写一份“安全替换单个配置文件”的时序说明

目标：能解释为什么 `write()` 成功不等于断电后数据仍存在。

## 第 8 周：一致性与恢复

- [ ] 完成第 7 课，只在镜像文件上练习 `e2fsck -fn`
- [ ] 区分 journal replay、文件系统检查与备份恢复
- [ ] 写出发生 I/O 错误后的操作顺序
- [ ] 验证一次自己的备份能否恢复

目标：形成“先保全、后分析、再修复”的习惯。

## 第 9 周：容器存储与 FUSE

- [ ] 完成第 8、9 课
- [ ] 解释 OverlayFS 的 lower、upper、merged、copy-up 和 whiteout
- [ ] 阅读 libfuse `example/passthrough.c` 的四个核心回调
- [ ] 设计一个只有 `/hello.txt` 的只读文件系统

目标：能把 VFS 概念对应到一个真实可运行的用户态实现。

## 第 10 周：观测与排障

- [ ] 完成第 10 课
- [ ] 演练 `df` 与 `du` 不一致的排查流程
- [ ] 区分容量、inode、打开引用、延迟和设备错误
- [ ] 从 GitHub 学习仓库档案选择一个后续方向

目标：面对文件系统问题时，先收集证据，再选择最小风险的动作。
