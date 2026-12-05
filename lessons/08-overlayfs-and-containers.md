# 第 8 课：OverlayFS 与容器存储

预计用时：50 分钟　｜　难度：进阶

## 本课目标

- 理解镜像层、容器可写层和合并视图；
- 解释 copy-up、whiteout 与目录合并；
- 区分 bind mount、volume 与容器层；
- 初步理解挂载命名空间和传播关系。

## 1. 镜像层怎样变成可写容器

```mermaid
flowchart BT
    l1["lower: 基础系统层"] --> merged["merged: 容器看到的根目录"]
    l2["lower: 依赖层"] --> merged
    l3["lower: 应用层"] --> merged
    upper["upper: 当前容器可写层"] --> merged
    work["work: OverlayFS 工作目录"] --> upper
```

多个只读 lower 层与一个可写 upper 层组合成 merged 视图。容器进程主要看到 merged，不必知道某个文件来自哪一层。

## 2. 修改 lower 文件会发生 copy-up

```mermaid
sequenceDiagram
    participant P as 容器进程
    participant M as merged
    participant U as upper
    participant L as lower
    P->>M: 打开 /etc/app.conf 写入
    M->>L: 发现文件只存在于 lower
    L-->>U: copy-up 元数据和文件内容
    P->>U: 修改 upper 中的副本
    U-->>M: 后续读取看到 upper 版本
```

第一次修改大文件可能产生明显延迟和额外空间占用，因为必须先 copy-up。实际行为还受 metacopy、redirect_dir 等功能和内核版本影响。

## 3. 删除不一定删除 lower 数据

upper 层不能直接改写只读 lower。若在 merged 视图删除 lower 文件，OverlayFS 会在 upper 中记录 whiteout，使该名字在合并视图里隐藏。

```mermaid
flowchart LR
    lower["lower: /opt/demo.txt 存在"] --> view1["merged: 文件可见"]
    delete["容器内 rm /opt/demo.txt"] --> whiteout["upper: 创建 whiteout"]
    lower --> view2["合并规则"]
    whiteout --> view2
    view2 --> hidden["merged: 文件不可见"]
```

删除容器并移除 upper 后，镜像的 lower 层仍然可以被其他容器复用。

## 4. 三种持久化位置

| 方式 | 数据位置 | 生命周期 | 适合用途 |
|---|---|---|---|
| 容器可写层 | 存储驱动管理 | 常随容器删除 | 临时运行状态 |
| bind mount | 宿主机指定路径 | 独立于容器 | 配置、源码、明确的宿主路径 |
| volume | 容器引擎管理的目录/插件 | 独立于容器 | 应用持久数据 |

```mermaid
flowchart TD
    container["容器目录树"] --> writable["Overlay 可写层\n短期"]
    container --> bind["bind mount\n宿主路径"]
    container --> volume["managed volume\n引擎管理"]
    bind --> host["宿主文件系统"]
    volume --> host
```

重要规则：数据库数据不要只依赖容器可写层。使用 volume 也不等于自动备份。

## 5. 挂载命名空间与传播

容器通常拥有自己的挂载命名空间。bind mount 可以把宿主机某个路径接入该命名空间；传播属性决定后续创建的子挂载是否跨命名空间传播。

```mermaid
flowchart LR
    hostns["宿主挂载命名空间"] --> shared["shared: 子挂载可传播"]
    hostns --> slave["slave: 单向接收传播"]
    hostns --> private["private: 不传播"]
    shared --> containerns["容器挂载命名空间"]
    slave --> containerns
```

传播配置不当可能导致宿主挂载意外出现在容器中，或容器内期望的挂载不可见。

## 6. 只读观察实验

在 Docker 或 Podman 环境中：

```sh
findmnt -no FSTYPE,OPTIONS /
grep overlay /proc/filesystems
docker inspect --format '{{json .GraphDriver}}' CONTAINER_ID
docker system df
```

如果没有容器环境，至少可以阅读本地内核文档：

```text
Documentation/filesystems/overlayfs.rst
Documentation/filesystems/sharedsubtree.rst
```

## 排查示例

“容器删了，数据也没了”时按顺序问：

1. 数据写在容器可写层、bind mount 还是 volume？
2. 容器是否以匿名 volume 运行？
3. 实际挂载目标是否被另一个挂载遮住？
4. 删除动作是否同时删除了 volume？
5. 是否存在独立、可验证的备份？

## 复习题

1. 为什么首次修改镜像层中的大文件可能很慢？
2. whiteout 解决了只读 lower 层上的什么问题？
3. volume 与备份有什么区别？

下一课：[FUSE 用户态文件系统](09-fuse-hands-on.md)
