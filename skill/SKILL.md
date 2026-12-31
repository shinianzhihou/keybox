---
name: keybox
description: 安全管理与使用本地离线 KeyBox 密钥库中的 KV 密钥、分类、标签与默认环境变量映射。支持发现元数据、单命令原子批量导入项目 .env（keybox import-env，只验证一次、不重复弹窗）、写入/修改密钥（keybox set）、多环境变量零明文注入执行（keybox run，含 --category/--tag/--env-file 模板）、安全生成 .env / .dev.vars 文件（keybox dotenv，自动 0600 权限且支持自定义 Key→环境变量名映射）、按条目授权取得明文（keybox get），以及域名白名单盲代理（keybox fetch）。
---

# KeyBox（本地离线 KV 密钥管理器）

KeyBox 将所有密钥离线加密保存在 `~/.keybox/vault.enc`（AES-256-GCM），同时维护仅含元数据的索引文件 `~/.keybox/index.json`（**绝不包含任何 Value**）。统一通过命令行工具 `keybox`（`~/.local/bin/keybox`）操作。

---

## 1. 字段与参数说明（`keybox set` 常用标记）

| 参数 / 字段 | 含义 | 默认值 / 规则 | 修改已有条目时的行为 |
| :--- | :--- | :--- | :--- |
| `<KEY>` | KeyBox 内的唯一键名 | 必填；仅限字母、数字、`_`、`-`、`.`（1-128 字符），推荐 `项目名_用途`（如 `myapp_openai`） | 用于定位要更新的条目 |
| `--value <VAL>` | 密钥明文值 | 新增时与 `--value-stdin` 二选一 | 传入则覆盖原值；**不传则保留原值** |
| `--value-stdin` | 从标准输入读取密钥值（自动去掉末尾换行） | **推荐**，避免明文进入 shell 历史或上下文 | 传入则覆盖原值 |
| `--env-name <ENV_VAR>` | 默认环境变量名（代码读取的变量名） | 留空时默认等于 `<KEY>`；需符合环境变量命名规则（字母或 `_` 开头，含字母/数字/`_`） | 传入则更新默认环境变量名；传 `""` 可清空恢复默认 |
| `--category <分类>` | 单值分类（**推荐直接填项目名**，如 `my-app`） | 空字符串；方便后续用 `--category my-app` 一键批量注入或生成 `.env` | 传入则覆盖原分类 |
| `--tag <标签>` | 多值标签，**可重复传入**（如 `--tag dev --tag api`） | 空列表；自动去重 | **传入后会整体替换原有标签列表**（先 `keybox info` 查看再合并传回） |
| `--note <备注>` | 备注说明（用途、环境、过期时间、权限范围等） | 空字符串 | 传入则覆盖原备注 |
| `--agent-enabled` / `--no-agent` | 是否允许 Agent 通过 `run` / `fetch` / `dotenv` 使用该密钥 | **新建默认关闭 (`false`)**；要让 Agent 后续可用必须显式加 `--agent-enabled` | 可切换开关 |
| `--allow-plain` / `--no-plain` | 是否允许 `keybox get` 读取明文 | **默认关闭 (`false`)**；高危密钥保持关闭，仅普通配置或测试键按需开启 | 可切换开关 |
| `--domain <域名>` | `keybox fetch` 允许发送的目标域名白名单，**可重复传入**（支持 `*.example.com`） | 空列表（留空时 `keybox fetch` 默认拒绝） | **传入后会整体替换原有域名列表** |
| `--require-approval` / `--no-approval` | 每次调用时是否弹窗 / Touch ID 人工审批 | **默认关闭 (`false`)**；生产环境或高额度密钥建议开启 | 可切换开关 |

> **保护规则**：若某个已存在的条目当前是 `agentEnabled: false`（未开放给 Agent），`keybox set` 会出于安全原因**拒绝覆盖**，需用户在 `KeyBox.app` 中手动管理或先开启允许 Agent 访问。

---

## 2. 发现与查询元数据（不含明文）

在修改或批量写入前，先查看已有条目的命名、分类、标签和环境变量映射：

```bash
# 查看已开放给 Agent 的全部密钥（含 envName、category、tags、allowedDomains、allowPlainRead）
keybox list --agent-only --json

# 按分类（项目）或标签筛选
keybox list --category my-app --agent-only --json
keybox list --tag dev --agent-only --json

# 查看单条密钥完整元数据与权限（修改 --tag / --domain 前建议先查）
keybox info myapp_openai --json

# 查看所有分类与标签统计
keybox categories
keybox tags
```

---

## 3. 多环境变量实战：把整个项目的密钥写入 KeyBox

### 方式 A：逐条写入多个密钥（统一归类到项目名 `my-app`）

```bash
# 1. OpenAI Key：代码读 OPENAI_API_KEY，允许盲代理访问 api.openai.com
printf '%s' "$OPENAI_VAL" | keybox set myapp_openai \
  --value-stdin \
  --env-name OPENAI_API_KEY \
  --category my-app \
  --tag dev --tag ai --tag api \
  --note "my-app 开发环境 OpenAI Key" \
  --agent-enabled \
  --domain api.openai.com

# 2. 数据库连接串：代码读 DATABASE_URL，禁止明文读取
printf '%s' "$DB_VAL" | keybox set myapp_db \
  --value-stdin \
  --env-name DATABASE_URL \
  --category my-app \
  --tag dev --tag db \
  --note "my-app 开发数据库" \
  --agent-enabled \
  --no-plain

# 3. 第三方 Webhook 密钥：代码读 STRIPE_WEBHOOK_SECRET，每次调用需审批
printf '%s' "$STRIPE_WH_VAL" | keybox set myapp_stripe_webhook \
  --value-stdin \
  --env-name STRIPE_WEBHOOK_SECRET \
  --category my-app \
  --tag prod --tag payment \
  --agent-enabled \
  --require-approval \
  --domain api.stripe.com
```

### 方式 B：一键原子批量导入项目已有 `.env` / `.dev.vars`（**最推荐！**）

当用户要求“把我项目里的 `.env` / `.dev.vars` 密钥都导入 KeyBox”时，**首选 `keybox import-env` 一条命令完成**（只解密和保存一次，**绝不会循环弹几十次 Touch ID**，且明文全程不进入 Agent 对话上下文）：

```bash
# 一键导入 .env 到指定分类，自动设置前缀与 envName，并顺手生成无明文模板 .env.tpl
keybox import-env .env \
  --category my-app \
  --prefix myapp_ \
  --tag dev \
  --agent-enabled \
  --no-plain \
  --generate-template .env.tpl
```

> 说明：若已存在同名 Key 且该条目当前 `agentEnabled: false`（未开放给 Agent），`import-env` 会自动跳过并提示，不会覆盖私有密钥。

### 增量修改已有密钥的字段或标记

```bash
# 只改默认环境变量名和备注（不传 --value，原密钥值保持不变）
keybox set myapp_openai \
  --env-name OPENAI_API_KEY \
  --note "已切换为新版测试项目 Key"

# 修改标签或域名白名单（注意：会整体替换列表，记得带上需要保留的原有项）
keybox set myapp_openai \
  --tag dev --tag ai --tag billing \
  --domain api.openai.com --domain *.openai.com

# 调整安全权限（例如开启审批，或关闭明文读取）
keybox set myapp_stripe_webhook --require-approval --no-plain
```

> 若提示密钥库未创建，可先运行 `keybox init`（或在 `KeyBox.app` 桌面端创建主密码库）。

---

## 4. 多环境变量在代码里使用（推荐：`keybox run` 盲注，不落盘）

业务代码只需按标准方式读取环境变量（如 `process.env.OPENAI_API_KEY`、`os.environ["DATABASE_URL"]`），启动时用 `keybox run` 注入：

```bash
# 1. 最省事：按分类（项目名）一键注入该项目下全部 agentEnabled=true 的密钥
#    每个密钥自动使用自己设置的 --env-name
keybox run --category my-app -- npm run dev

# 2. 按标签批量注入（例如只注入 dev 环境）
keybox run --tag dev -- python3 main.py

# 3. 显式注入多个 --key（各自使用默认 envName）
keybox run \
  --key myapp_openai \
  --key myapp_db \
  -- npm run dev

# 4. 临时覆盖映射：同时把多个 key 映射成代码需要的自定义环境变量名
keybox run \
  --env OPENAI_API_KEY=myapp_openai \
  --env PRIMARY_DB_URL=myapp_db \
  --env WEBHOOK_SECRET=myapp_stripe_webhook \
  -- python3 server.py

# 5. 使用模板文件 .env.tpl（含多个 VAR={{KEY}} 与普通配置）一键盲注，不生成明文 .env
keybox run --env-file .env.tpl -- npm run dev
```

- `--category`、`--tag`、`--key`、`--env` 可以组合使用（取**并集**），同名环境变量以**后传者为准**。
- 所有子进程 stdout / stderr 与审计日志中的密钥（原文 / URL 编码 / Base64 编码）都会自动脱敏为 `[REDACTED:<KEY>]`。

---

## 5. 多环境变量生成 `.env` / `.dev.vars` 文件（`keybox dotenv`）

当项目或框架强制要求读取 `.env` / `.dev.vars` 文件时，使用 `keybox dotenv` 在本地直接生成（**权限自动设为 `0600`，明文绝不打印到终端或进入 Agent 上下文**）：

```bash
# 1. 自定义多个 Key -> 目标环境变量名 的映射
keybox dotenv -o .env \
  --map OPENAI_API_KEY=myapp_openai \
  --map DATABASE_URL=myapp_db \
  --map STRIPE_WEBHOOK_SECRET=myapp_stripe_webhook

# 2. 按项目分类一键生成（使用各自默认 envName），并无损合并已有 .env（保留注释与非密钥变量）
keybox dotenv -o .env --category my-app --merge

# 3. 组合筛选：按标签 + 额外指定 key + 临时映射覆盖，写入 .dev.vars
keybox dotenv -o .dev.vars \
  --tag dev \
  --key myapp_openai \
  --map ALT_DB_URL=myapp_db \
  --merge

# 4. 根据无明文模板 .env.tpl 渲染生成 .env（推荐配合 Git 提交 .env.tpl，忽略 .env）
keybox dotenv -i .env.tpl -o .env
```

> **安全提醒**：生成 `.env` / `.dev.vars` 后，**严禁**再使用文件读取工具读取其内容；同时务必确认目标文件已在 `.gitignore` 中。

---

## 6. 其他调用方式速查

### HTTP API 盲代理（`keybox fetch`，调用第三方 API 首选）
```bash
# 多密钥占位符示例：URL、Header、Body 中均可用 {{KEY}}
keybox fetch "https://api.openai.com/v1/models" \
  --key myapp_openai \
  --header "Authorization: Bearer {{myapp_openai}}"

keybox fetch "https://api.example.com/v1/items" \
  --method POST \
  --key example_api \
  --header "Authorization: Bearer {{example_api}}" \
  --header "Content-Type: application/json" \
  --data '{"name":"demo"}'
```

### 按条目授权直接取得明文（`keybox get`）
仅适用于在 `KeyBox.app` 中显式开启 **「允许 Agent 读取明文（keybox get）」**（`--allow-plain`）的低风险配置 / 测试键：
```bash
keybox get test_key
```

### 查看本地审计日志
```bash
keybox audit --tail 20
```

---

## 7. 安全红线与常见问题

- **严禁**直接读取 `~/.keybox/vault.enc`，或读取由 `keybox dotenv` 生成的 `.env` / `.dev.vars` 明文内容。
- **严禁**把 `.env` 文件里的明文直接贴进对话；批量导入旧项目密钥时务必使用 `--value-stdin` 本地脚本管道。
- 高危凭证（生产 API Key、云服务 Token、数据库密码）应保持 `allowPlainRead` **关闭**，只用 `keybox run`、`keybox fetch` 或 `keybox dotenv`（且生成后不读内容）。
- 若 `keybox set` 提示“未开放给 Agent，不允许覆盖”，请让用户在 `KeyBox.app` 中手动修改或开启该条目的 Agent 访问开关。
- 若 `keybox get` 被拒绝，改用 `keybox run` / `keybox fetch` 盲注，或请用户在 `KeyBox.app` 中开启明文读取开关。
- 若在非交互终端中提示密钥库未解锁，请用户先打开并解锁 `KeyBox.app`（或在设置中启用 Touch ID 辅助解锁）后重试。
