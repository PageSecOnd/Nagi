# Nagi 0.2.0

iOS / iPadOS 26+ 原生下载管理器。Swift 6、SwiftUI、SwiftData、Objective-C++，真机 arm64。Bundle ID 为 `com.nonishiki.nagi`。

## 下载

在「设置」选择默认引擎，添加 HTTP(S) 链接时可单独修改。实际引擎显示在文件名下方。智能选择在前台添加时使用 aria2，后台添加时使用 URLSession。需要系统后台下载时请明确选 URLSession。已建任务的引擎不会因设置变化、出错或重试而切换。升级前的任务按 URLSession 恢复。

- 两个引擎共享 1 至 8 个并发名额。URLSession 使用系统后台会话及 resumeData。调度时机由系统决定。
- aria2 使用应用内静态库。每项任务单独保存 payload 和 .aria2 分段进度。切到后台时请求停止会话并保存检查点，回到前台再调度。强制退出、系统挂起或服务器不支持 Range 时可能重下。不能保证后台常驻。
- 单服务器连接数和分段数默认 4。文件大小、服务器 Range 支持和分段阈值会影响实际并行度。aria2 全局限速保存后更新，连接和重试策略用于新请求。重试次数不含首次请求。上传上限仅影响有上传流量的协议。本版没有 BT 或 Magnet 入口。
- 文件位于 Documents/Downloads，支持系统文件 App、Quick Look、分享、导出、重命名和删除。移除记录保留文件。任务源 URL 可能含查询令牌，删除记录可移除对应本地链接。允许用户指定明文 HTTP，建议优先使用 HTTPS。

## 构建

使用安装了完整稳定 Xcode 26+、Homebrew 和 Python 3 的 Apple Silicon Mac。

```bash
bash Scripts/build-ipa.sh
cd build
shasum -a 256 -c Nagi-0.2.0-unsigned.ipa.sha256
```

Build Nagi 在 main 和 feature/aria2-integration 推送时运行，也支持手动触发。工作流仅构建 iphoneos。缓存命中后无需重新编译静态库。保留旧版模拟器测试代码和脚本，0.2 的设备库不能用于模拟器。默认 CI 不触发这些脚本。

从 Actions 下载 Nagi-0.2.0-unsigned 并解开外层 ZIP。IPA 未签名，需自行重签。更新前备份文件，使用同一签名账户及相同的最终 Bundle ID，避免卸载旧版本。真机构建成功不能证明设备安装、迁移、网络或后台行为已通过验收。

基础版本 [0.1.0 成功构建](https://github.com/PageSecOnd/Nagi/actions/runs/52722271148) 对应 `8e409d2c7056e081335e7d307a651044c12dd96223c0f3a1e1aaceda5e45da2e`。本分支从 main 的 `890d41bf53663f3e3bd883a34972c9ee64631be03b91039924f92e462023e736` 分出。

见 [依赖、对应源码与许可说明](Vendor/README.md)。
