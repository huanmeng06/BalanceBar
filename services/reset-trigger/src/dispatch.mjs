export const DISPATCH_URL =
  "https://api.github.com/repos/huanmeng06/BalanceBar/actions/workflows/reset-service.yml/dispatches";
const TIMEOUT_MS = 30_000;

/**
 * Starts the reset service workflow on main. Throws on any failure so that
 * Cloudflare records the cron invocation as failed; the next cron tries again.
 * Error messages are fixed codes: runtime errors and response bodies are never
 * included, because a rejected header value can contain the token itself.
 */
export async function dispatchResetService(env, { timeoutMs = TIMEOUT_MS } = {}) {
  const token = env?.GITHUB_DISPATCH_TOKEN;
  if (typeof token !== "string" || token.trim() === "") {
    throw new Error("github_dispatch_token_missing");
  }

  let response;
  try {
    response = await fetch(DISPATCH_URL, {
      method: "POST",
      headers: {
        Accept: "application/vnd.github+json",
        Authorization: `Bearer ${token.trim()}`,
        "Content-Type": "application/json",
        "User-Agent": "BalanceBar-Reset-Trigger/1",
        "X-GitHub-Api-Version": "2026-03-10",
      },
      body: JSON.stringify({ ref: "main" }),
      redirect: "manual", // never forward the token to another address
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (error) {
    throw new Error(error?.name === "TimeoutError" ? "github_dispatch_timeout" : "github_dispatch_request_failed");
  }

  // The body is not needed; releasing it must not change the outcome.
  await response.body?.cancel().catch(() => {});
  // 200 with run details since API version 2026-03-10, 204 before it.
  if (!response.ok) {
    throw new Error(`github_dispatch_http_${response.status}`);
  }
  console.log(`github_dispatch_accepted status=${response.status}`);
}
