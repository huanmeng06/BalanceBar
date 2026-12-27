import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { afterEach, beforeEach, mock, test } from "node:test";
import { inspect } from "node:util";

import { dispatchResetService } from "../src/dispatch.mjs";
import worker, * as entry from "../src/index.mjs";

const TOKEN = "secret-sentinel";
const env = { GITHUB_DISPATCH_TOKEN: TOKEN };
let logs;

// Every test replaces fetch, so nothing here can reach GitHub.
beforeEach(() => {
  logs = [];
  mock.method(globalThis, "fetch", async () => {
    throw new Error("unexpected network call");
  });
  for (const level of ["log", "info", "warn", "error", "debug"]) {
    mock.method(console, level, (...args) => logs.push(args));
  }
});
afterEach(() => mock.restoreAll());

const respond = (make) => globalThis.fetch.mock.mockImplementation(make);
const run = () => worker.scheduled({ cron: "*/15 * * * *" }, env, {});

async function failure(promise) {
  const error = await promise.then(() => assert.fail("expected a failure"), (reason) => reason);
  assert.ok(!inspect(error, { depth: null, showHidden: true }).includes(TOKEN), "error exposes the token");
  assert.ok(!inspect(logs, { depth: null }).includes(TOKEN), "log exposes the token");
  return error.message;
}

test("sends exactly one dispatch for main without inputs", async () => {
  respond(async () => new Response('{"workflow_run_id":1}', { status: 200 }));
  await run();
  assert.equal(fetch.mock.callCount(), 1);
  const [url, options] = fetch.mock.calls[0].arguments;
  assert.equal(
    url,
    "https://api.github.com/repos/huanmeng06/BalanceBar/actions/workflows/reset-service.yml/dispatches",
  );
  assert.equal(options.method, "POST");
  assert.deepEqual(JSON.parse(options.body), { ref: "main" });
  assert.equal(options.redirect, "manual");
  const headers = new Headers(options.headers);
  assert.equal(headers.get("authorization"), `Bearer ${TOKEN}`);
  assert.equal(headers.get("accept"), "application/vnd.github+json");
  assert.equal(headers.get("x-github-api-version"), "2026-03-10");
  assert.ok(headers.get("user-agent"));
  assert.ok(!inspect(logs).includes(TOKEN));
});

test("accepts every 2xx status", async () => {
  for (const status of [200, 201, 202, 204]) {
    respond(async () => new Response(status === 204 ? null : "{}", { status }));
    await run();
  }
});

test("fails on every other status without exposing the response or token", async () => {
  for (const status of [302, 401, 403, 404, 422, 429, 500, 503]) {
    respond(async () => new Response(`body ${TOKEN}`, { status }));
    assert.equal(await failure(run()), `github_dispatch_http_${status}`);
  }
  assert.deepEqual(logs, []);
});

test("fails when GitHub does not answer in time", async () => {
  respond((_url, { signal }) => new Promise((_resolve, reject) => {
    // AbortSignal.timeout does not keep Node alive by itself.
    const keepAlive = setTimeout(() => reject(new Error("signal never fired")), 5_000);
    signal.addEventListener("abort", () => {
      clearTimeout(keepAlive);
      reject(signal.reason);
    });
  }));
  assert.equal(await failure(dispatchResetService(env, { timeoutMs: 5 })), "github_dispatch_timeout");
});

test("hides the details of network and header errors", async () => {
  respond(async () => {
    throw new TypeError(`connection lost ${TOKEN}`);
  });
  assert.equal(await failure(run()), "github_dispatch_request_failed");
  // The real runtime error for a malformed token quotes the header value.
  respond(async (url, options) => new Request(url, options));
  const malformed = { GITHUB_DISPATCH_TOKEN: `${TOKEN}\n${TOKEN}` };
  assert.equal(await failure(worker.scheduled({}, malformed, {})), "github_dispatch_request_failed");
});

test("fails before any request when the token is missing", async () => {
  for (const missing of [undefined, {}, { GITHUB_DISPATCH_TOKEN: "" }, { GITHUB_DISPATCH_TOKEN: " \n" }]) {
    assert.equal(await failure(worker.scheduled({}, missing, {})), "github_dispatch_token_missing");
  }
  assert.equal(fetch.mock.callCount(), 0);
});

test("exposes no HTTP entry point", () => {
  assert.deepEqual(Object.keys(entry), ["default"]);
  assert.deepEqual(Object.keys(worker), ["scheduled"]);
});

test("configuration runs every 15 minutes, has no public URL and requires the secret", () => {
  const config = JSON.parse(readFileSync(new URL("../wrangler.jsonc", import.meta.url), "utf8"));
  assert.deepEqual(config.triggers.crons, ["*/15 * * * *"]);
  assert.equal(config.workers_dev, false);
  assert.equal(config.preview_urls, false);
  assert.equal(config.routes ?? config.route, undefined);
  assert.deepEqual(config.secrets.required, ["GITHUB_DISPATCH_TOKEN"]);
  assert.equal(config.vars, undefined);
});
