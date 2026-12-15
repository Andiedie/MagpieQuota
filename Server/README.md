# QuotaPace Server

QuotaPace 在运行 Magpie 的 Linux 主机上收集订阅用量，供已配对的设备查看。服务只监听 `127.0.0.1:3436`。运行管理命令需要使用部署服务的同一 Linux 用户。

## 运行前

- Python 3.9 或更高版本、systemd 用户服务、可用的 `~/.local/bin/magpie`。使用已有 Magpie 的本机额度卡接口。要确保用户退出 SSH 后服务继续运行，需要主机支持该用户的常驻服务。
- 如果使用 Gemini，请先安装官方 `~/.local/bin/agy`，本人在服务器终端登录 Google 订阅。Linux 后台与首次登录必须使用同一存储方式。示例用户服务采用官方 CLI 的文件存储选项，适用于没有图形密钥环的专用主机。请限制用户目录权限。已有其他登录方式时先核对，不要复制浏览器或令牌文件。
- 启动前运行 `python3 -m unittest -v`。测试使用临时目录和虚构数据。`sh install.sh` 安装个人服务，创建只读接口与采集定时器。在同一目录明确执行 `sh install.sh --update` 可更新已有部署。更新会重启 QuotaPace，保留账号与配对状态。

## 用法

```sh
~/.local/bin/quotapace status
~/.local/bin/quotapace invite --scope detail
~/.local/bin/quotapace devices
```

在 HTTPS 反向代理中将本服务独立域名的 `/v1/pair`、`/v1/summary`、`/v1/pools/claude`、`/v1/pools/codex`、`/v1/pools/gemini`、`/v1/forecast`、`/v1/mac`、`/healthz` 转发给回环端口。禁止缓存、禁止记录请求头或配对请求体，外部不得直接访问内部端口。公开的 `/healthz` 只确认 HTTP 服务在运行。采集是否成功需通过已授权的概览或 `status` 查看。

邀请有效期 10 分钟，每份只能兑换一次。`summary` 仅开放概览与预测，`detail` 另含匿名账号明细和 Mac 快照，`wallet` 额外允许查看积分与重置卡。每台设备单独生成邀请。在应用里输入服务的 HTTPS 根地址和邀请。设备被移除时，用 `~/.local/bin/quotapace revoke DEVICE_ID` 撤销。设备编号来自 `devices`。已离线的设备可能暂时保留旧快照。

## 采集与规则

- 每分钟检查一次到期任务。每 10 分钟读取 Magpie 已有缓存，每 30 分钟运行一次 `agy usage --json`。客户端请求只读快照。`quotapace collect --force` 立即检查全部来源。它不会重置余额或使用重置卡。
- 上游登录失效、超时或不支持的报告会保留最近一次成功值，按来源延迟重试。`observedAt` 是最早实测时间，`checkedAt` 是服务检查时间。`generatedAt` 为本次概览计算时间。显示重置预测时假定期间没有新增消耗。过了重置点尚无新读数时标记估算。
- 权限记录和匿名读数默认位于 `~/.local/state/quotapace/`。可选规则位于 `~/.config/quotapace/rules.json`。只允许部署用户读写，禁止放入版本库。上限和启用状态通过本机 Magpie 读取。自定义套餐配置由部署者单独核实，`agy` 报告不能确认套餐。配置 `refreshStale` 为 `true` 才会对超过 30 分钟或没有读数的 Magpie 卡发起主动额度刷新，每次先处理最旧的读数，同时最多刷新两个账号。90 秒后停止派发新请求，未轮到的账号留给下一轮。

下面是虚构的可选规则示例。具体倍率要按照账号核实。`accounts` 中的键来自本机私有快照里的 `id`，与客户端旧版账号标识可能不同。

```json
{
  "refreshStale": false,
  "gemini": {"plan":"pro", "caps":{"5h":100,"7d":100}},
  "accounts": {}
}
```

## HTTP 接口

`POST /v1/pair` 接收 JSON 字符串字段 `code` 和 `device`，返回 `serviceId`、`deviceId`、`token` 和 `scopes`。之后用 HTTP Bearer 认证。`401` 表示需重新配对，`403` 表示当前设备没有此项权限。配对成功后，服务器只持久保存设备令牌的摘要。

`GET /v1/summary` 返回按 Claude、Codex、Gemini 排序的 `pools`。各比例用 0 至 100 的数值表示，配速用百分点，未知值为 `null`。时间用 UTC ISO 8601。`GET /v1/pools/{id}` 返回账号额度窗口与可选钱包信息。`GET /v1/forecast` 按时间返回未来七天的重置。`GET /v1/mac` 提供兼容 Mac 客户端的 Swift Codable 格式，此接口时间按 2001 年起的秒数表示。

## 可选的网页入口

按 [Web 部署说明](../Web/README.md) 在同一 HTTPS 域名提供静态文件和三个浏览器接口。浏览器发出请求时需要 `X-QuotaPace: web`，写请求还需同源 `Origin`。`POST /web/pair` 接受 `code` 和 `device`，只通过安全的 HttpOnly Cookie 保留浏览器凭据。`GET /web/data` 从同一份快照返回范围内的概览、预测和明细。`POST /web/logout` 接受当前 `deviceId`，撤销此浏览器授权。原生客户端仍按原来的 `/v1` 协议连接。

## 停用

先从反向代理移除本站点，再执行 `systemctl --user disable --now quotapace-collect.timer quotapace.service`。已启动的一次性采集任务可用 `systemctl --user stop quotapace-collect.service` 停止。保留私有状态与配置后可以恢复原来的设备配对。
