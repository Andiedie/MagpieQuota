# QuotaPace Web

网页版使用同域的 QuotaPace Server。电脑、平板和手机共用一套页面，无需前端构建或第三方脚本。网页会预填本站地址，首次连接只需输入服务器 Token。

## 部署

1. 按 [服务端说明](../Server/README.md) 安装服务或更新到同一版本。在独立的 HTTPS 域名上使用 [Caddy 示例](Caddyfile.example)，把 `quota.example` 替换为自己的域名，保留原站点所需的 TLS 配置。
2. 只将 `Web/public/` 中的文件部署到 `/srv/quotapace/`，确保站点用户有读取权限。服务器脚本、测试、私有状态和配置放在站点目录之外。更新文件时保持资源列表与 Caddy 和 `sw.js` 一致，更新缓存版本号。
3. 校验配置并平滑重载 Caddy。根路径应显示连接页，`/healthz` 应返回服务版本。保持 HTTPS 原始 Host 和 Origin，不要为数据接口开启跨域访问或代理缓存。禁止记录连接请求体、Cookie 和授权头。
4. 服务启动时从 `QUOTAPACE_TOKEN` 或私有文件读取 Token。详情见[服务端配置](../Server/README.md#配置连接)。如果填写另一个 HTTPS 站点，页面会提供该站点的链接。请核实地址后在目标站点输入 Token。当前站点不会代为转发。

## 使用

- 默认显示已用周额度。选中供应商可查看已授权的匿名账号明细，Codex 的积分和卡片按权限显示。匀速竖线、紫色上限与账号原始已用量使用同一刻度。重置预测假定期间不再消耗。
- 前台每 10 分钟自动读取服务端快照，重置时和回到前台时会重新读取。手动同步不会请求上游。页面分别显示最早实测、采集检查和网页同步时间。
- 在 Safari 的共享菜单选择「添加到主屏幕」。Android 和电脑可从浏览器菜单安装。独立应用可能需要再用同一个 Token 连接一次。原生桌面小组件仍需相应平台的客户端。
- 网站只缓存公开的界面文件。在断网的已打开页面上会保留上次同步结果，离线重新打开不会载入额度。前端只在本地存储视角和外观偏好。
- 浏览器登录最长保留 180 天，清除网站数据或浏览器隐私设置可能缩短时间。通过「设置 → 退出此浏览器」撤销浏览器授权。要远程撤销，使用服务端的 `devices` 和 `revoke` 命令。

## 浏览器检查

安装 Python Playwright 及其 Chromium、WebKit。在仓库根目录执行以下命令，`$TMPDIR` 指向私有临时目录。测试启动仅监听本机的临时 HTTPS 服务，使用虚构账号。加 `--output` 和目录路径可保存示例截图。

```sh
work=$(mktemp -d "${TMPDIR%/}/qp-check.XXXXXXXX")
openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 1 -subj /CN=localhost -keyout "$work/local.key" -out "$work/local.pem"
python3 -B Web/checks.py "$work/local.pem" "$work/local.key"
```
