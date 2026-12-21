# 书隅 1.0.0 上架材料

更新日期：2026-11-25。名称：书隅；公开开发者：李钱；联系邮箱：qian.li@wuminglib.site；首发：中国大陆。

| 材料 | 文件 |
| --- | --- |
| 先看需要配置的事项 | [configuration-checklist.md](configuration-checklist.md) |
| 可复制的商店资料 | [app-store-zh-Hans.md](app-store-zh-Hans.md) |
| 隐私问卷填写依据 | [app-privacy.md](app-privacy.md) |
| 审核说明与私密字段要求 | [app-review-notes.md](app-review-notes.md) |
| 真实 App 截图 | [screenshots/README.md](screenshots/README.md) |
| 1024 px 无透明图标 | [app-icon-1024.png](app-icon-1024.png) |
| 本次验证记录 | [verification.md](verification.md) |

图标使用 11 月 23 日确认的全幅移动端版本（无横线、居中），原图与导出脚本位于仓库 `assets/branding/` 和 `scripts/export_brand_assets.py`。

公开页面：[隐私政策](https://wuminglib.site/privacy/) · [帮助与反馈](https://wuminglib.site/support/) · [使用条款](https://wuminglib.site/terms/)。三个页面的联系邮箱与验证码邮件回复地址统一为 `qian.li@wuminglib.site`。

当前项目已配置数字 Apple ID `6837069994` 和签名团队 `NY654VD7K2`。本机已有 2026-11-20 导出的 App Store 分发签名 IPA，但它早于后续账号界面、登录入口与图标更新，上传前应从当前源码重新归档、导出。App Store Connect 上传/审核状态本次未核验；仍需核对后台记录、App 备案、审核联系信息与云端测试方式、TestFlight 真机复验，以及备份保留策略落实。

已有归档：`ios/.release/MyLibrary.xcarchive`；分发导出：`ios/.release/export/MyLibrary.ipa`。另存的 `MyLibrary-unsigned.xcarchive` 只用于编译检查。重新生成分发包的入口见 [配置清单](configuration-checklist.md)。

可分享材料包：`ios/.release/shuyu-app-store-materials.zip`，包含本目录的文案、审核说明、当前图标与截图，不包含 IPA、账号密码或服务器配置。
