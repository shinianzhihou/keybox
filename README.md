# KeyBox — 本地离线 KV 密钥管理器（带中文 Agent Skill）

KeyBox 是一个极轻量、**100% 本地离线、零第三方依赖**的 macOS 原生 SwiftUI 密钥管理器，用于安全管理 KV 密钥、分类、标签与默认环境变量映射，并通过 `keybox` CLI 与中文 `SKILL.md` 让其他 AI Agent 安全地**传入、查询、注入环境变量、生成 `.env` 文件、盲代理请求**或（仅限按条目授权时）**取得明文值**。

## 核心能力

- **纯本地离线加密存储**：所有密钥明文仅加密保存在 `~/.keybox/vault.enc`（权限 `0600`），采用苹果系统 `CryptoKit` 的 **AES-256-GCM** + **PBKDF2-HMAC-SHA256 (600,000 次迭代)**。
- **元数据与密文分离**：`~/.keybox/index.json` 仅保存 Key 名称、默认环境变量名、分类、标签、备注与 Agent 策略，**绝不包含任何 Value**。
- **默认环境变量映射 (`envName`)**：在 GUI 或 CLI（`--env-name`）中为任意 Key 指定默认环境变量名，代码直接读标准环境变量即可，`keybox run` / `keybox dotenv` 自动使用该映射。
- **安全生成 `.env` 文件**：GUI（侧边栏「生成 .env」）与 CLI（`keybox dotenv`）均支持自定义 `ENV=KEY` 映射、按分类/标签批量选择、模板渲染（`-i .env.tpl`）及无损合并（`--merge`），输出文件自动设为 `0600` 且不向 Agent 返回明文。
- **零明文盲注 + 按条目可选明文读取**：
  - `keybox run`：支持 `--key`、`--env ENV=KEY`、`--category`、`--tag` 与 `--env-file .env.tpl` 盲注，stdout/stderr/audit 自动脱敏。
  - `keybox fetch`：校验 HTTPS 与**域名白名单**（含重定向拦截），内存替换 `{{KEY}}` 后代发请求，响应自动脱敏。
  - `keybox set`：写入/更新 KV（默认禁止覆盖未开放给 Agent 的受保护条目）。
  - `keybox get`：默认**禁止**；仅对显式开启 `allowPlainRead`（`--allow-plain`）的条目放行。
- **桌面菜单栏常驻**：关窗不退出（顶部菜单栏图标显示解锁/锁定状态），`broker.sock` 持续在线，Agent 高频调用零重复弹窗；休眠/锁屏自动锁定、无操作定时锁定（默认 1 小时，可配置）。
- **单命令原子批量导入 & 批量管理**：GUI「导入 .env」/「批量管理」及 CLI `keybox import-env` 一条命令完成整个项目的导入并可选生成无明文 `.env.tpl`。
- **本地 Unix Socket 代理 & 可选 Touch ID**：仅在 `KeyBox.app` 解锁期间监听 `~/.keybox/broker.sock`（`0600`，`getpeereid` 强校验 UID，零 TCP 端口）；主密码解锁自动刷新钥匙串 ACL。

## 常用 CLI 命令

```bash
keybox init
keybox import-env .env --category my-app --prefix myapp_ --tag dev --agent-enabled --generate-template .env.tpl
keybox set test_key --value test_values --env-name MY_APP_SECRET --category 测试 --tag demo --agent-enabled --allow-plain
keybox run --category my-app -- npm run dev
keybox run --env-file .env.tpl -- npm run dev
keybox dotenv -o .env --map CUSTOM_VAR=test_key
keybox dotenv -o .env --category 测试 --merge
keybox fetch "https://api.openai.com/v1/models" --key openai_dev --header "Authorization: Bearer {{openai_dev}}"
keybox audit --tail 20
```

## 分享给他人使用（开箱即用）

`SKILL.md` 已直接内置在 `KeyBox.app/Contents/Resources/SKILL.md` 中，**只需把 `/Applications/KeyBox.app` 发给别人**，对方无需单独复制 Skill 或运行脚本：
1. 将 `KeyBox.app` 拖入「应用程序」并打开（解锁页底部、主界面顶部工具栏或菜单栏均有 **「安装 Agent Skill 与 CLI」** 入口）。
2. 点击 **「一键安装全部」**，自动创建 `~/.local/bin/keybox` 并把中文 Skill 写入本机所有已检测的 Agent 目录（Antigravity、Claude Code、Codex、`.agents`、Cursor），也支持手动选择任意自定义目录。

命令行也可以直接执行：`keybox install-skill --status` 或 `keybox install-skill --all`。

## 构建与重新安装

```bash
git clone https://github.com/shinianzhihou/keybox.git
cd keybox
swift test
./scripts/build_and_install.sh
```
