# 验证与部署记录

## 当前复核（2026-11-25，中国标准时间）

- 开始前执行 `git pull --ff-only`，线上无新提交；当前 main 为 `ebb10379964bb2830bc3297fbd42fe3f892be42c`。原有未提交修改保留，未提交或推送本次材料。
- 商店文案、审核联系人、配置清单及隐私说明中的当前联系邮箱统一为 `qian.li@wuminglib.site`；审核说明已反映邮箱验证码登录、登录时选择加入本机藏书、自动同步及邮箱/Apple 绑定与解绑流程。
- App 的登录与重新验证页面已移除用户名/密码表单、切换入口及服务故障时的旧密码回退。解绑限制同步收紧为必须保留另一种 App 登录方式，不再把网页旧密码视为 App 内可用的回退方式。
- iPhone 16 Pro / iOS 27.0：3 项登录方式解绑保护单元测试和 2 项游客 UI 流程全部通过，无跳过。UI 检查确认登录页无旧密码入口或密码输入框、邮箱填写后验证码按钮可用；截图流程覆盖书库、详情、筛选、设置、高级和邮箱登录。未发送验证码、未登录生产账号，未执行需要专用已登录账号的解绑 UI 测试。
- 六张新截图已逐张目视检查，均为 1206 × 2622 RGB PNG，无透明通道；登录页完整展示邮箱验证码和 Apple 按钮，无旧密码入口。源结果为 `ios/.release/StoreScreenshots.xcresult`，附件映射为 `ios/.release/screenshot-attachments/manifest.json`。结果记录有一条 `Invalid frame dimension (negative or non-finite)` 运行时警告；截图未见布局异常，本次未扩展到该警告的布局排查。
- 生产 `LIBRARY_SUPPORT_EMAIL` 已更新，沿用当前镜像重新创建 web 容器、重载 Nginx。隐私、帮助与条款页面均返回 HTTPS 200，新邮箱正文及 `mailto:` 链接正确，无旧联系邮箱；账号能力接口为 `email=true`、`apple=true`。
- 邮件 Reply-To 使用同一配置，验证码发件人保持 `account@notify.wuminglib.site`。未发送邮件，未验证新联系邮箱的收信；旧配置仅保留在服务器受限目录 `/opt/library/deploy/releases/support-email-20261125/`。
- 本地公开页面及腾讯云邮件模块的 6 项已有测试通过，使用临时 SQLite，不访问生产书库。
- 帮助与隐私页面已同步新版 App 登录方式；候选镜像仅增加两个模板文件，镜像内 2 项公开页面测试通过。发布后三个公开页面返回 HTTPS 200，帮助与隐私正文中的新登录说明正确。旧镜像与模板保存在服务器 `/opt/library/deploy/releases/login-entry-20261125/` 对应记录中；账号 API、网页登录及数据库结构未变更。
- 当前 App 图标与材料图标逐字节相同，均为 1024 × 1024 RGB PNG；SHA-256 为 `21eee001892ae5d7f28908592db59da6fb84b8ec0f41afb663335cf0c58787d6`，对应 11 月 23 日确认的全幅移动图标。
- 当前项目的 Apple ID 为 `6837069994`，团队为 `NY654VD7K2`。已读取 2026-11-20 旧导出包及 `DistributionSummary.plist`：Apple Distribution、App Store 描述文件、Apple 登录 entitlement、`get-task-allow=false`、`beta-reports-active=true` 均符合分发导出记录；旧材料中“未配置团队/尚未导出 IPA”的描述已修正。
- 旧 IPA 早于后续图标与账号界面修改，本次未重新生成 IPA，上传前仍应重新归档、导出当前源码。未核验 App Store Connect 后台上传、TestFlight 或审核状态。

以下为历史记录，日期、测试数量和部署状态仅代表对应操作时的结果；当前状态以前述复核和配置清单为准。

## 初次准备（2026-11-20）

日期：2026-11-20（中国标准时间）。开始前已执行 `git pull --ff-only`，main 已为最新提交 `53339fac4b84bd6b7df4efbae765880f6c8bf030`；工作区原有修改保留。

## 已通过

- 本地 Django：79 项测试通过，使用临时测试数据库，不读写生产书库。
- 实际部署镜像：78 项测试通过。镜像来自线上基础提交加本次后端页面改动，未包含本地原有的额外账号测试变更，故数量与工作区不同。
- iOS：Xcode 27.1、iOS 27.0 iPhone 17e 模拟器的 15 项扫码状态/并发测试全部通过。
- 截图 UI 流程：iOS 18.4 iPhone 16 Pro Max，书库 → 图书详情 → 筛选排序 → 设置 → 高级，1 项端到端流程通过并产出 5 张图片，无跳过。图片已逐张检查。
- 5 张商店截图均为 1320 × 2868 PNG，无透明通道。App 图标为 1024 × 1024 PNG，无透明通道。
- 最终 Release unsigned 归档成功；产物确认为“书隅”、Bundle ID `site.wuminglib.mylibrary`、版本 1.0.0（1）、最低 iOS 17.0、仅 iPhone `UIDeviceFamily=[1]`，SDK `iphoneos27.1`。
- App 内包含 `PrivacyInfo.xcprivacy`，相机/照片用途说明与 Apple 登录 entitlement；Info.plist 声明无非豁免加密。
- 三个 plist 校验及 `git diff --check` 通过。

## 已部署

- 服务器：SSH `library`，`/opt/library`。
- 公开地址：https://wuminglib.site/privacy/、https://wuminglib.site/support/、https://wuminglib.site/terms/。
- 三个页面均在未登录的 HTTPS 请求中返回 200，正文包含李钱和当时配置的支持邮箱；当前联系方式见上方最新复核。
- `/login/`、扫码静态资源与账号 capabilities 也返回 200；capabilities 为 `apple=true`、`email=false`。
- 配置传递了公开支持邮箱和运营者名称；未启用尚未配置的 SMTP。
- Nginx 配置检查通过；web、nginx、db、covers、bibliography 均在运行。
- 发布前数据库备份：`/opt/library/deploy/backups/library-20261120T031416Z.dump`。
- 没有新数据库迁移；`migrate --check` 通过。
- 源码快照 SHA-256：`62e099989b64df1bb1bf4539c61e8a13a84baa6bdcf7b0f05c7d2ebae3efcd7d`。
- 服务器 `.deployed-revision`：`53339fac4b84bd6b7df4efbae765880f6c8bf030+appstore-20261120`；这是本地变更快照发布标记，不是声称已推送的新 Git 提交。
- 复现信息、源码包与旧 compose 位于 `/opt/library/deploy/releases/appstore-20261120/`，旧镜像标签为 `library-web:before-appstore-20261120` 和 `library-nginx:before-appstore-20261120`。
- `manage.py check --deploy` 仅有原有 `security.W004`：未配置 HSTS。当前服务仍强制 HTTPS，未在本次引入长期 HSTS 设定。

## 初次准备时未完成的分发和运营验证

未生成分发签名 IPA、未上传 TestFlight、未提交 App Review。数字 Apple ID 尚未填写；本机发现开发签名身份，未安装 Apple Distribution 身份。中国大陆 App 备案状态与编号待开发者核实。

模拟器测试不覆盖真实相机取景、弱光/反光、系统照片授权、完整 Apple 授权、双设备云同步与注销。以上应以签名 TestFlight 包复验。历史备份保留周期、持续异地备份及灾难恢复后的注销处理尚需落实。

本次代码和材料仍在工作区，未自动提交或推送 Git；后续 main 自动发布前需将相关源码纳入发布分支。

## 确认版 Logo 更新（2026-11-20）

- 使用用户最终确认的无横线、视觉居中原图，保存在 `assets/branding/shuyu-logo-approved.png`；SHA-256 为 `96aeb15c8b8e1b6ac25890ae4bce814d36534b2f0e6d8505fa232cb5b469534b`。本次只导出尺寸，没有重新生成或重新绘制。
- iOS 与 App Store 材料图标都是同一份 1024 × 1024 PNG，文件 SHA-256 为 `cdfa759bf94134fbb456e05a0b53143f2ed8420de4ec7623ed53a001eddf347a`，无透明通道。
- 网页品牌图 256 × 256、主屏幕图标 180 × 180、浏览器图标 64 × 64，均由同一原图导出。旧 SVG 地址保留为同款 PNG 的兼容包装，模板使用 PNG 与新版本参数。
- 图标导出脚本及旧 `generate_icon.py` 入口已更新，以后运行不会恢复旧版图形。尺寸和文件哈希见 `assets/branding/exports.json`。
- 新图标的 Release unsigned 归档成功。43 项登录/页面流程/公开页面测试在本地与实际发布镜像中均通过。
- 网页资源已发布；登录页、隐私政策、帮助和条款页面均引用新版 logo。四个图标资源的公网 HTTPS 响应均为 200，下载内容与本地 SHA-256 一致。
- 本次使用现有运行镜像添加品牌资源层，保留原有线上功能与挂载配置；工作区其他改动保留。服务器发布标记为 `53339fac4b84bd6b7df4efbae765880f6c8bf030+appstore-20261120+logo-20261120`，发布记录在 `/opt/library/deploy/releases/logo-20261120/`。
- 上架材料包已替换新版图标。原有五张 App 内部截图没有展示启动图标，无需因本次更换图标重拍。签名上传状态与前述待配置事项不变。

## 分发证书复查（2026-11-20）

- `security find-identity -v -p codesigning` 已列出有效的 `Apple Distribution: QIAN LI (NY654VD7K2)` 签名身份；此前“未安装分发身份”的结论已被本次复查更新。
- 当前项目的数字 Apple ID 为 `6837069994`。未登录 App Store Connect 核对远端记录，不将本地配置视为后台核验通过。
- 当前 Release 构建设置为自动签名，但 `DEVELOPMENT_TEAM` 未设置。本机匹配的描述文件是开发描述文件，包含 `com.apple.developer.applesignin=Default`，到期时间为 2027-11-17；尚未发现匹配的 App Store 分发描述文件。
- Xcode 可以自动管理分发描述文件。配置清单已更新为实际团队和 Apple ID 的归档命令。本次仅复查并更新说明，未执行签名归档、导出、上传或提交审核。
