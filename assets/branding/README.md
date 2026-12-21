# 书隅 Logo

`shuyu-logo-approved.png` 是 2026-11-20 用户确认的原图，1254 × 1254 PNG：iOS 的奶油白、深绿、驼色与陶土色，结合网页的三本书、书签和倾斜书脊，移除底部书架横线后按视觉重心重新居中。不要重新生成、描摹或改变这个版本的构图。

原图由内置 imagegen 工具根据项目现有 iOS 图标与网页 logo 生成，再按用户要求移除横线、重新居中。最终修改提示的核心约束是：三本书作为整体居中，保留原有尺寸、间距、倾斜角度、配色与细节，不添加横线。采用的是用户确认的最终输出，不依赖生成器缓存目录。

`shuyu-app-icon-full-bleed.png` 是 2026-11-23 按用户要求生成的手机图标变体：三本书直接置于铺满四角的深绿色背景上，移除外围奶油白区域和嵌套圆角底板。iOS 由系统裁切外轮廓，图片本身保持正方形、不透明。原版网页品牌标志保留。

手机图标使用内置 imagegen 编辑原图，核心提示为：移除外围奶油白，将原绿色底板的构图等比例铺满正方形，绿色延展到四角，保留三本书的配色、书签、倾斜角度、间距和纹理，不增加横线、文字或装饰。
完整提示保存在 [shuyu-app-icon-full-bleed.prompt.txt](shuyu-app-icon-full-bleed.prompt.txt)。

在仓库根目录执行 `python3 scripts/export_brand_assets.py`，使用 macOS `sips` 从对应原图等比例导出：

| 用途 | 资源 | 尺寸 |
| --- | --- | --- |
| iOS App Icon | `ios/MyLibrary/Assets.xcassets/AppIcon.appiconset/AppIcon.png` | 1024 × 1024 |
| App Store 材料 | `ios/release/app-icon-1024.png` | 1024 × 1024 |
| 网页品牌标志 | `catalog/static/catalog/logo.png` | 256 × 256 |
| iPhone 网页主屏幕图标 | `catalog/static/catalog/apple-touch-icon.png` | 180 × 180 |
| 浏览器图标 | `catalog/static/catalog/favicon.png` | 64 × 64 |

App Icon 和 App Store 图标使用无白边的手机变体；网页 logo、网页主屏幕图标与 favicon 继续使用原版。`exports.json` 记录各原图、导出来源和 SHA-256，PNG 均保持不透明。

旧 `logo.svg` 地址保留为嵌入同款 PNG 的兼容文件，不是重新绘制的矢量图。网页模板直接使用 PNG，并带资源版本号更新缓存。`ios/scripts/generate_icon.py` 仍可作为旧入口执行，同样从本原图导出所有资源，不再画旧版图标。
