# 第 9 课：用 FUSE 理解文件系统接口

预计用时：50 分钟　｜　难度：进阶实作

## 本课目标

- 理解 FUSE 内核模块、`/dev/fuse` 与用户态守护进程的关系；
- 把 VFS 操作映射到 `getattr`、`readdir`、`open`、`read` 等回调；
- 设计一个最小只读文件系统；
- 知道 FUSE 的缓存、权限和性能边界。

## 1. FUSE 请求链路

```mermaid
sequenceDiagram
    participant A as 应用程序
    participant V as VFS
    participant K as FUSE 内核模块
    participant U as 用户态文件系统
    A->>V: open/read/stat
    V->>K: 文件系统操作
    K->>U: 通过 /dev/fuse 发送请求
    U-->>K: 返回属性/数据/错误码
    K-->>V: 转换为 VFS 结果
    V-->>A: 系统调用返回
```

用户态实现更容易调试和迭代，但请求通常要跨越内核/用户边界，性能和缓存策略需要认真设计。

## 2. 最小只读文件系统需要什么

目标目录树：

```text
/
└── hello.txt   内容为 "Hello from FUSE!\n"
```

```mermaid
flowchart TD
    lookup["访问路径"] --> root{"路径是 / ?"}
    root -- 是 --> rootattr["getattr: 返回目录属性"]
    root -- 否 --> hello{"路径是 /hello.txt ?"}
    hello -- 是 --> fileattr["getattr: 返回普通文件属性"]
    hello -- 否 --> enoent["返回 -ENOENT"]
    rootattr --> readdir["readdir: . .. hello.txt"]
    fileattr --> open["open: 只允许只读"]
    open --> read["read: 按 offset/size 返回切片"]
```

核心回调：

| 回调 | 需要回答的问题 |
|---|---|
| `getattr` | 这个路径存在吗？类型、权限、大小是什么？ |
| `readdir` | 目录中有哪些名字？ |
| `open` | 是否允许以请求的标志打开？ |
| `read` | 从某个 offset 起返回多少数据？ |

## 3. `read` 必须处理 offset

应用可能分多次读取，不保证一次请求整个文件。

```mermaid
flowchart LR
    content["Hello from FUSE!\n\n长度 17"] --> req1["read size=5 offset=0"]
    content --> req2["read size=5 offset=5"]
    content --> req3["read size=99 offset=17"]
    req1 --> out1["Hello"]
    req2 --> out2[" from"]
    req3 --> eof["返回 0: EOF"]
```

伪代码：

```c
if (offset >= content_length)
    return 0;
available = content_length - offset;
to_copy = min(size, available);
memcpy(buffer, content + offset, to_copy);
return to_copy;
```

## 4. 从 passthrough 示例学习

libfuse 的 `example/passthrough.c` 把请求转交给下层真实文件系统：

```mermaid
flowchart LR
    app["应用"] --> mount["FUSE 挂载点"]
    mount --> daemon["passthrough 用户态进程"]
    daemon --> libc["openat/fstatat/pread 等"]
    libc --> lower["下层真实目录"]
```

推荐阅读顺序：

1. `xmp_getattr`：属性如何传递；
2. `xmp_readdir`：目录项如何枚举；
3. `xmp_open` 与 `xmp_read`：文件句柄和读取；
4. `xmp_create`、`xmp_unlink`：最后再看修改操作；
5. 高性能版本 `passthrough_hp.cc` 留到理解低级 API 后。

## 5. 缓存与权限的陷阱

```mermaid
flowchart TD
    result["应用看到的结果"] --> entry["entry cache: 名字是否存在"]
    result --> attr["attribute cache: 权限/大小/时间"]
    result --> data["page cache: 文件数据"]
    result --> perm["权限检查在内核还是用户态"]
```

缓存时间设置过长会让外部变化迟迟不可见；设置为零会增加请求量。若允许其他用户访问挂载点，还必须仔细理解 `default_permissions`、`allow_other` 和用户态检查的组合。

## 6. 实验准备与卸载

Debian/Ubuntu 示例：

```sh
sudo apt install build-essential pkg-config libfuse3-dev
git clone --depth 1 https://github.com/libfuse/libfuse.git
cd libfuse/example
```

请按仓库当前构建说明操作。测试时使用自己的临时挂载点，并让进程保持前台以便观察日志。退出后：

```sh
fusermount3 -u /path/to/mountpoint
```

不要把练习文件系统挂载到重要目录，也不要以 root 身份运行未经审查的示例。

## 复习题

1. 为什么 FUSE 适合教学和原型开发？
2. `read` 回调忽略 offset 会产生什么错误？
3. entry cache、attribute cache 和 page cache 分别缓存什么？

下一课：[观测与故障排查](10-observability-and-troubleshooting.md)
