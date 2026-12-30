# Nagi 0.1.0

iPhone / iPad 原生下载管理器。Swift 6、SwiftUI、SwiftData，最低系统 iOS / iPadOS 26.0，Bundle ID 为 `com.nonishiki.nagi`。默认简体中文，提供英文。

**已在 [GitHub Actions](https://github.com/PageSecOnd/Nagi/actions/runs/52722271148) 使用 Xcode 26.6 完成模拟器测试和 arm64 真机 Release 构建，6 项 XCTest 通过，未签名 IPA 已通过结构检查。** 尚未在真机上重签安装。仓库使用 project.yml 生成共享 Nagi Scheme。默认构建排除 Nagi/Bridge，不需要下载 aria2，也不需要开发者证书或特殊 Entitlements。

## 构建与安装

在 Apple Silicon Mac 上安装完整的 Xcode 26 或更新版本，选择包含 iOS 26+ SDK 和 iPhone 模拟器运行时的 Xcode。需要 Python 3.9+、curl 和系统命令行工具。从仓库根目录运行以下命令。

```bash
bash Scripts/test.sh
bash Scripts/build-ipa.sh
cd build && shasum -a 256 -c Nagi-unsigned.ipa.sha256
```

脚本自动安装校验过的 XcodeGen 2.49.1 到 build/tools，生成 Nagi.xcodeproj。可用 Xcode 打开该工程。单独运行 TransportTests 时需先在 Mac 运行 `python3 Scripts/http_fixture.py`，供模拟器访问 127.0.0.1:18086。UI 冒烟测试可在 Scheme 中手动运行。

GitHub Actions 的 Build Nagi 支持 main 推送和手动触发。只有项目已在获授权仓库中、工作流可用时才能执行。通过单元测试及 Release 构建后，从该次运行的 Artifacts 下载 Nagi-unsigned。解开外层 ZIP，保留里面的 IPA 和 SHA-256 文件。不要解开或重新打包 IPA。打包脚本检查 Info.plist、设备族、主程序、Assets.car、arm64、Mach-O 平台、框架文件及非系统动态库路径，检查压缩包 CRC、文件大小和可执行权限。这些静态检查不能替代 dyld 加载和实际安装。

按 [SideStore 官方文档](https://docs.sidestore.io/) 完成初始配置，再导入 Nagi-unsigned.ipa 重签。设备系统必须满足最低版本。签名、可用 App ID、刷新和到期时间由实际账户及 SideStore 决定。更新时保持签名账户及最终标识一致，卸载前先导出文件。无需在仓库内放置凭据。没有实测 SideStore 重签与安装。

## 使用与数据

- 下载中页面右上角添加 HTTP(S) 链接，支持系统粘贴按钮。长按或滑动管理任务。并发数 1 至 8，默认 3，降低限制时保留已运行任务。
- 已完成页面保存历史，移除记录保留文件。文件页面直接枚举 Documents/Downloads，支持预览、分享、导出副本、重命名和确认删除。删除文件保留记录。外部移动文件后，旧记录可能失去关联。
- SwiftData 保存源 URL、相对路径、状态、时间、字节数、尝试标识和系统恢复数据。链接中的查询参数可能包含短期令牌。不要粘贴带敏感参数的链接，用完可移除记录。禁止 URL 用户名密码，关闭会话 Cookie、凭据缓存和 URL 缓存。
- 为允许任意用户提供的 HTTP 站点，Info.plist 启用 NSAllowsArbitraryLoads。HTTP 和降级重定向存在明文风险。优先使用 HTTPS。系统后台会话自行跟随重定向，最终非 2xx 响应按错误处理。
- 下载落盘前在 Application Support/Incoming 暂存，完成后移动到 Documents/Downloads。使用相对路径，避免重签或沙盒路径改变后硬编码绝对位置。失败时显示系统错误，可手动重试。未预留磁盘空间，空间不足需释放空间后重试。
- 启动时重连同一后台会话，以 taskDescription 对应每次请求的 UUID。恢复依赖系统返回的 resumeData、临时文件和服务器 Range 支持。缺少数据可能重头下载，恢复失败可再次重试。手动取消会清除恢复信息。

## 后台执行与界面

采用 [后台 URLSession](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background)、[暂停接口](https://developer.apple.com/documentation/foundation/urlsessiondownloadtask/cancel(byproducingresumedata:)) 和 [后台事件回调](https://developer.apple.com/documentation/uikit/uiapplicationdelegate/application(_:handleeventsforbackgroundurlsession:completionhandler:))。新任务由本地队列提交，未提交的排队任务依赖应用再次获得执行时间。系统可推迟传输。强制退出会影响恢复和自动唤醒。通知通过 [UserNotifications](https://developer.apple.com/documentation/usernotifications) 按需授权。

[BGContinuedProcessingTask](https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask) 适用于用户发起且能处理到期与取消的有限工作。首版直接把网络传输交给系统，未注册额外后台调度，也未引入 [ActivityKit](https://developer.apple.com/documentation/activitykit) 扩展。aria2 暂无后台运行承诺。

iPhone 使用 TabView，iPad 使用 NavigationSplitView 与 WindowGroup，窗口共享队列。使用原生玻璃按钮、动态字体、系统符号、滑动操作、触觉反馈与 [Quick Look](https://developer.apple.com/documentation/quicklook)。文件预览能力取决于系统和文件类型。

## 验证范围

- `python3 Scripts/http_fixture.py --check` 在本地随机端口启动服务，校验重定向、未知长度、非块边界 Range 续传及完整 SHA-256、404、416 和截断响应。此检查只测试 HTTP 测试环境。
- NagiTests 包含链接、路径、重名、大小、速度、ETA、队列、重试、SwiftData 新上下文读取及实际 URLSession 传输测试。后者使用默认会话，要求慢速端点产生 resumeData。CI 运行单元测试，UI 测试另行执行。
- 待真机验证后台唤醒、网络切换、磁盘写满、断点恢复、重启、通知、iPad 多窗口、文件提供器和 SideStore。应先跑通默认 IPA，再尝试独立的 libaria2 工作流。

详见 [第三方版本、Motrix 调研和实验模块](Vendor/README.md)。
