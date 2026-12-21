# 需要李钱完成的配置

更新日期：2026-11-25。本次准备：书隅 1.0.0（2），简体中文，中国大陆首发；联系邮箱 `qian.li@wuminglib.site`。以下仍需完成的事项按实际状态核对。

## 1. Apple Developer 与 App Store Connect

1. 确认 Apple Developer Program 会员有效，在后台接受最新协议。个人账号的商店开发者名称由 Apple 法定身份决定，不能仅靠项目配置改名。公开政策使用用户确认的“李钱”。
2. 在 Certificates, Identifiers & Profiles 注册/核对 Explicit App ID：`site.wuminglib.mylibrary`，启用 **Sign in with Apple**。团队须与服务器 Apple 登录密钥一致。
3. 在 App Store Connect → 我的 App → 新建 App，平台 iOS、名称“书隅”、语言简体中文、上述 Bundle ID、SKU `shuyu-ios-001`。
4. 数字 **Apple ID** 已在 `ios/project.yml` 与当前 Xcode 工程中配置为 `6837069994`，请核对它与 App Store Connect 中“书隅”的记录一致。它用于评分链接，不能用 Team ID、Bundle ID 或 SKU 代替。
5. 2026-11-25 复核：`ios/project.yml` 与 Xcode 工程已配置 `DEVELOPMENT_TEAM=NY654VD7K2`，保持自动签名。本机已有 2026-11-20 导出的 `ios/.release/export/MyLibrary.ipa`；导出记录为 Apple Distribution，内嵌 App Store 描述文件包含 Apple 登录授权，`get-task-allow=false`、`beta-reports-active=true`。该包早于后续账号界面与图标变更，上传前仍应重新归档、导出当前代码；已有分发文件不代表后台上传或审核已完成。
6. 在 App Store Connect 按 `app-store-zh-Hans.md`、`app-privacy.md` 和 `app-review-notes.md` 填写文案、隐私、年龄分级、审核联系人与截图。手机号和审核密码只填后台，不放代码仓库。
7. 定价免费；发行范围先选择中国大陆；发布方式建议“手动发布”，审核通过后由你决定发布时间。当前无内购，不需要为了本版本额外创建商品。

## 2. 中国大陆 App 备案

在腾讯云备案控制台以真实主体为“书隅”办理/核对 **App 备案**。网站备案记录不能自动证明这个 App 已完成备案。

| 可准备的项目 | 当前值 / 来源 |
| --- | --- |
| App 名称 | 书隅 |
| 主体 / 负责人 | 李钱；最终以证件和已核验主体为准 |
| 平台 | iOS |
| Bundle ID | site.wuminglib.mylibrary |
| 服务域名 | wuminglib.site |
| 当前服务 IP | 115.159.95.169；提交时以云服务器控制台核对为准 |
| 接入服务商 | 腾讯云 |
| 用户反馈邮箱 | qian.li@wuminglib.site |
| iOS 平台公钥 / 签名特征 | 以最终分发证书及备案控制台当前要求导出，不使用开发证书替代，不凭空生成 |
| App 备案号 | 待你提供实际获批编号 |

在 App Store Connect 的中国大陆可用性/合规信息区域填写真实获批 ICP/App 备案信息，简体中文名称和主体等元数据必须与备案信息匹配。取得编号后还需在 App 设置和网站相应位置增加备案展示及查询链接。

本产品是实体书库存管理工具，无电子书正文或在线阅读。审核说明已据此编写。如 Apple 按实际内容要求额外出版类资质，请向 Apple 说明实际功能并按其结论处理；不能用类别选择来保证豁免，也不要提交不属于自己的出版许可证。

官方说明：[Apple 中国大陆可用性](https://developer.apple.com/cn/help/app-store-connect/reference/app-information/app-information/)、[工信部 App 备案通知](https://www.miit.gov.cn/zwgk/zcwj/wjfb/tz/art/2023/art_920db564162e4312916a01bed6540ad8.html)。

## 3. Apple 登录与邮箱

- 生产 `capabilities` 已返回 `apple=true`，服务端 Team/Key/私钥存在，基础接口正常。仍需用签名真机包验证：首次授权、隐藏邮箱、再次登录、双设备同步、绑定旧账号、撤销授权和注销。服务端密钥不需要复制到 App。
- 2026-11-23 已部署腾讯云 SES `SendEmail` API，生产能力接口返回 `email=true`、`apple=true`。发信域名 `notify.wuminglib.site` 已验证，HTML 模板 `71379` 已审核通过。新镜像内 85 项测试和生产容器内 9 项注册、登录检查通过，测试账号与会话已回滚清理。2026-11-20 的飞书 SMTP `912` 退信作为历史记录保留。
- 服务器 `/opt/library/.env` 中 `LIBRARY_TENCENT_SES_SECRET_ID/SECRET_KEY/REGION/TEMPLATE_ID`、`LIBRARY_EMAIL_FROM` 与 `MOBILE_EMAIL_ENABLED=1` 已生效。真实 HTML 测试邮件的腾讯云状态为 `SendStatus=0`、`DeliverStatus=1`，用户确认收到但位于 Outlook 垃圾邮件；MX、SPF、DKIM、DMARC 配置在腾讯云均验证通过，不能据此保证收件箱投递。后续修改模板时保留 `{{code}}`，使用审核通过的模板 ID；服务配置及发布记录见 `deploy/README.md`。
- 使用 Apple 隐藏邮箱发验证码/通知前，需在 Apple Developer 配置邮件中继的发信域名/地址及 SPF、DKIM。密码或 Apple `.p8` 私钥只放服务器或密钥管理，不发到聊天、不放 Git。
- 2026-11-25 公开联系邮箱及邮件 Reply-To 已更新为 `qian.li@wuminglib.site`；验证码发件人仍为已认证的 `account@notify.wuminglib.site`。隐私、支持和条款页面统一从 `LIBRARY_SUPPORT_EMAIL` 读取联系方式。

## 4. 备份保留与隐私

需确定账号注销后的历史备份保留期限、日志保留期、持续异地备份，以及恢复备份时重放已完成注销的流程。现有策略不自动清理旧 dump，本次没有擅自删除历史备份。确定期限后需落实清理并更新公开政策，不能只改文案。反馈邮件的保留规则也需由你执行。

## 5. 签名、TestFlight 与提审

Apple ID 与团队已配置。确认 Xcode 已登录有签名管理权限的账号后，可在仓库根目录运行，重新打包当前源码：

```bash
DEVELOPMENT_TEAM=NY654VD7K2 APP_STORE_ID=6837069994 ios/scripts/archive_app_store.sh
```

脚本归档并本地导出，不上传、不提交审核。也可直接 Xcode → Product → Archive → Organizer → Distribute App → App Store Connect。请确保选择最新签名归档；旧的 11 月 20 日 IPA 和 unsigned 归档都不用于本次更新的上传。若后台已有构建号 1，重新打包前先递增 `CURRENT_PROJECT_VERSION` 并重新生成 Xcode 工程。

当前已核验旧 IPA 的 App Store 分发描述文件和导出记录；后续新包仍以脚本成功导出或 Xcode Organizer 分发校验成功为准。保持自动签名设置。[Apple 自动管理分发描述文件说明](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile/)

上传后先用 TestFlight 真机验证相机、相册、离线录入、连续扫码去重/撤销、导入导出、Apple 登录、同步冲突、退出与注销。模拟器截图与 UI 测试不覆盖真实相机和完整 Apple 授权。

审核说明应写明本机功能无需登录，云端功能可通过邮箱验证并设置密码或使用 Apple 登录创建测试账号。App 已移除原用户名/密码入口，不填写不可用的旧凭据。专用测试账号只放示例数据；如 Apple 要求额外演示方式，在后台按要求补充。审核时后端与公开 URL 必须保持可用。

## 6. 源码同步

公开页面和邮箱 API 来自此前的生产源码快照部署，相关数据库备份、旧镜像和快照哈希按原记录保留。2026-11-25 只变更生产支持邮箱配置，没有替换后端代码。工作区原有修改保留；未把未提交的 iOS 工作自动推入 main。后续 CI/CD 从 main 发布会使用 main 中的内容，因此正式提审前应将需要保留的源码审阅、提交并合并，避免下一次 main 发布覆盖政策页面或账号功能。
