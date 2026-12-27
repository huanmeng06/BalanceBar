import { dispatchResetService } from "./dispatch.mjs";

// Only `scheduled`: without a `fetch` handler no HTTP request can trigger the workflow.
export default {
  async scheduled(_controller, env) {
    await dispatchResetService(env);
  },
};
