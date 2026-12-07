# AI 交接单 — tg-toolkit v1.3

> 给接手的 AI / 人看的**入口文件**。看完这一页就该能跑起来并知道哪里不能碰。
> 深度细节在文末的「延伸阅读」，不要一上来就读那几份 30 KB 的文档。

---

## 0. 三十秒结论

| 问题 | 答案 |
|---|---|
| 这是什么 | Windows 上的 **Telegram 批量下载器（图形界面）** + **频道标签统计器（命令行）**，两个工具上下游配合 |
| 代码在哪 | `https://github.com/yingqian1984/tg-toolkit`（Private），分支 `main` |
| 技术栈 | PowerShell 5.1 + WinForms（GUI）、Node.js 无依赖（统计器）、Go 编译的 `tdl.exe`（下载内核，不入库） |
| 体量 | `tdl_gui.ps1` 1231 行 / 51 KB 单文件；`tagstat.js` 330 行；`proxy_detect.ps1` 252 行 |
| 当前状态 | v1.3 可用。登录、下载、统计、Clash 测速、代理自愈、仿百度云进度区全部实测通过 |
| 最容易被改坏的地方 | ① 文件编码 ② 登录必须带 `--proxy` ③ 进度区总量是反推的 ④ 同一时刻只能有一个 tdl 进程 |

**先跑这四条，确认环境是好的**（都在能跑的前提下，改代码前先建立基线）：

```powershell
cd <repo>\tdl
.\tdl.exe login -T qr --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890   # 已登录则跳过
.\tdl.exe chat ls --proxy http://127.0.0.1:7890                            # 能列出会话 = 授权有效
$env:TDL_GUI_SELFTEST='1'; powershell -NoProfile -ExecutionPolicy Bypass -File .\tdl_gui.ps1
cd ..\tgstat; node --check .\tagstat.js; node .\tagstat.js example_channel MyTag --all-tags
```

---

## 1. 环境硬事实（先看，能省半小时）

| 项 | 实际情况 | 踩错会怎样 |
|---|---|---|
| OS | Windows 10/11 中文 | — |
| Shell | **Windows PowerShell 5.1**，不是 pwsh 7 | 用 `??` `?.` 三元 `?:` 直接语法错 |
| GUI 框架 | WinForms（系统自带） | 换 WPF/Python 等于重写，**不要提议** |
| 下载内核 | `tdl.exe` v0.20.4，**不在仓库里**（48 MB） | 缺它一切下载都失败；SHA256 `2c4057446d95fb0ebefe3ac6d81bf534b5b34363d01109c64aae1c3143cee56b` |
| Node.js | 测试机 v22.22.2，代码只要求 ≥ 16.7 | 低于 16.7 时 `fs.cpSync` 不存在 |
| 代理 | Clash Verge 混合端口，当前 **7890** | 端口会变，所以有三个入口的自动探测，**不要硬编码** |
| 会话 | `%USERPROFILE%\.tdl\data\default`（bolt 单文件，**全局独占锁**） | 同时两个 tdl → `Current database is used by another process` |
| 网络 | Telegram 必须走代理；GitHub 走 `ssh.github.com:443` | 直连 `t.me` 是 10 秒超时，表现为"静默卡住" |

---

## 2. 目录与职责

```
tg-toolkit/
├─ README.md              ★ 面向用户的第一份文档（使用条款 / 启动 / 登录 / 代理自愈）
├─ AI_HANDOFF.md          ★ 本文件，面向接手的 AI
├─ HANDOFF.md             ★ 深度交接：架构、代码地图、跨模块约定、路线图
├─ START_HERE.txt         双击党的极简说明（纯文本，固定宽度）
├─ LICENSE                MIT + tdl 第三方声明
├─ .gitattributes         换行由它强制（ps1/bat=CRLF，md/txt/js=LF）
├─ .gitignore             排除 tdl.exe / tdl_gui.json / *.bak / downloads/
├─ tdl/
│  ├─ tdl.exe             内核（不入库，自行从 iyear/tdl releases 取 v0.20.4）
│  ├─ tdl_gui.bat         启动器（隐藏窗口），双击入口
│  ├─ tdl_gui.ps1         ★ GUI 主程序，全部逻辑
│  ├─ proxy_detect.ps1    ★ 代理端口自动探测（可当命令，也可被 dot-source 当库）
│  ├─ tdl.bat             命令行批量下载包装（与 GUI 独立）
│  ├─ tdl_gui.json        运行时配置（不入库，删了会重建默认值）
│  ├─ README_tdl_gui.md   面向用户：界面逐项 + 故障排查
│  ├─ HANDOFF_tdl_gui.md  面向开发：行级代码地图、实现决策、踩坑
│  └─ LICENSE             tdl 上游 MIT（再分发二进制时必须保留）
└─ tgstat/
   ├─ tagstat.bat         启动器（检查 node 后调 js）
   ├─ tagstat.js          ★ 统计器，330 行，零第三方依赖
   ├─ README.md           用法
   └─ HANDOFF_tagstat.md  技术交接：归组算法、角色判定、自校验
```

---

## 3. 三条不变式（改任何东西前先记住）

### 3.1 文件编码是硬约束，不是风格

| 文件 | 编码 | 换行 | 限制 |
|---|---|---|---|
| `*.ps1` | UTF-8 **带 BOM** | CRLF | 去 BOM → 中文全乱码 |
| `*.bat` | **ASCII** | CRLF | **一个中文字都不能有** |
| `*.md` / `*.txt` / `*.js` | UTF-8 | LF | — |

`.gitattributes` 已固定换行，但 **BOM 属于内容字节，git 不管**。改 ps1 保存时务必确认 BOM 还在：

```powershell
$b = [System.IO.File]::ReadAllBytes('tdl\tdl_gui.ps1'); '{0:X2}{1:X2}{2:X2}' -f $b[0],$b[1],$b[2]   # 应为 EFBBBF
```

`.bat` 里塞中文会触发 cmd 的 ANSI 解析错位——实测报过 `'TTP' is not recognized`（UTF-8 中文的尾字节把后面的 `H` 吞了）。

### 3.2 同一时刻只能有一个 tdl 进程

GUI、`tdl.bat`、`tagstat.js` 都在抢 `~/.tdl/data` 这个 bolt 库。第二个会直接失败。
卡死的登录进程尤其要注意：它的报错是 `Current database is used by another process`，处理方式是

```powershell
Get-CimInstance Win32_Process -Filter "Name='tdl.exe'" | Select ProcessId,CommandLine
taskkill /PID <pid> /F
```

`tagstat.js` 已经有兜底（复制库到临时目录用独立实例读），GUI 没有——**别在 GUI 跑着时再手敲 tdl 命令**。

### 3.3 登录命令必须带 `--proxy`

tdl 是 Telegram 用户客户端（MTProto），不是 HTTP 下载器。未登录时**不报错、只静默卡在 0%**；登录命令漏 `--proxy` 时同理（直连 DC）。

```powershell
.\tdl.exe login -T qr --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890
.\tdl.exe chat ls --proxy http://127.0.0.1:7890      # 唯一可靠的"是否已授权"判据
```

**会话库文件大小不是判据**——未授权时同样是 64 KB。

---

## 4. 关键实现（最可能被改坏的三处）

### 4.1 进度区：总量是反推出来的

tdl 用 `mpb` 渲染，一行长这样，**没有文件总大小**：

```
49.5% [###.....] [1003.71 KB in 11.539s; ~ETA: 12s; 86.99 KB/s]
```

所以 `Apply-ProgressLine` 里总量 = `已下载 × 100 / 百分比`，三条保护删任何一条都会看到数字乱跳：

| 保护 | 阈值 | 原因 |
|---|---|---|
| 不反推 | `pct < 3` | 120 KB ÷ 0.5% 会算出 23 MB |
| 重估节流 | 每涨 4% | 误差 ∝ 1/百分比，逐帧重估每 300ms 跳一次 |
| 换文件识别 | `pct < 上次 - 1` | 否则跨文件串数据 |

进度条是 `Panel` + 每帧 Bitmap（系统 `ProgressBar` 开视觉样式后改不了颜色）。**旧 Bitmap 必须 Dispose**，且要挂 `Add_Resize` 重画。

### 4.2 代理自愈：用库模式，别用子进程

`proxy_detect.ps1` 探测顺序：mihomo 命名管道 `/configs` 的 `mixed-port` → Clash Verge `config.yaml` → 扫常见端口。判定标准是**真的对 `t.me:443` 发一次 `CONNECT` 并拿到 200**，不是"端口开着"。

GUI 里的用法：

```powershell
. .\proxy_detect.ps1 -Library      # 主流程包在 if (-not $Library) 里，避免脚本里的 exit 带死 GUI
$r = Find-WorkingProxy
```

**不要改回 `Start-Process -RedirectStandardOutput` 抓 stdout**——实测跑得通但不回写配置，是废的。

### 4.3 GUI 结构：绝对坐标，没有 TableLayout

窗口 828×768（Client 812×729），所有控件手工算位置。改进度区前先跑

```powershell
$env:TDL_GUI_LAYOUTTEST='1'; powershell -NoProfile -ExecutionPolicy Bypass -File .\tdl_gui.ps1
```

它会打印 12 个控件的 `L/T/R/B` 和 ClientSize，比肉眼快，也能立刻看出压字/出界。

---

## 5. 测试钩子（改完必跑，全部不联网不下文件）

| 环境变量 | 作用 |
|---|---|
| `TDL_GUI_SELFTEST=1` | 只建控件不显示，输出 `SELFTEST OK` |
| `TDL_GUI_RANGETEST='<带区间链接>'` | 只测区间展开，打印 COUNT/FIRST/LAST |
| `TDL_GUI_PARSETEST='<进度行>'` | 喂假进度行验证解析；多行用 `\|\|` 分隔 |
| `TDL_GUI_LAYOUTTEST=1` | 打印控件边界 |
| `TDL_GUI_DEMO=1` | 灌 37.4% 假数据后正常显示窗口，肉眼看效果 |
| `TDL_GUI_SPEEDTEST=1` / `TDL_GUI_AUTOTEST` | 自动点测速 / 自动开始下载（会联网） |

四个离线钩子串起来跑：

```powershell
cd tdl
$env:TDL_GUI_SELFTEST='1';  powershell -NoProfile -ExecutionPolicy Bypass -File .\tdl_gui.ps1; $env:TDL_GUI_SELFTEST=''
$env:TDL_GUI_LAYOUTTEST='1'; powershell -NoProfile -ExecutionPolicy Bypass -File .\tdl_gui.ps1; $env:TDL_GUI_LAYOUTTEST=''
$env:TDL_GUI_RANGETEST='https://t.me/example_channel/4639?comment=488484-488509'; powershell -NoProfile -ExecutionPolicy Bypass -File .\tdl_gui.ps1; $env:TDL_GUI_RANGETEST=''
$env:TDL_GUI_PARSETEST='49.5% [###.....] [1003.71 KB in 11.539s; ~ETA: 12s; 86.99 KB/s]'; powershell -NoProfile -ExecutionPolicy Bypass -File .\tdl_gui.ps1; $env:TDL_GUI_PARSETEST=''
```

---

## 6. 已知坑速查（都真实踩过）

| # | 现象 | 根因 | 处理 |
|---|---|---|---|
| 1 | 进度条永远 0%，不报错 | 未登录 / 登录没带 `--proxy` | `chat ls` 验授权 |
| 2 | `connectex: actively refused` | 代理端口写死且已变 | 已自动探测；别硬编码 |
| 3 | `Current database is used by another process` | 另一个 tdl 进程活着 | `taskkill /PID` |
| 4 | `'TTP' is not recognized` 之类怪错 | `.bat` 里有中文注释 | 注释改纯 ASCII |
| 5 | `无法加载模块 'xxx'` | PowerShell 不从当前目录找命令 | 加 `.\` 前缀 |
| 6 | 进度区 ETA 显示成 `00:00:1930` | 函数返回值混进输出流 | `$null = Apply-ProgressLine $line` |
| 7 | 配置改了不生效 | 用了 `Start-Process` 抓 stdout | 改 dot-source `-Library` |
| 8 | 续传不生效 | tdl 的 `--continue` 是假的 | 靠 `--skip-same` + 重跑整批 |
| 9 | 下载 0 B/s 长时间不动 | 节点不通 / 被 FloodWait | GUI 内置 60 秒停滞提示；换节点 |
| 10 | 拉伸窗口后进度条糊掉 | 自绘位图没重画 | `$bar.Add_Resize` 已挂，别删 |

---

## 7. 待办（按真实需求排序，细节见 `HANDOFF.md` §9）

- **P0** tagstat 加导出缓存 `cache/<频道>.json` + `--refresh`（现在每次全量 40 秒）；多标签一次跑
- **P1** GUI 加「标签统计」页签，调 `node tagstat.js --json` 后一键塞进链接框（注意异步，别阻塞 UI）
- **P1** tagstat 命中 ID 压缩成 `986-1060,1200-1215` 区间，直接喂 GUI 的区间语法
- **P2** HiDPI 适配、窗口位置记忆、链接前置校验、拖放
- **P3** 拆分单文件（拆之前先把状态收进 `$script:State`，否则事件处理器里的可见性极难调）

---

## 8. 交接验收清单（拿到项目后 5 分钟自检）

- [ ] `tdl\tdl.exe` 存在且哈希对得上 `tdl\tdl_checksums.txt`
- [ ] `.\tdl.exe chat ls --proxy <代理>` 能列出会话
- [ ] 四个离线钩子全部通过
- [ ] `node --check tgstat\tagstat.js` 无输出
- [ ] `tdl\tdl_gui.ps1` 开头三字节是 `EF BB BF`
- [ ] `git status` 干净、`git log -1` 能看到上一次提交
- [ ] `.\proxy_detect.ps1` 能打印出可用代理

有一条不过，先修环境，别改代码。

---

## 9. 延伸阅读（按需）

| 文档 | 什么时候看 |
|---|---|
| `README.md` | 想知道用户视角怎么用 |
| `HANDOFF.md` | 要动架构、改跨模块约定、看路线图 |
| `tdl\HANDOFF_tdl_gui.md` | 改 GUI 具体代码：行级地图、Clash 模块、进度区细节 |
| `tgstat\HANDOFF_tagstat.md` | 改统计逻辑：相册归组算法、角色判定、自校验 |
| `tdl\README_tdl_gui.md` | 用户报界面问题时的排查清单 |

---

## 10. 这份文件怎么复用到新项目

把下面 6 处替换掉即可，其余结构通用：

1. §0 的「这是什么 / 代码在哪 / 体量 / 当前状态」
2. §1 环境硬事实表（OS、Shell、运行时、外部二进制）
3. §2 目录树
4. §3 不变式（你的项目里的"绝对不能破坏"的约定，通常 2–4 条）
5. §6 已知坑表（每次踩坑就往里加一行）
6. §8 验收清单（换成"5 分钟内能验证项目是活的"的命令）

**原则**：这份文档只做索引和红线，细节永远留在各自的 `HANDOFF_*.md` 里。不要把所有内容复制到一处——两份文档一旦不同步，接手的人会同时被骗两次。
