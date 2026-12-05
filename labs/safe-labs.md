# 安全实验清单

以下命令应在 Linux 或 WSL 中运行。优先在新建的临时目录操作；不要对真实磁盘执行 `mkfs`、`fsck -y`、分区或强制卸载命令。

## 1. inode、硬链接与符号链接

```sh
workdir=$(mktemp -d)
cd "$workdir"
printf 'hello\n' > original.txt
ln original.txt hard-link.txt
ln -s original.txt symbolic-link.txt
ls -li
stat original.txt hard-link.txt symbolic-link.txt
```

观察：前两个名字的 inode 号相同；符号链接有自己的 inode，其内容是目标路径。

## 2. 已删除但仍被打开的文件

终端 A：

```sh
workdir=$(mktemp -d)
printf 'still here\n' > "$workdir/data.txt"
tail -f "$workdir/data.txt"
```

终端 B：

```sh
rm "$workdir/data.txt"
lsof +L1
```

观察：目录项消失后，打开它的进程仍可持有文件对象；进程关闭后空间才可被回收。

## 3. 只读观察挂载关系

```sh
findmnt
lsblk -f
df -hT
cat /proc/filesystems
```

尝试回答：根目录来自哪个设备或虚拟层？哪些文件系统不依赖块设备？

## 4. 观察路径相关系统调用

```sh
strace -e trace=%file ls /tmp 2>&1 | less
```

先找 `openat`、`newfstatat`、`readlink`，不必理解所有输出。

## 清理

确认变量确实指向本实验由 `mktemp -d` 创建的目录后，再删除该临时目录：

```sh
printf '%s\n' "$workdir"
rm -r -- "$workdir"
```
