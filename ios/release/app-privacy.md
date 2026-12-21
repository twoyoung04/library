# App 隐私填写依据

核对日期：2026-11-25。依据当前 SwiftUI、Django 和 Nginx 实现，最终需由账号持有人确认并在 App Store Connect 发布。不能选“此 App 不收集数据”：可选账号、云同步以及服务器日志涉及离开设备的数据。

全部下列项目用途选 **App 功能（App Functionality）**，不用于追踪，不用于广告或营销。按保守口径关联用户身份：账号数据、书库及反馈直接关联；请求日志可能通过 IP、时间与登录事件关联。不要把本机不开启同步误填成整个产品不收集数据。

| Apple 数据类型 | 实现对应 | 与用户关联 | 追踪 |
| --- | --- | --- | --- |
| 联系信息 → 电子邮件地址 | 邮箱登录/绑定；Apple 返回邮箱时处理；主动邮件反馈 | 是 | 否 |
| 标识符 → 用户 ID | 用户名、账号 ID、Apple subject、登录与同步身份 | 是 | 否 |
| 用户内容 → 其他用户内容 | 同步藏书、ISBN、标签、书架位置、阅读状态、日期与备注 | 是 | 否 |
| 搜索历史 | 联网 ISBN 查询；代理访问日志可能保留查询路径 | 是（保守披露） | 否 |
| 用户内容 → 客户支持 | 用户主动反馈的问题描述、附件与联系信息 | 是 | 否 |
| 其他数据 | 请求 IP、时间、状态、安全/限流及错误日志 | 是（保守披露） | 否 |

## 不应误填的项目

- “照片或视频”：相机和所选图片的识别只在本机进行，不上传原图；系统照片权限不等于收集照片。用户自愿通过邮件发送的截图已归于客户支持，若后续增加 App 内照片上传需重新评估。
- “精确位置 / 粗略位置”：没有 GPS 定位；文字书架位置归其他用户内容。服务器不根据 IP 推导地理位置。
- “设备 ID”：没有广告 ID、指纹识别或跨 App 设备标识采集。
- “购买历史”：记录入藏日期不构成交易或支付记录，没有内购。
- 纯本机搜索、系统评分计数和本机偏好不会专门上传作统计。

## PrivacyInfo.xcprivacy

- UserDefaults / @AppStorage：CA92.1，只读写本 App 的偏好与本机状态。
- 声明的收集类型与上表一致，tracking 为 false，tracking domains 为空。
- 当前 SwiftUI target 无第三方二进制 SDK；Apple 标准框架不需要我们替其编造第三方 SDK 清单。
- API/功能新增后需重新核对；此文件不能代替 App Store Connect 的隐私问卷。

## 当前账号与联系信息

- 生产服务已启用邮箱验证码和 Apple 登录。邮箱验证码由腾讯云 SES API 投递，处理收件邮箱及验证码邮件；验证码发件人为 `account@notify.wuminglib.site`。
- 公开联系邮箱、隐私请求邮箱和验证码邮件 Reply-To 均为 `qian.li@wuminglib.site`。联系邮箱与验证码发件人分别配置。
- App 登录及重新验证提供邮箱密码、邮箱验证码与 Apple。邮箱注册及密码设置或重置需要验证码，服务端保存独立的加盐密码哈希。App 不再提供原用户名/密码入口或故障回退入口。邮箱/Apple 绑定与解绑使用同一账号的身份信息，不引入新的广告、追踪或照片收集用途；解绑须保留另一种 App 登录方式，完整注销仍通过“设置 → 账号 → 注销账号”完成。

## 加密出口

客户端仅使用系统 HTTPS、钥匙串、文件保护与 CryptoKit SHA-256（本机标识哈希），没有自定义加密协议。Info.plist 设置 ITSAppUsesNonExemptEncryption=false；若后续引入其他密码功能，重新评估申报。

## 上线前待定运营事项

历史数据库备份目前保存在服务器及此前人工取回的副本中，没有确认统一清理周期。需决定备份/日志保留期限、落地清理与异地备份，以及灾难恢复后重放注销的流程，再把实际期限写入公开政策。当前政策如实提示历史备份不随在线注销同步删除，不承诺未经实现的“30天自动清理”。请不要把这项当成已完成。

## 官方依据

- [Apple App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/)
- [Privacy manifests and required reason APIs](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)
- [Encryption documentation](https://developer.apple.com/help/app-store-connect/manage-app-information/determine-and-upload-app-encryption-documentation)
