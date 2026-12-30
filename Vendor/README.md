# 上游核对与依赖

默认 App 无外部运行库。Xcode 的 Swift、SwiftUI、SwiftData、Foundation、UIKit、QuickLook、UserNotifications 和 UniformTypeIdentifiers 由 Apple SDK 提供。App 使用 SDK 自动链接。构建环境使用 macos-26 镜像里的稳定 Xcode，具体小版本随镜像变化，日志记录实际选择。

| 项目 | 版本与许可 | 用途 |
| --- | --- | --- |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen/releases/tag/2.49.1) | 2.49.1，MIT | 生成工程。安装脚本验证 ZIP 的 SHA-256 |
| [Motrix](https://github.com/agalwood/Motrix/tree/v2.7.3) | 2.7.3，主项目 MIT | 仅调研。未复制其资源、代码和二进制 |
| [Motrix 的 aria2 分支](https://github.com/motrixapp/aria2/releases/tag/v1.37.0-motrix.30) | 1.37.0-motrix.30，GPL 系列，见该版本 COPYING 和各文件头 | 仅调研 |
| [libaria2](https://github.com/aria2/aria2/releases/tag/release-1.37.0) | 1.37.0，GPL-2.0-or-later，部分文件含 OpenSSL 例外 | 可选源码构建。脚本核对 tar.xz 的 SHA-256 |
| [actions/checkout](https://github.com/actions/checkout) 与 [actions/upload-artifact](https://github.com/actions/upload-artifact) | v7.0.1 和 v4，MIT | GitHub Actions，未锁定提交 |

## Motrix 与 iOS

当前版本的 [engine.lock.json](https://github.com/agalwood/Motrix/blob/v2.7.3/scripts/engine.lock.json) 指向 motrixapp/aria2。[进程管理器](https://github.com/agalwood/Motrix/blob/v2.7.3/src/core/engine/aria2/aria2-process-manager.ts) 启动桌面 aria2c。[RPC 客户端](https://github.com/agalwood/Motrix/blob/v2.7.3/src/core/engine/aria2/aria2-rpc-client.ts) 按 GID 管理任务，通过 tellActive、tellWaiting 和 tellStopped 获取队列与历史。[适配器](https://github.com/agalwood/Motrix/blob/v2.7.3/src/core/engine/aria2/aria2-adapter.ts) 探测分支的 SQLite 持久化能力。旧 master 分支的 1.8.19 和 agalwood/aria2 的历史实验分支不能代表当前版本。

Nagi 的可选桥接按上游 [aria2.h](https://github.com/aria2/aria2/blob/release-1.37.0/src/includes/aria2/aria2.h)、[构建选项](https://github.com/aria2/aria2/blob/release-1.37.0/configure.ac) 和 [库目标](https://github.com/aria2/aria2/blob/release-1.37.0/src/Makefile.am) 编写。采用进程内串行 session，关闭 RPC、用户配置和信号接管，关闭时请求 shutdown 并推进 RUN_ONCE 到退出，再调用 sessionFinal。对校验后的临时源码移除用户命令与 daemon 路径。构建后检查未解析的进程创建符号。

## 可选交叉编译

在 Apple Silicon Mac 的工程根目录运行 `bash Scripts/build-aria2.sh`，或手动启动 Check optional libaria2。脚本用 SDK 的 AppleTLS / Security、CommonCrypto、libxml2 和 zlib，禁用 c-ares、libssh2、SQLite、Metalink 和 WebSocket，使用系统 DNS 解析。目标为 arm64-apple-ios26.0 和 arm64-apple-ios26.0-simulator。脚本分别编译静态库、桥接文件，尝试链接包含 Swift 适配器的验证用动态库。两端都成功后才封装 Vendor/Aria2.xcframework。验证用动态库不会嵌入应用。

尚未经过 Xcode 编译验证。AppleTLS 使用旧版 Secure Transport，需排查 iOS SDK 可用性和证书验证，检查 Autoconf 对主机的探测、链接符号、系统 DNS 阻塞、IPv6、BT 入站连接及挂起行为。只有基础应用的 URLSession 传输可交给系统后台调度。

实验接口以独立目录和稳定令牌处理 aria2 控制文件，支持传入连接数、限速、Tracker 列表、种子文件索引与 DHT 开关。来源可传 HTTP(S)、FTP、magnet 和已复制进沙盒的 torrent 文件。未实现导入页面、文件清单、跨启动任务索引、完整的暂停竞态处理与目录结果入库。不得传入 URLSession resumeData。生产接入前须补上会话关闭、恢复、资源限额与真机互操作测试。分发静态链接版本前需核对 GPL 许可、对应源码与分发义务。
