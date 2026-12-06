# CLAUDE.md

> 这个文件是 Claude Code 的项目说明书。开始任何任务前都要先读一遍。

## Before starting any task

1. Read `CLAUDE.md`（本文件）
2. Read `PROJECT_STATUS.md`
3. Review the current project structure
4. Understand the existing implementation before making changes

---

## 项目概述

**fb-booking-andy-auto** — Andy Auto AC Regas 的预约自动化系统。

- **Facebook Messenger / iMessage 关键词触发**（`Booking confirmed` / `updated` / `cancelled` 等 5 个开头）
- Worker 读对话 → AI 整理 → 写入 iCloud 日历（CalDAV）→ 自动回复客人 → Bark 推送管理员
- 衍生的 CRM 打印页（`/print`）、车型冷媒数据库（`/vehicles`）、月年收入报表（`/report`）

详细业务说明看 [README.md](./README.md)；设计决策和时间线看 [docs/HISTORY.md](./docs/HISTORY.md)。

## 架构

```
Cloudflare Worker (worker.js)       —— FB Messenger / Web / CRM / API 全在这里
  ├─ iCloud CalDAV                  —— 日历是预约时间/地点的 source of truth
  ├─ Cloudflare D1 (andy-auto-db)   —— vehicles / customers / bookings_meta
  ├─ Cloudflare KV                  —— 冷媒单价、Notes 草稿、Bark 冷却
  └─ Bark                           —— 管理员通知

Andy Mac 常驻 (server.py, launchd)   —— iMessage/SMS 渠道
  ├─ 每 5s 扫 chat.db
  └─ 把 Andy 发的关键词消息 POST 给 Worker /imessage-keyword
```

## 关键约束 ⚠️

**部署**
- `wrangler.jsonc` 的 `"keep_vars": true` 必须保留 —— 否则每次部署会把后台的环境变量清空
- Cloudflare 的 **Edit code** 页面只能用来看代码，**不要**在那里按 Deploy（会覆盖 Git 上的新版本）
- Production branch = `main`，Deploy command = `npx wrangler deploy`

**数据分层**
- **iCloud Calendar** = 预约时间/地点的 source of truth（多设备同步）
- **D1** 存"预约之后沉淀的数据"：`customers`、`bookings_meta`（status/payment/实收）、`vehicles`
- **KV** 存会变的单值：冷媒单价、Notes 草稿、Bark 冷却（不适合放数据库）
- 不要把这些层混在一起

**AI 提取**
- AI 必须用 **tool-calling** 回传固定 schema，不要让它回自由文本 JSON
- 修改预约时把"日历上现在的样子"也喂给 AI，让它回传"应该是什么"，程序比对出改动
- `Booking confirmed/updated` 同一对话里有多条时，用 `redactPriorTriggerMessages` + `redactOldConfirmationTimes` 擦掉旧触发，防止 AI 把过去的时间当新时间
- Prompt 禁止从 contact label / Andy 自己的消息提取预约字段

**客户识别**
- FB 用 PSID（存在 iCal event UID 和 `X-FB-PSID`，不写进备注）
- SMS/iMessage 用电话（normalize 过的）
- 改期、取消**必须在那位客人的对话里发**，这样 PSID/电话才能匹配

**地址规范化**
- 两层防御：写入时（AI 后处理 / 历史地址 fallback）+ 显示时（`splitAddress`）都调 `normalizeAddress`
- 剥离 QLD/NSW/VIC/Australia/4 位邮编；末尾的 Unit X 自动移到前端

**Notes 分两种**
- `AI notes:` —— AI 写的客户上下文（会被 `Booking updated` 覆盖）
- `Notes:` —— Andy 手写的私人记录（**永远不覆盖**）
- 两行都存在 Calendar description，用精确前缀 regex 匹配

## 开发规范

### 文档同步要求（重要）

**非平凡的改动**（新 endpoint / 新页面 / 新 DB 字段 / 新 KV key / 新迁移脚本 / UI 大改版）必须同步更新：

- `README.md` — 顶层说明、端点表、文件说明
- `docs/USER_GUIDE.md` — 用户视角：怎么用
- `docs/SETUP.md` — 新部署需要哪些步骤（新 secret / binding / 迁移）
- `docs/MAINTENANCE.md` — endpoints 列表、worker.js 结构表、故障排查
- `TODO.md` — 完成项打勾 + 底部按日期分段记录细节
- `docs/HISTORY.md` — 时间线表加一行（日期 + 一句话摘要）
- `PROJECT_STATUS.md` — 更新"当前聚焦"和"最近完成"

**然后**再 commit。

小修（bug fix、一行样式、拼写）不用更新文档，commit message 够了。拿不准偏向更新。

### 品牌规则

- **斜体只用于** `ANDY AUTO AC REGAS` 字标 + 电话 `0478 701 289`
- 其他一切（标题、CTA、按钮、数字、正文）**upright bold sans**，章节标题 uppercase
- 调色板：navy `#01579B → #013A69`，yellow `#FFDC33 → #FFC400 → #F7B200`

### 时间标签格式

- `24/10 Saturday 10am` —— `d/m` + 完整星期名 + 12 小时制（整点不带 `:00`）
- `t.label` 用 `WD_LONG`
- 用户已确认这个格式在 Bark/Shortcut 的复制粘贴场景中可用

### 代码风格

- 默认不写注释 —— 只在"为什么"不明显时才写
- 不要加防御性校验、fallback、feature flag 来处理不会发生的情况
- 不要为假想的未来需求做抽象；三行相似代码好过过早抽象
- 不要加 backwards-compat shim —— 要改就直接改

---

## 本地 Claude Code 命令

| 命令 | 后端 |
|---|---|
| `claude` | Claude Pro/Max |

完成一个重要任务后更新 `PROJECT_STATUS.md`，下次接着做时不容易丢进度。
