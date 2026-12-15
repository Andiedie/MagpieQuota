# QuotaPace Server

QuotaPace 在运行 Magpie 的 Linux 主机上收集订阅用量，供已连接的设备查看。服务只监听 `127.0.0.1:3436`。运行管理命令需要使用部署服务的同一 Linux 用户。

## 运行前

- Python 3.9 或更高版本、systemd 用户服务、可用的 `~/.local/bin/magpie`。使用已有 Magpie 的本机额度卡接口。要确保用户退出 SSH 后服务继续运行，需要主机支持该用户的常驻服务。
- 如果使用 Gemini，请先安装官方 `~/.local/bin/agy`，本人在服务器终端登录 Google 订阅。Linux 后台与首次登录必须使用同一存储方式。示例用户服务采用官方 CLI 的文件存储选项，适用于没有图形密钥环的专用主机。请限制用户目录权限。已有其他登录方式时先核对，不要复制浏览器或令牌文件。
- 启动前运行 `python3 -m unittest -v`。测试使用临时目录和虚构数据。`sh install.sh` 安装个人服务，创建接口与采集定时器。在同一目录明确执行 `sh install.sh --update` 可更新已有部署。更新会重启 QuotaPace，保留账号与连接状态。

## 配置连接

HTTP 服务每次启动时先读取环境变量 `QUOTAPACE_TOKEN`。未设置时读取 `$XDG_CONFIG_HOME/quotapace/token`，默认位置为 `~/.config/quotapace/token`。文件只写一行 Token，无需变量名或引号。可用 1 到 256 个可见 ASCII 字符，区分大小写，不能含空格。建议用随机生成的 32 字节密钥。空值或格式错误会阻止启动。两处都未配置时，旧版邀请仍可用，Token 登录关闭，数据接口仍需授权。

首次安装可用以下命令创建私有文件。文件已存在时命令会停止。已安装的用户只需重启读取接口，定时采集照常运行。

```sh
(
  set -euC
  umask 077
  folder=${XDG_CONFIG_HOME:-$HOME/.config}/quotapace
  mkdir -p "$folder"
  python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > "$folder/token"
  systemctl --user restart quotapace.service
)
```

若用环境变量，请将变量传给运行 `serve` 的进程。例如在 `systemctl --user edit quotapace.service` 的 `[Service]` 段指定 `EnvironmentFile=%h/.config/quotapace/server.env`，在权限为 `0600` 的文件中设置 `QUOTAPACE_TOKEN`，然后重启。该变量优先于单行文件。请勿把 Token 放进网址、命令参数、公开仓库或网页资源。

在 Mac、Android 或 iPad 填写 HTTPS 根地址和同一个 Token。网页版预填当前站点地址。登录后可以访问概览、预测、匿名账号明细、积分和重置卡。设备单独保存登录凭据。修改 Token 后重启 `quotapace.service`，通过旧 Token 登录的所有设备需要重新连接。撤销单台设备只结束该次连接，持有共享 Token 的人仍可再次登录。离线设备可能暂时保留旧快照。

```sh
~/.local/bin/quotapace status
~/.local/bin/quotapace devices
~/.local/bin/quotapace revoke DEVICE_ID
```

旧版通过邀请建立的授权保留原权限，独立于共享 Token，仍可按设备编号撤销。仅旧版客户端需要 `quotapace invite --scope detail` 生成一次性邀请。

在 HTTPS 反向代理中将本服务独立域名的 `/v1/pair`、`/v1/summary`、`/v1/pools/claude`、`/v1/pools/codex`、`/v1/pools/gemini`、`/v1/forecast`、`/v1/mac`、`/v1/settings`、`/healthz` 转发给回环端口。禁止缓存、禁止记录请求头或连接请求体，外部不得直接访问内部端口。公开的 `/healthz` 只确认 HTTP 服务在运行。采集是否成功需通过已授权的概览或 `status` 查看。

## 共享设置

各端使用同一份来源、参与统计的账号、额度上限、倍率和采集规则。外观、额度视角和本机同步频率留在设备上。连接服务器时，修改这些共享设置仅影响 QuotaPace。应用不会编辑上游账号，也不会把 Magpie 登录资料发给其他设备。

默认只读。仅在共享 Token 由可信管理者持有时，才在 `quotapace.service` 的 `[Service]` 段加入 `Environment=QUOTAPACE_MANAGE=1`。重启服务后，用同一地址和 Token 新建的连接会获得 `manage` 权限。原来的连接和邀请保留原权限。断开再连接即可申请新权限。移除变量并重启会立即关闭管理接口。需要永久撤销已发权限时请撤销对应连接或轮换 Token。

- 内置来源使用服务器本机的 Magpie。可以暂停、改名或选择供应商。其他来源使用可通过公网 IPv4 访问的 HTTPS 网关，填写根地址、可选转发前缀、网关密钥和供应商。检测读取一次额度卡列表，不保存草稿。新增、停用或移除一个来源不改变其他来源的设置。Gemini CLI 单独开关。
- 网关密钥仅写入服务器用户的 `settings.json`，文件权限为 `0600`，路径与匿名快照同目录。客户端只收到 `hasKey`。同地址留空保留原值，变更地址需重新填写或明确清除。此文件含机密，禁止公开、提交或打入客户端包。
- 上限和倍率按账号与额度窗口分别调整。保存后立即应用于下次读取。恢复默认值会移除该账号的自定义规则。采集时间按分钟设置。远端网关按设定间隔读取缓存，主动刷新过期账号仅适用于本机直连 Magpie。
- 原生端用 `GET /v1/settings`，浏览器用 `GET /web/settings`。向同一路径提交 JSON 时带上当前 `revision` 和 `action`，浏览器还须带 `deviceId`。`source` 和 `test` 带 `source` 对象，`remove` 和 `resetAccount` 带 `id`，`account` 带 `account`，`refresh` 带 `refresh`。仅这两个设置接口可提交最多 8192 字节。保存成功返回完整的脱敏配置。收到 `409` 时重新加载，`422` 表示来源检测失败。

## 采集与规则

- 每分钟检查一次到期任务。默认每 10 分钟读取 Magpie 已有缓存，每 30 分钟运行一次 `agy usage --json`。概览和明细请求读取快照。`quotapace collect --force` 立即检查全部来源。它不会重置余额或使用重置卡。
- 上游登录失效、超时或不支持的报告会保留最近一次成功值，按来源延迟重试。`observedAt` 是最早实测时间，`checkedAt` 是服务检查时间。`generatedAt` 为本次概览计算时间。显示重置预测时假定期间没有新增消耗。过了重置点尚无新读数时标记估算。
- 权限记录和匿名读数默认位于 `~/.local/state/quotapace/`。可选规则位于 `~/.config/quotapace/rules.json`。只允许部署用户读写，禁止放入版本库。上限和启用状态通过本机 Magpie 读取。自定义套餐配置由部署者单独核实，`agy` 报告不能确认套餐。配置 `refreshStale` 为 `true` 才会对超过设定时长（默认 30 分钟）或没有读数的 Magpie 卡发起主动额度刷新，每次先处理最旧的读数，同时最多刷新两个账号。90 秒后停止派发新请求，未轮到的账号留给下一轮。

下面是虚构的可选规则示例。具体倍率要按照账号核实。`accounts` 中的键来自本机私有快照里的 `id`，与客户端旧版账号标识可能不同。

```json
{
  "refreshStale": false,
  "gemini": {"plan":"pro", "caps":{"5h":100,"7d":100}},
  "accounts": {}
}
```

## HTTP 接口

`POST /v1/pair` 接收 JSON 字符串字段 `token` 和可选的 `device` 标签，返回 `serviceId`、`deviceId`、`token` 和 `scopes`。响应中的 `token` 为独立的设备凭据，后续请求用它做 HTTP Bearer 认证。`401` 表示需重新连接，`403` 表示当前设备没有此项权限。连接成功后，服务器只持久保存设备令牌的摘要。

`GET /v1/summary` 返回按 Claude、Codex、Gemini 排序的 `pools`。各比例用 0 至 100 的数值表示，配速用百分点，未知值为 `null`。时间用 UTC ISO 8601。`GET /v1/pools/{id}` 返回账号额度窗口与可选钱包信息。`GET /v1/forecast` 按时间返回未来七天的重置。`GET /v1/mac` 提供兼容 Mac 客户端的 Swift Codable 格式，此接口时间按 2001 年起的秒数表示。

## 可选的网页入口

按 [Web 部署说明](../Web/README.md) 在同一 HTTPS 域名提供静态文件和浏览器接口。浏览器发出请求时需要 `X-QuotaPace: web`，写请求还需同源 `Origin`。`POST /web/pair` 接受 `token` 和可选的 `device`，只通过安全的 HttpOnly Cookie 保留浏览器凭据。`GET /web/data` 从同一份快照返回范围内的概览、预测和明细。`POST /web/logout` 接受当前 `deviceId`，撤销此浏览器授权。旧客户端仍可在这两个登录接口提交 `code` 和 `device`。

## 停用

先从反向代理移除本站点，再执行 `systemctl --user disable --now quotapace-collect.timer quotapace.service`。已启动的一次性采集任务可用 `systemctl --user stop quotapace-collect.service` 停止。保留私有状态与配置后可以恢复原来的设备连接。
