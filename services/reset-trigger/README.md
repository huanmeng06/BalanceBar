# 重置时间服务的定时触发器

GitHub 的定时任务经常延迟几小时。这个 Cloudflare Worker 每 15 分钟调用一次 GitHub 接口，在 `main` 上启动 [`reset-service.yml`](../../.github/workflows/reset-service.yml)。

- 只负责触发：不读推文，不调用 AI，也不传 `initialize_state`。
- 没有公开网址，也没有 HTTP 入口，外部请求无法触发任务。
- 触发失败时（非 2xx、30 秒超时、网络错误、缺少密钥）会抛出错误，Cloudflare 把这次运行记为失败，15 分钟后的下一次照常执行。
- 日志和错误里只有固定代码和 HTTP 状态码，不含密钥和 GitHub 的响应内容。
- GitHub 自带的 cron 仍保留作备用。两边同时触发也不会重复付费：工作流串行运行，同一条推文的分析结果会复用。

免费版每次运行限 10 ms CPU 时间（等待网络不计入）、每个账号最多 5 个 Cron Trigger。这里每次只发一个请求，占用 1 个 Cron Trigger。

## 离线测试

需要 Node 22 或更高版本，没有其他依赖。测试不会访问 GitHub。在仓库根目录运行：

```sh
node --test services/reset-trigger/tests/*.test.mjs
```

## 部署

以下步骤由仓库所有者在合并后完成。先确认 [reset-service](../reset-service/README.md) 已启用（`RESET_SERVICE_ENABLED=true`），否则触发后只会跑测试，不会发布结果。

1. **注册 Cloudflare**：在 <https://dash.cloudflare.com/sign-up> 注册，选免费版即可。
2. **创建 GitHub 密钥**：GitHub → Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token。
   - Expiration：选一个到期日，并在日历里设提醒。
   - Repository access：Only select repositories，只选 `huanmeng06/BalanceBar`。
   - Permissions：Repository permissions 里把 **Actions** 设为 **Read and write**，其他都不加（Metadata 只读会自动带上）。
   - 生成后只显示一次，不要写进仓库、Issue 或聊天。
3. **登录 Cloudflare**（需要 Node 22.19 或更高版本，会打开浏览器）：

   ```sh
   cd services/reset-trigger
   npx wrangler@4 login
   ```

4. **检查配置**，这一步不会上线：

   ```sh
   npx wrangler@4 deploy --dry-run
   ```

5. **保存密钥**。粘贴第 2 步的密钥；提示 Worker 不存在、是否新建时选是：

   ```sh
   npx wrangler@4 secret put GITHUB_DISPATCH_TOKEN
   ```

6. **部署**。没有保存密钥时，这一步会直接报错：

   ```sh
   npx wrangler@4 deploy
   ```

7. **确认生效**：定时设置最多要 15 分钟才会生效。
   - Cloudflare：Workers & Pages → `balancebar-reset-trigger` → Settings → Trigger Events → View events，状态应为成功。新建的 Worker 最多 30 分钟后才显示记录。
   - GitHub：Actions → Reset service，应出现由 `workflow_dispatch` 触发的运行。

### 上线后观察

至少观察 3 天。下面的命令列出最近的触发时间和结果：

```sh
gh run list -R huanmeng06/BalanceBar --workflow reset-service.yml --event workflow_dispatch \
  --limit 300 --json createdAt,conclusion --jq '.[] | [.createdAt, .conclusion] | @tsv'
```

记录触发间隔的中位数和最大值，以及有没有失败，写到 Issue #774。

## 密钥的权限范围

GitHub 不能把密钥限制到单个工作流。这个密钥能启动仓库里**所有**可手动运行的工作流，也能取消、重跑或停用工作流。它不能直接改代码或读取仓库的 Secrets，但被启动的工作流会使用各自的权限和 Secrets，其中包括发布用的 `release.yml`。怀疑泄露时，立即在 GitHub 的 Fine-grained tokens 页面删除它。

### 更换密钥

到期后 GitHub 会拒绝请求，Cloudflare 记录里出现 `github_dispatch_http_401`。

1. 按部署第 2 步创建新密钥。
2. 再次运行 `npx wrangler@4 secret put GITHUB_DISPATCH_TOKEN`，粘贴新密钥，立即生效。
3. 确认下一次触发成功后，在 GitHub 删除旧密钥。

## 暂停和恢复

- **只暂停这个触发器**：把 `wrangler.jsonc` 里的 `crons` 改成 `[]`，再运行 `npx wrangler@4 deploy`。只删掉或注释掉这一项不会停用。改回 `["*/15 * * * *"]` 并部署即可恢复。最多 15 分钟生效。
- **彻底移除**：运行 `npx wrangler@4 delete`，再删除 GitHub 密钥。
- **暂停整个服务**：把仓库的 Actions 变量 `RESET_SERVICE_ENABLED` 改成 `false`。触发器仍会启动工作流，但只跑测试，不读推文，也不调用 AI。

## 排查

| 错误代码 | 含义和处理 |
| --- | --- |
| `github_dispatch_token_missing` | 没有保存密钥，执行部署第 5 步 |
| `github_dispatch_http_401` | 密钥无效或已到期，更换密钥 |
| `github_dispatch_http_403` / `404` | 密钥权限或所选仓库不对；也检查工作流是否被停用 |
| `github_dispatch_http_422` | GitHub 不接受请求内容，检查工作流是否仍支持手动运行 |
| `github_dispatch_http_429` / `5xx` | GitHub 限流或故障，等下一次触发 |
| `github_dispatch_timeout` / `github_dispatch_request_failed` | 网络问题；如果一直出现，重新保存密钥，避免中间混入换行 |

公开仓库 60 天没有活动时，GitHub 会停用带定时任务的工作流，这时需要在 Actions 页面重新启用。

## 参考文档

- [GitHub：Create a workflow dispatch event](https://docs.github.com/en/rest/actions/workflows#create-a-workflow-dispatch-event)
- [Cloudflare：Cron Triggers](https://developers.cloudflare.com/workers/configuration/cron-triggers/)
- [Cloudflare：Wrangler configuration](https://developers.cloudflare.com/workers/wrangler/configuration/)
- [Cloudflare：Limits](https://developers.cloudflare.com/workers/platform/limits/)
