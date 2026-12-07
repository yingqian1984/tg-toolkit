# 提交新项目到 GitHub — 给 AI 的速查

> **先判断你在哪台机器**，再选对应路线。不要一上来就生成新密钥。

## 0. 一条命令判断环境

```bash
ssh -T git@github.com
```

| 输出 | 含义 | 走哪条路 |
|---|---|---|
| `Hi yingqian1984! You've successfully authenticated` | 这台机器已配好 | **A**（直接推） |
| `Permission denied (publickey)` | 有 key，但 GitHub 上没登记这把 | **B3** 起（贴公钥） |
| `Connection timed out` / `Empty reply` / `Connection refused` | 22 端口不通或没配 443 | **C** |
| `ssh: command not found` | 没装 Git/OpenSSH | **B1** 起（全配） |

---

## A. 这台机器已配好 → 五步推上去

```bash
cd <项目目录>

# 1. 该忽略的先写进去（没有就建，按需增删）
cat > .gitignore <<'EOF'
node_modules/
dist/
build/
.env
*.log
*.bak
EOF

# 2. 初始化 + 身份 + 提交
git init -b main
git config user.name  "yingqian1984"
git config user.email "yingqian1984@gmail.com"
git add -A
git status --short          # 过一眼，别把不该进的东西带上
git commit -m "feat: initial commit"

# 3. 建空仓库（这步要人在浏览器点，别自己猜）
#    https://github.com/new → 名字填好 → Private → 三个初始化选项都不要勾

# 4. 关联并推送
git remote add origin git@github.com:yingqian1984/<仓库名>.git
git push -u origin main

# 5. 确认
git status -sb              # 应为 ## main...origin/main
```

---

## B. 这台机器没配过 → 一次性配置（约 2 分钟）

### B1. 确认 Git 在

```bash
git --version          # 没有就装：winget install Git.Git / brew install git / apt install git
ssh -V                 # Git for Windows 自带 OpenSSH，一般无需单独装
```

### B2. 生成密钥（每台机器一把，不要拷贝私钥）

```bash
ssh-keygen -t ed25519 -C "yingqian1984@gmail.com" -f ~/.ssh/id_ed25519_gh -N ""
chmod 600 ~/.ssh/id_ed25519_gh       # Windows 上也要执行，否则 ssh 可能拒用
cat ~/.ssh/id_ed25519_gh.pub         # 把这一整行给用户
```

> 每台机器生成自己的 key，命名带机器标识更省心：`id_ed25519_win` / `id_ed25519_mac`。

### B3. 让用户把公钥加到 GitHub

**这一步 AI 自己做不了，必须用户点浏览器。** 直接说：

> 打开 https://github.com/settings/ssh/new
> Title 填 `<机器名，如 win-work>`，Key 粘下面这行，点 Add SSH key：
> ```
> ssh-ed25519 AAAA...（贴 cat ~/.ssh/id_ed25519_gh.pub 的输出）
> ```

### B4. 写 SSH 配置走 443（国内必须）

```bash
mkdir -p ~/.ssh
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
```

### B5. 验证

```bash
ssh -T -o StrictHostKeyChecking=accept-new git@github.com
# 期望：Hi yingqian1984! You've successfully authenticated...
```

出现 `Hi ...` 就可以回到 **A** 的五步。

---

## C. 有 key 但连不上（超时 / Empty reply）

八成是 22 端口被墙。按顺序试：

1. **确认 `~/.ssh/config` 里 `Port 443`**（见 B4），再 `ssh -T git@github.com`
2. 还是不行 → 确认本机代理在跑，且 GitHub 能通：
   ```bash
   curl -s -o /dev/null -w "%{http_code}\n" --max-time 8 -x http://127.0.0.1:7890 https://github.com
   ```
   返回 `200` 说明代理可用（端口按实际客户端改，Clash 常见 7890）
3. 仍然失败 → 改走 HTTPS，把代理配给 git（只配当前仓库，别动 global）：
   ```bash
   git remote set-url origin https://github.com/yingqian1984/<仓库名>.git
   git config http.proxy  "http://127.0.0.1:7890"
   git config https.proxy "http://127.0.0.1:7890"
   ```
   HTTPS 需要凭据：让用户在 GitHub 建 fine-grained PAT（只勾目标仓库 `Contents: Read and write`），然后
   ```bash
   printf 'protocol=https\nhost=github.com\nusername=yingqian1984\npassword=<PAT>\n' | git credential approve
   ```

---

## 三条硬规矩

1. **不提交**：`.env`、私钥、token、session 文件、>50 MB 的二进制
2. **不 `force push`**，除非用户明确说要重写历史
3. **推送前扫一遍**，有命中先停下来问：

```bash
grep -rniE "(ghp_|github_pat_|AKIA[0-9A-Z]{16}|BEGIN .* PRIVATE KEY)" --exclude-dir=.git .
grep -rn "C:\\\\Users\\\\\|/home/[^/]*/\|/Users/[^/]*/" --include="*.md" --include="*.ps1" --include="*.js" .
```

---

## 报错速查

| 报错 | 处理 |
|---|---|
| `Repository not found` | 仓库还没建，或名字/账号不对 |
| `Permission denied (publickey)` | 公钥没加到 GitHub，或 `IdentityFile` 指错 |
| `Empty reply from server` | 走了 HTTPS 直连。改用 `git@github.com:` 开头的 SSH 地址 |
| `Host key verification failed` | 旧指纹冲突：`ssh-keygen -R github.com` 后重试 |
| `Updates were rejected` | 建仓库时勾了 README。先 `git pull --rebase origin main` 再推 |
| `exceeds GitHub's limit` | 单文件超 100 MB，从提交里剔除 |
| `git status` 一堆文件显示已修改 | 换行被来回转换，加 `.gitattributes` 固定 `eol` |

---

## 多机器怎么管

| 做法 | 原因 |
|---|---|
| 每台机器单独 `ssh-keygen`，**绝不拷贝私钥** | 私钥一拷就等于共享身份，一台泄露全线沦陷 |
| GitHub 上 key 的 Title 带机器名（`win-work`、`mac-home`） | 以后要吊销某台，一眼能认出 |
| 旧机器不用了 → GitHub 里删掉对应 key | 删 key 即失效，比改密码快 |
| 公钥可以随便给，私钥永不外发 | 公钥是锁孔，私钥才是钥匙 |
