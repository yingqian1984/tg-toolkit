# TG Toolkit v1.3 — 使用文档

两个配套的 Telegram 工具，解决两件不同的事：

| 工具 | 干什么 | 形态 |
|---|---|---|
| **tdl GUI** | 批量下载。给链接（或「首尾 ID」区间），多线程下到本地 | 双击即用的图形界面 |
| **tagstat** | 统计。给「频道 + hashtag」，数出该标签下有多少文件，可导出链接清单 | 命令行 |

两者是**上下游**关系：tagstat 负责「找出有哪些文件」，tdl GUI 负责「把它们下下来」。

```
tagstat  ──（--links 导出 t.me 链接）──►  链接框  ──►  tdl GUI  ──►  本地文件
```

底层都依赖同一个内核 `tdl.exe`（[iyear/tdl](https://github.com/iyear/tdl) v0.20.4，MIT），它负责所有 MTProto 通信。

---

## 0. 先读这段

**这是什么**：Windows 上的 Telegram 批量下载器（图形界面）+ 频道标签统计器（命令行）。除了 Telegram 本身，不连任何第三方服务。

### 使用条款与免责声明

- 本项目**只提供工具，不提供、不托管、不代理任何内容**。下载什么、下多少由使用者自己决定
- 请只下载你有权访问、且有权保存的内容。转载或传播受版权保护的内容，后果由使用者承担
- 用**你自己的** Telegram 账号登录。批量拉取会消耗账号配额，可能触发官方 FloodWait 限流，严重时影响账号，风险自负
- 代码按 MIT 协议「按原样」提供，不附带任何明示或暗示的担保

### 内核要自己下（仓库不含 tdl.exe）

48 MB 的二进制没有入库。到 [iyear/tdl 的 releases](https://github.com/iyear/tdl/releases) 取 **v0.20.4 / Windows 64-bit**，把解压出的 `tdl.exe` 放进 `tdl\` 目录，然后核对校验和：

```powershell
cd tdl
Get-FileHash .\tdl.exe -Algorithm SHA256
# 对照 tdl\tdl_checksums.txt
```

### 协议

本仓库代码 **MIT**（见 `LICENSE`）。内置内核 tdl 归 [iyear](https://github.com/iyear/tdl) 所有，同为 MIT；若再分发它的二进制，保留 `tdl\LICENSE`。

---

## 1. 30 秒上手

### 先登录（**只做一次，必读**）

登录会话保存在**当前电脑**的 `%USERPROFILE%\.tdl\data`，不随这个文件夹走。**没登录时 tdl 不报错，只会静默卡住**——这是新人最容易卡住的地方。

> **登录命令必须带 `--proxy`。** 不带就是直连 Telegram 数据中心，国内连不上，表现是「卡住不动 / 导入失败 / 二维码不刷新」，而且不报错。这是实测踩过的坑。
>
> 本机实测可用的命令（Clash Verge 混合端口 **7890**）：

```powershell
.\tdl\tdl.exe login -T qr --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890
```

手机 Telegram → 设置 → 设备 → 扫描终端里的二维码。**二维码 30 秒过期**，过期就重跑；需在 **Windows Terminal** 里跑，旧版 cmd 渲染不出二维码。

另外两种方式（同样必须带 `--proxy` 和 `--ntp`）：

```powershell
# 方式二：复用已登录的 Telegram Desktop 会话。先完全退出桌面端（托盘右键 → Quit）
# 非标准安装路径（不在 %APPDATA%\Telegram Desktop）必须用 -d 显式指定
.\tdl\tdl.exe login -T desktop -d "D:\Telegram Desktop" --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890

# 方式三：手机号 + 验证码
.\tdl\tdl.exe login -T code --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890
```

出现 `Choose a user id:` 时用 ↑↓ 选账号，**按回车确认**（按 Esc / Ctrl+C 会话不会写入）。

**登录成功的判据**——别靠「没报错」判断，跑这条：

```powershell
.\tdl\tdl.exe chat ls --proxy http://127.0.0.1:7890
```

能列出会话列表（private / group 一堆名字）就是真的授权成功；报 `not authorized. please login first` 就是没成。

两个硬约束：

- **同一时间只能有一个 tdl 进程**。GUI 开着再跑命令会报 `Current database is used by another process`（bolt 库独占锁）；卡死的登录进程要用 `taskkill /PID <pid> /F` 清掉
- 会话文件 `%USERPROFILE%\.tdl\data\default` 等于账号凭证，**不要打包发给别人**；换电脑/换 Windows 账户要重新登录一次

### 启动 GUI

两种方式，日常用 A，出问题用 B。

**A. 双击 bat（隐藏窗口，日常用这个）**

```
D:\Tools\tg-toolkit\tdl\tdl_gui.bat
```

`tdl_gui.bat` 全文就一条命令：

```bat
@echo off
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0tdl_gui.ps1"
```

`-WindowStyle Hidden` 的代价是**脚本抛异常时你看不到任何报错**——所以有了 B。

**B. 控制台方式（保留窗口，报错直接打出来）**

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\Tools\tg-toolkit\tdl\tdl_gui.ps1"
```

什么时候用 B：**双击没反应 / 窗口一闪而过 / 界面起来了但点按钮没动作 / 进度一直 0%**。这几种都是脚本内部出错但被隐藏窗口吞掉了，用 B 跑一遍就能看到真实堆栈。

### 下载

粘链接 → 点「开始下载」。

> 点开始后**前 5–10 秒进度是 0%**，tdl 正在做 NTP 对时 + 连接数据中心 + 解析频道，属正常，别当卡死。

### 统计

在包根目录（cmd.exe）：

```bat
tgstat\tagstat.bat example_channel MyTag
```

**PowerShell 要加 `.\`**（PowerShell 不从当前目录找命令）：

```powershell
.\tgstat\tagstat.bat example_channel MyTag
# 或者先 cd tgstat，再 .\tagstat.bat ...
```

---

## 2. 两处必须改成自己的

| 项 | 默认值 | 说明 |
|---|---|---|
| **代理** | 自动探测 | 默认 `http://127.0.0.1:7890`，但**端口变了不用管**：程序启动时发现端口没在听，会自动读 mihomo 的 mixed-port / Verge 配置 / 扫常见端口，并对 `t.me` 做真实 CONNECT 校验后自动改用。要固定就手填；没有代理就清空（直连） |
| **保存目录** | `..\downloads\tdl` | 相对解压位置。建议改成固定盘位，别指向业务目录 |

### 代理端口改了怎么办（v1.3 起自动处理）

Clash / mihomo 的混合端口会变（7897 → 7890 这种），写死的值必然有一天失效。三个入口现在都会自愈：

| 入口 | 行为 |
|---|---|
| `tdl_gui.bat` | 启动时发现「代理」框里的端口没在听 → 自动探测 → 回写界面 + `tdl_gui.json`，日志里留一行提示 |
| `tdl.bat` | 跑之前先 `netstat` 看端口；没在听就探测并替换本次的 `--proxy`，打印 `[INFO] port 7897 is dead - auto detected proxy ...` |
| `tagstat.bat` | 同上，探测结果写进 stderr 提示 |

探测逻辑集中在 **`tdl\proxy_detect.ps1`**，也可单独当命令用：

```powershell
cd tdl
.\proxy_detect.ps1                  # 打印可用代理，如 http://127.0.0.1:7890
.\proxy_detect.ps1 -Json            # {"proxy":"...","source":"pipe|yaml|probe","ms":5}
.\proxy_detect.ps1 -Test "http://127.0.0.1:7897"   # 只校验一个地址，不可用退出码 1
```

判定标准不是「端口开着」，而是**能对本机代理成功 `CONNECT t.me:443` 并拿到 200**——所以 socks 口、别的服务不会被误认成 HTTP 代理。

---

## 3. tdl GUI

完整说明见 **`tdl\README_tdl_gui.md`**（界面逐项解释、故障排查细节）。这里只列最常用的部分。

### 3.0 进度区怎么看（v1.3 改版）

仿百度网盘的三段式：

```
大小                                    状态                    37.4%
37.75 MB/62.82 MB                    ⚡ 6.65 MB/S   剩余时间: 00:00:03
━ 橙→珊瑚渐变胶囊进度条 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

| 字段 | 说明 |
|---|---|
| **大小** | `已下载/总大小`。tdl 本身不上报总大小，这里是按 `已下载 ÷ 百分比` 反推的；进度 <3% 时显示 `-- MB`（反推误差太大），每涨 4% 才重估一次，终值与真实大小差 0.1% 以内 |
| **状态** | ⚡ + 实时速度，单位统一成 `MB/S` |
| **剩余时间** | `时:分:秒`，取自 tdl 的 `~ETA`；解析不到显示 `--:--:--` |
| **进度条** | 自绘胶囊条（系统 ProgressBar 改不了颜色）；多文件时只反映**当前文件** |

底下的状态行仍保留 tdl 原始输出（`37.4%  37.75 MB in 5.7s; ~ETA: 3s; 6.65 MB/s`），需要核对速率时看它。

### 3.1 链接怎么写

一行一个，全部都能识别：

```
https://t.me/example_channel/8907
https://t.me/example_channel/8907?t=0
https://t.me/example_channel/4639?comment=488484
https://t.me/example_channel/4639?comment=488484-488509     ← 区间
https://t.me/频道名/1200-1250                          ← 帖子 ID 区间
```

- **`?comment=` 不要删**。带它才定位到关联讨论组里的那条评论，删了就变成下载主帖本身
- `?t=0` 这类参数原样传下去，tdl 自己会忽略

### 3.2 区间：只给首尾 ID

手里只有「第一条 488484、最后一条 488509」时，不用手写 26 行：

```
https://t.me/example_channel/4639?comment=488484-488509
```

点「开始下载」时自动展开成 26 条，日志显示 `区间已展开：1 行 → 26 条`。

- 起止写反会自动纠正（`509-484` 等价于 `484-509`）
- 单行最多展开 1001 条，单次任务总数上限 1000 条
- 只写 `488484-488509` 不带链接无效，会弹窗提示补全

### 3.3 分批与限流

一次超过 **25 条** 会自动分批，一批跑完自动接下一批（日志显示 `—— 第 1/4 批（25 条）——`）。

分批不是为了命令行长度（虽然 cmd 上限 8191 字符也确实不够），而是**限流**：实测一次性扔 50 条给 tdl，取消息阶段就被 Telegram 限流，三分钟一个文件都下不来；25 条一批稳定在 90 秒左右。

v1.2 起固定加两个参数兜住这种情况：

| 参数 | 值 | 作用 |
|---|---|---|
| `--delay` | 800ms | 每个任务之间停一下，从源头降低被限流概率 |
| `--reconnect-timeout` | 90s | 90 秒没进展就放弃这条、继续下一条 |

tdl 自己的默认重连超时是 **5 分钟**——被限流后界面就是「0 B/s 静默三分钟」，看起来像死机。

### 3.4 线程 / 并发

| 参数 | 默认 | 建议 | 实测 |
|---|---|---|---|
| 线程 | 8 | **16 足够** | 8→2.93 MB/s，16→3.35，32→2.93，64→3.05（同一 51.71 MB 文件） |
| 并发 | 2 | 2–4 | 太高容易触发 FloodWait |

### 3.5 Clash 测速

「测速」→ 列出该分组所有节点延迟，最快排第一 → 想切就点「用最快」。

- **不需要**在 Verge 里开「外部控制」。程序优先连 HTTP 接口，连不上自动走 mihomo 命名管道 `\\.\pipe\verge-mihomo`
- 只支持 `Selector` 分组。`url-test` / `fallback` 由内核自己调度，手动切会被覆盖，所以不会出现在下拉框
- 切完会用你的代理真实访问一次 `t.me` 并写进日志——Clash 的测速终点是 `gstatic.com`，**节点能过那个探测不代表 Telegram 能连**
- 测速那 3–5 秒界面会卡住，正常

### 3.6 三个复选框

| 选项 | 什么时候勾 |
|---|---|
| 相册整组 `--group` | 链接指向相册消息，不勾只下主文件 |
| `--takeout` | 大批量下载时降低 FloodWait 概率，代价是速度略慢 |
| `--serve` | 起本地 HTTP 服务交给 IDM / aria2 拉，通常比内置下载再快一点 |

### 3.7 常见问题（详版见 `tdl\README_tdl_gui.md` 第 7 节）

| 现象 | 原因 | 处理 |
|---|---|---|
| 双击没反应 / 窗口一闪而过 | 脚本抛异常但启动器隐藏窗口 | 改用控制台启动（见 §1「启动 GUI」B 方式）：`powershell -NoProfile -ExecutionPolicy Bypass -File "D:\Tools\tg-toolkit\tdl\tdl_gui.ps1"`，报错会直接打出来 |
| 一直 0% | 才点了几秒 / 代理没开 / 链接失效 | 等 10 秒 → 查代理端口 → 浏览器验证链接 |
| 卡住 0 B/s（单条） | 被限流 | 停止 → 测速→用最快 → 重开（`--skip-same` 会跳过已完成的） |
| 卡住 0 B/s（全部） | 节点不通 | 换节点 |
| 几百条下得慢 | 单条约 4 秒，进度条按单个文件算 | 156 条约 10 分钟，耐心等 |
| 中文乱码 | `.ps1` 的 BOM 被编辑器去掉 | 见第 7 节 |
| 能不能选 480p / 720p | **不能**，见下方局限 | 需改走 MTProto |

### 3.8 已知局限

- **无法选清晰度**。Telegram 的 480p/720p/1080p 存在 `AltDocuments` 里，是**独立文档**各有自己的 id；`tdl` 只读主文档，没有 `--quality` 参数。所以拿到的永远是主文件（可能很大）
- **不能真续传**。`--continue` 实测会把 `.tmp` 清零重下，所以 GUI 没启用。**停止 = 重下**，大文件别中途停
- 多文件时进度条只反映当前文件，不是总进度
- 几百条任务中断后再跑，靠 `--skip-same`（文件名 + 大小）跳过已完成

---

## 4. tagstat

完整说明见 **`tgstat\README.md`**，技术细节见 **`tgstat\HANDOFF_tagstat.md`**。

```bat
tgstat\tagstat.bat <频道> <标签> [选项]
```

频道可写 `@名字` / `名字` / 整条 `https://t.me/名字`；标签带不带 `#` 都行，不区分大小写。

### 4.1 三条最常用

```bat
:: 只要数字
tgstat\tagstat.bat example_channel MyTag

:: 看清每条命中帖（ID / 文件数 / 角色 / 时间 / 摘要）
tgstat\tagstat.bat example_channel MyTag --list

:: 导出链接清单，丢给 GUI 下载
tgstat\tagstat.bat example_channel MyTag --links=links.txt
```

### 4.2 输出长什么样

```
频道 @example_channel  标签 #MyTag
──────────────────────────────────────────────
  导出消息          4528 条
  其中相册          1291 组
  带该标签的帖        33 条
  纯文字公告         3 条
  文件合计          94 个
  视频            92 个
  图片            2 个
  时间跨度          2026-11-18 22:51 ~ 2026-11-30 06:25
  消息 ID         986 ~ 4168
  标签身份          作者本人 28 帖 / 92 个文件
                无 Author 行 5 帖 / 2 个文件
  一致性校验         28/28 帖「角色标签数=文件数」吻合
```

**「标签身份」这一行很重要**：caption 里 `Author: #X` 表示这条是 X 的作品；`Authors represented in this group: … #X …` 只是合集公告把 X 列进了名单，文件不属于 X。所以数字会分成「作者本人」和「仅被列名」两行。

**「一致性校验」**是自检：caption 里 `Characters: #A #B #C` 的标签数应当等于该相册的文件数。`28/28` 说明归组没错；如果出现 `25/28`，说明有相册归组错了。

### 4.3 全部选项

| 选项 | 作用 |
|---|---|
| `--links=<文件>` | 把命中文件写成一行一个 `t.me` 链接 |
| `--author-only` | 只导出「作者本人」帖子的文件，排除「仅被列名」 |
| `--list` | 打印每条命中帖明细 |
| `--all-tags` | 附带列出频道出现最多的 20 个标签，用来确认标签实际写法 |
| `--from=<json>` | 复用已有导出文件，不联网 |
| `--json` | 输出 JSON，便于二次处理 |
| `--proxy=<url>` | 默认 `http://127.0.0.1:7890`（本机实测端口），传 `--proxy=` 空值不走代理 |
| `--ntp=<host>` | 默认 `ntp.aliyun.com` |
| `--keep` | 保留导出的原始 JSON（默认删除） |

### 4.4 注意

- **`--links` 的相对路径相对当前目录**，不是脚本目录。要固定位置就写绝对路径
- 每次都要全量导出，4500 条频道约 40 秒。反复调参时用 `--keep` 留一份 JSON，再用 `--from` 复算
- 统计不到时的三个原因：标签写法不同（繁简/大小写/下划线）→ 加 `--all-tags`；标签在**评论区**而不是正文 → 工具读不到；纯图片帖无 caption

---

## 5. 两个工具串起来

### 场景 A：把某标签下的文件全下下来

```bat
:: 1. 先看有多少、是否划算
tgstat\tagstat.bat example_channel MyTag

:: 2. 确认后导出链接
tgstat\tagstat.bat example_channel MyTag --author-only --links=D:\Tools\tg-toolkit\tdl\links_halflove.txt
```

3. 打开 `links_halflove.txt`，全选复制，粘进 GUI 链接框，点开始。超过 25 条会自动分批。

### 场景 B：只给首尾 ID（评论区）

```
https://t.me/example_channel/4639?comment=488484-488509
```

写进 GUI 一行即可，自动展开 26 条。

### 场景 C：先统计再挑着下

`--list` 看明细，挑出想要的 ID 区间，再写成 `https://t.me/频道/ID1-ID2` 喂给 GUI。

---

## 6. 目录结构

```
tg-toolkit-v1.3/
├── START_HERE.txt            30 秒上手（纯文本）
├── README.md                 本文档
├── AI_HANDOFF.md             ★ 一页纸交接单（环境 / 红线 / 验收清单 / 坑速查）
├── AI_HANDOFF.template.md    交接单模板，换新项目照着填
├── HANDOFF.md                深度交接文档（架构 / 代码地图 / 约定 / 路线图）
├── LICENSE                   本仓库 MIT + tdl 第三方声明
├── .gitignore                tdl.exe / tdl_gui.json / *.bak / downloads 不入库
├── .gitattributes            换行约束（ps1 与 bat 必须 CRLF）
├── tdl/
│   ├── tdl_gui.bat           双击入口（隐藏窗口）
│   ├── tdl_gui.ps1           GUI 主程序（1231 行）★ 主要改这个
│   ├── proxy_detect.ps1      代理端口自动探测（可当命令，也可被 GUI 当库引入）
│   ├── tdl_gui.json          配置（首次运行自动生成，不入库）
│   ├── tdl.exe               下载内核 48.9 MB，v0.20.4，**不入库**，自行下载
│   ├── tdl.bat               命令行版备用入口（GUI 不调用它）
│   ├── README_tdl_gui.md     GUI 完整使用说明
│   ├── HANDOFF_tdl_gui.md    GUI 技术交接（代码地图 / 坑 / 路线）
│   ├── LICENSE               tdl 的 MIT 协议
│   └── README.md / README_zh.md   tdl 上游说明
└── tgstat/
    ├── tagstat.bat           启动器（纯 ASCII，勿加中文）
    ├── tagstat.js            主程序（330 行，无第三方依赖）
    ├── README.md             使用说明
    └── HANDOFF_tagstat.md    技术交接
```

---

## 7. 改代码前必须知道（编码是硬约束）

| 文件 | 编码 | 换行 | 能写中文吗 |
|---|---|---|---|
| `tdl\tdl_gui.ps1` | UTF-8 **带 BOM** | CRLF | 能 |
| `tdl\tdl_gui.bat` | ASCII | CRLF | **不能** |
| `tdl\tdl.bat` | ASCII | CRLF | **不能** |
| `tgstat\tagstat.bat` | ASCII | CRLF | **不能** |
| `tgstat\tagstat.js` | UTF-8 | 无要求 | 能 |

两个真实事故：

1. `.ps1` 存成 UTF-8 **无 BOM** → PowerShell 5.1 按 ANSI 解读，所有中文乱码
2. `.bat` 里写中文 + `chcp 65001` → cmd 按新代码页重算行偏移，从半个汉字处切断，把后半截当命令执行，报 `'偏差过大' is not recognized as an internal or external command`

修 BOM：

```powershell
$p = "...\tdl\tdl_gui.ps1"
$c = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
[System.IO.File]::WriteAllText($p, $c, (New-Object System.Text.UTF8Encoding($true)))
```

---

## 8. 环境

- Windows 10 / 11
- 系统自带 PowerShell **5.1**（不是 pwsh 7）
- Node.js ≥ **16.7**（tagstat 用 `fs.cpSync`；实测 v22.22.2）
- 代理客户端（Clash / v2rayN / …），或直连
- **不需要** Python，**不需要** .NET 运行时，**不需要** npm install

---

## 9. 谁看哪份文档

| 你是 | 看这个 |
|---|---|
| 第一次用，想赶紧下东西 | `START_HERE.txt` → 本文件第 1、3 节 |
| 想知道某个按钮/参数什么意思 | `tdl\README_tdl_gui.md` |
| 想知道怎么统计某个标签 | 本文件第 4 节 + `tgstat\README.md` |
| **把一个 AI 拉进来接手开发** | **`AI_HANDOFF.md`**（一页纸：环境、红线、验收清单、坑速查） |
| 想继续开发新功能（人或 AI） | `HANDOFF.md` → `tdl\HANDOFF_tdl_gui.md` / `tgstat\HANDOFF_tagstat.md` |
