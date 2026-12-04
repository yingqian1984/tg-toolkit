# tagstat — AI 交接文档

> 给接手继续开发的下一个 AI / 开发者。
> 读这份就够，不需要问原作者。配套文档：同目录 `README.md`（给用户看的用法）。

---

## 0. 一句话现状

一个 296 行的单文件 Node.js 脚本，输入「频道 + hashtag」，输出该标签下帖子的文件数量统计，可选导出 `t.me` 链接清单给 `tdl` GUI 用。**已在真实频道跑通**（`@example_channel` / `#MyTag` → 33 帖 94 个文件，导出 92 行链接并成功下载）。

无第三方依赖、无构建步骤、无测试框架。**唯一的硬依赖是 `tdl.exe`**，靠它导出频道元数据。

当前为**首个可用版本**，尚未纳入 GUI，只有命令行形态。

---

## 1. 为什么会有这个工具

用户的使用模式是「给一个频道 + 一个标签，问这个标签下有多少个文件」。手动做这件事要：打开频道、翻 hashtag、数每条帖子的附件、记录 ID——几百条消息时不可行。

Telegram 客户端不提供按标签过滤的导出，`tdl` 也没有 `--filter-tag` 参数。所以流程拆成两步：**先用 `tdl chat export` 把整个频道的元数据拉下来，再在本地按 caption 里的 hashtag 过滤**。

这也是这个工具的核心假设：**标签只认 caption（帖子正文）里的 `#xxx`，不认评论区**。见第 6 节。

---

## 2. 运行环境（硬事实）

| 项 | 实际情况 |
|---|---|
| OS | Windows 10/11（中文区域） |
| Node.js | **v22.22.2**（用户机器）；代码只用到 `fs.cpSync`，需 **Node ≥ 16.7** |
| 依赖包 | 无。只有 `fs / path / os / child_process` |
| 下载内核 | `tdl.exe` v0.20.4（commit `9d7d49e`，go1.25.8 windows/amd64） |
| 定位 tdl 的方式 | `path.resolve(__dirname, '..')` + `tdl/tdl.exe`，即**默认 `tgstat/` 与 `tdl/` 同级** |
| 代理 | 默认 `http://127.0.0.1:7890`。**不做硬编码**：端口没在听时 `healProxy()` 会调 `tdl\proxy_detect.ps1` 自动探测（2026-12-04 新增） |
| 会话 | `%USERPROFILE%\.tdl\data`（bolt 单文件库，**全局锁**） |

> 如果改动目录结构，必须同步改 `tagstat.js` 第 29–30 行的 `BASE` / `TDL`，否则脚本会报「找不到 tdl.exe」。这是移植时第一个会踩的坑。

**前置条件：tdl 必须已登录**（2026-12-04 实测）。未登录时 `chat export` 不报错、只是静默挂住，脚本表现为卡在「正在导出」很久。登录命令**必须带 `--proxy`**，漏了就是直连 Telegram DC 挂死：

```powershell
.\tdl.exe login -T qr --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890
```

授权是否有效，用 `.\tdl.exe chat ls --proxy http://127.0.0.1:7890` 验证：列出会话表 = 有效，报 `not authorized. please login first` = 无效。注意 7897 是旧默认值，本机无进程监听（`connectex: actively refused`），已全量改为 7890。

---

## 3. 数据流

```
tagstat.bat
  └─ node tagstat.js <频道> <标签> [...]
       │
       ├─ 1. tdl.exe chat export -c <频道> --all --with-content -o %TEMP%\tagstat-<ts>.json
       │       （失败且日志含 "used by another process" → 复制 .tdl\data 到 %TEMP%\tgstat-storage
       │         再用 --storage type=bolt,path=... 起独立实例重试）
       │
       ├─ 2. JSON.parse → messages[]
       │       ↓
       ├─ 3. groupAlbums()  → 按「ID 连续 + Date 同秒」归组成相册
       │       ↓
       ├─ 4. 正则匹配 caption 里的 #标签 → hits[]
       │       ↓
       ├─ 5. roleOf() 区分「作者本人」/「合集公告里被列名」
       │       ↓
       ├─ 6. 统计 + 交叉校验（Characters 标签数 vs 文件数）
       │       ↓
       └─ 7. 输出：控制台表格 / --json / --links=<文件>
```

**为什么要归组**：一条相册消息在 Telegram 里是 **N 条独立 message**（N ≤ 10），只有第一条带 caption。不归组就会变成「1 条带标签的空文本 + 9 条没有 caption 的孤儿文件」，按 caption 过滤只能捞到 1 条，统计结果会严重偏小。这是整个脚本最关键的一步。

---

## 4. 代码地图（`tagstat.js`，296 行）

| 行号 | 内容 |
|---|---|
| 1–21 | 文件头注释、用法示例 |
| 22–30 | 依赖、`BASE` / `TDL` 路径推导 ★ 改目录结构必看 |
| 32–34 | `die()`：中文报错 + `exit(1)` |
| 37–62 | 参数解析：`pos[]` 收集位置参数，`opt` 收集 `--xxx` |
| 64–70 | 参数校验（标签不能为空；`--from` 模式可省位置参数） |
| 73 | 频道名归一化：剥 `https://t.me/`、剥 `/...`、剥 `@` |
| 76–83 | `copyStorage()`：会话库被占用时的独立副本 |
| 85–92 | `runExport()`：拼 `tdl chat export` 参数并 `spawnSync` |
| 94–117 | `exportChannel()`：导出 + 兜底重试 + `JSON.parse` + 清理临时文件 |
| 119–135 | **`groupAlbums()`**：相册归组 ★ 核心算法 |
| 137–148 | `EXT` / `kind()`：按扩展名分类 img / vid / zip / other |
| 150–152 | `fmtTime()`：**硬编码 UTC+8** |
| 155–162 | 取数据、标签正则化 |
| 164–173 | **`roleOf()`**：`Author:` vs `Authors represented in this group:` ★ 易错 |
| 175–207 | 主循环：命中帖 → 收集文件 → 分角色 → 生成 `detail[]` |
| 209–225 | 汇总 `stat` 对象 |
| 227–229 | 一致性校验：`Characters:` 标签数 == 组内文件数 |
| 231–286 | 文本输出（`--json` 分支在 231–232） |
| 288–295 | `--links` 写文件（CRLF、`--author-only` 取 `authorFiles`） |

### 4.1 相册归组的具体判定

```js
if (cur && m.date === cur.date && m.id - cur.lastId <= 12) { 合并 } else { 新组 }
```

- `date` 是**秒级时间戳**，同一条相册里所有消息的 `date` 完全相同
- Telegram 相册上限 10 条，阈值放宽到 **12** 是留余量（历史上见过 11）
- 先按 `id` 升序排，保证 `lastId` 单调
- **副作用**：两个不同相册恰好同一秒发布且 ID 相邻（间隔 ≤12）时会被合并。这不是静默错误——交叉校验会暴露（`Characters` 标签数 ≠ 文件数）

### 4.2 角色区分的真实语义

用户频道里的 caption 有两种写法：

```
Author: #MyTag                       ← 这条是 MyTag 的作品，文件属于 MyTag
Authors represented in this group: #A #B #MyTag   ← 合集公告，只是把 MyTag 列进名单
```

**第二种情况的文件不属于该标签**。`roleOf()`（167–173 行）用 `/Author[s]?\s*:\s*([^\n]*)/i` 只取 `Author:` 之后**同一行**的内容判断，命中 → `author`；有 `Author` 行但不含该标签 → `mention`；两者都没有 → `plain`。

- 默认统计**包含** mention 和 plain（用户关心的是「这个标签出现过多少文件」）
- `--author-only` 只写 `author` 的文件到 `--links`

三种角色在输出里分行显示，交接时不要把它们合并成一行，否则用户无法判断数字是否可信。

> **⚠ 已知瑕疵（P0，值得先修）**：上面那个正则要求 `:` **紧跟** `Author(s)`，而合集公告的实际写法是 `Authors represented in this group: ...`——中间隔着 `represented in this group`，所以匹配失败，这 5 条帖会落到 **`plain`（显示为「无 Author 行」）而不是 `mention`（「仅被列名」）**。
>
> 后果有限：不影响文件总数，也不影响 `--author-only`（它只取 `author`），只是输出里那行标签的措辞不准，容易让人以为这些帖子真的没有 Author 字段。
>
> 修法（在 `roleOf` 里补一条更宽松的匹配，放在 `Author:` 判断之前）：
>
> ```js
> const mGroup = text.match(/Authors?\s+represented\s+in\s+this\s+group\s*:\s*([^\n]*)/i);
> if (mGroup) return reTag.test(mGroup[1]) ? 'mention' : '';
> ```
>
> 改完用 `--from` 复算 `#MyTag`：`28/92` 不变，但原来那行「无 Author 行 5 帖 / 2 个文件」应该变成「仅被列名 5 帖 / 2 个文件」。**如果变成 0/0 或数字变化，说明正则吃掉了不该吃的帖子，立刻回退。**

---

## 5. 关键实现决策（每条都是踩过的坑）

### 5.1 用 `--with-content`，**不要**改回 `--raw`

`tdl chat export --raw` 导出的 JSON 在消息量大约 1500 条、文件约 3.8 MB 时会**截断**，末尾 JSON 断裂，`JSON.parse` 报 `Unexpected end of input`。这个问题当时排查了很久，因为它不是稳定复现，跟频道大小相关。

`--with-content` 导出的是 tdl 自己的结构化格式：`{ messages: [{ id, date, text, file, ... }] }`，字段够用（`id / date / text / file`），并且不会截断。

**结论：需要新字段时，先确认 `--with-content` 里有没有，而不是切回 `--raw`。**

### 5.2 CJK 标签**不能**用 `\b`

```js
// 错：#漢化\b  → 匹配不到 "#漢化" 后面跟中文或行尾的情况
// 对：
new RegExp('#\\s*' + esc + '(?![0-9A-Za-z_])', 'i')
```

JS 正则的 `\b` 基于 `\w`（`[A-Za-z0-9_]`）。汉字不是 `\w`，所以「汉」和后面的字符之间**永远是**词边界——`\b` 在中文场景行为不是「词尾」而是无意义。用「后面不是 ASCII 字母数字下划线」的负向前瞻才能正确截断 `#汉化版` 这种更长标签。

标签本身要先 `replace(/[.*+?^${}()|[\]\\]/g, '\\$&')` 转义，因为标签可能含 `.` `+` 等字符。

### 5.3 会话库是**全局单文件锁**

tdl 用 bolt 存会话，同一个 `path` 同时只能被一个进程打开。GUI 正在下载时跑 `tagstat`，导出会失败并输出：

```
Current database is used by another process
```

处理方式（`copyStorage()`）：把 `~/.tdl/data` 整个复制到 `%TEMP%\tgstat-storage`，然后加 `--storage type=bolt,path=<副本>` 起独立实例。

三个注意点：

1. `fs.rmSync(dst, { recursive: true, force: true })` 先清空，否则上一轮的残留会污染
2. 路径要 `.replace(/\\/g, '/')`，因为 `--storage` 的 `path=` 值里出现反斜杠会被 tdl 的参数解析吃掉
3. 复制的是**会话**不是消息缓存，所以导出仍会真实联网拉消息，不会因为复制而变快

### 5.4 输出路径相对**当前工作目录**，不是脚本目录

`--links=out.txt` 写到进程 cwd。用户从别的目录调用时容易找不到文件。**如果要做成 GUI 或服务，必须把输出路径变成绝对路径**。

### 5.5 `fmtTime()` 硬编码 +8

```js
new Date((sec + 8 * 3600) * 1000).toISOString()...
```

导出里的 `date` 是 UTC 秒。这里直接加 8 小时再取 ISO 串切片，避开 `toLocaleString` 依赖系统区域设置的问题。**改国际化时这里要重写**，不要简单换成 `toLocaleString()`——老机器上会出 `2026/12/4 上午3:12` 这种不可排序的格式。

### 5.6 `tagstat.bat` 必须纯 ASCII + CRLF

```bat
@echo off
chcp 65001 >nul
setlocal
where node >nul 2>nul
if errorlevel 1 ( ... )
node "%~dp0tagstat.js" %*
endlocal
```

- `%~dp0` 让脚本可以从任意目录调用（但输出文件仍落在 cwd，见 5.4）
- **bat 里不能有中文**。`chcp 65001` + 中文会让 cmd 按新代码页重算行偏移，从半个汉字处切断，把后半截当命令执行（这个坑在 tdl GUI 那边已经踩过一次，报 `'偏差过大' is not recognized...`）
- `tagstat.js` 本身可以是 UTF-8 无 BOM，Node 默认按 UTF-8 读

### 5.7 大频道会很慢

`tdl chat export --all` 是全量导出，4500 条约 40 秒；1 万条明显更慢。脚本本身不缓存结果，每次重跑都要重新拉。

**调试/重算时用 `--from=<json> --keep`**：先 `--keep` 跑一次留下 JSON，然后所有改动都用 `--from` 反复验证，不联网。

---

## 6. 已知局限（不要当成 bug 去修错方向）

| 现象 | 真实原因 | 处理 |
|---|---|---|
| 标签数明显偏少 | 标签打在**评论区**，不在 caption | tdl 导出不含评论。要么改抓评论（`tdl` 不支持，需 MTProto），要么放弃 |
| 纯图片帖统计不到 | 无 caption 就没有 hashtag | 无解。可考虑「按相邻带标签帖的 ID 区间推断」，但会引入误判 |
| 两个相册被合并 | 同一秒 + ID 相邻 | 交叉校验会暴露。要根治得读 `grouped_id`（`--with-content` 里没有） |
| `--all-tags` 里没有想要的标签 | 繁简/大小写/下划线写法不同 | 先 `--all-tags` 看实际写法，再传正确标签 |
| 文件数比客户端显示的多/少 | 一个相册算 N 个文件，客户端可能折叠展示 | 以「文件数」而非「帖子数」为准 |
| 视频有多个清晰度 | `AltDocuments` 是独立文档 | 本工具按 message 计数，**不重复计清晰度档** |
| 输出写「无 Author 行」但帖子里明明有合集公告 | `roleOf` 的正则要求 `:` 紧跟 `Author`（见 4.2 的瑕疵说明） | 按 4.2 的补丁修；改前别慌，文件总数是对的 |

---

## 7. 调试与验证

### 7.1 不联网重算法

```bat
"C:\...\tools\tgstat\tagstat.bat" https://t.me/example_channel MyTag --keep
:: 记下打印的临时 JSON 路径，之后：
"C:\...\tools\tgstat\tagstat.bat" x MyTag --from="%TEMP%\tagstat-1764xxxx.json" --list
```

`--from` 模式下位置参数可以随便填（第一参数被忽略，只用于输出频道名）。

### 7.2 拿到 tdl 的原始报错

`runExport` 把 stdout+stderr 合并进 `log`，失败时只打印末尾 800 字符（`die` 里 `log.slice(-800)`）。**要完整日志就把 106 行的 `.slice(-800)` 去掉重跑**。

### 7.3 验证归组是否正确

看输出最后一行「一致性校验 N/M 帖」。`M` 是 caption 里有 `Characters:` 的帖数，`N` 是其中标签数与文件数吻合的数量。

- `N == M` → 归组可信
- `N < M` → 有帖子的相册被合并或拆分错了，用 `--list` 找出来对比客户端

`@example_channel` 的基线：`28/28` 帖吻合，33 帖 / 94 文件（92 视频 + 2 图片），作者本人 28 帖 / 92 文件，无 Author 行 5 帖 / 2 文件，时间跨度 2026-11-18 22:51 ~ 2026-11-30 06:25，ID 986 ~ 4168。

### 7.4 语法检查

```bash
node --check tagstat.js
```

---

## 8. 下一步该做什么（按用户真实需求排序）

用户明确说过：「后面会经常给一个频道，然后给一个标签，让你统计」。所以优先级不是加功能，是**降低重复操作成本**。

**P0 — 修 `roleOf` 的合集公告识别**
见 4.2 的瑕疵说明。十行改动，让「仅被列名」和「无 Author 行」分开，输出才自洽。用户很可能会问「为什么这 5 条说没有 Author 字段」。

**P0 — 缓存导出结果**
每次跑都全量导出，`@example_channel` 要 40 秒。建议：导出到 `cache/<频道>.json` + 一个 `mtime`/`lastId` 标记，`--refresh` 强制重拉。同一频道连续查多个标签时收益最大。

**P0 — 多标签一次跑完**
`tagstat.bat <频道> MyTag,TagB,TagC` → 输出一张汇总表（标签 / 帖数 / 文件数 / 作者本人文件数）。用户实际问法经常是「这几个标签各有多少」。

**P1 — 结果落盘**
把统计写成 `stats/<频道>_<标签>.json` 或 `.md`，便于累积对比、也便于其他 AI 读取。

**P1 — 直接接 GUI**
在 `tdl_gui.ps1` 里加一个「标签统计」页签：填频道 + 标签 → 调 `node tagstat.js --json` → 表格显示 → 一键把 `--links` 结果塞进链接框开始下载。这是两个工具真正打通的地方。

**P2 — 区间合并输出**
`tagstat` 已知命中的 ID 常常是连续区间，可以压缩成 `986-1060,1200-1215` 这种形式，直接喂给 GUI 的区间展开语法（GUI 已支持 `起始-结束`）。

**P2 — 按文件类型/大小过滤**
`--min-size=10MB`、`--type=vid`。用户在筛「哪些值得下」时会用。

---

## 9. 改动前检查清单

- [ ] 知道 `tgstat/` 与 `tdl/` 必须同级，否则改第 29–30 行
- [ ] 知道 `--raw` 会截断，只能用 `--with-content`
- [ ] 知道 CJK 标签不能用 `\b`，必须用 `(?![0-9A-Za-z_])`
- [ ] 知道相册必须归组，否则统计严重偏小
- [ ] 知道 `Author:` 与 `Authors represented in this group:` 是两种语义
- [ ] 知道会话库有全局锁，并发时必须复制 storage
- [ ] 知道 `--links` 落在 cwd，不是脚本目录
- [ ] 知道 `tagstat.bat` 必须纯 ASCII + CRLF，不能写中文
- [ ] 改完跑 `node --check tagstat.js`，再用 `--from` 复算一次核对数字
