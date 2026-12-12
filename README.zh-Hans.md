# 跳格 Hopgrid

[English](README.md) · 简体中文

Mac 应用与窗口切换器。使用 Option + Tab 选择应用、预览并切换窗口；Option + Space 打开本地搜索。基础库提供可选的通用扩展接口。应用商店入口提供 Pro 下载引导。

## 构建

需要 macOS 14 或更高版本，以及 Swift 5.10 或更高版本。运行 `swift build --product HopgridFree` 编译可执行文件，或运行 `./scripts/build-app.sh` 在 `dist/` 中创建 Free 磁盘映像。可以将 `Hopgrid Free.app` 与 `Hopgrid.app` 一并安装。每个版别都有独立的 macOS 权限和设置。如果两个版别同时运行，请设置不同的全局快捷键。

`Sources/HopgridCore` 包含可复用的 SwiftPM 库。`Sources/HopgridFree` 是 Free 应用的入口。应用需要辅助功能权限来实现全局切换，需要屏幕录制权限来显示窗口预览。

`HopgridExtensions` 是面向下游应用扩展的可选、与具体产品无关的宿主接口。Core 提供通用扩展模型、可选的条带与启动器结果钩子、设置集成，以及默认不提供任何扩展内容的默认实现。Core 不实现特定扩展的数据源或需要特权的系统集成；扩展在自己的目标中提供这些能力。如果未注册可用的提供者，应用使用内置的应用/窗口切换器、本地搜索，不显示扩展条带或扩展搜索分类。

打包脚本还接受三个可选的集成变量。`HOPGRID_ENTITLEMENTS` 选择用于签名的 entitlements plist；`HOPGRID_INFO_PLIST_ADDITIONS` 在签名前将附加 plist 合并到应用的 Info.plist；`HOPGRID_EXTRA_RESOURCES_DIR` 复制指定资源目录的内容。省略这些变量时，相应步骤会跳过：构建 Free 应用不要求 Core 使用其中任何一个变量。

打包版本会检查 [Hopgrid Releases](https://github.com/xseven77/Hopgrid/releases) 中对应版别的更新。使用 `HOPGRID_RELEASE_REPOSITORY=OWNER/REPO` 覆盖目标仓库，或将其设置为空字符串以关闭更新检查。

## 许可证

[MIT 许可证](LICENSE)适用于本项目的原创代码。
