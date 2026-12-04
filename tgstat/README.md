# tagstat —— 频道标签文件统计

给定「频道 + hashtag」，统计该标签对应帖子里有多少个文件（视频/图片/压缩包），可选导出链接清单。

## 用法

```bat
tagstat.bat <频道> <标签> [选项]
```

频道可以直接写 `@名字`、`名字`，或整条 `https://t.me/名字` 链接。标签带不带 `#` 都行，不区分大小写。

> **PowerShell 用户注意**：PowerShell 不会从当前目录找命令，必须加 `.\`。
> 在 `tgstat` 目录里就写 `.\tagstat.bat ...`；在包根目录写 `.\tgstat\tagstat.bat ...`（cmd.exe 里不需要 `.\`）。

```bat
tagstat.bat example_channel MyTag
tagstat.bat https://t.me/example_channel 汉化 --list
tagstat.bat example_channel MyTag --links=out.txt --author-only
```

## 选项

| 选项 | 作用 |
|---|---|
| `--links=<文件>` | 把命中文件的 `t.me/频道/ID` 链接写成一行一个 |
| `--author-only` | 只导出「Author: #标签」的帖子（排除合集公告里被列名的情况） |
| `--list` | 打印每条命中帖的 ID、文件数、角色、时间、摘要 |
| `--all-tags` | 附带输出频道里出现最多的 20 个标签，方便确认标签写法 |
| `--from=<json>` | 复用已有导出文件，不联网（调试/重算时用） |
| `--json` | 输出 JSON，便于二次处理 |
| `--proxy=<url>` | 默认 `http://127.0.0.1:7890`。端口没在听时会自动探测可用代理（调 `tdl\proxy_detect.ps1`），并在 stderr 提示换成了哪个。传 `--proxy=` 空值表示不走代理 |
| `--ntp=<host>` | 默认 `ntp.aliyun.com` |
| `--keep` | 保留导出的原始 JSON（默认删除） |

## 输出示例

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

## 实现要点

- **数据来源**：`tdl.exe chat export --all --with-content`，只拉元数据，不下载媒体。一个 4500 条的频道约 40 秒。
- **相册归组**：Telegram 一个相册内的消息满足「ID 连续 + Date 完全相同」。相册上限 10 条，这里阈值放宽到 12。不用 raw 导出，因为 `--raw` 到 1500 条左右会被截断（实测文件末尾 JSON 断裂）。
- **角色区分**：caption 里 `Author: #X` 表示这条是 X 的作品；`Authors represented in this group: ... #X ...` 只是合集公告把 X 列进了名单，文件不属于 X。两种情况分开统计，`--author-only` 只取前者。
- **自校验**：caption 里 `Characters: #A #B #C` 的标签个数应与相册文件数相等。输出里的「一致性校验 28/28」就是这个检查，用来兜住归组错误。
- **会话库占用**：tdl 用 bolt 单文件锁。如果此时有别的 tdl 在下载，导出会报 `Current database is used by another process`。脚本会自动把 `%USERPROFILE%\.tdl\data` 复制到临时目录，用独立实例读，不打断正在跑的任务。
- **依赖**：Node.js（无第三方包）+ 已登录的 tdl。登录命令（**必须带 `--proxy`，否则直连挂死不报错**）：
  ```powershell
  .\tdl.exe login -T qr --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890
  ```
  验证是否已授权：`.\tdl.exe chat ls --proxy http://127.0.0.1:7890` 能列出会话表即成功。

## 已知局限

- 只认 caption 里的 hashtag。纯图片没 caption、或标签打在评论区的，统计不到。
- 频道如果没开预览/被隐藏，只能靠 MTProto 会话读，前提是本机 tdl 已登录且账号在频道里。
- 两个相册恰好在同一秒发布且 ID 相邻时会被合并成一组；自校验会暴露这种情况（角色标签数与文件数不等）。
- 单个频道超过 1 万条消息时，导出会明显变慢，建议先 `--keep` 存一份再反复用 `--from` 重算。
