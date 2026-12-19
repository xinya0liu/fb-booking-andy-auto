# 维护指南

## 平时需要做什么

基本上不用管。只要养成两个习惯：

1. **每次发模板后看一眼 Bark 通知。** 收到 ⚠️ 就处理，不要等到当天才发现日历没有那个客人。
2. **偶尔打开检查页**（例如每个月一次，或者觉得怪怪的时候）：
   ```
   https://<worker 网址>/check?token=<VERIFY_TOKEN>
   ```

## 故障排查

先看 Bark 通知写了什么，再对照下表。

| 现象 | 可能原因 | 处理方法 |
|---|---|---|
| push 了新代码，但线上还是旧的（新功能没出现） | Cloudflare 没有收到 GitHub 的通知；或有人在 Edit code 按了 Deploy，把旧代码重新部署 | 见下面“确认线上是最新代码” |
| 发了消息，**完全没有 Bark 通知**（Facebook） | 开头不是关键词之一（例如写成 `Booking rescheduled`），或关键词不在消息最开头 | 改用已保存的回复重发 |
| 发了消息，**完全没有 Bark 通知**（iMessage） | Mac 服务没在跑；或消息不含支持的关键词 | 检查 Mac 服务：`ps aux \| grep server.py`；看 `~/imessage-service/service.log` |
| 同上 | Meta 没有推送给 Worker | 检查 Meta App 的 Webhooks 是否还订阅了 `message_echoes`；回调网址是不是这个 Worker；App 是否还是 Live |
| 同上 | Bark 本身有问题 | 用浏览器打开 `https://api.day.app/<key>/测试`，看手机收不收得到 |
| `iCloud sign-in failed (401)` | 改过 Apple ID 密码，所有 App 专用密码会自动失效；或者密码被撤销 | 到 account.apple.com 重新生成 App 专用密码，更新 Cloudflare 的 `ICLOUD_APP_PASSWORD` |
| `iCloud calendar "…" not found` | 日历被改名或删除 | 检查页会列出所有日历名称，把 `ICLOUD_CALENDAR` 改成正确的名字，或重建日历 |
| `iCloud error 5xx` | iCloud 暂时出问题 | 过几分钟重发，或先手动改日历 |
| `The event was changed on another device at the same moment` | 你刚好在 iPhone 上改同一个事件 | 重发一次 |
| 通知标题是 `Customer` 而不是客人名字 | 两种查名字的方法都失败：`PAGE_ACCESS_TOKEN` 失效或权限不足 | 看 Worker 日志里 `name via …failed` 的错误；临时可以在模板加 `Name:` 行；必要时重新生成专页访问令牌 |
| 客人卡片的“打开收件箱”打开的是 Safari 网页而不是 App | iPhone 没有把这个网址交给 Business Suite App | 在 Cloudflare 加 `INBOX_URL`，换成能打开 App 的网址 |
| `Couldn't read the date / time` | 自己写的 `Time:` 看不懂 | 改成 `Friday 30/10 10am` 这类写法重发 |
| `AI couldn't read the chat: …` | AI 服务出问题：额度用完、API Key 失效、服务暂时故障 | 看后面的原因。额度用完到 console.anthropic.com 充值；key 失效就新建一个更新 `ANTHROPIC_API_KEY`。暂时可以用 `Booked you in` / `Booking change` 手写资料 |
| `Facebook: couldn't read the messages` | 读不到对话：`PAGE_ACCESS_TOKEN` 失效或权限变了 | 重新生成专页访问令牌；暂时用 `Booked you in` / `Booking change` |
| `⚠️ AI unavailable` | 同上两种情况，但你的消息里有写资料，所以已经按你写的处理 | 自己确认日历资料，必要时手动发确认给客人 |
| `Couldn't find the booking date and time in the chat` | 对话里没有明确的时间 | 在消息后面加一行 `Time: …` 再发，或在对话里跟客人确认时间 |
| `…which is in the past` | AI 算出的时间已经过去（通常是误读，或同一线程里前一次预约的时间被复用了） | 在触发消息里直接写清楚时间（例如 `Booking confirmed for Camry $150 at Sunday 3pm`），或另起一行加 `Time: Sunday 3pm` 再发 |
| `Couldn't find any change in the chat` | 发了 `Booking updated`，但 AI 看不出改了什么 | 在消息后面加上改动的行，例如 `Time: Sunday 3pm` |
| `Confirmation NOT sent to the customer (…)` | 自动回复失败，最常见是客人超过 24 小时没发消息 | 预约已写入；复制通知里附的消息自己发 |
| 自动回复的内容不对（价格、时间抓错） | AI 误读对话 | 在对话里跟客人讲清楚正确的资料，再发 `Booking updated`；或用 `Booking change` 手动改 |
| `Booking not found` | 在别的客人的对话里发了；或那个预约已经被手动删掉；或那是手动建立的事件 | 确认对话，必要时手动改日历 |
| 日历出现两个一样的预约 | 想修改却发了 `Booking confirmed`，而且时间不同 | 删掉多的那个，之后修改要用 `Booking updated` |

### 看 Worker 的日志

Cloudflare 后台 → Workers & Pages → `fb-booking-andy-auto` → **Logs**，开始实时日志后，再发一次模板。每条处理都会印出 `confirm, psid = …` 之类的记录，出错时会印出完整的错误。

## 更换密码和令牌

所有密码都只放在 Cloudflare 后台的 Variables and Secrets 里。修改后**立即生效**，不需要重新部署。

| 要换的东西 | 什么时候 | 怎么做 |
|---|---|---|
| Apple App 专用密码 | 改了 Apple ID 密码、怀疑外泄、收到 401 | account.apple.com 生成新的 → 更新 `ICLOUD_APP_PASSWORD` → 撤销旧的 |
| `PAGE_ACCESS_TOKEN` | 名字查不到、令牌过期 | Meta 开发者后台重新生成 → 更新 |
| `APP_SECRET` | 在 Meta 重设了 App Secret | 更新，否则 Worker 会拒绝所有 Meta 推送（401 bad signature） |
| `ANTHROPIC_API_KEY` | 怀疑外泄、收到 key 无效的错误 | console.anthropic.com 新建 key → 更新 → 删除旧的 |
| `VERIFY_TOKEN` | 很少需要 | 改了的话，Meta 的 Webhook 设置也要改成一样 |
| Bark key | 换手机、加人、减人 | 更新 `BARK_URL`（逗号隔开） |

## 修改代码

本地仓库位置：`/Users/liuxinya/Projects/fb-booking-andy-auto`

1. 先拉最新版本：
   ```bash
   cd /Users/liuxinya/Projects/fb-booking-andy-auto
   git pull
   ```
2. 修改 `worker.js`（自己改，或用 Claude Code 打开这个文件夹让它改）。
3. **提交前先跑本地测试**（需要 Node.js 18 以上，不需要任何密码）：
   ```bash
   node tests/mock-icloud-test.mjs
   ```
   最后显示“全部通过 ✅”才提交。改了功能的话，也在测试文件里加对应的测试。
4. 提交并推送：
   ```bash
   git add worker.js tests
   git commit -m "说明这次改了什么"
   git push
   ```
5. Cloudflare 会自动 Build，状态变成 **Ready** 就生效。**确认这一笔的说明就是你刚才的提交说明**（见下面“确认线上是最新代码”）。
6. 用朋友的对话实际测一次，看 Bark、日历和自动回复。

请 AI 帮忙改代码时，把这个仓库的 `README.md`、`docs/HISTORY.md` 和 `worker.js` 一起给它，它就能了解整个系统的来龙去脉。

### worker.js 的结构

| 区块 | 作用 |
|---|---|
| `export default { fetch, scheduled }` | 入口：Meta webhook 验证/接收，以及所有网页端点（见下面"网页端点"表）；`scheduled` 处理两个定时任务 |
| `handleScheduled` | 定时任务：`0 0 * * *`（早 10 点 Brisbane）发客人提醒；`0 9 * * *`（晚 7 点 Brisbane）推送明日预约 Bark |
| `findTomorrowBookings` | 从 iCloud 日历读取明天所有预约；`skipToday: true` 时排除当天（用于客人提醒） |
| `parseSummaryFields` | 从 SMS 预约的日历标题（如 `AC Regas 2018 Toyota $150`）解析出服务、车型、价格 |
| `barkTimeLink` | 生成 `shortcuts://` 链接，触发 Shortcut 将预约时间复制到剪贴板 |
| `onPageMessage` / `detectAction` | 看消息开头，判断是哪一种操作、要不要用 AI |
| `doConfirm` / `doUpdate` / `doCancel` | 三种操作的入口；包含”AI 失败时改用消息内容”的后备 |
| `doConfirmFromChat` / `doUpdateFromChat` | AI 模式：读对话、整理、写日历、自动回复客人 |
| `readConversation` / `aiFromChat` | 从 Facebook 读对话；请 AI 用固定格式（工具调用 `save_booking`）回传资料 |
| `customerMessage` / `sendToCustomer` | 组合并发送给客人的确认消息 |
| `saveNewBooking` / `applyUpdate` | 写入新预约 / 套用修改（两种模式共用） |
| `findOverlaps` / `assertFuture` | 撞时间检查、时间已过检查 |
| `readFields` / `extraFields` / `mergeNotes` | 读取消息里的栏位、整理备注 |
| `parseDate` / `parseWhenParts` / `parseClock` / `buildTimes` | 读懂各种时间写法；`t.label` 格式为 `24/10 Saturday 10am` |
| iCloud 日历（CalDAV）区块 | 登录、找日历、查询、写入、修改、删除事件 |
| iCalendar 区块 | 产生和修改 .ics 事件内容 |
| Meta / 链接 / Bark 区块 | 查客人名字（查不到就从对话参与者找）、客人卡片 `customerCard`、推送通知 `bark` |
| `printPage` + 相关 | 打印页 HTML、`splitAddress`/`normalizeAddress` 地址处理、`parseSummaryFields` 从日历标题反解析 |
| `vehiclesAdminPage` / `vehiclesApi` / `vehicleLookup` | 车型冷媒数据库：Admin HTML、CRUD API、精确查询 API |
| `refrigerantPricesHandler` + `loadRefrigerantPrices` | 冷媒单价 KV 读写（`refrigerant_prices` JSON blob） |
| `trimToLastConfirmation` / `redactOldConfirmationTimes` / `redactPriorTriggerMessages` / `appendTriggerMarker` | SMS CONFIRMED/UPDATED 前处理：清理历史 ✅ 的旧时间、擦掉早于最新触发的 `Us: Booking <verb>` 正文（防止 Andy 在同一线程里发第二条确认时 AI 复用上一次的时间）；把最新触发消息原文引用给 AI 并明示其中字段为权威 |

### 网页端点

| 路径 | 方法 | 用途 |
|---|---|---|
| `/check?token=…` | GET | iCloud/日历健康检查 |
| `/print?secret=…[&date=…]` | GET | 打印页（当天/明天/指定日期） |
| `/notes?secret=…&date=YYYY-MM-DD` | GET/POST | 每日 📝 Notes 的 KV 读写 |
| `/vehicles?secret=…` | GET | 车型冷媒数据库 Admin HTML |
| `/vehicles/api?secret=…[&q=…&year=…&id=…]` | GET/POST/PUT/DELETE | 车型 CRUD + 搜索 API |
| `/vehicle-lookup?secret=…&make=…&model=…&year=…&variant=…` | GET | 精确查询（为自动报价系统预留） |
| `/refrigerant-prices?secret=…` | GET/POST | 冷媒单价 KV 读写（`$/kg`） |
| `/bookings/meta?secret=…[&uid=…]` | GET/POST/DELETE | 工单标记（status/pay/actual）；无 uid 返回全部 meta |
| `/bookings/edit?secret=…&uid=…` | POST | 编辑 Calendar 事件字段 |
| `/report?secret=…[&month=…&period=…&format=csv]` | GET | 月年收入报表 + CSV 导出 |
| `/api/bookings?secret=…&date=…` | GET | 日期范围内的 bookings JSON（admin 仪表板用） |
| `/api/bookings/create?secret=…` | POST | admin 端手动建 FB/SMS 预约（AI 补字段 + 跟进） |
| `/api/bookings/search?secret=…&q=…[&limit=…]` | GET | 全局搜索 bookings（姓名/电话/车型/地址/服务，最新优先，默认 100 条） |
| `/api/customers?secret=…[&phone=…]` | GET | 客户列表或详情（admin 用） |
| `/bookings/delete?secret=…&uid=…` | POST | 按 UID 删除 iCloud 日历事件 + D1 bookings_meta（同 /bookings/edit 的 ±400 天查询逻辑） |
| `/c?psid=…` | GET | 客人卡片 |
| `/go?…` | GET | 旧链接中转 |
| `/test-bark?token=…` | GET | 手动触发明日提醒 |
| `/sms-booking?secret=…` | POST | SMS 预约（文本/图片） |
| `/imessage-task` / `/imessage-poll` / `/imessage-result` / `/imessage-keyword` | POST | Mac server.py ↔ Worker 的协作端点 |
| Meta webhook（`/` 等） | GET/POST | Meta 验证 + 消息推送 |

### 几个设计上的重点（改代码时不要破坏）

- **客人编号存在事件的 UID 里**（格式 `<hash>-<psid>@fb-booking`），另外也存在隐藏栏位 `X-FB-PSID`。修改和取消就是靠它找到预约。UID 在 iPhone 上手动改事件也不会变。
- **防重复**：UID 由 Meta 的消息编号算出来，写入时带 `If-None-Match: *`，Meta 重复推送同一条消息也不会建出两个事件。
- **修改事件只换掉指定的栏位**，其他内容（例如在 iPhone 上加的提醒）原样保留；写入时带 `If-Match`，避免覆盖同时在别处做的修改。
- **只处理自己建立的事件**：没有客人编号的事件（手动建立的）不会被修改或删除。
- 旧事件的后备：备注里有 `Customer ID: <psid>` 的事件也找得到。
- **Facebook 关键词只看消息开头**（`detectAction`）。聊天中间出现的不算，避免误触发。iMessage 关键词用 `in` 检查，消息任意位置均可触发。
- **Worker 发给客人的消息带 `metadata: "fb-booking"`**，Meta 回传时会被跳过；自动消息的第一行也不能以五个关键词开头。这两道防线避免自己触发自己。
- **AI 用工具调用回传资料**（`tool_choice` 强制使用 `save_booking`），不会回一段自由文字导致解析失败。
- **你写的栏位永远优先于 AI**；AI 或读对话失败时（`serviceError`），消息里有写栏位就照写的处理。
- **修改时只套用有变的栏位**：AI 回传的是“现在应该是什么”，程序跟日历上的资料比较后才写入。

## 确认线上是最新代码

曾经发生过：GitHub 上已经是新版本，Cloudflare 的 Build 也显示 Ready，线上跑的却还是旧代码。检查方法：

1. Cloudflare → `fb-booking-andy-auto` → **Edit code**，搜索这次新增的函数或文字。**只看，不要按 Deploy**：在编辑器按 Deploy 会把编辑器里的代码部署上线，覆盖 GitHub 的版本，而且版本列表会显示 “Empty commit message”。
2. 搜不到的话，看 Deployments 里最新一笔的说明是不是你的提交说明。不是的话，手动触发一次 GitHub 部署：
   ```bash
   git commit --allow-empty -m "Trigger deploy"
   git push
   ```
3. 还是不行：Settings → Build 检查 Git 连接、Production branch（`main`）和 Deploy command（`npx wrangler deploy`）。
4. 应急：把 `worker.js` 的内容贴进 Edit code 按 Deploy（内容要跟 GitHub 上一样）。

## 回滚

新版本有问题时，任选一种：

- **Cloudflare**：Workers & Pages → `fb-booking-andy-auto` → Deployments，选上一个正常的版本回滚。最快。
- **GitHub**：在提交记录里找到上一个正常的 `worker.js`，把内容贴回去提交。这样仓库和线上保持一致。用了 Cloudflare 回滚之后，也要记得在 GitHub 做这一步，不然下次提交又会部署有问题的版本。

## 还没清理的东西

系统原本写入 Google 日历，后来改成 iCloud。确定不再回到 Google 版之后：

1. 删掉 Cloudflare 里的 `GOOGLE_SA_EMAIL`、`GOOGLE_SA_KEY`、`CALENDAR_ID`（现在的代码不会读取它们）。
2. 到 Google Cloud Console 的服务账号页面 →“密钥”分页，**删除那把 JSON 密钥**。这一步比较重要，只要密钥有效，拿到的人就能写那个 Google 日历。
3. 需要的话，在 iPhone“设置 → 日历 → 账户”关掉 Google 日历同步。

## 费用

Cloudflare Workers 免费方案、GitHub、Bark、iCloud 日历、Meta API 都不收费。

唯一的费用是 **Anthropic API**：每次发 `Booking confirmed` / `Booking updated` 会读一次对话，每单大约不到一分钱澳币，一个月几百单也只是几块钱。到 console.anthropic.com 可以看用量、设消费上限。额度用完时，Bark 会提示 `AI couldn't read the chat`，这时可以暂时用 `Booked you in` / `Booking change`。

不要在 Cloudflare 或 Google Cloud 开通付费方案或绑卡计费。

## 车型冷媒数据库维护（D1）

数据库名：`andy-auto-db`（Oceania 区）。所有命令在本地仓库目录运行。

```bash
# 看表结构
npx wrangler d1 execute andy-auto-db --remote --command "SELECT sql FROM sqlite_master WHERE type='table';"

# 看总数 + 按品牌分组
npx wrangler d1 execute andy-auto-db --remote --command "SELECT COUNT(*) FROM vehicles;"
npx wrangler d1 execute andy-auto-db --remote --command "SELECT make, COUNT(*) FROM vehicles GROUP BY make ORDER BY 2 DESC LIMIT 10;"

# Source 分布（Andy 手动 M / Nissens N / CoolDrive C）
npx wrangler d1 execute andy-auto-db --remote --command "SELECT source, COUNT(*) FROM vehicles GROUP BY source;"

# 重新导入某一个 source（不影响其他）
npx wrangler d1 execute andy-auto-db --remote --command "DELETE FROM vehicles WHERE source = 'nissens';"
python3 scripts/parse_nissens.py sql > /tmp/nissens_import.sql
npx wrangler d1 execute andy-auto-db --remote --file=/tmp/nissens_import.sql

# 同样：hychill
npx wrangler d1 execute andy-auto-db --remote --command "DELETE FROM vehicles WHERE source = 'hychill';"
python3 scripts/parse_hychill.py sql > /tmp/hychill_import.sql
npx wrangler d1 execute andy-auto-db --remote --file=/tmp/hychill_import.sql

# Phase 1 CRM 表：工单标记 + 客户
npx wrangler d1 execute andy-auto-db --remote --command "SELECT COUNT(*) FROM bookings_meta;"
npx wrangler d1 execute andy-auto-db --remote --command "SELECT status, COUNT(*), SUM(actual_amount) FROM bookings_meta GROUP BY status;"
npx wrangler d1 execute andy-auto-db --remote --command "SELECT * FROM customers ORDER BY total_paid DESC LIMIT 10;"

# 清掉某单的标记（Andy 标错了重做）
npx wrangler d1 execute andy-auto-db --remote --command "DELETE FROM bookings_meta WHERE calendar_uid = '<uid>';"

# 查某辆车
npx wrangler d1 execute andy-auto-db --remote --command "SELECT * FROM vehicles WHERE make='Toyota' AND model LIKE 'Hilux%' ORDER BY year_start;"

# 加字段（例：以后要加 oil_type）
npx wrangler d1 execute andy-auto-db --remote --command "ALTER TABLE vehicles ADD COLUMN oil_type TEXT DEFAULT '';"

# 删字段
npx wrangler d1 execute andy-auto-db --remote --command "ALTER TABLE vehicles DROP COLUMN oil_type;"

# 从 schema.sql 重建（会清空表）
npx wrangler d1 execute andy-auto-db --remote --file=schema.sql

# 备份（导出为 JSON，建议每月做一次）
npx wrangler d1 execute andy-auto-db --remote --json --command "SELECT * FROM vehicles;" > vehicles-backup-$(date +%Y%m%d).json
```

**日常维护几乎不用做**：Andy 从 `/vehicles` 页面手动增删改即可。

**冷媒单价**：在 `/vehicles` 页面顶部黄色栏直接改，自动存到 KV（key `refrigerant_prices`）。想查当前价格：
```bash
curl "https://fb-booking-andy-auto.susanna0liu.workers.dev/refrigerant-prices?secret=<VERIFY_TOKEN>"
```

## iMessage 服务维护（Andy Mac）

### server.py 更新流程（三个文件要分清）

Andy Mac 上运行的 server.py 有**三个拷贝**，升级要按顺序来：

```
① 项目仓库（Claude 编辑的地方）
   /Users/liuxinya/Projects/fb-booking-andy-auto/server.py

② 暂存区（upgrade.sh 读的地方）
   /Users/Shared/server.py

③ 实际运行（launchd 跑的地方）
   /Users/andy/imessage-service/server.py
```

**每次 Claude 改了 server.py，都必须走完这两步才生效：**

**第一步（Claude 做）：** 把项目仓库的文件复制到暂存区
```bash
cp /Users/liuxinya/Projects/fb-booking-andy-auto/server.py /Users/Shared/server.py
```

**第二步（Andy 做）：** 在 Terminal 运行 upgrade.sh，把暂存区部署到运行目录并重启服务
```bash
bash /Users/shared/upgrade.sh
```

> ⚠️ 常见误区：用 launchctl unload/load 重启服务，只是重跑已有的 `/Users/andy/imessage-service/server.py`，**不会拉取新代码**。如果第一步没做，重启也没用。

---

升级 server.py（在 Andy 账号 Terminal 运行）：
```bash
bash /Users/shared/upgrade.sh
```

常用排查命令：
```bash
# 查服务是否在跑
ps aux | grep server.py

# 看日志
tail -f ~/imessage-service/service.log

# 看 last_rowid（扫描进度）
cat ~/imessage-service/last_rowid.txt

# 手动重置 last_rowid（让服务重新扫某条消息）
echo <ROWID减1> > ~/imessage-service/last_rowid.txt
launchctl unload ~/Library/LaunchAgents/com.andyauto.imessage.plist
launchctl load ~/Library/LaunchAgents/com.andyauto.imessage.plist
```

服务崩溃（日志里出现连续多次 `iMessage polling service started`）：
- 看日志有没有 `Received SIGTERM` → launchd 在杀进程，检查 plist 有没有 `ThrottleInterval 10`
- 看日志有没有 `Already running` → 有残留进程，运行 `pkill -f server.py` 再重启服务

### PyObjC 装在"对的"Python 上

server.py 用 `from Foundation import NSUnarchiver` 正确解码 iOS 带超链接的 SMS 消息。`Foundation` 来自 PyObjC，必须装在 launchd 实际运行的 Python 上，不是随便哪个 python3。

**先确认 launchd 用的是哪个 Python**：
```bash
ps aux | grep server.py | grep -v grep
```
看命令行开头的解释器路径。常见两个：
- `/Library/Developer/CommandLineTools/.../Python3.framework/Versions/3.9/.../Python` — CommandLineTools Python 3.9
- `/usr/local/bin/python3` 或 `/opt/homebrew/bin/python3` — Homebrew Python 3.11/3.12

**装 PyObjC 到对应 Python**：
```bash
# Python 3.9（CommandLineTools）：10.x 是最后一个有预编译 wheel 的稳定版
/Library/Developer/CommandLineTools/usr/bin/python3 -m pip install --user 'pyobjc-core==10.3.1' 'pyobjc-framework-Cocoa==10.3.1'

# Python 3.11+（Homebrew）：用最新版
/usr/local/bin/python3 -m pip install --user --break-system-packages pyobjc-framework-Cocoa
```

**验证装好**：
```bash
<python路径> -c "from Foundation import NSData, NSUnarchiver; print('ok')"
```

**症状识别**：如果日志出现大量
```
ROWID NNN from +61xxx: decoded from attributedBody but no keyword. Text: 'xxx xdatetime'
```
且被截断成 link 元数据碎片，就是 NSUnarchiver 没生效，fallback 到 heuristic 了。

## 可能需要维护的情况

不会定期发生，遇到时处理：

1. **改了 Apple ID 密码** → App 专用密码失效（401）。
2. **专页访问令牌失效**（生成它的 Facebook 账号改密码、不再是管理员、移除了 App 授权）→ 名字变 `Customer`、读不到对话、发不了消息。
3. **Meta API 版本过期**（每个版本约支持两年）→ 在 Cloudflare 加 `GRAPH_VERSION`，填新版本号。
4. **Meta 的检查邮件**（例如年度数据使用检查）→ 照着完成，不然 App 可能被限制。
5. **换手机或重装 Bark** → key 可能会变，更新 `BARK_URL`。
6. **Business Suite 改了收件箱网址** → 更新 `INBOX_URL`。
7. **AI 模型下架** → 在 Cloudflare 加 `AI_MODEL`，填新的模型名称。
8. **苹果改了 iCloud 日历的接口**（可能性很低）→ 代码需要调整。
