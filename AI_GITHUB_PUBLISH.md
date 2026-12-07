# AI 操作手册：把本地项目提交到 GitHub

> **用途**：把这份文档整份粘给任何 AI（Claude / GPT / Cursor / Codex…），它就能按同一套流程把一个本地项目安全地推到 GitHub，不需要来回问。
>
> **适用**：Windows 为主（PowerShell / Git Bash），macOS/Linux 的差异已单独标注。
>
> **版本**：v1.0 · 2026-12-07 · 基于 4 次真实提交沉淀

---

## 0. 怎么用（粘给 AI 的那句话）

```
读 AI_GITHUB_PUBLISH.md，按里面的阶段 0→6 执行，把当前项目推到 GitHub。
涉及需要我在浏览器里点确认的步骤（建仓库、加 SSH 公钥），停下来告诉我具体要做什么，不要自己猜。
不要向我索要 GitHub 密码或 Token。
```

---

## 1. 目标与完成标准

**目标**：本地目录 → 一个可 `git clone` 的远程仓库，且仓库里**没有**凭证、没有大二进制、没有本机私人信息。

**完成标准**（缺一不算完成）：

- [ ] `git log` 有提交，`git status` 干净
- [ ] `git status -sb` 显示 `main...origin/main`（有跟踪关系）
- [ ] `git ls-remote --heads origin` 返回的哈希与本地 `HEAD` 一致
- [ ] 仓库里搜不到 token / 密码 / 私钥 / 个人绝对路径
- [ ] 单文件 < 50 MB（GitHub 硬上限 100 MB，超过要 LFS）

---

## 2. 阶段 0：环境自检

在项目目录执行，四项全绿才继续：

```bash
git --version                      # 需要 ≥ 2.30
ssh -V                             # 需要 OpenSSH（GCM 可选）
git config user.name               # 空 → 阶段 3 前必须设
git config user.email              # 空 → 阶段 3 前必须设
```

**网络自检（国内必做，90% 的失败卡在这）**：

```bash
# 直连测试：能通就跳过代理配置
curl -s -o /dev/null -w "%{http_code}\n" --max-time 8 https://github.com
```

- 返回 `200` → 直连可用，跳过代理
- 返回 `000` 或 `Empty reply from server` → **被墙，必须走代理**，见阶段 5

---

## 3. 阶段 1：项目预检与脱敏（最重要，别跳）

### 3.1 扫凭证

```bash
# 高置信度凭证特征
grep -rniE "(ghp_|gho_|github_pat_|AKIA[0-9A-Z]{16}|BEGIN (RSA|OPENSSH|EC) PRIVATE KEY)" \
  --exclude-dir={.git,node_modules,dist,build,vendor} .

# 常见赋值式密钥
grep -rniE "(api[_-]?key|secret|passwd|password|token|access[_-]?key)\s*[:=]\s*['\"][^'\"]{8,}" \
  --exclude-dir={.git,node_modules,dist,build} .
```

**命中后不要直接删**——多半是示例/占位符。逐条判断：

| 情况 | 处理 |
|---|---|
| 真实密钥 | 立刻去平台吊销/重置，**再**从文件里删。历史里留过就要考虑重写历史 |
| 占位符（`your_key_here`、`sk-xxx`） | 保留 |
| 从配置文件读取的路径（`Find-Secret`、`getenv`） | 保留，这是正当代码 |

### 3.2 扫本机私人信息

```bash
grep -rniE "(C:\\\\Users\\\\[^\\\\]+|/home/[^/]+|/Users/[^/]+)" --include="*.md" --include="*.ps1" --include="*.bat" --include="*.js" .
grep -rniE "127\.0\.0\.1:[0-9]+|192\.168\.|10\.[0-9]+\.[0-9]+\." --include="*.md" .
```

判断标准：**这段信息对陌生人有没有用**。`C:\Users\Administrator\project` 有价值（泄露目录结构），`127.0.0.1:7890` 一般无害（本地代理常识端口）。

### 3.3 扫真实账号/频道/客户名

业务项目最常见的问题：文档里留着真实的客户名、频道名、内部代号。换成 `example_xxx` / `@example_channel`，但**保留示例结构**（命令、参数、输出形状不变），否则文档失去参考价值。

### 3.4 扫大文件与二进制

```bash
find . -type f -size +5M -not -path "./.git/*" -exec ls -lh {} \; | awk '{print $5, $9}'
```

| 类型 | 处理 |
|---|---|
| 第三方二进制（exe/dll/so） | **不入库**，写进 `.gitignore`，README 里给下载地址 + SHA256 |
| 自己的构建产物 | 不入库 |
| 数据文件（<5 MB 且必要） | 可以入库 |
| 必须的大文件 | Git LFS（`git lfs track "*.psd"`） |

---

## 4. 阶段 2：补齐项目三件套

### 4.1 `.gitignore`

没有就建；已有就补以下必备项：

```gitignore
# 依赖与构建
node_modules/
dist/
build/
__pycache__/
*.py[cod]
.venv/
venv/

# 本地配置与密钥（按项目实际改）
.env
.env.*
!.env.example
*secret*
*credential*
config.local.*
*.pem
*.key

# 运行时状态（不该共享的本地状态）
*.log
*.tmp
*.bak
*.orig
.DS_Store
Thumbs.db
desktop.ini
.vscode/
.idea/
```

**项目专属项一定要补**：数据库文件、缓存目录、下载产物、测试输出。

### 4.2 `.gitattributes`（换行 + 二进制）

Windows 项目尤其需要，否则每次提交都冒出整文件 diff：

```gitattributes
* text=auto

# 仓库元文件固定 LF
.gitattributes text eol=lf
.gitignore     text eol=lf
LICENSE        text eol=lf

# 按项目类型调整：
*.ps1  text eol=crlf      # PowerShell 脚本
*.bat  text eol=crlf      # 批处理必须 CRLF
*.cmd  text eol=crlf
*.sh   text eol=lf
*.md   text eol=lf
*.js   text eol=lf
*.json text eol=lf

*.exe binary
*.png binary
```

### 4.3 `LICENSE`

没有协议默认等于「保留所有权利」，别人**不能合法使用**。选一个：

| 场景 | 建议 |
|---|---|
| 想让人随便用 | MIT（最省事，一行版权声明） |
| 企业环境、要专利授权 | Apache-2.0 |
| 要求衍生也开源 | GPL-3.0 |
| 内部/暂不公开 | 先 Private 仓库，别急着加 |

生成 MIT：

```bash
cat > LICENSE <<'EOF'
MIT License

Copyright (c) <YEAR> <AUTHOR>

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
EOF
```

**第三方依赖的协议**：如果你分发了别人的二进制/代码，在自己的 LICENSE 里补一段 Third-party 声明，并保留对方的 LICENSE 文件。

---

## 5. 阶段 3：首次提交

```bash
cd <项目目录>
git init -b main

# 身份没设过就必须设（commit 前设，别 commit 后再 amend）
git config user.name  "<显示名>"
git config user.email "<邮箱>"

git add -A
git status --short          # 逐条过一眼：有没有不该进的东西
git commit -m "<type>: <一句话>"    # feat / fix / docs / chore / refactor
```

**commit 前最后一眼看三件事**：

```bash
git diff --cached --stat            # 改了哪些文件、多少行
git ls-files | wc -l                # 文件数是否符合预期
git ls-files -s | awk '{print $4}' | xargs -I{} du -k "{}" 2>/dev/null | sort -rn | head -5   # 最大的 5 个文件
```

> `git init -b main` 直接建 `main` 分支。老版本 git 用 `git init && git branch -M main`。

---

## 6. 阶段 4：创建远程仓库

**这一阶段 AI 通常做不了**（需要浏览器登录）。要么人工建，要么用 `gh`。

### 方式 A：人工（最稳）

告诉用户：

> 打开 https://github.com/new
> Repository name 填 `<名字>`；可见性先选 **Private**
> **三个初始化选项（README / .gitignore / license）全部不要勾**，否则会和本地首次提交冲突
> 建好后把仓库地址告我

### 方式 B：gh CLI（已登录过才行）

```bash
gh --version || echo "未安装：winget install GitHub.cli（或 brew install gh）"
gh auth status                      # 未登录 → gh auth login（会开浏览器）
gh repo create <名字> --private --source=. --remote=origin --push
```

> `--source=.` 会自动把本地仓库关联并推送，一步到位。

---

## 7. 阶段 5：认证配置

### 7.1 首选：SSH（免密、可撤销、不怕密码策略变动）

```bash
# 1) 生成密钥（-N "" 表示无密码短语；有安全要求就去掉）
ssh-keygen -t ed25519 -C "<你的邮箱>" -f ~/.ssh/id_ed25519_gh -N ""

# 2) Windows 上务必收紧权限，否则 ssh 会拒绝使用
chmod 600 ~/.ssh/id_ed25519_gh

# 3) 打印公钥，交给用户去 GitHub 粘贴
cat ~/.ssh/id_ed25519_gh.pub
```

用户操作：https://github.com/settings/ssh/new → Title 随便填 → 粘贴公钥 → Add SSH key。

```bash
# 4) 配置 443 端口（国内 22 端口经常被重置，这一步能省掉 80% 的玄学失败）
cat > ~/.ssh/config <<'EOF'
Host github.com
    HostName ssh.github.com
    Port 443
    User git
    IdentityFile ~/.ssh/id_ed25519_gh
    IdentitiesOnly yes
    ServerAliveInterval 30
    TCPKeepAlive yes
EOF
chmod 600 ~/.ssh/config

# 5) 验证。加公钥之前报 Permission denied (publickey) 是正常的（说明隧道通了）
ssh -T -o StrictHostKeyChecking=accept-new git@github.com
# 成功输出：Hi <用户名>! You've successfully authenticated...
```

```bash
# 6) 远端改用 SSH
git remote set-url origin git@github.com:<用户名>/<仓库>.git
```

### 7.2 备用：HTTPS + Personal Access Token

GitHub **早已禁用账户密码**做 git 操作。必须用 PAT：

用户操作：Settings → Developer settings → Personal access tokens → Fine-grained tokens → 只勾目标仓库的 `Contents: Read and write`。

```bash
git remote set-url origin https://github.com/<用户名>/<仓库>.git

# 存进凭据管理器，避免写进 .git/config
printf 'protocol=https\nhost=github.com\nusername=<用户名>\npassword=<PAT>\n\n' | git credential approve
```

### 7.3 代理（国内必配，二选一）

**方案 1（推荐）**：用 SSH + 443，通常不需要再配代理。

**方案 2**：HTTPS 走本地 HTTP 代理（Clash 混合端口常见 7890）：

```bash
# 只给当前仓库配，不要动全局
git config http.proxy  "http://127.0.0.1:7890"
git config https.proxy "http://127.0.0.1:7890"

# 换网络/换机器时清掉
git config --unset http.proxy; git config --unset https.proxy
```

> 端口不确定就问用户，或读代理客户端配置。**不要硬编码到脚本里**——端口是会变的。

---

## 8. 阶段 6：推送与验证

```bash
git push -u origin main

# 验证三件事
git status -sb                                   # 应为 ## main...origin/main
git ls-remote --heads origin                     # 远端哈希 == 本地 git rev-parse HEAD
git log --oneline -3
```

向用户汇报时给这四项：**仓库地址、分支、commit 哈希、文件数**。

---

## 9. 错误对照表（全是真实遇到的）

| 报错 | 根因 | 处理 |
|---|---|---|
| `Empty reply from server` | 直连 GitHub 被重置 | 配代理，或改 SSH 443 |
| `Repository not found` | ① 仓库还没建 ② 名字/账号不对 ③ Private 且未授权 | 先确认仓库存在，再查账号 |
| `Permission denied (publickey)` | 公钥没加到 GitHub，或用了错误的 key | 检查 `ssh -T`；确认 `~/.ssh/config` 的 IdentityFile |
| `Host key verification failed` | known_hosts 里是旧指纹 | `ssh-keygen -R github.com` 后重试 |
| `Updates were rejected (non-fast-forward)` | 远端已有提交（多半建仓库时勾了 README） | `git pull --rebase origin main` 后重推；**不要直接 force** |
| `file is 105.00 MB; exceeds GitHub's limit` | 单文件 >100 MB | 从提交里剔除，改用 LFS 或 Release 附件 |
| 每次 `git status` 一堆文件显示已修改 | 换行被 autocrlf 来回转换 | 用 `.gitattributes` 固定 `eol` |
| 脚本在 Windows 上中文乱码 | 编码/BOM 丢失 | PS 脚本存 UTF-8 **带 BOM**；bat 只能纯 ASCII |
| `fatal: not a git repository` | 不在仓库目录 | `cd` 到项目根，或先 `git init` |

---

## 10. 红线（AI 绝对不要做）

1. **不索要、不接受 GitHub 账号密码**。密码早已不能用于 git，给了也没用，只会留在对话记录里
2. **不擅自 `git push --force`**。除非用户明确同意重写历史，且此时用 `--force-with-lease`
3. **不提交 `.env`、私钥、token、session 文件**。哪怕用户说"先推上去再说"
4. **不把 >50 MB 的二进制塞进仓库**。一旦进了历史，所有 clone 都要拖着它
5. **不擅自改 `git config --global`**。会污染用户其他项目，一律用 `--local` 或 `-c`
6. **不删用户的 `.git` 目录"重建一个干净的"**。会丢历史
7. **不在脱敏没做完时推 Public**。先 Private，验证没问题再转公开

---

## 11. 验收清单（交付前逐条打勾）

- [ ] 仓库里 `grep` 不到 token / 密码 / 私钥
- [ ] 没有 `C:\Users\<真名>` 之类的个人路径（或已替换为示例）
- [ ] 没有业务真实名称（客户/频道/内部代号）
- [ ] 大文件已排除，`.gitignore` 覆盖了运行时状态
- [ ] 有 `LICENSE`；分发了第三方二进制则补了 Third-party 声明
- [ ] `.gitattributes` 管住了换行
- [ ] `git status -sb` 显示 `main...origin/main`
- [ ] `git ls-remote --heads origin` 与本地 HEAD 一致
- [ ] README 首屏能说清「这是什么 / 怎么跑 / 依赖什么」

---

## 12. 一条龙模板（本地准备阶段，可直接执行）

> 只做本地整理，**不建仓库、不推送**。把 `<...>` 换成实际值。

```bash
#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="${1:?用法: publish-prep.sh <项目目录> [仓库名]}"
REPO_NAME="${2:-$(basename "$PROJECT_DIR")}"
cd "$PROJECT_DIR"

echo "== 1. 环境 =="
git --version
git config user.name  >/dev/null || echo "!! 需要 git config user.name"
git config user.email >/dev/null || echo "!! 需要 git config user.email"

echo "== 2. 凭证扫描 =="
grep -rniE "(ghp_|gho_|github_pat_|AKIA[0-9A-Z]{16}|BEGIN (RSA|OPENSSH|EC) PRIVATE KEY)" \
  --exclude-dir={.git,node_modules,dist,build,vendor} . || echo "  (无命中)"

echo "== 3. 大文件 =="
find . -type f -size +5M -not -path "./.git/*" -exec ls -lh {} \; | awk '{print "  "$5, $9}'

echo "== 4. 三件套 =="
[ -f .gitignore ]     || echo "!! 缺 .gitignore"
[ -f .gitattributes ] || echo "!! 缺 .gitattributes"
[ -f LICENSE ]        || echo "!! 缺 LICENSE"

echo "== 5. 初始化与暂存 =="
[ -d .git ] || git init -b main
git add -A
git status --short | head -40
echo "---- 文件数: $(git diff --cached --name-only | wc -l) ----"

echo "下一步（人工确认后再执行）:"
echo "  git commit -m \"chore: initial commit\""
echo "  git remote add origin git@github.com:<用户名>/$REPO_NAME.git"
echo "  git push -u origin main"
```

---

## 13. 附：给用户的极简话术

AI 需要用户在浏览器里配合时，直接说这两句，别绕：

> **① 建仓库**：打开 https://github.com/new，名字填 `xxx`，选 Private，**不要勾 README / .gitignore / license**，建好把地址发我。
>
> **② 加公钥**：打开 https://github.com/settings/ssh/new，Title 填 `xxx`，把下面这串粘进去点 Add：
> ```
> ssh-ed25519 AAAA...
> ```

---

_这份文档本身可以随项目走，也可以单独存一份作为组织内的「发布规范」。修改时记得同步上面的错误对照表——那是它最值钱的部分。_
