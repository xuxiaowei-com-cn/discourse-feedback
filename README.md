# discourse-feedback

论坛坞（ForumDock）App 的**应用内反馈**服务端。App 在「我的 → 关于 → 问题反馈」里提交文字反馈，并自动附带版本号、平台与应用标识（只读展示，用户不能修改）；插件校验论坛已配置的人机验证，然后通过 CNB OpenAPI 创建**私密议题**，并按配置私信管理员。

- 反馈数据**不保存在 Discourse**：不建表、不写 PluginStore、不创建公开话题。
- Discourse 侧唯一可能写入的是可选的私信通知（只含议题名称与地址）。
- 目前只支持 CNB 平台；`feedback_platform` 预留了多平台枚举。

## 环境要求

| 依赖 | 说明 |
|--|--|
| Discourse | 3.2 及以上 |
| `discourse-captcha` | 需要人机验证时启用，并配置 hCaptcha / reCAPTCHA v2 / v3 之一 |
| CNB | 一个仓库 + 一把具备 `repo-issue:rw` 权限的访问令牌；仓库里预先创建 `iOS`、`Android`、`Harmony` 三个标签 |

## 安装

把本仓库放进论坛的 `plugins/` 目录（或加进容器的插件列表），然后重建：

```bash
cd /var/discourse
./launcher rebuild app
```

启用插件后，在「管理 → 插件」里设置：

| 设置 | 默认 | 说明 |
|--|--|--|
| `feedback_enabled` | 开 | 总开关 |
| `feedback_require_captcha` | 开 | 提交前要求论坛验证码 |
| `feedback_platform` | `cnb` | 目前只有 cnb.cool |
| `feedback_cnb_repo` | 空 | 例如 `xuxiaowei.io/discourse-app-release` |
| `feedback_cnb_token` | 空 | `repo-issue:rw`，只存服务端 |
| `feedback_receipt_secret` | 空 | receipt 的 HMAC 密钥；留空时回退使用 CNB token |
| `feedback_cnb_api_url` | `https://api.cnb.cool` | OpenAPI 根地址 |
| `feedback_cnb_web_url` | `https://cnb.cool` | 拼议题地址 |
| `feedback_cnb_issue_private` | 开 | 创建 `invisible: true` 的私密议题 |
| `feedback_notify_enabled` | 开 | 议题创建后发私信 |
| `feedback_notify_users` | 空 | 自定义用户名，逗号或换行分隔 |
| `feedback_notify_groups` | 空 | 直接选择 Discourse 用户组（group_list，存组 ID） |
| `feedback_notify_admins` | 开 | 同时通知全部管理员 |
| `feedback_timezone` | `Asia/Shanghai` | 反馈时间使用的 IANA 时区（默认中国时区） |
| `feedback_flags` | `bug:缺陷问题\|feature:功能建议\|child:涉及儿童\|sexual:涉及色情\|political:涉及政治\|other:其他` | App 勾选项，`key:标签`，多项用 `\|` 分隔 |
| `feedback_contact_max_length` | 120 | 联系方式最大字符数 |
| `feedback_min_length` | 5 | 正文最少字符数 |
| `feedback_max_length` | 2000 | 正文最多字符数 |
| `feedback_ip_rate_limit` | 10 | 每 IP 每小时 |
| `feedback_user_rate_limit` | 5 | 每登录账号每小时 |
| `feedback_status_rate_limit` | 60 | 每 IP 每小时状态查询次数 |

> 私密议题只有仓库成员能看：请把需要处理反馈的管理员 / 版主加入 CNB 仓库。

## 接口

### `GET /feedback/config`

公开配置，不含 token / secret：

```json
{
  "enabled": true,
  "require_captcha": true,
  "captcha_available": true,
  "captcha_provider": "hcaptcha",
  "captcha_site_key": "...",
  "captcha_path": "/feedback/captcha",
  "min_length": 5,
  "max_length": 2000,
  "contact_max_length": 120
}
```

### `GET /feedback/captcha`

从论坛域名加载的验证码 HTML。App 用 WebView 打开，页面通过 `window.arkTsBridge` 的 `onToken` / `onError` 回调把结果交回客户端。必须从论坛域名加载，否则 hCaptcha / reCAPTCHA 会拒绝 `file://` origin。

### `POST /feedback`

表单编码：

```text
feedback_content=...&feedback_contact=...&captcha_token=...&feedback_flags=bug,feature&app_version=...&app_platform=...&app_id=...&app_install_channel=...&app_locale=...
```

成功：

```json
{"success": true, "issue_number": "3", "receipt": "…"}
```

`receipt` 是服务端用插件配置的 `feedback_receipt_secret`（留空时回退 CNB token）对议题编号做的
HMAC 截断值；App 保存它，之后查询状态时必须带上，避免按连续编号枚举别人的反馈。修改该密钥后，
旧 receipt 会失效，App 需要重新提交反馈才能获得新凭据。

### `GET /feedback/issues/{编号}?receipt=…`

查询处理结果。只返回状态与议题标签（名称 + 颜色），不返回标题、正文、作者或评论：

```json
{
  "success": true,
  "issue": {
    "number": "3",
    "state": "open",
    "state_reason": "open",
    "created_at": "2026-12-08T11:45:48Z",
    "updated_at": "2026-12-08T12:00:00Z",
    "closed_at": "",
    "labels": [{"name": "修复中", "color": "#FB8C00", "description": ""}]
  }
}
```

编号不存在或 receipt 无效统一返回 404 `feedback.status_not_found`；每 IP 每小时最多
`feedback_status_rate_limit` 次（默认 60）。处理结果由 CNB 议题标签表达，App 按标签颜色显示。
建议在仓库维护。`缺陷问题` / `功能建议` / `其他` 由表单勾选后自动附加；状态标签由管理员在 CNB 上贴 / 改：

| 标签 | 建议颜色 | 含义 |
|--|--|--|
| `缺陷问题` | `#D32F2F` | 缺陷 / 功能异常（表单勾选后自动附加） |
| `功能建议` | `#1976D2` | 新功能 / 改进建议（表单勾选后自动附加） |
| `确认` | `#1E88E5` | 已确认问题 |
| `修复中` | `#FB8C00` | 正在处理 |
| `已修复` | `#2E7D32` | 已修复 / 已处理 |
| `不修复` | `#C62828` | 不处理 / 无法复现 |
| `需要信息` | `#8E24AA` | 需要补充信息 |
| `涉及儿童` | `#FF0000` | 儿童安全相关，优先处理（表单勾选后自动附加） |
| `涉及色情` | `#FF0000` | 色情 / 低俗内容（表单勾选后自动附加） |
| `涉及政治` | `#FF0000` | 政治相关内容（表单勾选后自动附加） |
| `其他` | `#757575` | 其他类型反馈（表单勾选后自动附加） |

用具备 `repo-notes:rw` 的 CNB token 一次性创建这些标签（已存在会报错，可忽略）：

```bash
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 缺陷问题 --color D32F2F
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 功能建议 --color 1976D2
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 确认 --color 1E88E5
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 修复中 --color FB8C00
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 已修复 --color 2E7D32
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 不修复 --color C62828
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 需要信息 --color 8E24AA
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 涉及儿童 --color FF0000
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 涉及色情 --color FF0000
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 涉及政治 --color FF0000
cnb repo-labels post-label --repo xuxiaowei.io/discourse-app-release --name 其他 --color 757575
```

失败：

```json
{"success": false, "error": "feedback.captcha_failed"}
```

| 错误码 | HTTP | 说明 |
|--|--|--|
| `feedback.disabled` | 503 | 插件总开关关闭 |
| `feedback.content_blank` / `content_too_short` / `content_too_long` | 422 | 正文长度不合法 |
| `feedback.contact_too_long` | 422 | 联系方式超长 |
| `feedback.captcha_failed` | 422 | 验证码失败 |
| `feedback.captcha_not_configured` | 503 | 打开验证码开关但论坛没配好 |
| `feedback.captcha_unavailable` | 503 | 验证码服务不可用 |
| `feedback.rate_limited` | 429 | 提交 / 查询过于频繁 |
| `feedback.status_not_found` | 404 | 议题不存在，或查询 receipt 无效 |
| `feedback.delivery_not_configured` | 503 | CNB 仓库 / token 未配置 |
| `feedback.delivery_unauthorized` | 502 | CNB token 无效或权限不足 |
| `feedback.delivery_failed` | 502 | CNB 拒绝创建 |
| `feedback.delivery_unavailable` | 503 | CNB 超时 / 5xx |

## CNB 议题

```http
POST https://api.cnb.cool/{repo}/-/issues
Authorization: <token>
Accept: application/vnd.cnb.api+json
Content-Type: application/json

{"title":"【App 反馈】...","body":"...","invisible":true,"labels":["Harmony"]}
```

议题地址由 `feedback_cnb_web_url` + 仓库 + 编号拼出，例如：

```text
https://cnb.cool/xuxiaowei.io/discourse-app-release/-/issues/3
```

正文的「时间」按 `feedback_timezone` 格式化（默认 `Asia/Shanghai`，带 `+0800` 偏移）；正文还包含论坛、用户（登录时）、联系方式（选填）、版本、平台、应用标识、安装渠道、语言与 `feedback_flags` 配置的每个勾选项「是/否」，以及用户原文。按 `app_platform` 自动附加同名平台标签 `iOS` / `Android` / `Harmony`（仓库需预先创建这三个标签）；勾选任一项时按配置的标签名附加同名标签（仓库需预先创建，建议颜色见上表）。CNB token 只在服务端读取，绝不返回给客户端。

## 私信通知

创建议题成功后，按 `feedback_notify_users`、`feedback_notify_groups`、`feedback_notify_admins` 三个来源收集收件人，按 user id 去重，每个唯一用户单独收到一条私信：

```text
议题名称：{title}
议题地址：{url}
```

- 同一个人同时出现在用户、群组、管理员里，只收一条。
- 某个收件人私信失败只记日志，不影响反馈提交成功。
- 私信不含反馈正文与联系方式。

## 隐私

- `feedback_content`、`feedback_contact`、`captcha_token` 已加入 Rails `filter_parameters`，不会出现在请求日志里。
- 反馈正文只存在 CNB 私密议题；启用私信时，议题名称与地址会进入管理员私信。
- 不新增数据库表、不写 PluginStore、不创建公开话题。
- 需要验证码时，验证码页从论坛域名加载，组件由 hCaptcha / Google reCAPTCHA 提供；插件只做服务端校验，不保存验证码 token。

## 开发与测试

仓库只包含插件代码；测试需要 Discourse 的测试环境：

```bash
# 在 Discourse 源码目录中把本插件链接到 plugins/
ln -s /path/to/discourse-feedback plugins/discourse-feedback
RAILS_ENV=test bundle exec rspec plugins/discourse-feedback/spec
```

`spec/lib` 覆盖议题格式、CNB 请求与收件人去重；`spec/requests` 覆盖接口状态码与错误映射。CNB 调用在测试里用 WebMock / stub 替换，不会产生真实议题。

## 排查

| 现象 | 处理 |
|--|--|
| `/feedback/config` 404 | 插件未安装 / 未启用，或论坛未重建 |
| 提交返回 `delivery_unauthorized` | token 无 `repo-issue:rw`，或 token 绑定的仓库不是 `feedback_cnb_repo` |
| 提交返回 `captcha_not_configured` | 启用 `discourse-captcha` 并配置服务商与密钥，或关闭 `feedback_require_captcha` |
| 议题创建成功但管理员没收到私信 | 检查三个通知来源、用户名 / 群组名是否存在，以及管理员是否关闭了私信 |
| 管理员打不开私密议题 | 把该管理员加入 CNB 仓库成员 |
