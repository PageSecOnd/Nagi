# 设备库与许可

- [Motrix 2.7.3 的锁文件](https://github.com/agalwood/Motrix/blob/v2.7.3/scripts/engine.lock.json) 指向 [motrixapp/aria2 v1.37.0-motrix.30](https://github.com/motrixapp/aria2/tree/v1.37.0-motrix.30)。本项目直接从该标签编译 libaria2。未分发 Motrix 桌面程序或 aria2c。
- [内核许可](https://github.com/motrixapp/aria2/blob/v1.37.0-motrix.30/COPYING) 为 GNU GPL v2，libaria2 文件头允许 v2 或更新版本。具体文件保留上游版权及例外。未链接 OpenSSL。
- XcodeGen 2.49.1（MIT）用于生成工程，actions/checkout v7.0.1、actions/cache v4、actions/upload-artifact v4（MIT）仅用于 CI。Autoconf、Automake、Libtool、gettext、pkgconf 为构建主机工具。SDK 提供 Security、CoreFoundation、CommonCrypto、libc++、系统 zlib 和 libxml2，未打包额外的 CA 文件或第三方动态库。

## 对应源码与复现

同一次构建的 Nagi-0.2.0-source 包含 git archive 导出的工程和构建脚本、完整上游 motrix.tar.gz、COPYING 和 LICENSE.OpenSSL。脚本校验上游归档 SHA-256 为 `e462f91cb88e7f92d9841672c718df4efb6196dda5409487895d73cd620c5c8c`。保留同次构建的源码包与二进制。Actions 有保留期限。

从工程根目录运行 `bash Scripts/build-ipa.sh`。Scripts/prepare-aria.py 对临时源码执行可审阅的 iOS 改动，去掉外部命令钩子与 daemon 调用，处理套接字与系统 TLS。客户端依赖系统信任库、主机名校验与 TLS 1.2 以上协议。使用系统 DNS，禁用 c-ares、SSH、RPC 服务、外部配置与内核 SQLite。保留 BT 编译能力，关闭 DHT 和 torrent 自动跟随。UI 仅接受 HTTP(S)。

静态链接涉及 GPL 对组合程序及对应源码的要求。请核对上游 [GPL 第 2、3 条](https://github.com/motrixapp/aria2/blob/v1.37.0-motrix.30/COPYING)。在对外再分发二进制前，权利人需确认组合程序可按兼容条款授权，保留版权、修改记录和许可文本，并提供持久可获得的完整对应源码及构建脚本。项目未自动变更自有代码的许可证。
