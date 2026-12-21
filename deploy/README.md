# 自有服务器部署与迁移

网页、iOS API 与公开支持页面共用以下服务。历史切换过程见下方实际部署记录；新环境按准备流程部署。

## 准备

服务器需要 Docker Engine 和 Compose 插件；项目建议放 `/opt/library`。
镜像包含 Node 构建的扫码/OCR 资源，运行时无需 Node。
在项目根目录把 `deploy/env.example` 复制成 `.env`，权限设为 600。
密码和密钥使用独立随机十六进制字符串，避免 URL 和 Compose 转义问题。
`DOMAIN` 填裸域名；`POSTGRES_MAJOR` 根据源 dump 确认后填写，不要猜测后初始化。
当前数据卷布局按 PostgreSQL 14–17 编写，若源为 18+，先调整卷布局再初始化。
不要把本地 `.env.local`、旧 SQLite、`.secret_key` 或 `.vercel` 上传服务器。

## 导入用户提供的 dump

1. 先确认导出格式、源版本、完整性和是否包含 Django 表、关联表、序列、`django_migrations`、账号及权限。
2. 完整 Supabase dump 需先检查平台 schema、扩展及权限；不要把平台系统对象直接恢复进目标库。
3. `docker compose up -d db`，再 `docker compose build`。备份工具主版本须兼容源库；目标尽量与源同主版本。
4. 对自定义格式归档先用 `pg_restore --list` 检查，在空目标库中用 `--no-owner --no-acl --exit-on-error --single-transaction` 恢复；plain SQL 需检查内容后用 `psql -v ON_ERROR_STOP=1` 应用，不能当作归档恢复。Supabase 平台对象需单独筛除。
5. 恢复完成后执行：

```bash
docker compose run --rm web python manage.py showmigrations
docker compose run --rm web python manage.py migrate --noinput
docker compose run --rm web python manage.py check --deploy
```

没有自动清库或自动导入脚本，避免覆盖错误目标。若导入中断，先检查目标状态，不要盲目重复执行。
核对 Edition、Copy、Tag、标签关联、用户数量，抽查内容并检查序列；迁移前后记录核对结果。

## 域名与证书

先确认 DNS A/AAAA 正确且公网能访问 80/443；云防火墙也需开放。清除指向其他机器的旧 AAAA。
`.env` 中先保留 `NGINX_MODE=http`，申请前 HTTP 仅提供 ACME 验证，其他请求返回维护状态。

```bash
docker compose up -d web nginx
docker compose run --rm certbot certonly --webroot -w /var/www/acme --domain 实际域名 --email 实际邮箱 --agree-tos --no-eff-email
```

申请成功后将 `.env` 改为 `NGINX_MODE=https`：

```bash
docker compose up -d --force-recreate nginx
docker compose exec -T nginx nginx -t
```

Nginx 从共享卷加载证书并提供前端静态资源；应用和数据库无公网端口。
配置主机每日定时执行 `deploy/renew-cert.sh`；脚本检查续期并重新加载 Nginx，需监控失败结果。
正式开放前测试登录、CSRF、新增/编辑、CSV、手机 HTTPS 扫码及照片 OCR。

## 备份与后续更新

`deploy/backup.sh` 生成 `deploy/backups/*.dump`；每日运行并异地加密复制。
保留策略建议最近 7 天和最近 4 周，初始脚本不自动删除备份。
定期在独立数据库演练恢复，并监控磁盘和备份任务结果。
更新先备份，构建镜像，按变更需要安排停写并运行 migrate，最后 `docker compose up -d --build`。
不要运行 `docker compose down -v`，它会删除数据库和证书卷。
应用迁移如不兼容旧代码，必须同时规划数据恢复；仅回退镜像不足以回退 schema。

## 开发环境及切换

开发继续直连生产库，详见根目录 README 的 SSH 隧道说明。
服务器 PostgreSQL 映射为 `127.0.0.1:15432`，不开放公网 5432/15432。
最终 dump 必须在旧服务停止写入后产生。用户准备好文件后再执行最终导入。
切换时停止旧网页及其他旧库写入，核对最终数据后开放新 HTTPS 入口，并更新本地数据库连接。
已有自定义域名可降低 TTL 后切换；若旧入口是 vercel.app，则使用新域名。
新库开放写入后不能直接回切旧库，必须先处理新产生的数据。
观察稳定并确认异地备份可恢复后，再停用 Vercel / Supabase；此前保留旧平台用于回退。

## 实际部署记录（2026-11-02）

- 服务器：SSH `library`，项目 `/opt/library`，域名 `lovaime.com`。
- 已安装官方 Docker Engine / Compose；服务器访问 Docker Hub 超时，采用本机构建 linux/amd64 官方基础镜像后 `docker save --platform linux/amd64 | gzip | ssh ... docker load` 部署。
- 前端构建使用 Node 24，满足 ZXing 依赖要求；生产强制 HTTPS，测试使用临时 SQLite 且不启用生产重定向。
- PostgreSQL 17，恢复 14 张 Django 表。1,855 个版本、2,345 册、29 个标签、2 个账号。
- 最终切换时对源应用表加写锁，并逐表对比完整行内容；一致后安装 `library_migration_readonly` 触发器，拒绝旧库应用表的新增、修改、删除和清空操作。源数据未删除。
- 原 Vercel / Supabase 项目保留，旧网页写入将报数据库只读错误；统一使用新域名。后续确认稳定再关闭旧项目。
- 源库只读保护回退：逐表 `DROP TRIGGER library_migration_readonly ON public.<表名>`，最后 `DROP FUNCTION public.library_migration_readonly()`。只能在新服务停止写入、已处理切换后的新增数据后回退。
- 本地 `.env.local` 已切换到新生产库；SSH 隧道已启动，重启电脑后按根目录 README 重建。
- 服务器 `.env` 权限 600；独立随机生产密钥。生产环境配置检查仅有初期未启用长期 HSTS 的提示。
- 容器内 42 项网页测试通过；生产 HTTPS 头识别、登录页、登录重定向和安全 Cookie 检查通过。
- 已申请 Let's Encrypt 证书（2027-01-31 到期），Nginx HTTPS 配置校验通过。
- `/etc/cron.d/library-backup`：每日运行备份；`/etc/cron.d/library-cert-renew`：每日检查续期并重载 Nginx。时间使用服务器时区。
- 初始源快照、新库备份和旧连接配置保存在本机 `backups/server-migration`（不纳入 Git，受限权限）；服务器备份在 `/opt/library/deploy/backups`。已取回一份新库备份。
- 长期异地备份尚需配置持续复制；当前异地副本为本机手动取回的备份。

- 已在独立临时数据库完成一次恢复演练，实体书数量为 2,345，临时库已删除。
- Certbot `renew --dry-run` 成功，正式续期 cron 已启用。
- 用户放行公网 TCP 443 后，公网按域名/SNI及目标 IP 验证登录页与扫码 JS 均返回 200，证书校验通过；HTTP 返回 301 到 https://lovaime.com/。本机系统 DNS 暂仍缓存旧 IP，公共解析已是新 IP。
- DNS 权威记录及公共解析已指向 `115.159.95.169`，部分客户端仍可能受旧 DNS 缓存影响。

## 公共书目采集

服务每天自动查询[商务印书馆官网新书](https://www.cp.com.cn/book/new.dhtml)、[无名图书的新书榜和周更新榜](https://www.book345.com/mcp)，以及无名图书的人民文学出版社、译林出版社、上海译文出版社、生活·读书·新知三联书店、商务印书馆、中华书局和中信出版社目录。只保存有效 ISBN、书名、作者、出版社和出版年。出版社目录采集当前列表，覆盖范围取决于来源实际展示的图书。

商务印书馆每天读取首页至多 15 个图书详情，请求间隔一秒。其余来源各自独立记录采集进度。任务还会沿用扫码的国内 ISBN 查询链，每天补查最多 10 个尚未收录的藏书 ISBN，优先补查国内 ISBN，未命中七天后再查。采集只补充公共记录的空字段。书名或出版社冲突时保留候选，供管理员在 Django 后台的 Bibliography conflicts 中复核。

先应用迁移，然后手动处理一轮并查看统计，最后启动持续采集。

```bash
mkdir -p deploy/bibliography-inbox
docker compose build web
docker compose run --rm web python manage.py migrate --noinput
docker compose run --rm bibliography python manage.py collect_bibliography --discover
docker compose up -d bibliography
docker compose logs --tail=100 bibliography
```

每批最多写入 100 个候选，写入和进度在同一事务提交。持续失败时查看容器日志和 Django 后台的 Bibliography imports。

如有额外交付的授权书目，可把 UTF-8 CSV 文件放到 `deploy/bibliography-inbox/`，或在服务器设置 `BIBLIOGRAPHY_FEED_URL` 指向 HTTPS CSV。必填列为 `isbn,title,source`，可选列为 `author,publisher,published_year`。交付本地文件时先使用 `.part` 后缀写入，完成后原子改名为 `.csv`。相同内容的文件只导入一次。

如需补充 Open Library，在服务器 `.env` 设置 `BIBLIOGRAPHY_OPEN_LIBRARY=1`，再执行 `docker compose up -d --force-recreate bibliography`。服务先处理中文 CSV，然后检查新的月度版本快照。快照会收录有中文语言标记的版本、缺少语言标记但 ISBN 属于中国大陆组的版本，以及能回补当前藏书的版本。回补随月度快照执行。快照压缩文件约 9 GB，下载前为 Docker 存储预留足够空间，文件导入完成后会清理。快照提供的作者署名可直接录入，只有作者目录编号时作者可能留空。

自动发布会用新镜像重建正在运行的采集服务。要暂停采集，可执行 `docker compose stop bibliography`。

## COS 封面

目标桶 `cover-1307828558`。在服务器 `.env` 配置 `COS_REGION`、`COS_SECRET_ID`、`COS_SECRET_KEY`；权限至少覆盖该桶 `covers/` 前缀对象的 PutObject / GetObject。无需开放整个桶或提供公开访问权限。
构建并备份后应用 `0005_edition_cover_object_key` 迁移；先保持 `COS_ENABLED=0`，执行一次 `python manage.py sync_covers`，记录成功和失败数量。真实凭据未配置前不运行批量迁移。
命令把图片校验并转为 JPEG（最长 1600×2400，下载最大 8 MB），上传成功后才保存 COS key；来源 URL 保留在数据库用于重试，但开启 COS 后不会用于页面图片加载。
HTTP 下载拒绝非公网目标及不安全协议，每次重定向重新检查；不能下载的来源需重试或人工替换，绝不将错误页当作图片保存。

迁移确认后在 `.env` 设置 `COS_ENABLED=1`，重建 web 容器，并启动持续同步 worker：

```bash
docker compose --profile covers up -d --build web covers nginx
```

页面使用本站受登录保护的 `/books/<id>/cover/` 地址，服务端从 COS 读取图片，允许私有桶且无需配置 COS 自定义域名。浏览器不再请求第三方封面，未迁移或来源已修改的封面暂显示占位符。
worker 自动扫描新增、修改及 CSV 导入产生的封面，失败在下一轮重试；日志只记录图书 ID 和错误类型，不记录密钥和签名。
图片对象按来源和内容哈希命名，可重试且不会覆盖其他图书；当前不自动删除旧对象，避免误删共享封面。数据库备份只含对象 key，COS 对象需单独保留／备份。
本地开发若启用 COS，还需以环境变量配置相同的 COS 参数。


### COS 上线记录（2026-11-03）

- 目标桶 `cover-1307828558`，地域 `ap-shanghai`，沿用用户设置的桶权限；凭据只在服务器环境中使用。
- 上传／读取验证通过，临时测试对象已清理。迁移前后均已备份数据库，生产已应用 `0005_edition_cover_object_key`。
- 历史封面 1,855 张：1,382 张已上传（含从本机补取及按精确 ISBN 补取）；473 张未取得。原来源主要返回 403 或网络不可达，未伪造替代封面。
- 未成功项清单在本机 `backups/cos-migration/unmigrated-covers.csv`，不纳入 Git。来源 URL 继续保留用于重试。
- 生产 `COS_ENABLED=1`；`covers` 容器持续处理新增／编辑／CSV 导入封面并重试失败项。每轮 8 路并发，同一不可达主机累计 3 次连接错误后本轮暂缓，下一轮重新尝试。
- 容器内 49 项测试通过；登录后封面返回 JPEG，书库页面所有图片均使用本站地址，无第三方图片 URL。
- 用户指定域名接入问题自行处理，此记录不表示域名公网拦截已经解除。


### 原始封面恢复（2026-11-03）

- 发现 book345 `/covers/<ISBN>.jpg` 对 1,249 本书返回同一占位图；另有灰色默认图。原上传成功数包含这些图片，本次改按有效图片统计。
- 提取 book345 `dbImg` 与 `doubanExtra.coverUrl`，仅接受接口 ISBN 与记录一致的数据；补取豆瓣原始图片时提供浏览器 User-Agent 与公开书目来源 Referer。
- 先后提取 1,819 条待补记录的候选地址（含 95 条原灰色默认图记录）；正常封面不覆盖，保留原来源和旧 COS 对象。
- 原 book345 来源 1,249 本中已恢复 1,206 本，43 本待补。全库 1,855 本中有效封面 1,332 本，523 本待补；两张已知占位图被排除。
- 同时核查出版社、有赞官方店、当当、三民、MegBook、Google Books、Open Library 等来源。部分来源不可达／拒绝请求；出版社精确 ISBN 商品页另补回 2 本（商品主图可能含宣传边框）。未仅凭相似书名替换。
- `lookup_wuming` 优先大图／原图字段；后台同步旧 book345 URL 时重新取原始封面地址；下载和展示都拒绝已知占位图。对超大像素图片增加显式限制。
- 本机与容器内 52 项测试通过；《1984》《崩盘》《100个句子记完7000个托福单词》登录后 COS 图片读取通过。图库只使用本站地址。
- 本机恢复记录位于 `backups/cover-recovery/`：候选 JSONL、恢复来源记录、`remaining-covers.csv` 待补清单；不纳入 Git。
- 用户要求暂不处理域名问题。持续同步恢复后按原方式运行；未找到的候选不伪造、不使用错误封面顶替。

### 临时 IP HTTPS 入口（2026-11-03）

- 地址 `https://115.159.95.169`，HTTP 自动跳转到该 IP 的 HTTPS。域名 Nginx 配置继续保留。
- `compose.override.yaml` 自动合并，给 web 增加精确 IP Host / CSRF 来源，给 Nginx 增加 `deploy/nginx.ip.conf.template`。无 DEBUG、Cookie 或 HTTPS 安全设置降级。
- 已使用 Certbot 5.9 为 IP 申请 Let's Encrypt `shortlived` 证书，证书名 `library-ip`，路径 `/etc/letsencrypt/live/library-ip/`。首次证书到期日为 2026-11-09。
- 已配置每 6 小时检查续期；`renew-cert.sh` 即使另一个证书续期失败，也会检查并重新加载 Nginx，然后保留失败退出状态。IP 证书独立 dry-run 成功。
- 公网真实 TLS 校验、登录页、静态资源、HTTP 跳转、Secure Cookie 和 CSRF 正反例均通过；IP Host 下登录后的图库及 COS 图片读取通过。
- 首次在全新服务器启用时，需先让 IP 的 80 端口 server 提供 ACME webroot，再申请证书并启用 TLS server：`docker compose run --rm certbot certonly --webroot -w /var/www/acme --ip-address 115.159.95.169 --preferred-profile shortlived --cert-name library-ip --agree-tos --register-unsafely-without-email`。
- 移除入口：把 `compose.override.yaml` 移出项目或改名为不自动加载的文件，再执行 `docker compose up -d --no-build --force-recreate web nginx`，同时移除不再需要的 `library-ip` 证书续期配置。主站与数据库不受此移除影响。


### COS 对象路径与公开直连（2026-11-03）

- 采用用户确认的公开可读桶：数据库继续保存 `cover_object_key`（`covers/...jpg` 对象路径），不新增或保存完整 COS URL 字段；`cover_url` 保留原始采集来源。
- 服务器通过 `COS_PUBLIC_BASE_URL` 拼接路径，默认根据桶名与地域生成 HTTPS COS 默认域名；可替换为已配置好的 HTTPS CDN / 自定义域名，不修改数据库。
- 页面图片 src 直接是 COS 对象 URL；旧 `/books/<id>/cover/` 入口保留登录检查后跳转，不再由 Django 读取和转发图片数据。
- 来源改变后旧 key 不匹配，仍暂显示占位符，后台重新下载／入桶；已知错误占位图继续拦截。新对象设置 `public, max-age=31536000, immutable` 缓存策略，内容哈希变化会生成新路径。
- 本地开发可用同样的公开地址读取封面，无需 COS 访问密钥；上传任务仍仅在服务器使用密钥。
- 55 项测试通过，数据库模型检查无迁移；部署后验证图库全部直连 COS、匿名读取返回图片、旧入口重定向正确。

### GitHub Actions 发布

Pull Request 构建应用和 Nginx 镜像，并运行 Django 测试与迁移检查。推送到 `main` 或在该分支手动运行工作流时，检查通过后会把该提交的源码包传到服务器构建并发布。服务器预装 Dockerfile 中的三个基础镜像，并复用当前容器里的 OCR 语言数据。服务器构建的 Python 依赖使用腾讯云 PyPI 镜像，GitHub Actions 构建使用 PyPI。修改基础镜像版本时，先在服务器预装新版本。GitHub Actions 页面可查看结果。

服务器 `/opt/library/deploy/receive-release.sh` 是专用 SSH 密钥的入口。仓库使用 `LIBRARY_DEPLOY_KEY`、`LIBRARY_DEPLOY_KNOWN_HOSTS` 和 `LIBRARY_DEPLOY_TARGET` 三个 Actions Secrets。更新入口脚本时通过服务器管理 SSH 安装新版。

每次发布保存数据库备份、执行所需迁移并检查登录页和扫码资源。发布串行执行。无数据库迁移的发布在检查失败时恢复上一版镜像和配置。执行迁移后如检查失败，结合备份和迁移记录决定回退方式。服务器 `.deployed-revision` 保存最后一次成功发布的提交。

### iOS 邮箱密码上线步骤

以下为待执行步骤。现有历史发布记录不代表此版本已部署。

1. 备份数据库并验证可恢复，保留旧镜像和配置。在隔离环境用候选版本检查 `python manage.py migrate --plan`。确认账号表迁移 `0013` 已包含，再执行 `python manage.py migrate --noinput` 应用 `0014_loginidentity_password_hash`。新增字段默认为空，无需复制 Django 密码、填充默认密码、合并用户或移动藏书。
2. 确认 HTTPS 入口覆盖客户端传入的 `X-Real-IP`，禁止绕过代理直接访问应用，关闭调试及请求正文日志。沿用现有 Django 密钥、SES 通用验证码模板和 Apple 配置，无需新服务或新密钥。避免混跑旧认证进程，完成迁移后统一切换 API 与帮助、隐私页面。
3. 检查 `GET /api/mobile/account/capabilities/` 中的 `email_password`、`email`、`apple`。在测试环境验证注册、旧账号设置密码、错误限流、重置后旧会话失效、解绑、Apple 与书库同步，再发布 iOS。旧版 App 仍可用已绑定邮箱验证码或 Apple 登录，首次邮箱注册需升级。旧用户名仅保留服务端兼容接口和网页登录。没有有效 App 会话或已绑定身份的旧用户须经人工核验恢复原账号访问，切勿按 Django 邮箱字段自动关联。
4. 回退优先保留列和数据。旧服务不支持密码登录，且可能直接替换绑定邮箱，回退时需暂时阻止更换绑定并检查身份对应关系。不要直接回滚到 `0013`，该操作会删除新密码哈希。

移动端接口均位于 `/api/mobile/account/`，以下请求使用 POST JSON。成功认证沿用现有会话响应。重新验证时传 `expected_username`，服务端核对书库归属。客户端只将会话令牌存入钥匙串。

| 路径 | 请求与行为 |
| --- | --- |
| `email/send/` | `email` 和 `purpose`。默认 `login` 沿用已有登录或绑定流程，`register` 与 `reset` 各自独立。所有用途共享发信频率和最新一条验证码，每邮箱间隔 60 秒，每小时每邮箱 8 次、每 IP 30 次。6 位随机验证码仅存 HMAC，10 分钟有效，最多尝试 5 次，验证成功即失效。 |
| `email/register/` | `email`、`code`、`password`。仅创建新邮箱身份，已绑定邮箱不能重复注册。 |
| `email/login/` | `email`、`code`。只登录已绑定账号。 |
| `email/password/` | `email`、`password`。每小时每邮箱 10 次、每 IP 60 次，包含成功尝试。错误统一返回 401，超限 429。验证码登录使用独立限额。 |
| `email/reset/` | `email`、`code`、`password`。首次设置与重置共用，仅对发码时对应的邮箱身份生效。原子更新密码、撤销该用户全部移动令牌并签发新会话。 |

`GET identities/` 新增 `has_email_password`，原 `has_password` 仍指网页密码。独立邮箱密码用 Django 默认哈希器和项目密码校验器，8 至 128 个字符，保留首尾空格，拒绝纯空白、纯数字、常见密码和与邮箱过于相似的密码。邮箱解绑同时移除其密码，Apple 身份和网页密码不受影响。

### iOS 邮箱和 Apple 登录

- 邮箱验证码使用腾讯云 SES 的 `SendEmail` API 和审核通过的模板，接入方式见下节。`MOBILE_EMAIL_ENABLED=1` 且密钥、地域、发件地址、正整数模板 ID 完整时，iOS 才显示验证码、邮箱注册及重置入口。原 `LIBRARY_SMTP_*` 不再用于发信。若计划向 Apple 隐藏邮箱发信，先在 Apple Developer 注册实际发信域名并配置 SPF、DKIM。
- 在 Apple Developer 为 iOS App ID 启用 Sign in with Apple，更新签名描述文件，创建该能力使用的密钥。填写 `LIBRARY_APPLE_CLIENT_ID`（本项目为 `site.wuminglib.mylibrary`）、Team ID、Key ID 和私钥。私钥以单行保存，换行用字面量 `\n` 表示。Apple 刷新令牌使用 Django 密钥加密，轮换密钥时应配置逗号分隔的 `DJANGO_SECRET_KEY_FALLBACKS` 供历史令牌解密。
- 数据库迁移 `0013` 只新增身份与验证表。旧账号通过有效会话或已绑定方式登录后可绑定邮箱，书库无需迁移。新版注册方式目前面向 iOS，网页继续使用原登录入口。
- 2026-11-23 已部署 `DELETE /api/mobile/account/email/unbind/` 与 `apple/unbind/`。请求须包含 `confirm=true` 且使用最近 10 分钟验证的会话；账号必须保留其他绑定方式或可用密码。Apple 解绑先撤销授权，撤销失败时保留绑定。身份信息接口增加 `has_password`，原字段保留。发布前备份已校验，新镜像 89 项测试通过，无数据库迁移，发布记录位于 `/opt/library/deploy/releases/account-ui-20261123/`。
- 2026-11-23 绑定流程调整已部署：有效登录会话可直接绑定邮箱或申请 Apple 绑定挑战，不再要求 10 分钟内重新验证当前账号。新邮箱验证码、Apple 授权及挑战的会话归属校验继续生效；解绑和注销仍要求近期验证。候选镜像 91 项测试通过，发布前备份已校验，无数据库迁移；发布记录位于 `/opt/library/deploy/releases/direct-binding-20261123/`。使用 7 天前创建的测试会话，通过线上 HTTPS 接口完成邮箱绑定。
- 在两部设备上验证新账号、旧账号绑定、不提供邮箱的 Apple 登录、登出后恢复、注销和 Apple 撤销。邮件服务缺省时已设置密码的用户仍能用邮箱密码登录。注销删除在线账号、书库和会话。加密备份的保留期与恢复后重放注销需要在公开上线前确定。

### 腾讯云邮件 API 配置（2026-11-23）

代码已从 SMTP 切换为腾讯云官方 SES Python SDK，使用 API 版本 `2020-10-02`、HTTPS 和 TC3 签名，验证码按触发类邮件发送（`TriggerType=1`）。本次代码接入不需要数据库迁移。以下为配置与部署步骤，生产启用情况见下方 2026-11-23 上线记录。

1. 在腾讯云邮件推送控制台选择服务地域，并添加发信域名。推荐独立子域名 `notify.wuminglib.site`，按该域名验证页面的实际值配置 MX、SPF、DKIM、DMARC；现有根域名的飞书邮箱记录保留。腾讯云要求避免使用已有企业邮箱域名，以免 DNS 冲突。
2. 域名通过验证后，新建发信地址，例如 `account@notify.wuminglib.site`，发件人别名为“书隅”。`LIBRARY_EMAIL_FROM` 必须与腾讯云已认证的实际发件地址一致。
3. 在同一地域的「邮件配置 → 发信模板」新建模板，名称“书隅账号验证码”，类型“HTML 富文本”，上传 UTF-8 编码的 [email-login-template.html](email-login-template.html)。摘要可填：“用于书隅 App 用户主动发起的注册、登录和绑定邮箱验证，验证码 10 分钟有效，单次使用，无营销内容。”等待审核通过后，记录模板 ID。HTML 使用表格布局、内联样式及手机字号适配，无外部图片、字体或脚本；[纯文本版本](email-login-template.txt) 保留供需要时使用。
4. 为后端创建有 SES `SendEmail` 权限的专用 CAM 凭据，将 SecretId、SecretKey 只写入服务器 `/opt/library/.env`。项目使用独立 SES 配置，不自动复用 COS 凭据。

服务器配置示例（地域和模板 ID 以控制台实际值为准，所有条件就绪后再启用开关）：

```dotenv
MOBILE_EMAIL_ENABLED=0
LIBRARY_TENCENT_SES_SECRET_ID=
LIBRARY_TENCENT_SES_SECRET_KEY=
LIBRARY_TENCENT_SES_REGION=ap-guangzhou
LIBRARY_TENCENT_SES_TEMPLATE_ID=
LIBRARY_EMAIL_FROM='书隅 <account@notify.wuminglib.site>'
```

主题由后端固定为“书隅账号验证码”。模板只有一个变量 `{{code}}`，API 参数 `TemplateData` 为 JSON 字符串，例如 `{"code":"000042"}`；验证码始终按字符串传递，保留开头的零。正文的 10 分钟有效期与服务端一致。由纯文本改为 HTML 时，后端 API 调用无需改动；将 `LIBRARY_TENCENT_SES_TEMPLATE_ID` 更新为审核通过的 HTML 模板 ID 即可，不能把占位变量替换为示例验证码后上传。已配置 `LIBRARY_SUPPORT_EMAIL` 时会作为回复地址。

部署时按前文发布流程备份、构建带有新 SDK 依赖的镜像，并更新 Compose 配置；不能仅重启旧镜像。配置齐备后设置 `MOBILE_EMAIL_ENABLED=1`，重新创建 web 并重新加载 Nginx：

```bash
docker compose up -d --no-deps --no-build --force-recreate web
docker compose exec -T nginx nginx -t
docker compose exec -T nginx nginx -s reload
```

使用真实收件邮箱验证验证码投递、注册、登录及旧账号绑定。API 返回 MessageId 仅表示接受请求，不代表最终送达；在腾讯云控制台的投递记录中核对最终结果。应用日志记录 MessageId、RequestId 或错误码，供排查使用，不记录验证码、密钥或收件地址。模板审核未通过、余额/配额不足和网络失败均向 App 返回通用 503 错误，同时作废本次验证码；接口不自动重试，也不会回退到飞书 SMTP。

官方资料：[SendEmail](https://cloud.tencent.com/document/product/1288/51034)、[发信模板](https://cloud.tencent.com/document/product/1288/55193)、[发信域名配置](https://cloud.tencent.com/document/product/1288/47454)。

### 腾讯云邮件 API 上线记录（2026-11-23）

- 已部署腾讯云 SES API 发信版本，地域 `ap-guangzhou`，发件人为 `书隅 <account@notify.wuminglib.site>`。通过腾讯云 API 确认发信域名已验证、HTML 模板 `71379`（控制台名称“登录注册”）已审核通过，模板保留一个 `{{code}}` 变量。生产能力接口返回 `email=true`、`apple=true`。
- 在原生产镜像上安装官方 SES SDK 并更新账号发信模块、配置和 Compose，保留现有公开页面、静态资源及其他服务。新镜像内 85 项测试通过，Django 检查及迁移检查通过，无数据库迁移。发布前 PostgreSQL 自定义格式备份已生成并通过 `pg_restore --list` 校验。
- 向用户此前指定的 `twoyoung04@outlook.com` 发送一封真实 HTML 验证码邮件；生产容器中 9 项检查通过，涵盖真实 API 发送、重发间隔、错误和过期验证码、注册、认证会话、单次使用、退出及会话撤销。测试数据库变更全部回滚，账号及藏书数量保持不变，测试邮件中的验证码已失效。
- 腾讯云 `GetSendEmailStatus` 返回 `SendStatus=0`、`DeliverStatus=1`，用户确认收到，邮件位于 Outlook 垃圾邮件文件夹，不能据此宣称收件箱投递已通过。进一步通过 `GetEmailIdentity` 核对 MX、SPF、2048 位 DKIM、DMARC 均为验证通过；这只是 DNS 配置检查，不等同于已检查收件方邮件头中的身份验证结果。测试消息 ID 为 `qcloudses-30-1307828558-date-20261123121822-N9qQNvg60YmZ1`。可由收件人将邮件标记为非垃圾邮件并将 `account@notify.wuminglib.site` 加入安全发件人；其他收件人的投递位置仍需单独验证。
- 服务运行、源代码哈希及容器配置传递检查通过，web 无异常重启或启动错误；登录页、公开政策页和扫码资源正常。生产代码来源为 `ebb10379964bb2830bc3297fbd42fe3f892be42c` 加本次邮件 API 变更快照，未自动推送 Git；后续 main 的 CI 发布前须合入这些后端变更，避免恢复旧 SMTP 代码。
- 发布包、来源哈希、回滚配置、备份位置及脱敏验证结果保存在服务器 `/opt/library/deploy/releases/tencent-ses-20261123/`。回滚配置包含旧环境凭据，仅限服务器受限目录保存，不提交 Git。

### 邮箱验证码上线记录（2026-11-20）

以下为飞书 SMTP 历史投递失败记录；当前腾讯云 API 的生产状态以上节为准。

- 服务器 `.env` 中的飞书 SMTP 配置已通过 TLS 连接和认证检查，发件地址为 `account@wuminglib.site`，使用 465 端口与 SSL。凭据仅保留在服务器。
- 本次仅重新创建 web 容器使环境变量生效，并重新加载 Nginx；沿用当前镜像，无需数据库迁移。初次启用后能力接口返回 `email=true`、`apple=true`；后续实际投递失败，已回退邮箱开关，当前为 `email=false`、`apple=true`，SMTP 参数保留。
- 当前镜像的 5 项账号测试通过；生产容器中在可回滚事务内验证 SMTP 接受发送、发送间隔、错误及过期验证码、新账号注册、认证会话、验证码单次使用、退出及会话失效，共 9 项检查通过。测试产生的数据库变更全部回滚，原账号和藏书数量不变；测试邮件中的验证码已失效。这些检查不代表邮件最终送达。
- 用户确认 Outlook 未收到邮件后，通过发信账号的只读 IMAP 查询到真实退信：14:18:43，原验证码被飞书出站反垃圾系统以 `912 This mail is rejected by antispam system` 拒绝投递。补充清楚的产品与测试用途、设置域名 Message-ID 后重发一封对比邮件，14:29:58 同样退信，故未将邮件格式改动部署到业务代码。需要发信域名的飞书管理员或客服排查正常验证码邮件误判，投递验证通过后再启用邮箱入口。
- 发信账号与发件地址一致，SPF 已包含飞书；未查询到 DMARC，DKIM 启用状态未确认。未把这些 DNS 情况直接认定为本次 `912` 拦截原因。飞书 CLI 当前授权身份无此发信邮箱的访问权限，退信通过服务器已配置的发信账号读取。
- 公网登录页、隐私政策、支持页、使用条款及能力接口正常；启用阶段验证无凭据访问受保护接口返回 401、非法邮箱返回 400。回退后公网能力接口确认 `email=false`、`apple=true`，邮箱发送接口返回 503「邮箱登录暂不可用」，登录页正常。
- 服务器部署记录及受限权限的旧容器环境回滚配置保存在 `/opt/library/deploy/releases/email-config-20261120-141749/`；其中回滚配置含凭据，不下载、不提交 Git。
- 两封邮件的主题、时间、Message-ID 与退信诊断已保存到上述目录的 `verification.json`，可供管理员查询收发记录。飞书说明：[常见退信报错](https://www.feishu.cn/hc/zh-CN/articles/654962037455-%E9%82%AE%E7%AE%B1%E5%B8%B8%E8%A7%81%E9%80%80%E4%BF%A1%E6%8A%A5%E9%94%99%E5%92%8C%E8%A7%A3%E5%86%B3%E6%96%B9%E6%B3%95)、[管理员查询邮件收发记录](https://www.feishu.cn/hc/zh-CN/articles/426445859340-%E7%AE%A1%E7%90%86%E5%91%98%E6%9F%A5%E8%AF%A2%E9%82%AE%E4%BB%B6%E6%94%B6%E5%8F%91%E8%AE%B0%E5%BD%95)。

### App Store 公开页面

`/privacy/`、`/support/`、`/terms/` 无需登录。公开运营者和反馈邮箱由服务器 `.env` 中的 `LIBRARY_OPERATOR_NAME`、`LIBRARY_SUPPORT_EMAIL` 配置，Compose 传给 web。修改后重建 web 容器；公开反馈收件邮箱与验证码发信服务分别配置。

2026-11-25 已将生产 `LIBRARY_SUPPORT_EMAIL` 更新为 `qian.li@wuminglib.site`，同样作为腾讯云 SES 邮件的 Reply-To。沿用当前 web 镜像，仅重新创建 web 容器并重载 Nginx；未改验证码发件人 `account@notify.wuminglib.site`。三个公开页面均通过 HTTPS 返回 200，正文和 `mailto:` 链接均为新邮箱；账号能力接口仍为 `email=true`、`apple=true`。旧环境配置仅以 600 权限保存在服务器 `/opt/library/deploy/releases/support-email-20261125/env.before`，用于回退，不下载、不提交 Git。此次没有发送验证邮件，不将配置检查视为新联系邮箱收信验证。

同日按 App 登录入口调整，同步更新帮助与隐私页面：App 仅提供邮箱验证码和 Apple 登录，已有账号可绑定后继续使用，同步说明也改为当前的登录时导入选项与登录后自动同步。以现有线上镜像为基础，只增加这两个模板文件的资源层，候选镜像内 2 项公开页面测试通过后发布并复查 HTTPS 页面。旧镜像保留为 `library-web:before-login-entry-20261125`，模板备份及发布包位于 `/opt/library/deploy/releases/login-entry-20261125/`；未更改网页原有登录、账号 API 或数据库结构。

本次上架材料与待配置项见 [ios/release/README.md](../ios/release/README.md)。源码快照部署会记录 `.deployed-release.json` 的基础提交和 SHA-256；后续 main 的 CI 发布前需合入这些变更，避免公开路由被旧代码覆盖。
