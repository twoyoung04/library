# 审核说明

更新日期：2026-11-25。联系邮箱：qian.li@wuminglib.site。

## 可复制到 App Review Notes

Shuyu (书隅) is a personal inventory tool for physical books. It does not distribute e-books, offer full book text, or provide an online reading service.

The app opens directly into a local library. No account is required to add, search, edit, delete, import or export local books. Camera access is requested only when the scanner is opened. ISBN recognition from camera frames and selected photos runs on the device; original images are not uploaded.

To try the main flow:
1. Tap the barcode button on the Library tab (书库).
2. Scan a physical book, choose a photo, or use Manual ISBN (手动输入). On the empty library screen, Manual Entry (手动录入) also works without a camera.
3. Save a book. The scanner supports continuous scanning, a session history and undo. Metadata availability depends on the ISBN data sources; manual entry remains available.
4. Open a book to edit its title, tags, location, reading status and notes.
5. Settings (设置) > Advanced (高级) provides JSON export/import.

Cloud sync is optional. Settings > Account (账号) > Log In (登录) offers email and password, email verification code, and Sign in with Apple. To register by email, select 注册账号, request a code, enter it and set a password. Existing users with a linked email can select 设置或重置密码 and verify their email to set or reset their app password. Legacy username sign-in is unavailable in the app. On the login screen, users can choose whether to include local guest books using Also Import Local Books (同时导入本机藏书). After login, the account library syncs automatically; automatic sync can be managed in Settings > Sync (同步).

After login, Settings > Account > Login Methods (登录方式) shows Email (邮箱) and Apple binding status. An unbound method can be linked directly after verifying the new email or authorizing Apple. Unbinding may require recent verification and is allowed only if the other app sign-in method remains linked. Unbinding preserves the account and its books; it does not delete the account.

Account deletion: Settings > Account > Delete Account (注销账号). Reauthentication may be required. Deletion removes the online account, private library and sessions; linked Apple authorization is revoked before reporting success. The current device's account cache is removed. The separate local guest library and independently exported files are retained.

Privacy policy: https://wuminglib.site/privacy/
Support: https://wuminglib.site/support/
Contact: qian.li@wuminglib.site

There are no advertisements, in-app purchases or subscriptions in this version.

## 必须由开发者在提交前补充的私密字段

- App Review 联系人姓名：李钱；联系邮箱：qian.li@wuminglib.site。
- 联系电话：填你能接听的真实电话，勿放入 Git。
- 本机书库主流程无需账号。审核员可用自己的 Apple 登录或验证邮箱并设置密码创建测试账号，验证云同步；不要提供 App 内已无法使用的旧用户名/密码凭据。
- 提交前用专用测试账号走通邮箱/Apple 登录、双设备同步、重新验证、解绑最后一种方式被阻止、注销。注销测试会删除该测试账号。若 Apple 要求额外演示方式，按后台要求补充，本次未添加绕过身份验证的演示入口。
- 如改用 Apple 登录来验证云端功能，在提交前确认 Apple 真机流程；不能把“服务端凭据存在”当作端到端验证通过。
- 中国大陆备案资料在 App Information 中填写，必须与备案主体和 App 元数据一致。
