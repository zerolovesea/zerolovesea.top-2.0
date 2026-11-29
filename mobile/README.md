# Tidemark iOS

只读 iPhone/iPad 应用，最低 iOS 17。博客通过线上 RSS 获取，在应用内打开完整网页。阅读概览和小组件使用同一个汇总接口。

## 使用

安装后直接读取汇总统计，无需访问密钥。统计缓存保存在 App Group 的受系统文件保护目录，供应用与小组件共享。

在阅读概览切换统计范围、点按 PV 或 UV 数字切换趋势，再点按图表选择时段。图表下方显示该时段的 PV、UV，并可打开对应的访问明细。清除选择可查看整个范围的明细。

访问明细每页 20 条。个人测试构建内置与 Worker 的 `VISITS_KEY` 一致的密钥，打开明细即可读取。访客编号代表浏览器中的匿名标识，历史记录可能缺少访客、设备或网段。

长按主屏幕添加 Tidemark 阅读统计，选择今天、24 小时、7 天、15 天、30 天或半年。支持小、中、大尺寸。小组件请求约 15 分钟后的时间线，实际刷新由 iOS 调度，离线显示上次成功数据及时间。应用下拉刷新后会通知 WidgetKit 更新。

## 构建与上传

直接打开 `mobile/Tidemark.xcodeproj`，选择 Tidemark Scheme 和 Release，Archive 后通过 App Store Connect 分发。团队为 4M64879BBM。主应用 Bundle ID 为 `top.zerolovesea.tidemark.reader`，小组件为 `top.zerolovesea.tidemark.reader.widgets`。App Group 为 `group.top.zerolovesea.tidemark.reader`。

`bun mobile/generate.ts` 可重建项目配置。品牌素材来自现有博客和桌面应用图标。

个人内测归档使用 `xcodebuild -quiet -xcconfig .local-studio/mobile-visits.xcconfig`，在本地配置中设置 `TIDEMARK_VISITS_KEY`。此文件不入库。密钥可从安装包中提取，带此配置的构建只分发到个人内测组。

统计 Worker 在 `workers/mobile-reader`。GET `/api/mobile/overview?period=week` 允许匿名读取，仅返回聚合统计。GET `/api/mobile/visits?from=<ISO>&to=<ISO>&page=1` 使用 `Authorization: Bearer <VISITS_KEY>`，按左闭右开的范围查询访问记录。时段按北京时间计算，UV 在各自的统计范围内去重。
