# 第 2 课：权限、进程与文件描述符

预计用时：40 分钟　｜　难度：入门

## 本课目标

- 看懂 `rwxr-x---` 和八进制权限；
- 理解目录权限与普通文件权限的差异；
- 区分文件描述符、打开文件对象和 inode；
- 解释“文件已删除，但磁盘空间暂未释放”的现象。

## 1. 权限检查的三组身份

传统 Unix 权限按所有者 user、所属组 group、其他人 others 分成三组，每组有 `r`、`w`、`x` 三个位。

```text
- rwx r-x r--
│  │   │   └── 其他人：读
│  │   └────── 所属组：读、执行
│  └────────── 所有者：读、写、执行
└───────────── 文件类型：- 表示普通文件
```

数值写法中，`r=4`、`w=2`、`x=1`，因此 `rwxr-xr--` 是 `754`。

```mermaid
flowchart TD
    req["进程请求访问文件"] --> owner{"有效用户是所有者?"}
    owner -- 是 --> up["检查 user 位"]
    owner -- 否 --> group{"属于文件的组?"}
    group -- 是 --> gp["检查 group 位"]
    group -- 否 --> op["检查 others 位"]
    up --> result{"所需权限存在?"}
    gp --> result
    op --> result
    result -- 是 --> allow["允许"]
    result -- 否 --> deny["拒绝 EACCES"]
```

这是基础模型。实际系统还可能受到 ACL、能力、只读挂载、SELinux/AppArmor 等机制影响。

## 2. `rwx` 对目录的含义不同

| 权限 | 普通文件 | 目录 |
|---|---|---|
| `r` | 读取文件内容 | 列出目录项名字 |
| `w` | 修改文件内容 | 创建、删除或重命名目录项（通常还需 `x`） |
| `x` | 作为程序执行 | 穿过目录、访问已知名字 |

访问 `/a/b/file` 时，进程通常需要对 `/a`、`/a/b` 都有执行权限。拥有 `file` 的读权限，但无法穿过父目录，读取仍会失败。

观察整条路径的权限可以使用：

```sh
namei -l /var/log/syslog
```

修改权限时优先使用语义清晰的写法：

```sh
chmod u+x script.sh
chmod go-r secret.txt
```

不要养成遇到权限问题就 `chmod 777` 的习惯；它会掩盖所有权或运行身份问题，并扩大攻击面。

## 3. 进程不是直接拿着 inode

`open()` 成功后返回一个小整数，即文件描述符 fd。fd 是当前进程文件描述符表的索引，指向内核中的打开文件对象；打开文件对象再关联 dentry/inode，并保存当前偏移、访问模式等状态。

```mermaid
flowchart LR
    subgraph P1["进程 A"]
      fd0["fd 0"]
      fd1["fd 1"]
      fd3["fd 3"]
    end
    fd3 --> f["打开文件对象\n偏移=128, 模式=只读"]
    f --> d["dentry: report.txt"]
    d --> i["inode 4821"]
    i --> blocks["数据"]
    fd1 --> terminal["终端"]
```

`stdin`、`stdout`、`stderr` 习惯上对应 fd 0、1、2。shell 的重定向本质上是在安排这些 fd 指向哪里。

```sh
printf 'hello\n' > output.txt
cat < output.txt
printf 'error\n' >&2
```

## 4. 删除名字，不等于关闭文件

```mermaid
sequenceDiagram
    participant P as 进程
    participant D as 目录项
    participant I as inode/数据
    P->>I: open，持有打开文件引用
    Note over D,I: rm 删除目录项，链接计数减少
    P->>I: 仍可 read/write
    P->>I: close，最后引用消失
    Note over I: 若链接数也为 0，空间可回收
```

这也是日志文件被删除后空间不释放的常见原因：服务进程仍保持文件打开。可用 `lsof +L1` 查找链接数为 0 但仍打开的文件。

## 动手实验

终端 A：

```sh
workdir=$(mktemp -d)
printf 'first line\n' > "$workdir/data.log"
tail -f "$workdir/data.log"
```

终端 B：

```sh
rm "$workdir/data.log"
lsof +L1
```

结束终端 A 的 `tail` 后再观察。生产环境中不要为了释放空间直接杀进程，应按服务的日志轮转机制处理。

## 常见误区

- `root` 很强，但仍可能受到只读文件系统、不可变属性或安全模块限制。
- 对文件有写权限，不代表能删除它；删除是修改父目录的目录项。
- 两个 fd 可以指向同一个打开文件对象，也可以分别打开同一 inode 并拥有不同偏移。

## 复习题

1. 为什么读取一个文件需要检查父目录的 `x` 权限？
2. fd 3 在不同进程中是否一定指向同一个文件？
3. 日志文件已经 `rm`，为什么 `df` 显示空间没有释放？

下一课：[存储栈与挂载](03-storage-and-mounting.md)
