# TG Toolkit — AI 交接文档

> **给接手继续开发的下一个 AI / 开发者。**
> 目标：让你不问原作者，就能理解现状、避开已知的坑、知道下一步改哪里。
>
> **第一次接手？先看根目录的 `AI_HANDOFF.md`**（一页纸：环境、红线、验收清单、已知坑速查）。
> 那份是入口索引，这份是深度正文——两者分工，不要互相复制内容。
>
> 读法：先读第 0–4 节（约 5 分钟）建立全貌，再按你要动的模块跳到第 5 或第 6 节。
> 第 5、6 节只是摘要，**详细内容在同目录的 `tdl/HANDOFF_tdl_gui.md` 和 `tgstat/HANDOFF_tagstat.md`**，动代码前务必读对应的那份。

---

## 0. 三十秒全貌

两个 Windows 工具，共享同一个 Telegram 内核 `tdl.exe` v0.20.4：

- **`tdl/`** — PowerShell + WinForms 的图形下载器，905 行单文件，零依赖，双击即用。支持「首尾 ID 区间」展开、自动分批、限流防护、Clash 节点测速切换。
- **`tgstat/`** — Node.js 命令行统计器，296 行单文件，零第三方依赖。给「频道 + hashtag」，数出对应帖子的文件数，可导出 `t.me` 链接清单喂给 GUI。

**当前状态**：两个工具都已在真实频道跑通，功能可用；**没有版本控制、没有安装包、没有单元测试**。验证手段是靠内置测试钩子 + 对照 Telegram 客户端人工核数。

**最重要的一句话**：这个项目里最贵的资产不是代码，是第 8 节那些「踩过的坑」。改代码时如果发现某处写法看起来多余、绕、反直觉，**先假设它是为了绕开某个已被验证的真实故障**，读完注释再动。

---

## 1. 项目背景与用户

用户是安全研究者，日常做的是「拿到一个 Telegram 频道 → 找出某个标签下有哪些文件 → 批量下载到本地分析」。

真实使用形态（不是假设，是观察到的）：

- 手里常常只有**首尾两个消息 ID**（比如评论区 `488484` 到 `488509`），中间几十上百条要一次下完 → 催生了区间语法
- 会**反复**给「频道 + 标签」问「这个标签下有多少文件」→ 催生了 tagstat
- 频道内容量大（单个频道 4500+ 条消息、单个文件最大验过 1.34 GB），所以**限流、卡死、节点变慢**是最高频的抱怨
- 用 Clash 系代理，节点用久了会变慢，希望能在下载器里直接测速切换 → 催生了 Clash 模块

**这意味着新功能的评价标准是「少点几次、少等几分钟」，不是「功能多」。** 不要为了架构漂亮引入依赖或重写。

---

## 2. 现状快照（2026-12-05 更新）

| 项 | 值 |
|---|---|
| 代码仓库 | `https://github.com/yingqian1984/tg-toolkit`（Private），分支 `main` |
| 包版本 | `tg-toolkit-v1.3` |
| GUI 版本 | v1.3（清空日志 / 区间展开 / 自动分批 / 停滞检测 / 限流防护 / **代理自愈** / **仿百度云进度区**） |
| `tdl_gui.ps1` | 1,231 行，51,290 字节，UTF-8 **BOM** + CRLF |
| `proxy_detect.ps1` | 252 行，10,224 字节，UTF-8 **BOM** + CRLF（2026-12-04 新增） |
| `tdl.bat` | 244 行，纯 ASCII + CRLF |
| `tagstat.js` | 330 行，12,516 字节，UTF-8 + LF |
| `tdl.exe` | v0.20.4，commit `9d7d49e`，48.9 MB，SHA256 `2c4057446d95fb0ebefe3ac6d81bf534b5b34363d01109c64aae1c3143cee56b`，**不入库** |
| Node.js | v22.22.2（代码只要求 ≥ 16.7） |

### 已核验的基线数据（改完用它对比，能最快发现算错）

| 对象 | 结果 |
|---|---|
| `example_channel/8907` | 1,343,416,685 字节，与 Telegram 元数据逐字节一致 |
| `example_channel/8892` | 54,218,181 字节，同上 |
| `@example_channel` 全量 | 4,528 条消息 / 1,291 组相册 |
| `@example_channel` `#MyTag` | 33 帖 / 94 文件（92 视频 + 2 图片）；作者本人 28 帖 / 92 文件；无 Author 行 5 帖 / 2 文件；ID 986–4168；`--author-only --links` 导出 **92 行**；一致性校验 28/28 |
| 限流实测 | 25 条一批 ≈ 84–90 秒跑完；50 条一批前 3 分钟 0 文件；8/20 条正常 → 瓶颈是「一次解析多少 URL」 |
| 线程实测（51.71 MB 单文件） | 8 线程 2.93 MB/s，16 线程 3.35，32 线程 2.93，64 线程 3.05 |

---

## 3. 硬性环境事实（先看，能省半小时）

| 项 | 实际情况 |
|---|---|
| OS | Windows 10/11，中文区域 |
| Shell | **Windows PowerShell 5.1**（`powershell.exe`），不是 pwsh 7。不要用 `??`、`?.`、三元 `?:` |
| GUI 框架 | WinForms（`System.Windows.Forms`），系统自带 |
| 下载内核 | `tdl.exe` v0.20.4，Go 编译，**输出固定 UTF-8**，进度条用 ANSI 转义刷新 |
| Python | **只有 WorkBuddy 内置 3.13，且未编译 tkinter**；系统 `WindowsApps\python.exe` 是未安装存根 |
| 代理 | Clash 混合端口 `127.0.0.1:7890`；Clash 控制接口默认 `127.0.0.1:9097`（未开）+ 命名管道 `\\.\pipe\verge-mihomo`（可用） |
| 会话 | `%USERPROFILE%\.tdl\data`（bolt 单文件库，**全局锁**） |

**结论：不要提议改用 Python + tkinter 重写。** 这台机器跑不起来。要换技术栈只能选 WinForms / WPF / 编译好的单文件程序。

### 3.1 登录（2026-12-04 实测通过，改任何网络相关代码前先看这节）

**前置条件，没有例外**：`tdl.exe` 是 Telegram 用户客户端（MTProto），不是 HTTP 下载器。`t.me` 链接只是坐标，真实字节要从 DC 取，每次握手都要 `auth_key`。**未登录时 tdl 不报错，只静默卡住**（进度条永久 0%）——所有「下载不动 / 统计超时」的排查都应该先确认这一步。

**唯一实测通过的完整命令**（Windows Terminal，旧版 cmd 渲染不出二维码）：

```powershell
.\tdl.exe login -T qr --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890
```

手机 Telegram → 设置 → 设备 → 扫终端二维码，30 秒过期。

**三个踩过的坑，都是真实故障，不是理论风险**：

| 坑 | 现象 | 根因 |
|---|---|---|
| 漏 `--proxy` | 卡住不动 / `-T desktop` 导入失败 / 二维码不刷新，**不报错** | 直连 Telegram DC，本机直连 `t.me` 实测 10 秒超时（HTTP 000）；走 7890 是 1.8 秒 200 |
| 代理写 7897 | `connectproxy: dial tcp 127.0.0.1:7897: connectex: ... actively refused it` | 本机 Clash Verge 混合端口是 **7890**；7897 无任何进程监听（老包默认值，已全量改正） |
| 卡死进程占库 | `Current database is used by another process` | bolt 库全局独占锁；`tdl.exe login -T qr` 挂在网络上不退，后续所有 login 都打不开库。`taskkill /PID <pid> /F` 清掉 |

**另外两种方式**（同样必须带 `--proxy`）：

```powershell
# 复用 Telegram Desktop 会话。先完全退出桌面端（托盘右键 Quit）
# 本机桌面端是自定义路径 D:\Telegram Desktop，不在 %APPDATA%，必须用 -d 显式指定，
# 否则 tdl 只探测标准路径 → 直接失败
.\tdl.exe login -T desktop -d "D:\Telegram Desktop" --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890

# 手机号 + 验证码
.\tdl.exe login -T code --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890
```

**验证登录是否真的成功**（唯一可靠判据，别靠「没报错」）：

```powershell
.\tdl.exe chat ls --proxy http://127.0.0.1:7890
```

能列出 `private` / `group` 会话列表 = 授权有效；报 `not authorized. please login first` = 没成。**注意会话库文件大小不是判据**——未授权时也会是 64 KB。

**两条硬约束**：

- 同一时间**只能有一个 tdl 进程**（GUI 也算），第二个会直接报库锁错误
- `%USERPROFILE%\.tdl\data\default` 是账号凭证，等同密码，不得随包分发

---

### 3.2 代理端口自愈（`tdl\proxy_detect.ps1`，2026-12-04 新增）

**要解决的问题**：Clash / mihomo 的混合端口是用户可随时改的（本机就从 7897 改成了 7890），任何写死在配置/脚本里的端口迟早失效，而失效表相是「静默卡住」——非常难查。所以不要再往任何地方硬编码端口，统一走这个探测器。

**探测顺序**（命中即返回，每步都做真实握手校验）：

1. mihomo 控制接口 —— 命名管道 `\\.\pipe\verge-mihomo`（备选 `clash-verge` / `mihomo` / `clash`）`GET /configs`，取 `mixed-port`。**最权威**，端口怎么改都能读到
2. Clash Verge 等客户端配置文件里的 `mixed-port` / `port`
3. 常见端口列表 `7890 7891 7897 7898 7899 1080 1081 10808 10809 2080 2081 8889 20171 20172 6152 6153`

**校验方式不是「端口开着」而是**：对候选端口发 `CONNECT t.me:443`，只有返回 `HTTP/1.x 200` 才算数。这样能排除 socks 口、其他本地服务误判成 HTTP 代理。

**三个入口都接好了**：

| 入口 | 接入点 | 行为 |
|---|---|---|
| `tdl_gui.ps1` | `Repair-Proxy()`，在 `$script:` 赋值之后、事件绑定之前执行 | 端口不在听 → 探测 → 回写 `$txtProxy` + `Save-Cfg` + `Add-Log` 一行 |
| `tdl.bat` | `:ready` 之后、打印 banner 之前 | `netstat` 判死 → 调 ps1 → 替换 `PROXY` 变量 |
| `tagstat.js` | `healProxy()`，参数解析之后 | `-Test` 校验当前值，失败则自动探测，结果写 stderr |

**关键实现细节（改的时候别踩）**：

- **GUI 用「库模式」引入，不启子进程**：`. proxy_detect.ps1 -Library` 然后调 `Find-WorkingProxy`。脚本主流程包在 `if (-not $Library) { ... }` 里，因为主流程有 `exit`，直接点引入会把整个 GUI 带退出。早期版本用 `Start-Process -Wait -RedirectStandardOutput` 抓 stdout，实测**不生效**（配置不回写），已废弃
- **`tdl.bat` 里新增的注释必须是纯 ASCII**。cmd 按 ANSI 代码页解析 .bat，UTF-8 中文注释的第二字节会和后面的 `H`/`T` 等字符粘成双字节，导致 `'TTP' is not recognized` 这种诡异报错（实测踩过）
- 端口解析：`%PROXY:http://=%` 去掉协议再 `for /f "tokens=2 delims=:"` 取端口，不要用 `tokens=3` 硬数冒号
- 探测器输出必须是**纯地址或纯 JSON**，不能夹日志，否则调用方没法直接取用；错误信息一律不往 stdout 写

**独立用法**（排查时最快）：

```powershell
cd tdl
.\proxy_detect.ps1                                  # http://127.0.0.1:7890
.\proxy_detect.ps1 -Json                            # {"proxy":"...","source":"pipe","ms":5}
.\proxy_detect.ps1 -Test "http://127.0.0.1:7897"    # 死端口，退出码 1
```

`source` 取值：`pipe`（来自 mihomo API）/ `yaml`（来自配置文件）/ `probe`（扫端口扫到）/ `given`（-Test 传入）/ `not-found`。

---

## 4. 架构与数据流

```
┌─────────────────────────────────────────────────────────────────┐
│  tdl_gui.ps1  (PowerShell 5.1 + WinForms, 单进程)                │
│                                                                 │
│  控件 ──► btnStart.Click                                        │
│            ├─ Expand-LinkLines()   区间 → 逐条链接               │
│            ├─ 切成 25 条一批 ($script:Batches)                   │
│            ├─ Start-Batch()  写 %TEMP%\tdl_gui_run.cmd          │
│            └─ Start-Process cmd.exe /c 该bat  (Hidden, 拿 PID)   │
│                                                                 │
│  Timer 300ms ──► 读 %TEMP%\tdl_gui_out.log 尾部 8KB              │
│                  ├─ Remove-Ansi()  剥 ESC 序列                   │
│                  ├─ 取尾部最后一个 "%" 紧跟 "[" → 进度条          │
│                  ├─ 含 % 或 done! 的行 → 状态行                   │
│                  ├─ 60 秒 0 B/s → 停滞提示                        │
│                  └─ Proc.HasExited → 收尾 / 续跑下一批            │
└──────────────────────────────┬──────────────────────────────────┘
                               │ cmd.exe（进程树根，停止时 /T /F 整树杀）
                               ▼
                          tdl.exe  ──►  Telegram DC  ──►  本地文件

┌─────────────────────────────────────────────────────────────────┐
│  tagstat.js  (Node, 一次性进程)                                  │
│  频道+标签 ──► tdl.exe chat export --all --with-content -o tmp   │
│            ──► JSON.parse → groupAlbums() → 正则匹配 caption     │
│            ──► roleOf() 分角色 → 统计 + 交叉校验                  │
│            ──► 控制台表格 / --json / --links=<文件>               │
└─────────────────────────────────────────────────────────────────┘
```

**两个模块唯一的耦合点**：tagstat 通过 `--links` 产出的 `t.me` 链接文件，人工粘进 GUI 的链接框。没有进程间通信、没有共享配置。

**为什么要绕一层 cmd.exe**：`Start-Process` 无法在隐藏窗口的同时把 stdout+stderr 重定向到文件。所以先写临时 `.cmd`，再让 `cmd.exe /c` 跑它，靠 bat 里的 `> log 2>&1` 完成重定向；同时 `cmd.exe` 的 PID 就是进程树根，停止时 `taskkill /PID <cmdPid> /T /F` 能连 tdl.exe 一起杀。

**排障时先看这三个临时文件**：

| 路径 | 内容 |
|---|---|
| `%TEMP%\tdl_gui_run.cmd` | 本次实际执行的命令行，可直接复制到终端复现 |
| `%TEMP%\tdl_gui_out.log` | tdl 完整输出，每次开始前删除重建 |
| `%TEMP%\tdl_gui_debug.txt` | 仅 Timer 内部异常时追加，正常不存在 |

---

## 5. 模块一：tdl GUI（摘要）

> 详细交接见 **`tdl/HANDOFF_tdl_gui.md`**（代码地图到行级、Clash 模块六个实现细节、测试钩子用法）。这里只列摘要和最容易改坏的地方。

### 5.0 启动方式（两个入口，行为不同）

| 入口 | 命令 | 特点 |
|---|---|---|
| bat（日常） | `tdl\tdl_gui.bat` 或 `cmd /c start "" "<绝对路径>\tdl_gui.bat"` | 隐藏窗口，双击即用 |
| 控制台（排障） | `powershell -NoProfile -ExecutionPolicy Bypass -File "D:\Tools\tg-toolkit\tdl\tdl_gui.ps1"` | 保留窗口，异常/堆栈直接可见 |

`tdl_gui.bat` 全部内容：

```bat
@echo off
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0tdl_gui.ps1"
```

`-WindowStyle Hidden` 是排障最大障碍：**脚本抛异常时用户看不到任何东西**，表现为「双击没反应」或「窗口一闪而过」。所以只要用户报「起不来 / 点了没动作 / 进度一直 0%」，第一条指令就是让他用控制台方式重跑。文档里这两个入口必须成对出现，只给 bat 等于把排查路堵死。

### 5.1 代码地图（顶层）

| 行号 | 内容 |
|---|---|
| 1–16 | 依赖、路径常量、全局状态 |
| 18–21 | **下载节奏常量** `CmdDelayMs = 800` / `ReconnectTo = '90s'`（调松紧改这两个） |
| 23–54 | 配置默认值 + 读 `tdl_gui.json` + `Save-Cfg` |
| 67–258 | Form 与全部控件（**绝对坐标，没有 TableLayout**） |
| 186–232 | 进度区控件：表头 / 大小 / 速度 / 剩余时间 / 自绘胶囊条 |
| 272–395 | 进度区函数：单位换算、`Format-Eta`、`New-RoundRectPath`、`Update-Bar`、`Set-Progress`、`Reset-ProgressArea` |
| 397–471 | **`Apply-ProgressLine`** 解析 tdl 进度行（含总量反推） |
| 473–492 | **`Expand-LinkLines`** 区间展开 |
| 494–506 | **`Remove-Ansi`** 剥 ESC 控制序列 |
| 531–660 | Clash 接口层（HTTP + 命名管道双通道） |
| 722–775 | **`Repair-Proxy`** 启动时代理端口自愈（见 §3.2） |
| 777–829 | **`Start-Batch`** 按批拼参数、起进程 |
| 831–888 | **`btnStart`** 校验 → 展开 → 切批（`$CHUNK = 25`） |
| 1046–1135 | Timer Tick：进度解析 + 停滞检测 + 续跑下一批 |
| 1148–1200 | 七个测试钩子（DEMO / LAYOUTTEST / PARSETEST / SELFTEST / RANGETEST / SPEEDTEST / AUTOTEST） |

### 5.2 进度区（仿百度云，2026-12-04 改造）

原来只有「系统 ProgressBar + 百分比 + 一行原始状态」。现在改成三段信息 + 自绘胶囊条：

```
大小                                    状态                    37.4%
37.75 MB/62.82 MB                    ⚡ 6.65 MB/S   剩余时间: 00:00:03
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

**关键事实：tdl 不输出文件总大小。** 它给的是 mpb 渲染的一行
`27.8% [====>  ] [5.00 MB in 7.085s; ~ETA: 19s; 722.63 KB/s]`，只有「已下载」。

所以 `Apply-ProgressLine` 里总量是反推的：`总 = 已下载 × 100 / 百分比`。三个必须保留的保护：

1. **百分比 < 3% 不反推**（显示 `-- MB`）。120 KB / 0.5% 会算出 23 MB，误差 100 倍
2. **每涨 4% 才重估一次**。误差 ∝ 1/百分比，逐帧重估会让数字每 300ms 跳一次
3. **百分比回落 = 换文件**（`pct < LastPctSeen - 1`），总量作废重估，否则跨文件会串

另外 `done!` 行单独处理（没有百分比），从中取最终大小直接把 `已下载/总量` 补成 `X/X`。

**为什么自绘进度条**：WinForms 的 `ProgressBar` 在开启视觉样式（`EnableVisualStyles`）后**忽略 ForeColor/BackColor**，上不了色。改成 `Panel` + 每帧画 Bitmap 当 `BackgroundImage`：

- `New-RoundRectPath` 画胶囊（两端半圆，`AddArc` 各 180°）
- `LinearGradientBrush` 横向渐变 `(255,209,128) → (255,128,110)`
- 每次更新 `Dispose` 旧 Bitmap，否则 300ms 一张会稳定泄漏内存
- 必须挂 `Add_Resize` 重画，否则拉伸窗口后位图被拉糊

**验证钩子**（都不联网、不下载）：

| 环境变量 | 作用 |
|---|---|
| `TDL_GUI_PARSETEST='<进度行>'` | 喂假进度行，打印 PCT/SIZE/SPEED/ETA；多行用 `\|\|` 分隔，可验证换文件复位 |
| `TDL_GUI_LAYOUTTEST=1` | 打印 12 个关键控件的 L/T/R/B 和 ClientSize，核对压字/出界 |
| `TDL_GUI_DEMO=1` | 灌一条 37.4% 的假数据后正常显示窗口，用来看实际效果 |

`TDL_GUI_PARSETEST` 有个坑：`Apply-ProgressLine` 返回百分比，调用时**必须 `$null =` 接住**，否则返回值会混进输出流，把 ETA 行拼成 `00:00:1930` 这种鬼东西。

### 5.3 拼出的命令行

```
"<BaseDir>\tdl.exe" dl
    -u "<url1>" [-u "<url2>" ...]
    -d "<dir>" -t <threads> -l <conc>
    --skip-same
    --delay 800ms --reconnect-timeout 90s
    --ntp <ntp> --proxy "<proxy>"
    [--group] [--takeout] [--serve]
```

四个刻意设计：始终带 `--skip-same`（绝大多数场景是补漏不是重下）；**不带 `--continue`**（假的，见 5.3）；`--delay` 和 `--reconnect-timeout` 是限流兜底。

### 5.4 最容易改坏的 6 处

1. **分批的串接逻辑**。`$script:Batches` / `$script:BatchNo` 在 Timer 里自增续跑。三个必须记住的点：第一批重定向用 `>`，之后必须 `>>`（否则第二批覆盖第一批日志）；Tick 里起下一批后要 `return` 且**不能复位按钮**（否则用户能起第二个进程）；`btnStop` 必须清空 `Batches` 和 `BatchNo`（否则停止后 Tick 会把下一批又拉起来）。

2. **进度解析**。tdl 的进度是**两段式**输出：

   ```
   39.2% [#####····] [1.98 MB/s; ETA 00:42]
   [#####····]                        ← 单独一行，没有百分比
   ```

   所以「取最后一行」拿不到数。正确做法：对整个尾部 `[regex]::Matches(..., '(\d+(?:\.\d+)?)%\s*\[')` 取**最后一个**。`\s*\[` 不能省——tdl 还有一行 `CPU: 9.38% Memory: ...`，不收紧会把 CPU 占用当成下载进度。

3. **Timer Tick 会静默吞异常**。WinForms 的 Tick 事件里抛异常不弹窗、不写控制台，表现为「进度条永远不动」。新代码必须包 try/catch 并往 `tdl_gui_debug.txt` 追加。已知历史事故：`New-Object byte[] $n` 在某些上下文构造失败 → 必须写成 `[byte[]]::new($n)`。

4. **编码**。`.ps1` 必须 UTF-8 **带 BOM** + CRLF；`.bat` 必须纯 ASCII + CRLF。见第 7 节。

5. **`--ntp` 不可省**。本机时钟曾快 55 秒 → MTProto 返回 `msg_id too high` → tdl 无限重试且不报错。日志特征在 `~\.tdl\log\latest.log`：`initConnection: invoke: rpcDoRequest: msg_id too high`。

6. **Clash 部分**：管道请求必须 **HTTP/1.0**（1.1 回来是 chunked，body 前面带十六进制块长度，`ConvertFrom-Json` 直接炸）；`$req.Proxy = $null` 不能省（Clash 把系统代理指向自己，不置空会绕回自己）；批量测速只能走 `GET /group/{name}/delay`（循环单节点是串行的，105 个节点最坏 5 分钟；group 端点 68 个节点 2–3 秒）。

---

## 6. 模块二：tagstat（摘要）

> 详细交接见 **`tgstat/HANDOFF_tagstat.md`**。这里只列摘要。

### 6.1 代码地图

| 行号 | 内容 |
|---|---|
| 29–30 | `BASE` / `TDL` 路径推导（**依赖 `tgstat/` 与 `tdl/` 同级**，移植必改） |
| 76–117 | 导出：含「会话库被占用 → 复制 storage → 独立实例」兜底 |
| 119–135 | **`groupAlbums()`** 相册归组（核心算法） |
| 164–173 | **`roleOf()`** 区分 `Author:` / `Authors represented in this group:` |
| 175–229 | 主循环 + 汇总 |
| 227–229 | 交叉校验：`Characters:` 标签数 == 组内文件数 |
| 288–295 | `--links` 写出 |

### 6.2 最容易改坏的 4 处

1. **相册必须归组**。Telegram 一条相册是 **N 条独立 message**（N ≤ 10），只有第一条带 caption。不归组 = 「1 条带标签的空文本 + 9 条没有 caption 的孤儿文件」，按 caption 过滤只能捞到 1 条，数字会严重偏小。判定：`id` 连续（间隔 ≤ 12）且 `date`（秒级）完全相同。

2. **CJK 标签不能用 `\b`**。JS 的 `\b` 基于 `\w = [A-Za-z0-9_]`，汉字不是 `\w`，所以 `#汉化\b` 在中文语境里行为不是「词尾」。必须用 `#汉化(?![0-9A-Za-z_])`。这个 bug 曾导致 0 命中。

3. **不能用 `--raw` 导出**。`tdl chat export --raw` 在约 1500 条消息 / 3.8 MB 时**截断 JSON**，末尾断裂，`JSON.parse` 报 `Unexpected end of input`。只能用 `--with-content`。

4. **会话库是全局单文件锁**。GUI 正在下载时跑 tagstat 会报 `Current database is used by another process`。兜底是把 `~/.tdl/data` 复制到 `%TEMP%\tgstat-storage`，加 `--storage type=bolt,path=<副本>`（路径要把 `\` 换成 `/`）。

5. **`roleOf()` 的已知瑕疵**：`/Author[s]?\s*:\s*([^\n]*)/i` 要求 `:` 紧跟 `Author`，而合集公告的实际写法是 `Authors represented in this group: ...`，中间隔了词 → 匹配失败，这类帖子会落到「无 Author 行」而不是「仅被列名」。**不影响文件总数和 `--author-only`**，只是措辞不准。补丁见 `tgstat/HANDOFF_tagstat.md` 4.2。

---

## 7. 跨模块约定（改任何一处都要遵守）

### 7.1 编码与换行（硬约束，不是风格）

| 文件 | 编码 | 换行 | 中文 |
|---|---|---|---|
| `tdl/tdl_gui.ps1` | UTF-8 **BOM** | CRLF | 可以 |
| `tdl/tdl_gui.bat` | ASCII | CRLF | **不行** |
| `tdl/tdl.bat` | ASCII | CRLF | **不行** |
| `tgstat/tagstat.bat` | ASCII | CRLF | **不行** |
| `tgstat/tagstat.js` | UTF-8 | 无要求 | 可以 |
| `*.md` / `*.txt` | UTF-8（txt 建议带 BOM，让老记事本正常显示） | 无要求 | 可以 |

`.bat` 里写中文 + `chcp 65001` 会让 cmd 按新代码页重算行偏移，从半个汉字处切断，把后半截当命令执行。真实事故：`'偏差过大' is not recognized as an internal or external command`。

修 BOM：

```powershell
$p = "...\tdl\tdl_gui.ps1"
$c = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
[System.IO.File]::WriteAllText($p, $c, (New-Object System.Text.UTF8Encoding($true)))
```

编码自检：

```powershell
$b = [System.IO.File]::ReadAllBytes($p)
"bom=$($b[0])$($b[1])$($b[2])  size=$($b.Length)  nonascii=$(($b | ? { $_ -gt 127 }).Count)"
```

`.ps1` 期望 `bom=239187191`；`.bat` 期望 `nonascii=0`。

### 7.2 路径

- GUI 里所有路径基于 `$script:BaseDir`（`$MyInvocation.MyCommand.Path` 的父目录），**不要写死绝对路径**
- tagstat 用 `path.resolve(__dirname, '..')` 找 `tdl/tdl.exe`，依赖目录同级
- 用户侧输出（`--links`）落在 **cwd**，不是脚本目录——做 GUI 集成时必须改成绝对路径

### 7.3 网络参数

- 代理默认 `http://127.0.0.1:7890`，空 = 直连
- **端口不可硬编码**：启动时若默认值端口没在听，`tdl\proxy_detect.ps1` 会自动探测并回写（见 §3.2）。新增任何网络入口都要接这一步
- NTP 默认 `ntp.aliyun.com`，**不要默认清空**
- 两者在 GUI 里可改、在 tagstat 里用 `--proxy=` / `--ntp=`
- **`login` 子命令不在 GUI 里，参数靠手敲，所以文档里的登录命令必须自带 `--proxy` 和 `--ntp`**；漏了就直连挂死且不报错。参照 §3.1 的实测命令，不要简化成 `tdl.exe login -T desktop`

### 7.4 测试钩子（生产代码里的后门）

GUI 有四个环境变量钩子，写在 `ShowDialog()` 之前：

```powershell
$env:TDL_GUI_SELFTEST  = '1'          # 只建控件不显示窗口，输出 SELFTEST OK
$env:TDL_GUI_RANGETEST = '<带区间的链接>'  # 只测区间展开，打印 COUNT/FIRST/LAST
$env:TDL_GUI_SPEEDTEST = '1'          # 自动点一次「测速」
$env:TDL_GUI_AUTOTEST  = '<链接>'      # 自动填链接+点开始，45 秒后关窗口
```

调用完记得清掉环境变量，否则影响正常启动。若将来要正式分发，建议改成读配置开关或移除。

---

## 8. 已知技术债与「不要做」

### 应修（影响可用性）

| # | 问题 | 说明 |
|---|---|---|
| 1 | **无真续传** | `--continue` 实测会把 `.tmp` 清零重下（1.34 GB 和 3.3 GB 两条都复现）。GUI 因此不启用。要真续传只能自己切片落 `.part{N}` 维护 offset，或换 Telethon 手写 `iter_download` |
| 2 | **多文件时进度条只反映当前文件** | 下 10 个文件会反复 0→100，没有总进度。建议加 `已完成 3/10` 文本或第二根进度条 |
| 3 | **`.tmp` 残留不自清理** | 中断后留在下载目录与成品混在一起 |
| 4 | **文件名含 `%` 仍可能轻微干扰** | 正则已收紧为 `%` 紧跟 `[`，但文件名恰好含 `50% [` 仍可能误判。彻底解决要解析 tdl 行首结构，成本高 |
| 5 | **测速期间界面冻结 3–5 秒** | `/group/delay` 同步调用，`DoEvents` 只刷一次画面。**不要**为此引入后台线程/runspace（管道句柄 + UI 状态跨线程会带来一堆新问题） |
| 6 | **切换节点后是否持久化未验证** | 关掉 Verge 重启可能回退到订阅默认。用户报「切了没用」先查这点，别怀疑 PUT 逻辑 |
| 7 | **无 HiDPI 适配** | 高分屏发虚。加 `SetProcessDPIAware()` 即可（代码见 `tdl/HANDOFF_tdl_gui.md` 第 8 节） |

### 不要做

1. **不要加「选清晰度」下拉框**。tdl 做不到。Telegram 的 480p/720p/1080p 在 `Media.AltDocuments` 里，是**独立文档**各有自己的 id / access_hash / file_reference，而 `tdl dl` 只解析 `media.document`，`--help` 里没有任何画质参数。想要特定档位只能走 MTProto 原始请求（半成品在 `tools/tgalt/fetch_alt.py`，卡在缺 `my.telegram.org` 的 api_id/api_hash——用户是中国手机号，申请不了）
2. **不要为了「看着专业」引入第三方 GUI 库**（MahApps / WPF-UI / Electron）。零依赖、双击即用是核心优势
3. **不要把 `tdl.bat` 里「只把被拆散的 `=` 粘回去」改回「剥掉整个查询串」**。剥掉会让 `?comment=` 失效，退化成下载主帖
4. **不要提 `--continue` 然后告诉用户「现在能续传了」**——那是错的
5. **不要用 `--raw` 导出**（截断）

---

## 9. 路线图（按用户真实需求排序）

### P0 — 让「查一个标签」变成一条命令（0.5 天）

用户原话：「后面会经常给一个频道，然后给一个标签，让你统计」。所以最高优先级是降低重复成本：

- **导出缓存**：`cache/<频道>.json` + `--refresh` 强制重拉。现在每次全量导出，4500 条要 40 秒
- **多标签一次跑**：`tagstat.bat <频道> MyTag,TagB,TagC` → 一张汇总表（标签 / 帖数 / 文件数 / 作者本人文件数）
- **结果落盘**：`stats/<频道>_<标签>.json`，便于累积对比

### P1 — 两工具打通（1 天）

在 `tdl_gui.ps1` 加「标签统计」页签：填频道 + 标签 → 调 `node tagstat.js --json` → 表格显示 → 一键把 `--links` 结果塞进链接框开始下载。

注意：调外部进程要隐藏窗口 + 捕获 stdout，参照现有 `Start-Batch` 的写法；tagstat 跑 40 秒，必须用 Timer 异步等，不能阻塞 UI。

### P1 — 区间合并输出（0.5 天）

tagstat 命中的 ID 常常是连续区间，压缩成 `986-1060,1200-1215` 直接喂给 GUI 的区间语法。GUI 侧已支持 `起始-结束`，只需保证一行一条。

### P2 — GUI 稳定性小补丁（0.5 天）

`.tmp` 残留提示、HiDPI、启动时探测代理端口、链接前置校验（`^https?://t\.me/`）、窗口位置记忆、拖放。

### P2 — 按文件类型/大小过滤（0.5 天）

tagstat 加 `--min-size=10MB`、`--type=vid`。用户筛「哪些值得下」时会用。

### P3 — 重构（视需求，非必要）

905 行单文件还在可控范围。真要拆建议 `main.ps1` + `lib/{config,runner,parser,ui}.ps1`。**拆分前先把状态收进 `$script:State` 哈希表**，否则 dot-source 会让 `$script:` 作用域和事件处理器里的可见性变得极难调试。

---

## 10. 调试速查

### GUI

```powershell
# 语法检查（改完立刻跑）
$p = "...\tdl\tdl_gui.ps1"; $e = $null
[System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$e) | Out-Null
if ($e.Count -eq 0) { "SYNTAX OK" } else { $e | % { "ERR L$($_.Extent.StartLineNumber): $($_.Message)" } }

# 控件自检（不显示窗口）
$env:TDL_GUI_SELFTEST='1'; & $p; $env:TDL_GUI_SELFTEST=$null

# 区间展开自检
$env:TDL_GUI_RANGETEST='https://t.me/x/4639?comment=100-102'; & $p; $env:TDL_GUI_RANGETEST=$null

# 复现用户看到的命令
Get-Content "$env:TEMP\tdl_gui_run.cmd"

# 看 tdl 自己的日志（msg_id too high 等）
Get-Content "$HOME\.tdl\log\latest.log" -Tail 50
```

**排障口诀**：先看 `tdl_gui_run.cmd` 里的命令行，粘到终端直接跑。能跑通 → GUI 拼错了；跑不通 → tdl 或网络的问题。

### tagstat

```bash
node --check tgstat/tagstat.js

# 留一份导出，之后不联网复算
tgstat/tagstat.bat <频道> <标签> --keep
tgstat/tagstat.bat x <标签> --from="%TEMP%\tagstat-xxxx.json" --list
```

**验证统计对不对**：看输出最后一行「一致性校验 N/M 帖」。`N == M` 说明相册归组可信；`N < M` 说明有组归错了，用 `--list` 对比客户端。`#MyTag` 的基线是 `28/28`。

### 端到端注意

用 `TDL_GUI_AUTOTEST` 做端到端时，**样本必须选没下载过的 ID**，否则 `--skip-same` 全部跳过，看起来像「什么都没发生」——这是最容易误判成 bug 的地方。

---

## 11. 交给你的第一件事（可直接执行）

如果不知道从哪开始，按这个顺序做，每一步都能独立验证：

1. **跑通现状**：`tgstat/tagstat.bat example_channel MyTag`，对照第 2 节基线（33 帖 / 94 文件 / 92 行链接 / 28/28）。对不上说明环境有问题，先解决环境。
2. **读 `tdl/HANDOFF_tdl_gui.md` 第 5 节 + `tgstat/HANDOFF_tagstat.md` 第 5 节**。这两节是全部踩坑记录，读完再动代码。
3. **实现 P0 的导出缓存**。改动局限在 `tagstat.js` 的 `exportChannel()`，风险最低、收益最直接（用户每次查询省 40 秒）。

---

## 12. 术语

| 词 | 意思 |
|---|---|
| **区间写法** | `https://t.me/频道/100-200`，GUI 里自动展开成逐条链接 |
| **相册（album）** | Telegram 一次发多张图/视频形成的消息组，UI 上折叠成一条，底层是 N 条独立 message |
| **`AltDocuments`** | 视频的转码档（480p/720p/1080p），独立文档，tdl 拿不到 |
| **`?comment=`** | 链接指向频道关联讨论组里的某条评论，不是主帖 |
| **Author 行** | caption 里的 `Author: #X`，表示作品归属；`Authors represented in this group:` 只是列名 |
| **一致性校验** | caption 里 `Characters:` 的标签数 vs 相册实际文件数，用来兜住归组错误 |
| **FloodWait / 限流** | Telegram 对短时间大量请求的惩罚，表现为长时间无响应而非报错 |
| **`--skip-same`** | 按文件名 + 大小跳过已存在的文件，用于「补漏」 |
| **命名管道** | `\\.\pipe\verge-mihomo`，mihomo 恒定开启的本地控制通道，不需要开「外部控制」 |

---

## 13. 外部资源

- tdl 项目：https://github.com/iyear/tdl （v0.20.4，MIT）
- tdl 文档：https://docs.iyear.me/tdl/
- Telethon（若要做清晰度/评论）：https://docs.telethon.dev/
- mihomo REST API：https://wiki.metacubex.one/api/ （`/group/:name/delay`）
- Clash Verge Rev：https://github.com/clash-verge-rev/clash-verge-rev
