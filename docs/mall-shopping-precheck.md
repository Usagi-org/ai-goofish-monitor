# 商城货源预检接口

`POST /api/internal/v1/mall/shopping/precheck` 供商城创建代淘前读取最新样本。请求使用
`MALL_SHOPPING_PRECHECK_SECRET`，签名算法为 `HMAC-SHA256(timestamp + "." + raw_body)`，放在
`X-Mall-Timestamp` 和 `X-Mall-Signature` 请求头中。

接口优先使用现有登录态执行一次轻量 `tbsearch`，按原始发布时间读取最多 20 件，不进入商品详情和 AI 分析。登录态不可用或实时搜索失败时，从当前结果索引按原始发布时间倒序读取最多 20 件，再在样本内应用预算和地区条件。返回的
`previews` 只包含标题打码、价格、地区、发布时间、闲鱼 CDN 图片和匿名 `item_key`。商品链接、卖家
标识、监控任务编号及内部采购凭据不会返回。

`item_key` 为商品 ID 的 SHA-256。商品没有 ID 时使用商品链接，仍没有时使用标题、发布时间和标价
组合计算。商城把该键保存到首批预检卡片，后续 `listing` 或 `recommend` 必须复用同一键，才能在商城
原卡片上补齐实时资料，避免重复商品。

预检只读当前索引，不改变正式监控游标、名额、AI 精选计数和通知状态。商城侧仍负责 30 分钟内最多
两次预检的账号频控。
