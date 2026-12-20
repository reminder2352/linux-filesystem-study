# DFS Service 端云同步与端侧文件操作打点初步梳理

基线为本地 `filemanagement_dfs_service` 提交 `eaa0d91b9`。以下按业务含义归类，同时保留实际 HiSysEvent 类型、字段名及大小写。范围覆盖本仓非测试代码的写事件端、业务调用、周期任务与缓存。端侧具备写入能力、业务路径已接入、平台实际收到是三个独立条件。本次做了源码核对，未取产品插件、设备样本或平台入库记录。

## 本轮范围与闭源边界

| 业务线 | 当前可核对的端侧路径 | 后续需要和产品实现对齐的问题 |
|---|---|---|
| 端云同步 | 服务拉起、同步状态、周期调度、RDB 触发和故障上报接口 | 一次全量或增量同步如何串起上传、下载、重试、取消和最终结果？插件如何回传云侧错误和请求标识？ |
| 云盘文件操作 | FUSE 文件操作、本地及云端访问分支、dentry 与 RDB、下载统计写入端 | 文件打开或读写失败时，如何区分本地元数据、读会话、网络和云端返回？下载统计实际由谁更新、刷报？ |
| 云图文件操作 | 缩略图、LCD 和原图打开耗时，分读块大小耗时，视频读与缓存计数，图库下载分桶 | 一次用户打开图片或播放视频，如何关联缓存命中、云端取数、重试和首读结果？ |
| 三方网盘文件操作 | 同步根、占位文件标记与转换、补水/取消/脱水入口、任务调度和 provider 回调边界 | provider 接单、写入、超时和取消如何对齐到同一个任务终态？按应用和操作统计时分母取哪个入口？ |

部分产品代码闭源。本轮的“未找到调用”只描述该源码快照；闭源实现、设备事件、平台入库分别待核。后文跨设备 DFS、异常 I/O 与伪解压等条目保留为相邻模块的现状索引。第四节是后续重整的讨论项。

## 一、从问题现象找代码

| 用户现象 | 先查什么 | 当前能判断到哪一步 |
|---|---|---|
| 云图打不开、看视频卡顿 | `CLOUD_FILE_ACCESS_FAULT` 的 OPEN、READ、SESSION、超时类型；`CLOUD_SYNC_READ_FILE_STAT` 的耗时桶 | 可区分部分 inode、缓存、读会话、驱动和超时分支，并观察大小相近的请求有无变慢。周期直方图无法指回单次失败。 |
| 云盘文件看不见、创建/改名/删除失败 | 同一访问故障中的 operation、type、function_name 联合查询 | FUSE、文件操作、RDB、dentry 都有点。多层可同时记录一次操作，部分点包名为空，按事件数计算受影响请求会失真。 |
| 三方网盘补水没有结果 | START_HYDRATION 的路径解析、回调注册、建任务、prepare、dispatch、fetchData 和 timeout；取消看 CANCEL_HYDRATION | 可初分入口、任务和回调阶段。请求受理成功与数据写入完成之间缺少统一的终态统计，已有日报补水字段无法提供可靠分母。 |
| 云同步未启动、关开关后清理卡住 | `CLOUD_FILE_SYNC_FAULT` 的 scenario 0、400；先解读 trigger，再看 timeout | 可看到内部启动原因、外部加载方法，以及清理超过 12 小时。没有一条通用任务标识贯穿直报、访问故障与周期统计。 |
| DFS 占用增长、媒体目录属主异常 | scenario 800 的 `dfsSpace` / `mediaWrongUid`，再查 READDIR、SETATTR 的 chown 结果 | 能区分目录类别、文件/目录占用、异常桶和扫描中断。一次扫描有多种报告，不能用其中任一条代表任务全量成功。 |
| 跨设备访问/拷贝失败 | `DFS_SERVICE_STATISTIC` 看连接、URI、访问计数，再查 BEHAVIOR 的场景和阶段 | 可区分汇总趋势、连接与传输阶段。计数未携带逐请求关联键。 |

## 二、故障事件与同名上报的正常业务信号

除特别注明外，事件域均为 `FILEMANAGEMENT`。

| 事件及写入方式 | 实际字段和解释 | 业务入口与边界 |
|---|---|---|
| `CLOUD_FILE_ACCESS_FAULT` · FAULT · 直报 | `bundle_name, fault_operation, fault_type, fault_error_code, function_name, message`。operation 是文件操作，type 区分文件、inode、dentry、DriverKit、RDB、超时等。错误码取绝对值，函数名通常带源码行号。 | 云盘 FUSE、本地和云端操作、数据库、云图 FUSE、daemon 启动、占位文件和 chown。错误来源可能是 errno、业务码或固定值，同一个数字需要结合调用点解释。 |
| `CLOUD_FILE_SYNC_FAULT` · FAULT · 直报 | 同上，操作字段换为 `fault_scenario`。消息由各调用点拼装。 | 实际例子包括全量同步记录插库、关闭开关清理超时、存储优化参数异常。特别注意：DataSyncer 的 Insert 失败直接返回 E_RDB，**成功后**才写入 TRIGGER_RDB + E_RDB。所以此点的 E_RDB 不能当作插库失败。 |
| 同步故障 · 按包缓存后批报 | 顶层沿用同步故障字段。message 为 JSON 数组，每项有 `version=2, trace_id, schedule, fault_error_code, function_name, fault_time, message`。 | 按包暂存，超过 20 条时触发刷报，也支持显式 Report。最后一个 terminate 项决定顶层 CLOUD_SYNC_ERROR，无终止项时顶层 WARNING。子项未保留原 fault_type。仓内有实现和导出，未检到非测试业务显式调用缓存宏；产品侧使用情况待核。 |
| 同步故障 · 服务启动/加载 | scenario=0、type=TRIGGER，error_code 表示内部/外部触发；函数名空。内部包名为 `-`，message 为事件；外部传包名及调用方法。 | SA 启动和完整/lite 代理加载入口，异步写入；内部事件值为 `load` 时跳过。它回答“为什么拉起”，不计为启动失败。 |
| `FS_COMMON_INFO` · FAULT | `PID, UID, PROCESS_NAME, MODULE, FEATURE, ERRCODE, ERRMSG, BUNDLE_NAME, FAILED_FILE_NAME` | 伪解压路径由 decompress.cpp 进入 DecompressFaultReporter；MODULE=dfs_service，FEATURE=fake_decompress。可以定位到进程、包、失败文件和错误信息。 |

**限频口径。** CloudFaultReportStatus 在进程内按 fault_type 记最后一次允许上报的实时时钟秒数。WARNING、CACHE_CLEAR、TIMEOUT、OPEN_CLOUD_FILE_TIMEOUT、CLOUD_READ_FILE_TIMEOUT、CLOUD_FILE_LOOKUP_TIMEOUT、CLOUD_FILE_FORGET_TIMEOUT 首次放行，随后须间隔严格大于 3600 秒。不同包、操作和任务共享同类型额度。被抑制后仍写本地日志，没有上报抑制次数；位置和频次分析要分别处理。直报接口返回传入的业务错误码，写事件失败只记日志。

**枚举覆盖。** 同步场景字典依次为初始化 0、全量 100、增量 200、校验 300、关闭开关 400、加载视频缓存 500、下载文件 600、下载缩略图 700、空间优化 800、进程退出启动 900、账号退出 1000、占位统计 1100。场景枚举仅提供可选值。访问操作自 LOOKUP=100 到 DOWNLOAD=2100，三方扩展为转文件 2200、标记 2300、取消标记 2400、发起补水 2500、取消补水 2600、脱水 2700。具体传入的类型、错误码和消息见文末逐点索引。

## 三、统计事件、字段与采集条件

| 场景 / 实际事件 | 可上报的信息 | 何时产生及如何解读 |
|---|---|---|
| 云图 FUSE 读 · `CLOUD_SYNC_READ_FILE_STAT` · STATISTIC | `bundle_name, open_size, open_thm_time, open_lcd_time, open_content_time, read_size, read_time_128KB, read_time_256KB, read_time_512KB, read_time_1M, read_time_2M, read_time_4M, video_read_info`。最后一项顺序为 CACHE_SUM、READ_SUM。 | fuse_manager 在打开、读、视频缓存路径累加。打开耗时边界 250/500/1000/1500/2000/5000 ms；读耗时 300/600/900/1200/1500/2000/3000/5000/8000 ms。读大小超过 4 MiB 的桶索引越界，跳过；打开大小边界 256/512 KiB、1/2/4/6/8/15 MiB。UpdateStatData 合并旧文件并落盘，发现旧包非空且与当前包不同时写旧包事件。 |
| 图库下载 · `CLOUD_SYNC_DOWNLOAD_FILE_STAT` · STATISTIC | `bundle_name, download_file, image_size, image_download_speed, video_size, video_download_speed` | 图片大小上界 2/4/6/8/15 MB，视频 20/40/80/200/400/800 MB，另有超上界桶。速度按字节和微秒折算十进制 MB/s，向下取整，0–15 桶；≥16 跳过，时长为零落在 15 桶。 |
| 云盘下载 · 同名 STATISTIC | `bundle_name, download_file, file_size, file_download_speed` | 大小和速度分别沿用图片边界和上述速度规则。两种下载事件要按字段集解析。`download_file` 实为 10 项错误统计数组；仓内可见初始化、合并、读写，未找到业务累加和各下标错误码映射。 |
| 跨设备连接、URI、访问和拷贝 · `DFS_SERVICE_STATISTIC` · STATISTIC | `ORG_PKG, USER_ID, BIZ_SCENE, BIZ_STAGE, STAGE_RES, CONNECT_DFS_SUCC_CNT, CONNECT_DFS_FAIL_CNT, GENERATE_DIS_URI_SUCC_CNT, GENERATE_DIS_URI_FAIL_CNT, FILE_ACCESS_SUCC_CNT, FILE_ACCESS_FAIL_CNT, COPY_HMDFS_CNT, COPY_SEND_CNT` | daemon/daemon_execute 累加，雷达线程每 300 秒检查，距上次上报超过 360 分钟且有数据才报。依赖分布式及雷达编译开关。STAGE_RES 固定成功，窗口里的业务失败看 FAIL_CNT。USER_ID 取上报时活动用户。 |
| 异常 I/O · `HM_FS / ABNORMAL_IO_STATISTICS_DATA` · STATISTIC | 并行数组 `TIME, BUNDLENAME, READCHAR, SYSCR, READBYTES, SYSCOPEN, SYSCSTAT, RESULT, DATETIME`。计数来自相邻采样差值，时间及包名用于识别样本。 | RESULT 按源码计算为 readBytesDiff / (rcharDiff + 1) × syscrDiff。RESULT、open 或 stat 差值任一 ≥1000 才记录；检查本地文件达 16 KiB 后异步处理，每批最多 100 条。因此数据只代表达到阈值的样本。 |
| 伪解压收益 · `FAKEDECOMPRESS` · STATISTIC | `BUNDLE_NAME, IS_SYSTEM_APP, SUCCESS_SO_COUNT, FAIL_SO_COUNT, SO_GAINS, SUCCESS_RESFILE_COUNT, FAIL_RESFILE_COUNT, RESFILE_GAINS, SRC_FILE_SYSTEM, USERDATA_SPACE, USERDATA_SPACE_LEFT` | 按包统计 SO 与资源文件的成败及空间收益，并给出 /data 总量和可用空间。DumpAndReport 检查 20 条阈值，另有 ONE_DAY 周期任务可处理不足阈值的数据。 |
| 索引解析 · `INDEX_FILE_PARSE` · STATISTIC | `MAX_TIME` | 本仓查到 SysEventFileParse 写入函数，未检到非测试调用方；单位和实际生产路径待调用方确认。 |

**下载日报的接入边界。** 仓内可见 Gallery 在 TaskStateManager 中落盘，两种下载统计类都能从本地文件 Report，且包切换可以触发旧包上报。但普通 ONE_DAY 周期任务（图库、HDC、配置的文件管理器包）只调用虚接口 DataSyncManager::ReportEntry，本仓基类直接返回 E_OK。未检到两个 UpdateDownloadStat 的非测试业务调用。仅凭周期任务返回成功无法确认下载数据已采集或已写入。两类下载 Report 在写事件失败后仍尝试 unlink，存在丢失该批样本的路径。

### 使用 FAULT 类型承载的统计

| 场景 | 事件内的实际内容 | 覆盖与限制 |
|---|---|---|
| 三方网盘占位日报 | `CLOUD_FILE_SYNC_FAULT`，scenario=1100、type=TRIGGER_INTERN、error_code=0、function_name=ReportStat、bundle_name 为包名逗号拼接。message JSON 有 `kind=thirdDiskPlaceholderStat, version=1, bundleNames, hydrateSucc, hydrateFail, dehydrateSucc, dehydrateFail, convertToFileSucc, convertToFileFail, convertToPlaceholderSucc, convertToPlaceholderFail, syncRootCount, syncRootPaths, folderStats[{path,hydrateCount,dehydrateCount}]`。 | 包名是集合，操作数为全局累计，无法按包拆分。目录明细只设计为成功补水/脱水次数。同步根数和路径集由增减更新。三方服务停止时写文件，云同步 ONE_DAY 任务读文件，支持同步开关关闭时运行；写事件成功才删文件。如果服务持续运行或异常退出，本周期内存数据可能尚未落盘。 |
| DFS 空间、媒体错误 UID | 同步故障 scenario=800、type=TRIGGER_INTERN、error_code=0。message 前缀 `dfsSpace` 带 userId、8 类目录的文件块/目录块占用 MB、错误掩码、停止原因；`mediaWrongUid` 带 userId、总 MB、Photo/缩略图/editData 分项、异常目录数、异常桶、遗漏桶数、错误掩码、停止标志和原因。 | 图库 THREE_DAY 任务；灭屏、充电、电量 ≥20%、负载允许才扫描，超时上限 10 分钟。八类顺序是 public cloudfile、public cloudkit、public 同步库、cloud、cache account、cache cloud、cache non-account、cloud manager。分析占用量时同时读取停止标志和错误掩码，避免把部分扫描解读为占用下降。 |
| 周期 chown | `CLOUD_FILE_ACCESS_FAULT` 的 SETATTR / FILE，message 给出 completed 或 interrupted、修改文件数、总字节数；目录校验失败另报 READDIR / FILE。 | 成功完成也有访问故障事件，error_code 可以为 0。 |

## 四、定位能力缺口与重整顺序

1. **先校正故障口径。** 为“业务失败、生命周期触发、周期统计”建立明确分类。迁移前按 scenario/type、message.kind 或前缀及调用点分流；仅用 FAULT 类型、非零错误码或事件名称筛选，都会误算。优先用正常 SA 拉起、成功插库、成功 chown、占位日报四个样本验收。
2. **补齐占位操作分母与终态。** 当前只找到两处 PlaceholderOpStatRecorder 构造：ChangePlaceholderStateOnly 的 MARK/UNMARK，及 ConvertPlaceholderToFileInner。UNMARK 和显式转文件归入同一组；构造前的参数、包名或路径错误可能漏计，构造后未 SetResult 即按失败计。未找到 HYDRATE/DEHYDRATE 的业务计数调用；任务管理已有 prepare、fetchData、timeout 等故障点。建议分别计请求受理、终态成功、失败、取消、超时，用同一任务 ID 验证一次请求只记一个终态。
3. **让错误能归到责任层。** 为 FUSE → daemon → RDB / DriverKit，以及占位入口 → 调度 → provider 回调 → 数据落盘，补齐稳定的操作、阶段、责任层、原始错误域/码与返回给调用方的业务码。现有函数行号适合在同版本回源，跨版本聚类应使用稳定阶段码。尤其是 SESSION 的网络/服务端/本地分支可能同属 WARNING，错误详情依赖 message，且共享限频。
4. **为可见性本身留分母。** 限频前计数，记录上报窗口、抑制次数与写入结果；下载日报验证更新、落盘、调度、写入成功后清理的完整链路。对仅能看到基类或接口的入口，验收时关联一次设备调用、端侧事件和平台样本。占位统计若需按包或同步根定界，应按维度聚合，并以不含原始路径的标识替代目前的路径文本。

**辅助关联。** 分布式另有 FILEMANAGEMENT/DFS_SERVICE_BEHAVIOR（包、用户、函数、场景、阶段、结果、错误码/说明、耗时、文件数/大小、本端和对端标识），FILEMANAGEMENT/DISTRIBUTEDFILE_DAEMON（SoftBus 开会话、发文件，含两端会话名及失败码），DISTDATAMGR/DISTRIBUTED_DFS_BEHAVIOR（分布式阶段及可选并发 ID 等）。账户权限另有 SECURITY 类型 PERMISSION_EXCEPTION，字段 CALLER_UID、PERMISSION_NAME。这些信号可辅助排查，应与 FAULT/STATISTIC 保持各自的计数口径。

## 五、源码导航

以下链接指向本轮核对的源码提交。逐点附录保留故障宏和占位包装器调用的原始入参，方便按操作、枚举、错误码或消息搜索。


- [interfaces/inner_api/native/cloud_file_kit_inner/big_data_statistics/cloud_file_fault_event.h](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/interfaces/inner_api/native/cloud_file_kit_inner/big_data_statistics/cloud_file_fault_event.h)
- [frameworks/native/cloud_file_kit_inner/src/big_data_statistics/cloud_file_fault_event.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/frameworks/native/cloud_file_kit_inner/src/big_data_statistics/cloud_file_fault_event.cpp)
- [frameworks/native/cloud_file_kit_inner/src/big_data_statistics/cloud_report_cacher.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/frameworks/native/cloud_file_kit_inner/src/big_data_statistics/cloud_report_cacher.cpp)
- [interfaces/inner_api/native/cloudsync_kit_inner/cloud_sync_start_event.h](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/interfaces/inner_api/native/cloudsync_kit_inner/cloud_sync_start_event.h)
- [frameworks/native/cloud_file_kit_inner/src/big_data_statistics/placeholder_statistic.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/frameworks/native/cloud_file_kit_inner/src/big_data_statistics/placeholder_statistic.cpp)
- [services/clouddiskservice/ipc/src/cloud_disk_service.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/clouddiskservice/ipc/src/cloud_disk_service.cpp)
- [services/clouddiskservice/ipc/src/placeholder_task_manager.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/clouddiskservice/ipc/src/placeholder_task_manager.cpp)
- [services/cloudsyncservice/src/cycle_task/tasks/dfs_space_report_task.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/tasks/dfs_space_report_task.cpp)
- [services/cloudsyncservice/src/cycle_task/tasks/periodic_chown_task.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/tasks/periodic_chown_task.cpp)
- [services/cloudsyncservice/src/cycle_task/tasks/optimize_storage_task.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/tasks/optimize_storage_task.cpp)
- [frameworks/native/cloud_file_kit_inner/src/big_data_statistics/gallery_download_file_stat.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/frameworks/native/cloud_file_kit_inner/src/big_data_statistics/gallery_download_file_stat.cpp)
- [frameworks/native/cloud_file_kit_inner/src/big_data_statistics/cloud_disk_download_file_stat.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/frameworks/native/cloud_file_kit_inner/src/big_data_statistics/cloud_disk_download_file_stat.cpp)
- [frameworks/native/cloud_file_kit_inner/src/data_sync/task_state_manager.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/frameworks/native/cloud_file_kit_inner/src/data_sync/task_state_manager.cpp)
- [frameworks/native/cloud_file_kit_inner/src/data_sync_manager.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/frameworks/native/cloud_file_kit_inner/src/data_sync_manager.cpp)
- [services/cloudfiledaemon/src/fuse_manager/cloud_daemon_statistic.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/fuse_manager/cloud_daemon_statistic.cpp)
- [services/cloudfiledaemon/src/fuse_manager/fuse_manager.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/fuse_manager/fuse_manager.cpp)
- [services/cloudsyncservice/src/cycle_task/cycle_task_runner.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/cycle_task_runner.cpp)
- [services/cloudsyncservice/src/cycle_task/tasks/report_statistics_task.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/tasks/report_statistics_task.cpp)
- [services/cloudsyncservice/src/cycle_task/tasks/placeholder_statistics_report_task.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/tasks/placeholder_statistics_report_task.cpp)
- [services/cloudsyncservice/src/cycle_task/tasks/decompress_gains_report_task.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/tasks/decompress_gains_report_task.cpp)
- [services/cloudfiledaemon/src/cloud_disk/io_message_listener.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/cloud_disk/io_message_listener.cpp)
- [utils/decompress/src/decompress_gains_reporter.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/utils/decompress/src/decompress_gains_reporter.cpp)
- [dfs_utils/src/dfs_radar.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/dfs_utils/src/dfs_radar.cpp)
- [services/distributedfiledaemon/src/dfx/radar_report.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/distributedfiledaemon/src/dfx/radar_report.cpp)
- [utils/system/include/dfs_daemon_event_dfx.h](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/utils/system/include/dfs_daemon_event_dfx.h)
- [utils/system/src/utils_directory.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/utils/system/src/utils_directory.cpp)

## 附录　故障业务调用点明细（251 处）

以下逐条列出非测试 C++ 实现中的故障宏与占位文件上报包装器调用。按代码位置计数，每处保留实际传入表达式。服务启动、统计与直接写事件入口见正文。

### [frameworks/native/cloud_file_kit_inner/src/data_sync/data_syncer_rdb_store.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/frameworks/native/cloud_file_kit_inner/src/data_sync/data_syncer_rdb_store.cpp) · 1 处

- L143　`CLOUD_SYNC_FAULT_REPORT({bundleName, CloudFile::FaultScenarioCode::CLOUD_FULL_SYNC, CloudFile::FaultType::TRIGGER_RDB, E_RDB, uniqueId + "insert into DataSyncerRdb"});`

### [frameworks/native/cloud_file_kit_inner/src/data_sync/sync_state_manager.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/frameworks/native/cloud_file_kit_inner/src/data_sync/sync_state_manager.cpp) · 1 处

- L93　`CLOUD_SYNC_FAULT_REPORT({"", CloudFile::FaultScenarioCode::CLOUD_SWITCH_CLOSE, CloudFile::FaultType::TIMEOUT, E_TIMEOUT, "media clean time is: " + closeSwitchTime + " over 12h"});`

### [services/clouddisk_database/src/clouddisk_rdbstore.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/clouddisk_database/src/clouddisk_rdbstore.cpp) · 68 处

- L300　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::LOOKUP, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "look up parameters is invalid"});`
- L316　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::LOOKUP, CloudFile::FaultType::QUERY_DATABASE, ret, msg});`
- L327　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "getAttr parameter is invalid"});`
- L338　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETATTR, CloudFile::FaultType::QUERY_DATABASE, ret, msg});`
- L355　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L366　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L380　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::DENTRY_FILE, ret, msg});`
- L404　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L415　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L429　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::DENTRY_FILE, ret, msg});`
- L441　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "cloudId is empty"});`
- L447　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "cloudId is rootId"});`
- L458　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L468　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L489　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::READDIR, CloudFile::FaultType::QUERY_DATABASE, ret, msg});`
- L574　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::CREATE, CloudFile::FaultType::FILE, E_PATH, msg});`
- L701　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::MKDIR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "make directory parameter is invalid"});`
- L731　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::MKDIR, CloudFile::FaultType::DATABASE, ret, msg});`
- L739　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::MKDIR, CloudFile::FaultType::INSERT_DATABASE, ret, msg});`
- L752　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::MKDIR, CloudFile::FaultType::DENTRY_FILE, ret, msg});`
- L895　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "setxattr unknown value"});`
- L907　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::DATABASE, ret, msg});`
- L916　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L928　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::DENTRY_FILE, ret, msg});`
- L989　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::OPEN, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L1013　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "setxattr unknown value"});`
- L1049　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L1066　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, E_RDB, "get nullptr result set"});`
- L1073　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, ret, "getRowId result set go to next row failed"});`
- L1341　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::DENTRY_FILE, E_PATH, "localFilePath " + GetAnonyString(localFilePath) + "stat failed"});`
- L1404　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::DATABASE, ret, msg});`
- L1411　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, ret, msg});`
- L1433　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L1452　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::DATABASE, ret, "rdbstore begin transaction failed"});`
- L1457　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, ret, "get rowId and position fail"});`
- L1472　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, "set xAttr recycle fail"});`
- L1479　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, "recycle set dentryfile failed"});`
- L1554　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L1588　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "getxattr parameter is invalid"});`
- L1598　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::DENTRY_FILE, ret, msg});`
- L1610　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "getxattr parameter is invalid"});`
- L1619　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, E_RDB, "get nullptr getxattr result"});`
- L1627　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, ret, msg});`
- L1642　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "getxattr parameter is invalid"});`
- L1652　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, E_RDB, "get nullptr getxattr result"});`
- L1660　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, ret, msg});`
- L1695　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "getxattr parameter is invalid"});`
- L1704　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, E_RDB, "get nullptr getxattr result"});`
- L1712　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, ret, msg});`
- L1726　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "get ext attr value parameter is invalid"});`
- L1737　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, E_RDB, "get ext attr value res is empty"});`
- L1745　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::FILE, E_RDB, "get ext jsonObj parse failed"});`
- L1753　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::FILE, E_RDB, "get ext not a string"});`
- L1768　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, "get ext attr parameter is invalid"});`
- L1777　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, E_RDB, "get nullptr get ext attr result"});`
- L1785　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, ret, msg});`
- L1883　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::DATABASE, ret, msg});`
- L1899　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L2124　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::UNLINK, CloudFile::FaultType::INNER_ERROR, E_INVAL_ARG, msg});`
- L2999　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, E_RDB, "Query failed, no such file in rdb"});`
- L3006　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName, CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, E_RDB, "Result set to file info go to next row failed"});`
- L3032　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::DATABASE, ret, msg});`
- L3039　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, ret, msg});`
- L3054　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, msg});`
- L3075　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::DATABASE, ret, "rdbstore begin transaction failed"});`
- L3080　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, ret, "get rowId and position fail"});`
- L3092　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, "set xAttr recycle fail"});`
- L3099　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{bundleName_, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, "recycle set dentryfile failed"});`

### [services/clouddiskservice/ipc/src/cloud_disk_service.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/clouddiskservice/ipc/src/cloud_disk_service.cpp) · 20 处

- L2059　`ReportPlaceholderFault(__FUNCTION__, __LINE__, bundleName, CloudFile::FaultOperation::CONVERT_PLACEHOLDER_TO_FILE, ret, "CheckSyncFolderBundleName failed: sync folder ownership check failed");`
- L2067　`ReportPlaceholderFault(__FUNCTION__, __LINE__, bundleName, CloudFile::FaultOperation::CONVERT_PLACEHOLDER_TO_FILE, ret, "Resolve hmdfs path failed");`
- L2076　`ReportPlaceholderFault(__FUNCTION__, __LINE__, bundleName, CloudFile::FaultOperation::CONVERT_PLACEHOLDER_TO_FILE, ret, "Resolve sync root context failed");`
- L2083　`ReportPlaceholderFault(__FUNCTION__, __LINE__, bundleName, CloudFile::FaultOperation::CONVERT_PLACEHOLDER_TO_FILE, E_HYDRATE_IN_PROGRESS, "Cannot convert placeholder while hydration is in progress");`
- L2089　`ReportPlaceholderFault(__FUNCTION__, __LINE__, bundleName, CloudFile::FaultOperation::CONVERT_PLACEHOLDER_TO_FILE, ret, "Convert placeholder to file failed");`
- L2144　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::MARK_PLACEHOLDER, ret, "Resolve placeholder state path failed");`
- L2150　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::MARK_PLACEHOLDER, ret, "Change placeholder state failed");`
- L2170　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::UNMARK_PLACEHOLDER, ret, "Resolve placeholder state path failed");`
- L2176　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::UNMARK_PLACEHOLDER, ret, "Change placeholder state failed");`
- L2233　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::START_HYDRATION, ret, "Resolve placeholder state path failed");`
- L2239　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::START_HYDRATION, ret, "Create hydration task failed");`
- L2259　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::CANCEL_HYDRATION, ret, "Resolve hydration task context failed");`
- L2265　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::CANCEL_HYDRATION, ret, "Cancel hydration task failed");`
- L2314　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::DEHYDRATE_FILE, ret, "Resolve placeholder state path failed");`
- L2320　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::DEHYDRATE_FILE, ret, "Dehydrate placeholder file failed");`
- L2493　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, operation, ret, "Hydration path resolution failed");`
- L2498　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, operation, E_CALLBACK_NOT_REGISTERED, "Hydration provider callback is not registered, syncFolderIndex:" + std::to_string(context.syncFolderIndex));`
- L2511　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, operation, ret, "System accessor hydration request failed");`
- L2567　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::DEHYDRATE_FILE, ret, "Dehydration path resolution failed");`
- L2574　`ReportPlaceholderFault(__FUNCTION__, __LINE__, context.bundleName, CloudFile::FaultOperation::DEHYDRATE_FILE, ret, "Dehydrate placeholder file failed");`

### [services/clouddiskservice/ipc/src/placeholder_task_manager.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/clouddiskservice/ipc/src/placeholder_task_manager.cpp) · 4 处

- L976　`CLOUD_FILE_FAULT_REPORT({task->bundleName, CloudFile::FaultOperation::START_HYDRATION, CloudFile::FaultType::FILE, ret, "thirdDiskPlaceholderFault|stage=prepare"});`
- L988　`CLOUD_FILE_FAULT_REPORT({task->bundleName, CloudFile::FaultOperation::START_HYDRATION, CloudFile::FaultType::FILE, ret, "Dispatch fetch data failed"});`
- L1175　`CLOUD_FILE_FAULT_REPORT({task->bundleName, CloudFile::FaultOperation::START_HYDRATION, CloudFile::FaultType::FILE, ret, "thirdDiskPlaceholderFault|stage=fetchData"});`
- L1322　`CLOUD_FILE_FAULT_REPORT({task->bundleName, CloudFile::FaultOperation::START_HYDRATION, CloudFile::FaultType::TIMEOUT, ETIMEDOUT, "thirdDiskPlaceholderFault|stage=timeout"});`

### [services/cloudfiledaemon/src/cloud_disk/file_operations_base.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/cloud_disk/file_operations_base.cpp) · 2 处

- L58　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::FORGET, CloudFile::FaultType::WARNING, EINVAL, "Forget an invalid inode"});`
- L75　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::FORGETMULTI, CloudFile::FaultType::WARNING, EINVAL, "ForgetMulti got an invalid inode"});`

### [services/cloudfiledaemon/src/cloud_disk/file_operations_cloud.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/cloud_disk/file_operations_cloud.cpp) · 84 处

- L250　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::LOOKUP, CloudFile::FaultType::FILE, ret, "file " + GetAnonyString(name) + " not found in recyclebin"});`
- L275　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::LOOKUP, CloudFile::FaultType::WARNING, EINVAL, "cloud file operations should not get a fuse root inode"});`
- L283　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::LOOKUP, CloudFile::FaultType::INODE_FILE, EINVAL, "fail to find parent inode"});`
- L345　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L363　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::WARNING, ENOTCONN, "network error"});`
- L368　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::WARNING, EIO, "server error"});`
- L373　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::WARNING, EINVAL, "local error"});`
- L378　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::WARNING, EIO, "unknown error"});`
- L389　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::OPEN, CloudFile::FaultType::DRIVERKIT, EINVAL, "get cloud file helper instance failed"});`
- L404　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READ, CloudFile::FaultType::QUERY_DATABASE, EINVAL, "get cloud file kit database fail"});`
- L555　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::OPEN, CloudFile::FaultType::FILE, cloudOpenRet, "cloud open failed"});`
- L637　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::OPEN, CloudFile::FaultType::DRIVERKIT, EPERM, "readSession is null"});`
- L731　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::OPEN, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L741　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::OPEN, CloudFile::FaultType::FILE, errno, "open file failed path:" + GetAnonyString(path) + " errno: " + std::to_string(errno)});`
- L772　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKNOD, CloudFile::FaultType::FILE, errno, "mkdir bucketpath failed :" + GetAnonyString(bucketPath) + " err: " + std::to_string(errno)});`
- L781　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKNOD, CloudFile::FaultType::FILE, errno, "create file failed :" + GetAnonyString(path) + " err: " + std::to_string(errno)});`
- L795　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKNOD, CloudFile::FaultType::WARNING, errno, "remove file " + GetAnonyString(path) + " failed, "+ "error: " + std::to_string(errno)});`
- L821　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::OPEN, CloudFile::FaultType::DRIVERKIT, EINVAL, "get cloud file helper instance failed"});`
- L838　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKNOD, CloudFile::FaultType::INODE_FILE, EINVAL, "grandparentInode not found"});`
- L847　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{grandparentInode->bundleName, CloudFile::FaultOperation::MKNOD, CloudFile::FaultType::DENTRY_FILE, ret, "file " + GetAnonyString(parentInode->fileName) + " not found"});`
- L869　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKNOD, CloudFile::FaultType::FILE, err, "Failed to generate cloud id"});`
- L883　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKNOD, CloudFile::FaultType::FILE, err, "Failed to get parent no upload"});`
- L1060　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READDIR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L1070　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inode->bundleName, CloudFile::FaultOperation::READDIR, CloudFile::FaultType::DENTRY_FILE, err, "load children failed, err = " + std::to_string(err)});`
- L1096　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READDIR, CloudFile::FaultType::QUERY_DATABASE, err, "failed to get child infos, err = " + std::to_string(err)});`
- L1160　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L1172　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::DATABASE, ret, "fail to get parentCloudId"});`
- L1182　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::DENTRY_FILE, ret, "create recycle dentry failed"});`
- L1191　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, ret, "set cloud recycle xattr fail, ret = " + std::to_string(ret)});`
- L1210　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L1220　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, err, "set cloud is favorite xattr fail, err = " + std::to_string(err)});`
- L1240　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{"", CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::DENTRY_FILE, EINVAL, errMsg});`
- L1250　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::DENTRY_FILE, EINVAL, errMsg});`
- L1263　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L1273　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::MODIFY_DATABASE, err, "set cloud ext attr fail, err = " + std::to_string(err)});`
- L1320　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, res, "local file get isFavorite fail"});`
- L1332　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inoPtr is null"});`
- L1341　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, res, "local file get file_status fail"});`
- L1356　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L1363　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::QUERY_DATABASE, res, "local file get location fail"});`
- L1415　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "get ext attr inoPtr is null"});`
- L1426　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::FILE, res, "get ext attr is null"});`
- L1437　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "get source path inoPtr is null"});`
- L1485　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L1516　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKDIR, CloudFile::FaultType::INNER_ERROR, EINVAL, "parent inode not found"});`
- L1535　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::MKDIR, CloudFile::FaultType::FILE, err, "Failed to generate cloud id"});`
- L1544　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKDIR, CloudFile::FaultType::DATABASE, err, "Failed to mkdir to DB err:" + std::to_string(err)});`
- L1571　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::UNLINK, CloudFile::FaultType::DATABASE, EINVAL, "Failed to unlink DB cloudId: " + cloudId});`
- L1592　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::UNLINK, CloudFile::FaultType::WARNING, errno, errMsg});`
- L1595　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::UNLINK, CloudFile::FaultType::FILE, errno, "Failed to unlink cloudId:" + metaBase.cloudId + ", errno: " + std::to_string(errno)});`
- L1610　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::UNLINK, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L1620　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::UNLINK, CloudFile::FaultType::DENTRY_FILE, ret, "lookup denty failed, name: " + GetAnonyString(name)});`
- L1628　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::UNLINK, CloudFile::FaultType::DENTRY_FILE, ret, "remove dentry failed, ret = " + std::to_string(ret)});`
- L1652　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::RMDIR, CloudFile::FaultType::DENTRY_FILE, err, "load children failed, err = " + std::to_string(err)});`
- L1659　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::RMDIR, CloudFile::FaultType::DENTRY_FILE, ENOTEMPTY, "Directory not empty"});`
- L1674　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RMDIR, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L1683　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::RMDIR, CloudFile::FaultType::DENTRY_FILE, err, "lookup dir failed, err = " + std::to_string(err)});`
- L1701　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::RMDIR, CloudFile::FaultType::WARNING, errno, "fail to delete dentry: " + std::to_string(errno)});`
- L1731　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RENAME, CloudFile::FaultType::INODE_FILE, EINVAL, "rename old or new parent not found"});`
- L1748　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::RENAME, CloudFile::FaultType::DATABASE, err, "Failed to Rename DB name: " + GetAnonyString(name) + "err:" + std::to_string(err)});`
- L1955　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READ, CloudFile::FaultType::WARNING, EINVAL, "Read size is larger than the kernel pre-read window"});`
- L1963　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::OPEN, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L1970　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READ, CloudFile::FaultType::FILE, EINVAL, "file not found"});`
- L1992　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READ, CloudFile::FaultType::FILE, ENOMEM, "buffer is null"});`
- L2008　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETATTR, CloudFile::FaultType::QUERY_DATABASE, err, "update file fail"});`
- L2025　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RELEASE, CloudFile::FaultType::QUERY_DATABASE, res, "get file status fail, err: " + std::to_string(res)});`
- L2030　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RELEASE, CloudFile::FaultType::MODIFY_DATABASE, res, "write file fail"});`
- L2042　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::WRITE, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L2050　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::WRITE, CloudFile::FaultType::FILE, errno, "filePath " + GetAnonyString(filePath) + " is invalid"});`
- L2064　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::WRITE, CloudFile::FaultType::INODE_FILE, EINVAL, "fail to find parent inode"});`
- L2072　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::WRITE, CloudFile::FaultType::DENTRY_FILE, ret, "update new dentry failed, ret = " + std::to_string(ret)});`
- L2090　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::WRITE, CloudFile::FaultType::DRIVERKIT, EINVAL, "file not found"});`
- L2124　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::RELEASE, CloudFile::FaultType::DENTRY_FILE, ret, "local file get location from dentryfile fail, ret = " + std::to_string(ret)});`
- L2133　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::RELEASE, CloudFile::FaultType::DRIVERKIT_DATABASE, ret, "get file status fail, err: " + std::to_string(ret)});`
- L2139　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RELEASE, CloudFile::FaultType::DRIVERKIT_DATABASE, ret, "write file fail"});`
- L2193　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RELEASE, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L2200　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RELEASE, CloudFile::FaultType::INODE_FILE, EINVAL, "fail to find parent inode"});`
- L2207　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{parentInode->bundleName, CloudFile::FaultOperation::RELEASE, CloudFile::FaultType::DRIVERKIT, EINVAL, "file not found"});`
- L2230　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::FILE, errno, "truncate failed, err: " + std::to_string(errno)});`
- L2236　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::DATABASE, res, "update rdb size failed, res: " + std::to_string(res)});`
- L2252　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::DRIVERKIT, EINVAL, "file not found"});`
- L2270　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::DATABASE, res, "update rdb size failed, res: " + std::to_string(res)});`
- L2282　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::DATABASE, res, "update rdb mtime failed, res: " + std::to_string(res)});`
- L2297　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "get an invalid inode!"});`

### [services/cloudfiledaemon/src/cloud_disk/file_operations_helper.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/cloud_disk/file_operations_helper.cpp) · 5 处

- L170　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{child->bundleName, CloudFile::FaultOperation::READDIR, CloudFile::FaultType::INODE_FILE, errno, "GenerateCloudDiskInode " + GetAnonyString(path) + " error" + "err: " + std::to_string(errno)});`
- L178　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{child->bundleName, CloudFile::FaultOperation::READDIR, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L225　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::FORGET, CloudFile::FaultType::CACHE_CLEAR, EINVAL, std::to_string(key) + " refCount != 0 : " + std::to_string(inoPtr->refCount)});`
- L245　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::OPEN, CloudFile::FaultType::CACHE_CLEAR, EINVAL, std::to_string(key) + " refCount != 0 : " + std::to_string(filePtr->refCount)});`
- L268　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{inoPtr->bundleName, CloudFile::FaultOperation::FORGET, CloudFile::FaultType::CACHE_CLEAR, EINVAL, key + " refCount != 0 : " + std::to_string(inoPtr->refCount)});`

### [services/cloudfiledaemon/src/cloud_disk/file_operations_local.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/cloud_disk/file_operations_local.cpp) · 5 处

- L59　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{child->bundleName, CloudFile::FaultOperation::LOOKUP, CloudFile::FaultType::INODE_FILE, errno, "lookup " + GetAnonyString(path) + " error, err: " + std::to_string(errno)});`
- L125　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETATTR, CloudFile::FaultType::FILE, errno, "lookup " + GetAnonyString(path) + " error, err: " + std::to_string(errno)});`
- L142　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L168　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READDIR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L177　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READDIR, CloudFile::FaultType::FILE, errno, "opendir error " + std::to_string(errno) + ", path: " + GetAnonyString(path)});`

### [services/cloudfiledaemon/src/cloud_disk/fuse_operations.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/cloud_disk/fuse_operations.cpp) · 18 处

- L43　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::LOOKUP, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L76　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L93　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::OPEN, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L110　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::FORGET, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L126　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::FORGETMULTI, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L144　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKNOD, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L162　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::CREATE, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L181　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READDIR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L199　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L217　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::GETEXTATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L234　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::MKDIR, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L251　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RMDIR, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L268　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::UNLINK, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L286　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RENAME, CloudFile::FaultType::INODE_FILE, EINVAL, "parent inode not found"});`
- L304　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::READ, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L322　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::WRITE, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L339　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::RELEASE, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`
- L356　`CLOUD_FILE_FAULT_REPORT(CloudFile::CloudFileFaultInfo{"", CloudFile::FaultOperation::SETATTR, CloudFile::FaultType::INODE_FILE, EINVAL, "inode not found"});`

### [services/cloudfiledaemon/src/fuse_manager/fuse_manager.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/fuse_manager/fuse_manager.cpp) · 31 处

- L375　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::WARNING, ret, msg});`
- L412　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, xcollieInput->faultOperation_, faultType, EWOULDBLOCK, msg});`
- L516　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::LOOKUP, FaultType::INODE_FILE, ENOMEM, "hash collision: childName:" + GetAnonyString(childName) + ",path:" + GetAnonyString(path)});`
- L580　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::LOOKUP, FaultType::FILE, ENOENT, "parent name is empty"});`
- L654　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::GETATTR, FaultType::INODE_FILE, ENOMEM, "failed to get cloud inode"});`
- L759　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::OPEN, FaultType::INODE_FILE, ret, "inner error"});`
- L997　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::OPEN, FaultType::OPEN_CLOUD_FILE_TIMEOUT, ENETUNREACH, msg});`
- L1155　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::OPEN, FaultType::DRIVERKIT, EPERM, "readSession is null or fix size fail"});`
- L1171　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::OPEN, FaultType::INODE_FILE, ENOMEM, "failed to get cloud inode"});`
- L1221　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::RELEASE, FaultType::INODE_FILE, ENOMEM, "failed to get cloud inode"});`
- L1305　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::IOCTL, FaultType::INODE_FILE, ENOMEM, "failed to get cloud inode"});`
- L1314　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::IOCTL, FaultType::WARNING, EINVAL, "invalid argument in ioctl"});`
- L1346　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::INODE_FILE, ENOMEM, "failed to get cloud inode"});`
- L1384　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::INODE_FILE, ENOMEM, "failed to get cloud inode"});`
- L1402　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::IOCTL, FaultType::INODE_FILE, ENOMEM, "Failed to get cloud inode"});`
- L1410　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::IOCTL, FaultType::WARNING, EINVAL, "Invalid argument in ioctl"});`
- L1417　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::IOCTL, FaultType::WARNING, EINVAL, "Cant't find fh in CloudFdCache"});`
- L1455　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::IOCTL, FaultType::INODE_FILE, ENOMEM, "failed to get cloud inode"});`
- L1529　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::CLOUD_READ_FILE_TIMEOUT, ENETUNREACH, "network timeout"});`
- L1722　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::FILE, errno, msg});`
- L1755　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::WARNING, ENOMEM, msg});`
- L1771　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::FILE, copyRet, msg});`
- L1876　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::FILE, ENOMEM, "buffer is null"});`
- L1968　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::FILE, ENOMEM, "buffer is null"});`
- L2002　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::WARNING, EINVAL, "input size exceeds MAX_READ_SIZE"});`
- L2019　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::INODE_FILE, ENOMEM, "failed to get cloud inode"});`
- L2035　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::FILE, EPERM, "readSession is nullptr"});`
- L2042　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::FILE, ENOMEM, "buffer is null"});`
- L2084　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::INODE_FILE, ENOMEM, "failed to get cloud inode"});`
- L2098　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::FILE, EPERM, "readSession is nullptr"});`
- L2105　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{PHOTOS_BUNDLE_NAME, FaultOperation::READ, FaultType::FILE, ENOMEM, "buffer is null"});`

### [services/cloudfiledaemon/src/ipc/cloud_daemon.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudfiledaemon/src/ipc/cloud_daemon.cpp) · 6 处

- L195　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::FILE, ret, "start fuse, ret = " + std::to_string(ret)});`
- L216　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::FILE, errno, "create accout_cache path error " + std::to_string(errno)});`
- L221　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::FILE, errno, "chmod cachepath error " + std::to_string(errno)});`
- L225　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::FILE, errno, "chown cachepath error " + std::to_string(errno)});`
- L232　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::FILE, errno, "create dentrypath " + std::to_string(errno)});`
- L237　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{"", CloudFile::FaultOperation::SESSION, CloudFile::FaultType::FILE, errno, "chown cachepath error " + std::to_string(errno)});`

### [services/cloudsyncservice/src/cycle_task/tasks/dfs_space_report_task.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/tasks/dfs_space_report_task.cpp) · 2 处

- L484　`CLOUD_SYNC_FAULT_REPORT({bundleName, CloudFile::FaultScenarioCode::CLOUD_OPTIMMIZE_STORAGE, CloudFile::FaultType::TRIGGER_INTERN, E_OK, detail});`
- L493　`CLOUD_SYNC_FAULT_REPORT({bundleName, CloudFile::FaultScenarioCode::CLOUD_OPTIMMIZE_STORAGE, CloudFile::FaultType::TRIGGER_INTERN, E_OK, detail});`

### [services/cloudsyncservice/src/cycle_task/tasks/optimize_storage_task.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/tasks/optimize_storage_task.cpp) · 2 处

- L77　`CLOUD_SYNC_FAULT_REPORT({"", CloudFile::FaultScenarioCode::CLOUD_OPTIMMIZE_STORAGE, CloudFile::FaultType::DRIVERKIT, E_DATA, "validDays is " + param[VALID_DAYS_KEY]});`
- L84　`CLOUD_SYNC_FAULT_REPORT({"", CloudFile::FaultScenarioCode::CLOUD_OPTIMMIZE_STORAGE, CloudFile::FaultType::DRIVERKIT, E_DATA, "dataAgingPolicy is " + param[DATA_AGING_POLICY_KEY]});`

### [services/cloudsyncservice/src/cycle_task/tasks/periodic_chown_task.cpp](https://gitcode.com/reminder2352/filemanagement_dfs_service/blob/eaa0d91b91163c5ba235829224c445c560a5b271/services/cloudsyncservice/src/cycle_task/tasks/periodic_chown_task.cpp) · 2 处

- L252　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{GALLERY_BUNDLE_NAME, FaultOperation::READDIR, FaultType::FILE, E_PATH, errmsg});`
- L449　`CLOUD_FILE_FAULT_REPORT(CloudFileFaultInfo{GALLERY_BUNDLE_NAME, FaultOperation::SETATTR, FaultType::FILE, result, message});`
