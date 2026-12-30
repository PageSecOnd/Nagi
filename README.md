# Nagi 0.5.0

iOS / iPadOS 26+。Swift 6、SwiftUI、SwiftData、Objective-C++ 和进程内 Motrix libaria2 1.37.0-motrix.30。保留 0.2.0 的 URLSession 后台下载、aria2 分段 HTTP(S)、历史和文件操作。升级前请备份重要文件，使用相同重签账户与最终 Bundle ID 覆盖安装。

## BT 与网络

- 添加 magnet、HTTP(S) 的 .torrent 链接，或使用文件导入按钮。支持 v1，拒绝纯 v2 与混合种子。磁链只请求元数据，选定文件后才开始内容传输。单个元数据文件上限 16 MiB，最多 20000 个文件。分片可能跨越文件边界。
- BT 使用 Application Support/Torrents 下的独立目录保存种子、控制文件和内容。已完成后可预览、分享和导出。移除已完成任务时将目录保留到 Documents/Downloads，可在系统文件 App 中访问。下载时可能上传，默认不继续做种。用户选择的限时、限分享率或持续做种依赖实际执行时间。
- 私有种子不追加 Tracker，按内核 private 标记限制发现。磁链解析前无法获知 private 标记，私有资源应直接导入原始种子。DHT 设置下个会话生效，LPD 关闭。网络策略基于系统路径变化，切换和暂停存在延迟。
- 详情基于当前会话内核快照，未开启 RPC 服务。客户端是按 Peer ID 推断，国家是离线估算。分片可用性在大规模传输时采样并限制快照体积。未提供的数据保留未知。速度历史仅在内存中保存。
- 在设置中更新或导入 [DB-IP Lite](https://db-ip.com/db/lite.php) 国家、ASN、城市 CSV 或 CSV.GZ。IP Geolocation by [DB-IP](https://db-ip.com)，数据采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)，导入时转换为本地 SQLite 区间索引。安装包不含数据库，不向归属地服务上传 Peer IP。

## 构建和后台

在安装 Xcode 26+、Homebrew 和 Python 3 的 Apple Silicon Mac 上执行 `bash Scripts/build-ipa.sh`。默认生成 build/Nagi-0.5.0-unsigned.ipa 及 SHA256 文件。Full 嵌入 com.nonishiki.nagi.live。使用 `NAGI_ENABLE_LIVE_ACTIVITY=0 bash Scripts/build-ipa.sh` 或工作流手动 lite 参数可从工程层排除扩展。CI 只生成 iphoneos arm64，协议测试为 macOS 原生命令行程序。依赖及对应源码见 [Vendor](Vendor/README.md)。

系统可拒绝或终止后台处理。仅为用户主动发起的有限 aria2 下载申请，授权失效后保存检查点，做种不申请延时。自定义 Live Activity 不使用推送，挂起时无法持续更新。重签可能改变后台标识符、移除扩展或影响活动可用性，需在设备上测试。未使用 App Groups、APNs 或 GPU 权限。未合并到稳定分支。
