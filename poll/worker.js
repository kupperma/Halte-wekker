// Magazine vote: Cloudflare entry. One Durable Object holds the contest; the Worker serves the pages.
import { DurableObject } from "cloudflare:workers";
import { ContestCore } from "./contest.js";
import { handle } from "./app.js";

export class Contest extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.core = new ContestCore(ctx, env);
  }
  fetch(request) { return this.core.fetch(request); }
  alarm() { return this.core.alarm(); }
  webSocketMessage(ws, message) { return this.core.webSocketMessage(ws, message); }
  webSocketClose(ws) { return this.core.webSocketClose(ws); }
}

export default { fetch: (request, env) => handle(request, env) };
