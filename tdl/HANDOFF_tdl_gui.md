# tdl GUI — AI 交接文档

> 给接手继续开发的下一个 AI / 开发者。
> 目标：让你在不问原作者的前提下，理解现状、避免重踩已知的坑、并知道下一步该往哪改。

---

## 0. 一句话现状

功能可用、已在真实 Telegram 频道上跑通完整下载（最大验过 1.34 GB），代码 905 行、无外部依赖、单文件即可运行。**没有版本控制、没有安装包、没有单元测试**，验证手段靠内置的四个测试钩子（SELFTEST / RANGETEST / SPEEDTEST / AUTOTEST）。

当前是 **v1.2（2026-12-04 已打包：`tdl-gui-v1.2-20261204.zip`）**：清空日志按钮、区间展开（含自动分批）、停滞检测、限流防护（`--delay` + `--reconnect-timeout`）都已实现并通过实测。

---

## 1. 硬性环境事实（先看这段，能省你半小时）

| 项 | 实际情况 |
|---|---|
| OS | Windows（本机 Windows 10/11，中文区域） |
| Shell | Windows PowerShell **5.1**（`powershell.exe`，不是 pwsh 7） |
| GUI 框架 | WinForms（`System.Windows.Forms`），系统自带 |
| 下载内核 | `tdl.exe` v0.20.4，Go 编译，**固定输出 UTF-8** |
| Python | 只有 WorkBuddy 内置 3.13，**未编译 tkinter**。系统 `WindowsApps\python.exe` 是未安装存根，不能用 |
| 代理 | Clash 混合端口 `127.0.0.1:7890` |

**结论：不要试图改用 Python + tkinter 重写**，这台机器跑不起来。要换技术栈只能选 WinForms / WPF / 或编译好的单文件程序。

---

## 2. 文件职责

```
tools\tdl\
├── tdl.exe              下载内核，48 MB，v0.20.4 amd64
│                        SHA256 = 2c4057446d95fb0ebefe3ac6d81bf534b5b34363d01109c64aae1c3143cee56b
│                        （官方 checksums 只发布压缩包哈希，不发布解压后的 exe；
│                          对应安装包 tdl_Windows_64bit.zip = 3f219779c07a...b007c8，已验证一致）
├── tdl_gui.bat          启动器（3 行）
├── tdl_gui.ps1          GUI 主程序（404 行）★ 主要改这个
├── tdl_gui.json         配置持久化，自动生成
├── proxy_detect.ps1     代理端口自动探测（2026-12-04 新增）。GUI 以「库模式」引入，
│                        也支持 -File 命令行直接跑。判定标准是能 CONNECT t.me:443
├── tdl.bat              命令行版包装（216 行），GUI 未调用它，两者独立
├── tgdl.cmd             更早的交互式脚本，已废弃，可删
├── ch2.json / raw.json / raw200.json / list.json
│                        example_channel 频道的元数据导出缓存，调试用，可删
└── README_tdl_gui.md    使用文档
```

`tdl_gui.bat` 全文：

```bat
@echo off
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0tdl_gui.ps1"
```

`-WindowStyle Hidden` 意味着**脚本抛异常时用户看不到任何报错**，这是排查问题的第一个障碍。所以必须同时提供控制台入口：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\Tools\tg-toolkit\tdl\tdl_gui.ps1"
```

**两个入口的分工**（写文档、答用户时不要只给一个）：

| 入口 | 场景 | 差别 |
|---|---|---|
| `tdl_gui.bat` | 日常双击 | 隐藏窗口，无黑框；异常被吞 |
| 上面这条 PowerShell | 排障 | 保留控制台，异常堆栈直接可见 |

用户报「双击没反应 / 窗口一闪而过 / 界面起来但点按钮没动作 / 进度一直 0%」时，第一条指令永远是让他用控制台方式重跑，而不是猜。注意：**控制台方式也不会打印业务日志**（那些都进 `%TEMP%\tdl_gui_out.log`），它只让你看见脚本自身的异常。

---

## 3. 运行时架构与数据流

```
 ┌──────────────────────────────────────────────────────┐
 │  tdl_gui.ps1  (PowerShell, 单进程)                    │
 │                                                      │
 │  控件变量 ──► btnStart.Click                          │
 │                 │                                     │
 │                 ├─► 拼接参数串 argStr                  │
 │                 ├─► 写入 %TEMP%\tdl_gui_run.cmd        │
 │                 ├─► Start-Process cmd.exe /c 该bat      │
 │                 │      (Hidden, 拿到 PID)              │
 │                 └─► Timer.Start()                      │
 │                                                      │
 │  Timer (300ms) ──► 读 %TEMP%\tdl_gui_out.log 尾部8KB   │
 │                     ├─ 最后一个 "%" 正则 → 进度条      │
 │                     ├─ 含 % 或 done! 的行 → 状态行     │
 │                     └─ Proc.HasExited → 收尾/退出码    │
 └──────────────────────────────────────────────────────┘
                              │
                    cmd.exe ──┴──► tdl.exe ──► Telegram DC
                                        │
                                        └─► 文件落到「保存目录」
```

**为什么要绕一层 cmd.exe？**
`Start-Process` 无法在隐藏窗口的同时把 stdout+stderr 重定向到文件。所以先把命令写成一个临时 `.cmd`，再让 `cmd.exe /c` 跑它，靠 bat 里的 `> log 2>&1` 完成重定向。同时 `cmd.exe` 的 PID 就是进程树的根，停止时用 `taskkill /PID <cmdPid> /T /F` 可以连 tdl.exe 一起杀掉。

**临时文件位置**（排障时先看这几个）：| 路径 | 内容 |
|---|---|
| `%TEMP%\tdl_gui_run.cmd` | 本次实际执行的命令行，可直接复制到终端复现 |
| `%TEMP%\tdl_gui_out.log` | tdl 的完整输出，每次开始前会删除重建 |
| `%TEMP%\tdl_gui_debug.txt` | 仅在 Timer 内部异常时追加写入，正常情况不存在 |

> 版本核验提醒：`tdl_checksums.txt` 里的哈希对应的是**官方发布的压缩包**（`tdl_Windows_64bit.zip`），`tdl.exe` 解压后没有独立哈希。要判断 exe 是否被替换，只能和本文档记录的 `2c405744...` 比对，或重新下载官方 zip 解压覆盖。

---

## 4. 代码地图（`tdl_gui.ps1`）

| 行号 | 内容 |
|---|---|
| 1–4 | `#requires -Version 5.1`、加载 WinForms/Drawing、启用视觉样式 |
| 6–16 | 路径常量与全局状态：`BaseDir / TdlExe / CfgFile / LogFile / RunBat / Proc / LastStatus / StallFrom / StallWarned / Clash / Fastest` |
| 18–21 | **下载节奏常量**：`CmdDelayMs = 800`、`ReconnectTo = '90s'`（改这两个就能调松紧） |
| 23–41 | 默认配置 + 读取 `tdl_gui.json` 覆盖（含 clash / secret / group） |
| 43–54 | `Save-Cfg` |
| 58–64 | `New-Label` 辅助函数 |
| 67–75 | Form 本体：828×768，可缩放，最小 700×660，雅黑 9pt |
| 77–137 | 链接框、目录、代理（77–137）、校时、线程并发、三个复选框（**绝对坐标，没有用 TableLayout**） |
| 139–166 | Clash 测速行：URL 框、密钥框、分组下拉、测速 / 用最快 |
| 168–184 | 下载 / 停止 / 打开目录三个按钮 |
| 186–232 | **进度区控件**：表头（大小/状态）、大小值、⚡、速度、剩余时间、`$bar`（自绘 Panel）、百分比 |
| 234–258 | 日志区：`lblStatus`、日志标题、清空日志按钮、`txtLog` |
| 251–258 | `Controls.AddRange` |
| 263–270 | `Add-Log`：带时间戳追加到日志框 |
| 272–395 | **进度区函数**：`ConvertTo-ByteCount` / `Format-ByteCount` / `Format-Speed` / `Format-Eta` / `New-RoundRectPath` / `Update-Bar` / `Set-Progress` / `Reset-ProgressArea`，见 5.11 |
| 397–471 | **`Apply-ProgressLine`**：解析 tdl 进度行、反推总量、刷新三段信息，见 5.11 |
| 473–492 | **`Expand-LinkLines`**：区间行展开成逐条链接，见 4.1 |
| 494–506 | **`Remove-Ansi`**：剥离 ESC 控制序列，见 5.8 |
| 508–529 | `Get-TailText`：读日志尾部 8192 字节，丢首行残字，UTF-8 解码后清洗 |
| 531–682 | **Clash 接口层**：`Invoke-ClashHttp` / `Invoke-ClashPipe` / `Find-ClashSecret` / `Test-TcpPort` / `Connect-Clash` / `Invoke-Clash` / `Test-TelegramViaProxy`，见第 6 节 |
| 685–720 | 把局部变量挂到 `$script:` 作用域（事件处理器里只能这样访问），初始化 `Batches / BatchNo / TotalBytes / BarPct` |
| 722–775 | **`Repair-Proxy`**：启动时代理端口自愈，见 5.10 |
| 757–768 | 浏览目录 / 打开目录 |
| 770–775 | **`btnClearLog`**：`txtLog.Clear()` + 一行「日志已清空」 |
| 777–829 | **`Start-Batch`**：按批拼参数（含 `--delay` / `--reconnect-timeout`）、写 cmd、起进程，见 4.1 |
| 831–888 | **`btnStart`**：校验 → 展开区间 → 切批（`$CHUNK = 25`）→ 起第一批 |
| 890–903 | `btnStop`：taskkill 树杀 + 复位 UI + 清空批次队列 |
| 905–1044 | **Clash 测速 / 切换**：连接、拉分组、`/group/delay`、排序、PUT 切换、TG 连通性 |
| 1046–1136 | Timer 创建（300 ms）+ **Tick**：进度解析 + 停滞检测 + 退出检测 + 续跑下一批 |
| 1138–1143 | FormClosing：杀子进程 + 存配置 |
| 1145–1155 | `txtLinks.Focus()`、自绘条 `Add_Resize`、`TDL_GUI_DEMO` 钩子 |
| 1157–1168 | `TDL_GUI_LAYOUTTEST` 钩子（打印控件边界核对排版） |
| 1170–1186 | `TDL_GUI_PARSETEST` 钩子（喂假进度行验证解析） |
| 1188–1192 | `TDL_GUI_SELFTEST` 钩子 |
| 1194–1204 | `TDL_GUI_RANGETEST` 钩子（只测区间展开，打印 COUNT/FIRST/LAST） |
| 1206–1212 | `TDL_GUI_SPEEDTEST` 钩子（自动点「测速」） |
| 1214–1228 | `TDL_GUI_AUTOTEST` 钩子 |
| 1230 | `ShowDialog()` 进入消息循环 |

### 拼接出的命令行

```
"<BaseDir>\tdl.exe" dl
    -u "<url1>" [-u "<url2>" ...]
    -d "<dir>"
    -t <threads> -l <conc>
    --skip-same
    --delay 800ms --reconnect-timeout 90s
    --ntp <ntp>
    --proxy "<proxy>"
    [--group] [--takeout] [--serve]
```

注意四处刻意设计：

- **始终带 `--skip-same`**，没有暴露成选项，因为绝大多数场景是「补下漏掉的」而不是「强制重下」。
- **没有 `--continue`**。原因见 5.4 节。
- **`--delay 800ms`**（`$script:CmdDelayMs`）：Telegram 对短时间内批量取消息会限流，加间隔能从源头降低概率。代价是每 25 条多约 20 秒。
- **`--reconnect-timeout 90s`**（`$script:ReconnectTo`）：tdl 默认 5 分钟，被限流时界面就是「0 B/s 静默三分钟」，用户会以为死机。改成 90 秒，卡住的那条放弃、继续下一条。

### 4.1 区间展开与分批（v1.2 新增）

**为什么需要**：用户常常手里只有「第一条和最后一条」的 ID，比如评论区 `488484` 到 `488509`。手写 26 行链接不现实，而 `tdl` 的 `-u` 只吃单条链接，没有区间参数。

**语法**：一行里把末尾数字换成 `起始-结束`，其余原样。

```
https://t.me/example_channel/4639?comment=488484-488509
```

`Expand-LinkLines` 用 `^(.*?)(\d+)\s*-\s*(\d+)\s*$` 切出前缀和两个数字，起止写反会自动交换。不匹配的行原样保留，所以普通链接、多链接混排都不受影响。

三条边界处理：

1. **纯数字区间**（只写 `488484-488509` 不带链接）→ 原样保留，`btnStart` 里用 `^\d+\s*-\s*\d+$` 单独捞出并弹窗提示补全 URL，避免拼出一堆无效链接。
2. **单行上限 1001 条**（`$b - $a > 1000` 时截断到 `$a + 1000`），防止手滑写 `1-999999`。
3. **任务总上限 1000 条**，超过直接弹窗拒绝，不启动。

**为什么必须分批**：GUI 把每条链接拼成 `-u "<url>"` 塞进一个 cmd 命令行，而 cmd 的上限约 **8191 字符**。一条 10 位数评论链接约 60 字符，超过 ~130 条就会截断或报错。

`$CHUNK = 25` 是 2026-12-04 从 50 调下来的，原因不是命令行长度，而是**限流**：实测同样参数下 25 条一批 84 秒跑完 25 个文件；50 条一批则前 3 分钟一个都下不来（取消息阶段就被限流，日志里只有一条 0 B/s 的进度行）。8 条、20 条都正常，所以问题出在「一次性解析多少个 URL」而不是网络。要提速可以调大，但别超过 30。

**分批怎么串起来**（这里是最容易改坏的地方）：

- `$script:Batches`（ArrayList，元素是数组）、`$script:BatchNo` 在 445–468 初始化。
- `Start-Batch` 取第 `BatchNo` 批 → 拼参数 → 写同一个 `tdl_gui_run.cmd` → 起进程，**并把 `BatchNo` 自增**。
- 第一批日志重定向用 `>`，之后用 `>>`，否则第二批会把第一批的输出覆盖掉。
- Timer 的退出检测里判断 `$script:BatchNo -lt @($script:Batches).Count`：还有批就调 `Start-Batch` 再 `return`（**不能**在这里复位按钮，否则用户能重复点击起第二个进程）。
- `btnStop` 里必须 `$script:Batches = @(); $script:BatchNo = 0`，否则「停止」之后 Timer 会把下一批又拉起来。

**命令行版同步**：`tdl.bat` 里原本有一行 `for /f "tokens=1 delims=?" %%i in ("!A!") do set "A=%%i"`，会把整个查询串剥掉。当年是为了绕开 `?t=0` 被 cmd 按 `=` 拆散后报 `invalid message link: 0`。现在改成**只把被拆散的 `=` 粘回去、查询串保留**——实测 tdl 自己会忽略 `?t=0`，而 `?comment=` 一旦被剥就退化成下载主帖。**不要把那行 strip 加回去**。

**验证方式**：

```powershell
$env:TDL_GUI_RANGETEST='https://t.me/x/4639?comment=100-102'
powershell -STA -NoProfile -File tdl_gui.ps1    # 打印 COUNT=3 / FIRST / LAST
```

端到端用 `TDL_GUI_AUTOTEST='<带区间的链接>'`，它会自动填链接、点开始，45 秒后关窗口。注意：**样本必须选没下载过的 ID**，否则 `--skip-same` 会全部跳过，看起来像「什么都没发生」（这是排查时最容易误判成 bug 的地方）。

---

## 5. 关键实现决策（含踩坑记录）

这一节的每一条都是「改了会坏」的，动之前请读完。

### 5.1 `[byte[]]::new($n)` 不能写成 `New-Object byte[] $n`

**现象**：下载正常完成、文件正确落盘，但进度条永远 0%，状态停在「启动中」。

**根因**：`New-Object byte[] $read` 在 Timer 的脚本块上下文里构造失败抛异常，而 **WinForms 的 Timer Tick 事件会静默吞掉异常**，不弹窗、不写控制台。

**当前写法**（第 195 行）：

```powershell
$buf = [byte[]]::new($read)
```

**如果要加新的 Tick 逻辑**，请把整段包在 try/catch 里，catch 中往 `tdl_gui_debug.txt` 追加——这是唯一能看到 Timer 内部错误的方式（第 366–368 行）。

### 5.2 进度必须取「尾部最后一次出现的 `%`」，不能取最后一行

**现象**：进度条不动。

**根因**：tdl 的进度输出是两段式的，先输出带百分比的行，再单独输出一行进度条：

```
39.2% [#####····] [1.98 MB/s; ETA 00:42]
[#####····]
```

「最后一行」往往是那条没有百分比的，于是取不到数值。

**当前写法**（第 314–321 行）：对整个尾部做 `[regex]::Matches($tail, '(\d+(?:\.\d+)?)\s*%')`，取 `$pms[$pms.Count-1]`。

### 5.3 状态行要挑「含 `%` 或 `done!` 的行」

第 323–327 行从尾部倒序找第一行满足 `\d+(\.\d+)?%|done!` 的，而不是直接取最后一个非空行。原因同上：纯进度条那行没有信息量，会把状态行冲成空白。

之后做二次格式化（第 330–337 行），把 tdl 的原始格式压成：

```
39.2%    1.98 MB/s ETA 00:42
已完成    [13.55 MB in 2.634s; 5.13 MB/s]
```

### 5.4 tdl 的 `--continue` 是假的续传

**实测结论**：带 `--continue` 重启任务时，之前下到 456 MB 的 `.tmp` 被**清零重下**。两次不同文件都复现了（1.34 GB 和 3.3 GB 那两条）。

因此 GUI 不启用 `--continue`，停止就是彻底中止。如果将来要做真续传，只能：
- 自己实现分块下载 + 分片落盘，或
- 换 Telethon / Pyrogram 手写 `iter_download` 并维护 offset。

**不要简单地把 `--continue` 加回命令行然后告诉用户「现在能续传了」**——那是错的。

### 5.5 必须带 `--ntp`，否则静默卡死

**现象**：任何命令都「没反应」，日志里无限重连，不报错。

**根因**：本机时钟比标准时间快约 55 秒 → MTProto 返回 `msg_id too high` → tdl 不断重试不放弃。

日志特征（`~\.tdl\log\latest.log`）：

```
task userCallback: initConnection: invoke: rpcDoRequest: msg_id too high
```

所以 GUI 里「校时」框默认 `ntp.aliyun.com` 且不建议用户清空。文件开头的注释和第 260 行逻辑要保留。

### 5.6 编码是硬约束，不是风格问题

| 文件 | 编码 | 换行 | 允许中文 |
|---|---|---|---|
| `tdl_gui.ps1` | UTF-8 **BOM** | CRLF | 是 |
| `tdl_gui.bat` | ASCII | CRLF | **否** |
| `tdl.bat` | ASCII | CRLF | **否** |

两个真实事故：

1. `.ps1` 存成 UTF-8 无 BOM → PowerShell 5.1 按 ANSI 解读，所有中文字面量乱码。
2. `.bat` 里写中文 + `chcp 65001` → cmd 按新代码页重算行偏移，从半个汉字处切断，把后半截当命令执行，报 `'偏差过大' is not recognized as an internal or external command`。

**因此 `tdl.bat` 的所有提示信息都是英文**，这是被迫的选择，不要「优化」成中文。

`.ps1` 修 BOM：

```powershell
$p = "...\tdl_gui.ps1"
$c = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
[System.IO.File]::WriteAllText($p, $c, (New-Object System.Text.UTF8Encoding($true)))
```

### 5.7 前 8 秒没有进度是正常的

tdl 启动后要 NTP 对时 + 连 DC + 解析频道，这段时间不输出百分比。README 里已告知用户，别为此加假的「加载中」动画掩盖真实状态。

### 5.8 必须剥离 ANSI 转义序列（v1.0 发布后修的 bug）

**现象**：状态行和日志里出现方块乱码和 `[A[K[A[K` 字样，例如：

```
□[A□[K□[A□[K□[A□[KAi动画研究所(3737313106):8923 -> ...
```

**根因**：tdl 的进度条用终端控制序列刷新行，每次重绘前发 `ESC[A`（光标上移）和 `ESC[K`（清除到行尾）。重定向到文件后这些字节照样写入，GUI 原样读到就显示成「乱码 + 方括号」。

**修法**（`Remove-Ansi`，第 186–198 行）：按顺序清掉 CSI（`ESC [ 参数 结束符`）、OSC、其余两字节 ESC，最后删掉 `0x00-0x08 / 0x0B / 0x0C / 0x0E-0x1F / 0x7F`，只保留 `\r \n \t`。

**顺带修的两个关联问题**：

1. **读尾部窗口会切在半个 UTF-8 字符中间**，产生开头那个真·乱码字。修法是在 `Get-TailText` 里丢掉第一行残片（找到第一个 `\n` 后截断）。不要改成「按字节补全 UTF-8」——多余且易错。
2. **`CPU: 9.38% Memory: ... Goroutines: ...` 这行统计会污染进度**。它含 `%`，原来的正则 `(\d+(?:\.\d+)?)\s*%` 会把 `9.38` 当成下载进度，导致进度条乱跳；状态行选择器也会选中它。修法是把两处正则都收紧为 `\d+(\.\d+)?%\s*\[`——tdl 的真实进度百分比后面**一定紧跟 `[`**，CPU 行后面跟的是空格 + `Memory`。

**验证方法**（改完必跑）：

```powershell
# 从日志尾部取出原始字节，确认清洗后 ESC 与控制字符均为 0
$bytes = [System.IO.File]::ReadAllBytes("$env:TEMP\tdl_gui_out.log")
# ... 取尾部 8192 字节 → UTF8 解码 → Remove-Ansi → 统计 ESC 数量
```

再启动 GUI 跑一个真实下载，确认状态行形如 `27.8%   5.00 MB in 7.085s; ~ETA: 19s; 722.63 KB/s`，无任何方块或 `[A` 残留。

### 5.9 登录：不在 GUI 里，且必须带 `--proxy`（2026-12-04 实测）

**GUI 不处理登录**，`tdl_gui.ps1` 里没有任何 login 逻辑，登录失败的表象和「代理挂了」完全一样：进度条 0%、日志只有重连。所以排查的**第一件事**永远是确认会话是否有效。

`tdl.exe` 是 Telegram 用户客户端（MTProto），`t.me` 只是坐标，取文件必须持 `auth_key`。未授权时 tdl 不报错，只静默等待。

**唯一实测通过的完整命令**（Windows Terminal；旧 cmd 渲染不出二维码；二维码 30 秒过期）：

```powershell
.\tdl.exe login -T qr --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890
```

**三个都是真实踩过的故障**：

| 坑 | 现象 | 根因 |
|---|---|---|
| 漏 `--proxy` | 卡住不动 / `-T desktop` 导入失败 / 二维码不刷新，**不报错** | 直连 Telegram DC；本机直连 `t.me` 实测超时 10s（HTTP 000），走 7890 是 1.8s / 200 |
| 代理写 `7897` | `connectproxy: dial tcp 127.0.0.1:7897: connectex: ... actively refused it`（日志里连刷 3 次） | 本机 Clash Verge 混合端口是 **7890**，7897 无任何进程监听。`tdl.bat` / `tdl_gui.json` / `tagstat.js` 的默认值已全部改正 |
| 卡死进程占库 | `Current database is used by another process`，之后任何 login 都打不开库 | bolt 库全局独占锁。不带 proxy 的 `login -T qr` 会永远挂着不退（实测 PID 26800 挂了 6 分钟），`taskkill /PID <pid> /F` 清掉 |

**另外两种方式**（同样必须带 `--proxy`）：

```powershell
# 复用桌面端会话：先完全退出 Telegram Desktop（托盘右键 Quit）
# 本机桌面端装在 D:\Telegram Desktop（非标准路径），tdl 只探测 %APPDATA% 标准位置，必须 -d 显式指定
.\tdl.exe login -T desktop -d "D:\Telegram Desktop" --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890

.\tdl.exe login -T code --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890
```

**验证授权（唯一可靠判据）**：

```powershell
.\tdl.exe chat ls --proxy http://127.0.0.1:7890
```

返回 `private` / `group` 会话表 = 有效；`not authorized. please login first` = 无效。
**会话库文件大小不能当判据**：`%USERPROFILE%\.tdl\data\default` 在未授权状态下同样是 64 KB。

**改动约束**：若要给 GUI 加「登录」按钮或自动检测登录态，命令里必须硬带 `--proxy`（取「代理」框的值）和 `--ntp`；只给 `-T qr` 等于不可用。登录属交互流程（扫码/输码），不要试图做成无提示的后台调用。

### 5.10 代理端口自愈（`Repair-Proxy`，2026-12-04 新增）

Clash 混合端口用户随时改（本机 7897 → 7890），`tdl_gui.json` 里存的值必然有一天失效，失效表相又是「静默卡住」。所以 `tdl_gui.ps1` 在 `$script:` 赋值之后、事件绑定之前插了一段启动自愈：

```powershell
function Get-ProxyPortOf([string]$u) { ... }        # 从 URL 取端口
function Repair-Proxy([string]$cur) {
    $p = Get-ProxyPortOf $cur
    if ($p -le 0) { return '' }                       # 空 = 用户主动直连，不动
    if (Test-TcpPort '127.0.0.1' $p 150) { return '' }# 端口在听，尊重用户配置
    . $det -Library                                   # 库模式引入，不启子进程
    $r = Find-WorkingProxy 6
    ...return $r.proxy
}
```

探测到新端口后回写三个地方：`$txtProxy.Text`（界面）、`Save-Cfg`（json）、`Add-Log`（日志留痕）。

**两个必须守住的点**：

1. **用库模式，不要 `Start-Process`**。`proxy_detect.ps1` 的主流程带 `exit`，直接 `. $det` 会把 GUI 一起退出，所以主流程包在 `if (-not $Library)` 里。早期版本用 `Start-Process -Wait -RedirectStandardOutput` 抓 stdout，实测**根本没生效**（跑了但配置不回写），已废弃
2. **只在端口「没在听」时才探测**，不要每次启动都跑完整探测——`Test-TcpPort 150ms` 是毫秒级，而完整探测最多 6 秒×N 个候选，会拖慢启动

实测：注入 `7897` 死端口后跑 `TDL_GUI_SELFTEST=1`，`SELFTEST OK` + 配置自动变回 `7890`，全程 729 ms。

---

## 5.11 进度区：仿百度云的三段式（2026-12-04 改造）

改造前只有「系统 ProgressBar + 百分比 + 一行原始状态」。现在：

```
大小                                    状态                    37.4%
37.75 MB/62.82 MB                    ⚡ 6.65 MB/S   剩余时间: 00:00:03
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
37.4%    37.75 MB in 5.7s; ~ETA: 3s; 6.65 MB/s          ← tdl 原始状态行（保留）
```

### 数据从哪来

tdl 用 `vbauerster/mpb` 渲染，一行长这样，**只有「已下载」，没有总大小**：

```
27.8% [====>        ] [5.00 MB in 7.085s; ~ETA: 19s; 722.63 KB/s]
```

所以总量只能反推：`总 = 已下载 × 100 / 百分比`。三条保护必须留着，删任何一条都会看到数字乱跳或离谱：

| 保护 | 位置 | 原因 |
|---|---|---|
| `pct < 3` 不反推，显示 `-- MB` | `Apply-ProgressLine` | 120 KB / 0.5% 会算出 23 MB，误差上百倍 |
| 每涨 **4%** 才重估 | 同上，`TotalAtPct` | 反推误差 ∝ 1/百分比；逐帧重估 → 每 300ms 跳一次数字 |
| `pct < LastPctSeen - 1` 视为换文件 | 同上 | 否则跨文件串数据：文件 A 的总量套到文件 B 上 |

`done!` 行走单独分支（它没有百分比）：从 `done! [62.82 MB in 1m2s; 6.65 MB/s]` 里取最终大小，直接把「已下载/总量」补成 `X/X`、速度归零、ETA `00:00:00`。

### 为什么不用 ProgressBar

`EnableVisualStyles()` 之后系统 `ProgressBar` **忽略 ForeColor / BackColor**，改不了颜色。只能用 `Panel` 自绘：每帧画一张 Bitmap 挂到 `BackgroundImage`。

三个必须注意的点：

1. **旧 Bitmap 一定要 Dispose**，否则 300ms 一张稳定泄漏（`Update-Bar` 里已处理）
2. **必须挂 `Add_Resize` 重画**，不然拉伸窗口后位图被拉伸糊掉
3. 胶囊形状用 `AddArc` 各 180° 拼（`New-RoundRectPath`）；宽度小于高度时退化成矩形，避免 Arc 参数反转画不出东西

### 验证钩子（都不联网、不下载）

| 环境变量 | 作用 |
|---|---|
| `TDL_GUI_PARSETEST='27.8% [...] batch'` | 喂假进度行，打印 PCT / SIZE / SPEED / ETA；多行用 `\|\|` 分隔，用来验换文件复位 |
| `TDL_GUI_LAYOUTTEST=1` | 打印 12 个关键控件的 L/T/R/B + ClientSize，核对压字/出界 |
| `TDL_GUI_DEMO=1` | 灌 37.4% 假数据后正常显示窗口，肉眼看效果 |

**踩过的坑**：`Apply-ProgressLine` 会 `return $pct`，调用时若不接住（`$null = Apply-ProgressLine $line`），返回值会混进输出流，把 ETA 行拼成 `00:00:1930` 这种东西。

### 排版实测（828×768，Client 812×729）

```
大小表头 L=14  T=286 R=94  B=306     状态表头 L=430 T=286 R=510 B=306
大小值   L=13  T=306 R=313 B=326     ⚡ L=430 T=306   速度 L=451 R=581
剩余时间 L=590 T=306 R=802 B=326     百分比   L=700 T=284 R=800 B=304
进度条   L=12  T=336 R=802 B=348     状态行   L=12  T=356 R=802 B=376
清空日志 L=712 T=376 R=802 B=400     日志框   L=12  T=402 R=802 B=720
```

改坐标时跑一次 `TDL_GUI_LAYOUTTEST=1` 对一遍，比肉眼看快，也免得改了标签高度把下一行压住。

---

## 6. Clash 测速模块（v1.1 新增）

用途：在下载器里直接测出 Clash 各节点延迟，一键切到最快，不用切窗口去 Verge 里点。

### 6.1 两条通道，优先用管道

| 通道 | 前提 | 本机是否可用 |
|---|---|---|
| HTTP 外部控制器 | Verge 里「外部控制」必须开启，默认 `127.0.0.1:9097` + 密钥 | **否**，`verge.yaml` 里 `enable_external_controller: false`，端口不监听 |
| 命名管道 | mihomo 恒定开启，名字来自 `config.yaml` 的 `external-controller-pipe` | **是**，`\\.\pipe\verge-mihomo` |

这就是为什么默认「Clash」框填的是 `http://127.0.0.1:9097`（给人看的、也是开了以后要用的），而实际连接自动落到管道上。判断顺序：

```
TCP 预探测 400ms → HTTP /version → 失败则依次试管道 verge-mihomo / clash-verge / mihomo / clash
每个目标先用「手填密钥或自动发现的密钥」，再试空密钥
```

日志里会写清走的是哪条：`Clash 已连接：命名管道 verge-mihomo`。

### 6.2 用到的 API

| 方法 | 路径 | 用途 |
|---|---|---|
| GET | `/version` | 探活，兼作鉴权验证 |
| GET | `/proxies` | 拿全部分组，筛 `type == "Selector"` |
| GET | `/group/{name}/delay?url=...&timeout=3000` | **批量测速**，返回 `{节点名: 延迟}` |
| PUT | `/proxies/{group}` + `{"name":"节点名"}` | 切换分组当前节点，成功返回 204 |
| GET | `/proxies/{group}` | 读 `now` 字段校验切换结果 |

### 6.3 六个必须知道的实现细节

**① 管道必须用 HTTP/1.0**

用 HTTP/1.1 请求，mihomo 回 `Transfer-Encoding: chunked`，body 开头是一串十六进制块长度（如 `223c8`），`ConvertFrom-Json` 直接报「无效的 JSON 基元」。改发 `HTTP/1.0` 后就是裸 body，不需要自己写解分块。**不要**为了"标准"改回 1.1。

**② 密钥要能自动发现**

管道和 HTTP 都会校验密钥，本机配置里是占位值 `set-your-secret`。GUI 的密钥框默认空，`Find-ClashSecret` 会去这几个位置读 `^secret:\s*(\S+)`：

```
%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\config.yaml   ← 本机命中
%APPDATA%\io.github.clash-verge-rev\config.yaml
%APPDATA%\clash-verge\config.yaml
%USERPROFILE%\.config\clash\config.yaml
```

**③ 必须先做 400ms 的 TCP 预探测**

`HttpWebRequest` 连一个未监听端口时，在 Windows 上不一定立刻 RST，可能一直等到 `Timeout`。原来直接请求，点「测速」后要卡十几秒才动。现在 `Test-TcpPort` 先探，没开就跳过 HTTP 分支。

**④ 批量测速只能用 `/group/{name}/delay`**

自己循环 `/proxies/{节点}/delay` 是**串行**的：105 个节点、每个 3 秒超时，最坏 5 分钟。`/group/delay` 由内核并发执行，实测 **68 个节点 2.0–3.0 秒**返回全部结果。这个端点是新内核才有的，404 时说明内核版本过低。

**⑤ `$req.Proxy = $null` 不能省**

Clash 会把系统代理指向自己，若 `HttpWebRequest` 走系统代理去访问 `127.0.0.1:9097`，会绕一圈打回自己，表现为超时或 502。

**⑥ 切完必须 GET 校验，并实测一次 Telegram**

`PUT` 返回 204 只代表请求被接受。要再 `GET /proxies/{group}` 读 `now` 确认真的切过去了。
更重要的是：Clash 的测速终点是 `generate_204`，**节点能过 204 不代表 Telegram 能连**。所以 `Test-TelegramViaProxy` 会用混合端口真实请求一次 `https://t.me/`（10 秒超时），把结果写进日志。本机实测该请求耗时 6.3 秒返回 302——慢但可用，这也说明这个检查有必要，不能只看延迟数字。

### 6.4 UI 侧的约束

- 测速是**同步阻塞**的（3 秒），界面会僵住。正确处理是先 `$script:lblStatus.Text = '正在测速...'` 再 `[System.Windows.Forms.Application]::DoEvents()`，否则用户以为程序死了。**不要**为此引入后台线程 / runspace——管道句柄与 UI 状态跨线程会带来一堆新问题。
- 分组下拉框是 `DropDownList`，启动时为空，点「测速」后填充；选择结果存进 `tdl_gui.json` 的 `group`。
- 「用最快」按钮初始禁用，测速成功后才启用，避免空切换。

### 6.5 已知限制

1. **只支持 Selector 分组。** `URLTest` / `Fallback` 分组由内核自己调度，手动切会被覆盖；代码里只筛 `Selector`。本机 6 个分组恰好都是 Selector。
2. **切换写入的是运行态。** 是否在 Verge 重启后保留，**未验证**。如果用户反馈"重启又变回去了"，不要以为是 bug，先确认这一点。
3. **节点名含空格和中文**，路径参数必须 `[uri]::EscapeDataString()`，否则 PUT 会 400。
4. 管道是否支持高并发未压测。当前只用单次 `/group/delay`，不存在并发。

### 6.6 验证脚本（改完必跑）

把 ps1 里 `# ---------------- Clash / mihomo control API` 到 `$script:TxtDir = $txtDir` 之间的整段切出来存成临时 ps1，前面补两个假控件，后面接测试代码：

```powershell
$script:TxtSecret = [pscustomobject]@{ Text = '' }
$script:TxtClash  = [pscustomobject]@{ Text = 'http://127.0.0.1:9097' }
$script:Clash = $null
$ep = Connect-Clash          # 期望 mode=pipe target=verge-mihomo
$script:Clash = $ep
# PUT 切换 → GET 校验 now → 再 PUT 回原节点
```

本机已验结果：`endpoint: mode=pipe target=verge-mihomo secret=[set-your-secret]`、`PUT code: 204`、`after switch: Game 香港05-标准 (match=True)`、`telegram: OK http=302`、`restored: Web 台湾I-标准 (match=True)`。

---

## 7. 调试与验证

### 7.1 语法检查（改完 ps1 立刻跑）

```powershell
$p = "...\tdl_gui.ps1"
$errors = $null
[System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$errors) | Out-Null
if ($errors.Count -eq 0) { "SYNTAX OK" } else { $errors | % { "ERR L$($_.Extent.StartLineNumber): $($_.Message)" } }
```

### 7.2 编码 / 换行自检

```powershell
$b = [System.IO.File]::ReadAllBytes($p)
"bom=$($b[0])$($b[1])$($b[2])  size=$($b.Length)  nonascii=$(($b | ? { $_ -gt 127 }).Count)"
```

`.ps1` 期望 `bom=239187191`；`.bat` 期望 `nonascii=0`。

### 7.3 自检模式（只建控件、不显示窗口）

```powershell
$env:TDL_GUI_SELFTEST = "1"
& "...\tdl_gui.ps1"
# 输出 SELFTEST OK
```

用于确认控件创建没有运行时异常。

### 7.4 自动下载测试

```powershell
$env:TDL_GUI_AUTOTEST = "https://t.me/example_channel/8892"   # 也可设为 "1" 走默认链接
& "...\tdl_gui.ps1"
```

行为：窗口打开 → 700 ms 后自动点「开始下载」→ 45 秒后自动关闭。配合截图脚本可以验证进度条、状态行、按钮状态。这个钩子也会影响正常启动，所以调用前记得清掉环境变量。

### 7.5 复现用户看到的命令

```powershell
Get-Content "$env:TEMP\tdl_gui_run.cmd"
```

拿到原样命令行，在终端里直接跑，能最快区分「GUI 拼错了」还是「tdl 本身失败」。

### 7.6 关于 `TDL_GUI_*` 钩子

这两个钩子写在 `ShowDialog()` 之前，属于生产代码里的测试后门。如果将来要打包分发，建议改成读配置文件开关，或干脆移除。

---

## 8. 已知缺陷与技术债

按「该不该修」排序。

### 应修（影响可用性）

1. **无真续传**。当前停止 = 重下。大文件（>500 MB）用户体验差。修法见 5.4。
2. **多文件时进度条只反映当前文件**。下 10 个文件时进度会反复 0→100，没有总进度。建议加第二根进度条或 `已完成 3/10` 文本。
3. **`.tmp` 残留不自清理**。中断后 `.tmp` 留在下载目录，与成品混在一起。建议停止时提示，或启动时扫描。
4. **文件名含 `%` 仍可能轻微干扰**。已把正则收紧为 `%` 紧跟 `[`，正常文件名不会触发；但如果文件名恰好包含 `50% [` 这种片段，仍可能误判。彻底解决需要解析 tdl 的行首结构，成本偏高，暂不做。
5. **测速期间界面冻结 3–5 秒**。`/group/delay` 是同步调用，`DoEvents` 只刷新一次画面，期间按钮点不动。可接受，但若节点数继续增长需要改成异步回调。
6. **切换节点后是否持久化未验证**。关掉 Verge 重启后可能回退到订阅默认节点。若用户反馈"切了没用"，先查这一点，不要怀疑 PUT 逻辑。
5. **无 HiDPI 适配**。高分屏下界面发虚。加一行即可：
   ```powershell
   Add-Type @"
   using System.Runtime.InteropServices;
   public class Dpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }
   "@
   [Dpi]::SetProcessDPIAware() | Out-Null
   ```

### 可加（功能缺口）

8. **无下载历史**。每次都清空日志。建议追加写入 `downloads\tdl\_history.log`，记链接、文件名、大小、耗时、速度。
9. **无暂停 / 恢复**（本质是缺陷 1 的延伸）。
10. **参数覆盖不全**。tdl 还支持 `-i/-e`（按扩展名过滤）、`--template`（重命名模板）、`--pool`、`--restart`、`--serve` 的端口，GUI 都没暴露。
11. **无拖放**。把链接从浏览器拖进窗口是自然的交互，WinForms 加 `AllowDrop` + `DragEnter/DragDrop` 十几行。
12. **无链接合法性校验**。现在什么都往 tdl 送，拼错了要等 tdl 报错才知道。可以前置匹配 `^https?://t\.me/`。
13. **窗口大小/位置不记忆**。只存了 5 个配置项。
14. **无 i18n**。全中文硬编码。

### 不建议做

15. **不要加「选清晰度」下拉框**。tdl 做不到，见下节。
16. **不要为了「看着专业」引入第三方 GUI 库**（MahApps、WPF-UI 等）。当前零依赖、双击即用是核心优势，引入 NuGet 就得处理打包和 .NET 版本。

---

## 9. 能力边界：tdl 拿不到转码档

这是用户反复问过的问题，接手后大概率还会被问。

Telegram 对视频会预转码多档清晰度，存放在消息的 `Media.AltDocuments` 里，**每一档都是独立文档**，有自己的 `id / access_hash / file_reference`。而 `tdl dl` 只解析 `media.document`（主文档），`--help` 里没有任何指定文档或画质的参数。

所以：

- GUI / `tdl.bat` 只能拿到主文档，大小可能是原片（例如某条 1728×2304 的视频主文档 1.34 GB，而 480p 只有 13.8 MB）
- 想要特定档位只能走 MTProto 原始请求

已有半成品：`tools\tgalt\fetch_alt.py`（Telethon 1.46.0，已装好），逻辑是读 `alt_documents`、按 `VideoCodec == h264` 和高度筛出 1080/720/480 三档下载。**卡在缺少 `my.telegram.org` 的 api_id/api_hash**，登录验证未完成。

接手后如果被要求做这件事，从这里继续，不要重写。

---

## 10. 下一步建议路线

按投入产出排：

**v1.1 — 稳定性小补丁（半天）**
- 修缺陷 4（进度正则收紧）
- 修缺陷 5（HiDPI）
- 停止时提示 `.tmp` 位置
- 启动时 `Test-Path tdl.exe` 已有，再加代理端口探测（`netstat` 或 TCP 连接测试），提前给警告

**v1.2 — 体验（1 天）**
- ✅ 日志区「清空日志」按钮（已完成，代码位置见第 4 节 490–495 行）
- ✅ 区间批量下载 + 自动分批（已完成，见 4.1；批大小 25）
- ✅ 限流防护：`--delay 800ms` + `--reconnect-timeout 90s`（已完成，见 4 节命令行）
- ✅ 停滞检测：60 秒 0 B/s 时状态行给出提示（已完成，Tick 内 801–815 行）
- 总进度 + `已完成 N/M`
- 拖放
- 链接前置校验
- 窗口位置记忆

**v1.3 — 历史与续传（2–3 天）**
- `_history.log` 落盘 + 界面加一个历史标签页
- 真续传：自己切片，落 `.part{N}`，维护 `offset` 清单。工作量主要在异常路径

**v2.0 — 重构成可维护结构（视需求）**
现在所有逻辑挤在一个 `.ps1` 里，400 行还算可控，再往上加就会乱。建议拆分：

```
tdl_gui/
├── main.ps1          UI 组装 + 事件绑定
├── lib/config.ps1    配置读写
├── lib/runner.ps1    进程启动 / 停止 / 参数拼接
├── lib/parser.ps1    日志解析（进度、状态）
└── lib/ui.ps1        控件工厂
```

注意 PowerShell 的 `dot-source` 会让 `$script:` 作用域变复杂，拆分前先把状态收进一个 `$script:State` 哈希表，否则事件处理器里的变量可见性会出问题。

---

## 11. 改动前检查清单

改任何代码前，确认这 9 条：

- [ ] 知道这台机器没有可用的 Python GUI 环境（不要提议换 tkinter）
- [ ] 知道 `.ps1` 必须 UTF-8 **带 BOM**、CRLF
- [ ] 知道 `.bat` 必须纯 ASCII、CRLF
- [ ] 知道 Timer Tick 里的异常会被静默吞掉，新代码要包 try/catch 并落 debug 文件
- [ ] 知道 tdl 输出的进度是两段式，解析要取尾部最后一个 `%`，且必须紧跟 `[`
- [ ] 知道 tdl 输出里有 ANSI 转义（`ESC[A`/`ESC[K`）和 `CPU: ...%` 统计行，读日志必须先过 `Remove-Ansi`
- [ ] 知道 `--continue` 实际不续传，`--ntp` 不可省
- [ ] 动 Clash 部分时：管道请求必须 HTTP/1.0、`$req.Proxy = $null`、批量测速只能走 `/group/{name}/delay`
- [ ] 动 Clash 部分时：改完用第 6.6 节的脚本验一遍（连接→切换→GET 校验→还原）

改完后按第 7 节的 7.1 → 7.2 → 7.3 → 7.4 顺序验证。

---

## 12. 外部资源

- tdl 项目：https://github.com/iyear/tdl （v0.20.4，MIT）
- tdl 文档：https://docs.iyear.me/tdl/
- Telethon 文档：https://docs.telethon.dev/
- mihomo（Clash Meta）REST API：https://wiki.metacubex.one/api/ （分组测速 `/group/:name/delay`）
- Clash Verge Rev：https://github.com/clash-verge-rev/clash-verge-rev
- 实测速度（51.71 MB 单文件，同一节点）：8 线程 2.93 MB/s / 16 线程 3.35 MB/s / 32 线程 2.93 / 64 线程 3.05
- 已完整验证的样本：`example_channel/8907` 1,343,416,685 字节、`example_channel/8892` 54,218,181 字节，均与 Telegram 元数据逐字节一致
