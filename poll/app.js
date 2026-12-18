// Magazine vote: the Worker router. Three pages, a QR code, and /api/* forwarded to the contest object.
import { qrSvg } from "./qr.js";
import { VOTE_PAGE } from "./pages/vote.js";
import { SCREEN_PAGE } from "./pages/screen.js";
import { HOST_PAGE } from "./pages/host.js";

const PAGES = { "/": VOTE_PAGE, "/screen": SCREEN_PAGE, "/host": HOST_PAGE };
const CSP = "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data:; " +
  "connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'";

function withHeaders(response, extra = {}) {
  const r = new Response(response.body, response);
  r.headers.set("X-Content-Type-Options", "nosniff");
  r.headers.set("Referrer-Policy", "no-referrer");
  for (const [k, v] of Object.entries(extra)) r.headers.set(k, v);
  return r;
}

export async function handle(request, env) {
  const url = new URL(request.url);
  const path = url.pathname;
  if (path.startsWith("/api/")) {
    const stub = env.CONTEST.get(env.CONTEST.idFromName("contest"));
    const res = await stub.fetch(request);
    return res.status === 101 ? res : withHeaders(res);
  }
  if (request.method === "GET" || request.method === "HEAD") {
    if (Object.hasOwn(PAGES, path)) {
      return withHeaders(new Response(PAGES[path], {
        headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-cache" },
      }), { "Content-Security-Policy": CSP });
    }
    if (path === "/qr.svg") {
      return withHeaders(new Response(qrSvg(url.origin + "/"), {
        headers: { "Content-Type": "image/svg+xml", "Cache-Control": "no-cache" },
      }));
    }
  }
  return withHeaders(new Response("Not found", { status: 404, headers: { "Content-Type": "text/plain; charset=utf-8" } }));
}
