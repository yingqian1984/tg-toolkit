# 提交新项目到 GitHub — 给 AI 的速查

本机 GitHub 认证已经配好，**直接用，不要再生成密钥、不要向我要密码**。

## 已有条件（不用重做）

| 项 | 值 |
|---|---|
| 私钥 | `C:\Users\Administrator\.ssh\id_ed25519_gh`（无密码短语） |
| 公钥 | 已加在 GitHub 账号 `yingqian1984` |
| `~/.ssh/config` | `github.com` → `ssh.github.com:443`（国内 22 端口不通，必须走 443） |
| 身份 | `user.name=yingqian1984` / `user.email=yingqian1984@gmail.com` |

验证一行，出现 `Hi yingqian1984!` 就说明认证是好的：

```bash
ssh -T git@github.com
```

## 五步推上去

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

## 三条硬规矩

1. **不提交**：`.env`、私钥、token、session 文件、>50 MB 的二进制
2. **不 `force push`**，除非用户明确说要重写历史
3. **推送前扫一遍**，有命中先停下来问：

```bash
grep -rniE "(ghp_|github_pat_|AKIA[0-9A-Z]{16}|BEGIN .* PRIVATE KEY)" --exclude-dir=.git .
grep -rn "C:\\\\Users\\\\" --include="*.md" --include="*.ps1" --include="*.js" .
```

## 报错速查

| 报错 | 处理 |
|---|---|
| `Repository not found` | 仓库还没建，或名字/账号不对 |
| `Permission denied (publickey)` | 跑 `ssh -T git@github.com` 看认不认；不认就是 key 没生效 |
| `Empty reply from server` | 走了 HTTPS 直连。改用 `git@github.com:` 开头的 SSH 地址 |
| `Updates were rejected` | 建仓库时勾了 README。先 `git pull --rebase origin main` 再推 |
| `exceeds GitHub's limit` | 单文件超 100 MB，从提交里剔除 |

## 换机器时

私钥不跟着仓库走。新机器要重新生成：

```bash
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_gh -N ""
cat ~/.ssh/id_ed25519_gh.pub      # 内容加到 https://github.com/settings/ssh/new
```

再抄一份 `~/.ssh/config`：

```
Host github.com
    HostName ssh.github.com
    Port 443
    User git
    IdentityFile ~/.ssh/id_ed25519_gh
    IdentitiesOnly yes
```
