// Haltewekker relay: /ns/vehicles, where every train is now (NS Virtual Train API; all of them: the apps never send where
// you are). Takes no parameters; NS's answer is passed on as it is, and the apps read it defensively.
// (power wave P4, DECISIONS D8, ios-net-L12) A good answer carries an ETag (a hash of its text); an ask that sends it back
// in If-None-Match gets 304 Not Modified with no body when NS's answer is still the same, so it costs a few bytes.

/** The ETag of an answer: the first 16 bytes of its SHA-256, in hex, quoted (a strong ETag). */
export async function etagOf(text) {
  const d = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
  let h = "";
  for (let i = 0; i < 16; i++) h += d[i].toString(16).padStart(2, "0");
  return '"' + h + '"';
}

/** If-None-Match (a list, "*", weak or strong) names this ETag. */
export function matches(ifNoneMatch, etag) {
  if (!ifNoneMatch || !etag) return false;
  const bare = (t) => t.trim().replace(/^W\//, "");
  return ifNoneMatch.split(",").some((t) => t.trim() === "*" || bare(t) === bare(etag));
}

/** The route. `fetchImpl` for the test. */
export async function nsVehicles(request, url, env, cors, fetchImpl = fetch) {
  if ([...url.searchParams.keys()].length > 0) return new Response("Bad request", { status: 400, headers: cors });
  const NS_KEY = env.NS_KEY || env["NS-KEY"];
  if (!NS_KEY) return new Response("No NS key set", { status: 501, headers: cors });
  let r, text;
  try {
    const headers = { "Ocp-Apim-Subscription-Key": NS_KEY };
    r = await fetchImpl("https://gateway.apiportal.ns.nl/virtual-train-api/api/vehicle", { headers });
    if (r.status === 404) r = await fetchImpl("https://gateway.apiportal.ns.nl/virtual-train-api/vehicle", { headers });
    text = await r.text();
  } catch (e) {
    return new Response("NS didn't answer", { status: 502, headers: cors });
  }
  const headers = { ...cors, "Content-Type": "application/json", "Cache-Control": "max-age=20" };
  if (r.status !== 200) return new Response(text, { status: r.status, headers });
  headers.ETag = await etagOf(text);
  if (matches(request.headers.get("If-None-Match"), headers.ETag)) return new Response(null, { status: 304, headers });
  return new Response(text, { status: 200, headers });
}
