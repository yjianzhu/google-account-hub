# Google OAuth 客户端配置指引（Phase 0 · 个人自用版）

本指引帮助你在自己的 Google Cloud 项目中创建一个 **Desktop app** OAuth 客户端，以用于 Google Account Hub 的只读 Drive 容量查询与多账号身份验证。

> **核心目标**：使用 Non-Sensitive Scope（`drive.appdata`，次选 `drive.file`）并将应用设为 **In Production**，从而**避免 Testing 模式 7 天强制过期**，同时避免 Restricted Scope 的未验证拦截。

---

## 步骤 1：创建或选择一个自用 GCP 项目

1. 打开 [Google Cloud Console](https://console.cloud.google.com/)（使用你最常用的主 Google 账号即可；一个项目创建的 OAuth 客户端可供你名下**所有**其他 Google 账号授权）。
2. 新建一个项目（例如命名为 `google-account-hub-local`），或选择一个已有闲置项目。
3. **不需要绑定结算账号**，也不需要开启付费服务；Drive API 基础只读查询免费。

## 步骤 2：启用 Google Drive API

1. 左侧菜单进入 **APIs & Services → Library**（API 和服务 → 库）。
2. 搜索 **`Google Drive API`**，点击进入并点击 **Enable（启用）**。

## 步骤 3：配置 OAuth Consent Screen（Google Auth Platform）

1. 左侧菜单进入 **Google Auth Platform**（旧版入口为 **APIs & Services → OAuth consent screen**）。
2. 点击 **Get Started / 配置同意屏幕**：
   - **App name**：`Google Account Hub`
   - **User support email**：填写你的主邮箱
   - **Audience（受众群体）**：选择 **External（外部）**（个人 `@gmail.com` 账号只能选 External）
   - **Developer contact email**：填写你的主邮箱
   - 完成保存。
3. 进入 **Data Access（数据访问 / Scopes）** → 点击 **Add or Remove Scopes**：
   - 勾选以下 **Non-Sensitive** 权限（不要勾选 Restricted 级别的 `drive.metadata.readonly` 或 `drive.readonly`）：
     - `openid`
     - `.../auth/userinfo.email`
     - `.../auth/userinfo.profile`
     - `https://www.googleapis.com/auth/drive.appdata`
     - （可选备选对照）`https://www.googleapis.com/auth/drive.file`
   - 点击 **Update** 并 **Save**。
4. 进入 **Audience（受众群体）** → 将 **Publishing status（发布状态）** 从 **Testing** 点击切换为 **Publish App（In Production）**：
   - 弹窗询问确认时直接确认即可；**不需要**点击 “Submit for Verification / 提交验证”。
   - 说明：纯 Non-Sensitive Scope 下切 `In Production` 供个人多账号自用，可彻底消除 Testing 模式 7 天 Refresh Token 失效的限制。

## 步骤 4：创建 Desktop App OAuth Client 并下载 JSON

1. 进入 **Clients（客户端）**（旧版为 **APIs & Services → Credentials**）。
2. 点击 **Create Client / 创建凭据 → OAuth client ID**：
   - **Application type（应用类型）**：务必选择 **`Desktop app`（桌面应用）**（切勿选 Web application！）。
   - **Name**：`GoogleAccountHub-macOS`
3. 创建完成后，点击 **Download JSON**，将下载的文件保存到安全位置（例如 `~/Downloads/client_secret_xxx.json` 或本项目根目录——`.gitignore` 已屏蔽 `client_secret*.json`，但**切勿手动 `git add -f` 提交它**）。

---

## 步骤 5：运行 Phase 0 双账号实测验证

在终端中进入项目目录 `/Users/yjianzhu/Desktop/vibe_coding/google_hub`，运行：

```bash
swift run gahub-phase0 verify \
  --credentials ~/Downloads/client_secret_你的文件名.json \
  --accounts 2 \
  --scope appdata
```

执行流程说明：
1. 工具会自动拉起你的系统默认浏览器并弹出 Google 账号选择页（`prompt=select_account consent`）。
2. **第 1 次**选择你的 **Google 账号 #1** 并点击允许；看到浏览器提示“授权已完成”后关闭标签页，终端会打印脱敏后的 `sub` 指纹、邮箱、`Refresh Token: YES`、`Refresh Verified: YES` 以及真实 Drive 容量。
3. 紧接着浏览器会自动打开第 2 次授权，选择你的 **Google 账号 #2** 完成授权。
4. 完成后终端会自动执行 **Multi-Account Anti-Mix-Up Audit**，确认两个账号的 `sub` 指纹与邮箱完全独立、互不串号。

### 如果 `drive.appdata` 出现权限不足（对照备选测试）

如果实测发现 `drive.appdata` 调用 `about.get` 返回 403，请立即用同为 Non-Sensitive 的 `drive.file` 复测：

```bash
swift run gahub-phase0 verify \
  --credentials ~/Downloads/client_secret_你的文件名.json \
  --accounts 2 \
  --scope file
```

> 实测完成后，请将脱敏后的结论（仅结论与状态，不要粘贴任何 Token）填入 [data-sources.md](data-sources.md)，即可正式进入 **V0.1 原生 macOS App 开发**。
