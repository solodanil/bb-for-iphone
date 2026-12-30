// Карточки в обычном браузере, без приложения: node preview.mjs, потом
// http://localhost:4180/?thread=thr_…&ui=<id>  или  ?gallery=Chart.ui  или  ?code=<текст карточки>  или  ?thread=…&page=<файл в хранилище треда>
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";

const bb = process.env.BB_SERVER_URL ?? "http://127.0.0.1:38886";
const cards = new URL("../BBApp/Resources/Cards/", import.meta.url);
const types = { html: "text/html", js: "text/javascript", css: "text/css" };

const harness = `<script type="module">
const query = new URLSearchParams(location.search), log = (window.bbLog = []);
const thread = query.get("thread") ?? "", text = async (path) => (await fetch("/api/v1/" + path)).text(), get = async (path) => JSON.parse(await text(path));
const rpc = async (plugin, method, input) => (await fetch("/api/v1/plugins/" + plugin + "/rpc/" + method, { method: "POST", headers: { "Content-Type": "application/json" }, body: input })).text();
let begin; const ready = new Promise((resolve) => (begin = resolve));
window.bbTestBridge = { async postMessage(message) {
  switch (message.type) {
    case "ready": return begin();
    case "rpc": return rpc(message.plugin, message.method, message.input);
    case "thread": return text("threads/" + message.threadId + "?include=environment");
    case "storage": return text("threads/" + message.threadId + "/thread-storage/location");
    case "outline": return query.has("open") ? '{"items":[]}' : text("threads/" + message.threadId + "/conversation-outline");
    default: log.push(message);
  }
} };
await import("/card.js"); await ready;
const { bundle } = (await get("plugins")).plugins.find((item) => item.id === "genui").app;
const plugin = { id: "genui", js: bundle.jsUrl, css: bundle.cssUrl };
const gallery = query.get("gallery"), page = query.get("page");
const code = query.get("code") ?? (gallery && JSON.parse(await rpc("genui", "gallery_get", JSON.stringify({ name: gallery }))).result.source);
bbCard.look({ dark: query.has("dark"), scale: 1 });
if (query.has("dark")) document.documentElement.style.background = "#1c1c1e";
document.body.style.padding = "20px";
bbCard.show({ key: "preview", threadId: thread, messageId: query.get("message") ?? "", draft: "", height: Number(query.get("height")) || null, plugin: page ? null : plugin, block: code
  ? { kind: "fence", language: query.get("language") ?? "ui", code, index: 0, status: "closed" }
  : page ? { kind: "directive", name: "inline-vis", attributes: { file: page, source: "thread-storage" }, source: "" }
  : { kind: "directive", name: "ui", attributes: { id: query.get("ui") }, source: "" } });
</script>`;

createServer(async (request, response) => {
  const path = new URL(request.url, "http://localhost").pathname;
  try {
    if (path.startsWith("/api/")) {
      const chunks = [];
      for await (const chunk of request) chunks.push(chunk);
      const reply = await fetch(bb + request.url, { method: request.method, headers: { "Content-Type": "application/json" }, body: chunks.length ? Buffer.concat(chunks) : undefined });
      response.writeHead(reply.status, { "Content-Type": reply.headers.get("content-type") ?? "" });
      return response.end(Buffer.from(await reply.arrayBuffer()));
    }
    const name = path === "/" ? "card.html" : path.slice(1);
    let body = await readFile(new URL(name, cards), "utf8");
    if (name === "card.html") body = body.replace(/<script type="module" src="card.js"><\/script>/, harness);
    response.writeHead(200, { "Content-Type": types[name.split(".").pop()] + "; charset=utf-8" });
    response.end(body);
  } catch {
    response.writeHead(404).end();
  }
}).listen(4180, "127.0.0.1");
