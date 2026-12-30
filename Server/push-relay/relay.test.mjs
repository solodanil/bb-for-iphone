import assert from "node:assert/strict";
import { generateKeyPairSync, verify } from "node:crypto";
import { once } from "node:events";
import { createServer as createHTTP2 } from "node:http2";
import { test } from "node:test";
import { apnsRequest, createReadLog, createRelay, createSigner, parseToken, postHTTP2, russian } from "./relay.mjs";

const app = "SoloSystems.BBApp";
const hex = "ab".repeat(32);
const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
const signer = createSigner({ keyId: "KEY", teamId: "TEAM", key: privateKey });
const alert = (to) => ({ to, title: "Тред", body: "Finished and waiting for you", sound: "default", data: { kind: "turn-finished", threadId: "thr_1", serverUrl: "https://x" } });

async function relay(t, options) {
  const server = createRelay({ bundleIds: [app], signer, log() {}, ...options }).listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => server.close());
  return async (path, body) => (await fetch(`http://127.0.0.1:${server.address().port}${path}`, { method: "POST", body: JSON.stringify(body) })).json();
}

test("токен: свой, чужой и испорченный", () => {
  assert.deepEqual(parseToken(`apns:${app}:${hex}`, [app]), { bundleId: app, token: hex });
  assert.equal(parseToken("ExponentPushToken[abc]", [app]), null);
  assert.ok(parseToken(`apns:other.app:${hex}`, [app]).invalid);
  assert.ok(parseToken(`apns:${app}:../../x`, [app]).invalid);
});

test("обычный и тихий пуш", () => {
  const shown = apnsRequest(alert("x"), app, 0);
  assert.deepEqual(shown.payload, { kind: "turn-finished", threadId: "thr_1", serverUrl: "https://x", at: 0,
    aps: { alert: { title: "Тред", body: "Агент закончил" }, sound: "default", "thread-id": "thr_1", "mutable-content": 1 } });
  assert.equal(shown.headers["apns-push-type"], "alert");
  const silent = apnsRequest({ data: { kind: "dismiss", threadId: "thr_1" }, _contentAvailable: true }, app, 0);
  assert.deepEqual(silent.payload, { kind: "dismiss", threadId: "thr_1", at: 0, aps: { "content-available": 1 } });
  assert.equal(silent.headers["apns-priority"], "5");
  assert.equal(silent.headers["apns-push-type"], "background");
});

test("список прочитанного: свой у каждого телефона, сутки и не длиннее предела", () => {
  const log = createReadLog();
  const dismiss = (threadId) => ({ _contentAvailable: true, data: { kind: "dismiss", threadId } });
  assert.deepEqual(log(alert("x"), "a", 1), {});
  assert.deepEqual(log(dismiss("thr_1"), "a", 2), { thr_1: 2 });
  assert.deepEqual(log(dismiss("thr_2"), "a", 3), { thr_1: 2, thr_2: 3 });
  assert.deepEqual(log(alert("x"), "a", 4), { thr_1: 2, thr_2: 3 }, "обычный пуш тоже везёт список");
  assert.deepEqual(log(alert("x"), "b", 4), {});
  assert.deepEqual(log(dismiss("thr_1"), "a", 5), { thr_2: 3, thr_1: 5 });
  assert.deepEqual(log(alert("x"), "a", 24 * 3600_000 + 4), { thr_1: 5 });
  for (let i = 0; i < 60; i++) log(dismiss(`thr_0123456789_${i}`), "a", 1.8e12 + i);
  const read = log(alert("x"), "a", 1.8e12 + 60);
  assert.equal(Object.keys(read).length, 40);
  assert.ok(read.thr_0123456789_59 && !read.thr_0123456789_19, "остаются последние");
  const longest = { ...alert("x"), title: "Ж".repeat(80), body: "Ж".repeat(180) };
  assert.ok(Buffer.byteLength(JSON.stringify(apnsRequest(longest, app, 1.8e12, read).payload)) < 4096);
});

test("длинное уведомление укладывается в 4 КБ", () => {
  const size = ({ payload }) => Buffer.byteLength(JSON.stringify(payload));
  const read = Object.fromEntries(Array.from({ length: 40 }, (_, i) => [`thr_0123456789_${i}`, 1.8e12 + i]));
  const long = apnsRequest({ ...alert("x"), body: "Ж".repeat(5000) }, app, 1.8e12, read);
  assert.ok(size(long) <= 4096 && size(long) > 4090, "режется ровно столько, сколько нужно");
  assert.match(long.payload.aps.alert.body, /^Ж{200,}…$/u);
  assert.equal(long.payload.aps.alert.title, "Тред");
  assert.equal(Object.keys(long.payload.read).length, 40);

  const family = "👨‍👩‍👧";
  const emoji = apnsRequest({ ...alert("x"), body: family.repeat(1000) }, app, 0).payload.aps.alert.body;
  assert.equal(emoji.slice(0, -1).replaceAll(family, ""), "", "эмодзи не рвётся пополам");

  const url = `https://x/${"a".repeat(2200)}`;
  const crowded = apnsRequest({ ...alert("x"), body: "Ж".repeat(5000), data: { threadId: "thr_1", url } }, app, 0, read);
  assert.ok(size(crowded) <= 4096);
  assert.ok(crowded.payload.aps.alert.body.length >= 200, "первые слова важнее старых отметок");
  assert.ok(crowded.payload.read.thr_0123456789_39 && !crowded.payload.read.thr_0123456789_0, "уходят самые старые");
  assert.equal(Object.keys(read).length, 40, "сам список не портится");

  const title = apnsRequest({ ...alert("x"), title: "Ж".repeat(5000) }, app, 0);
  assert.ok(size(title) <= 4096 && title.payload.aps.alert.body === "Агент закончил");
});

test("потерянный тихий пуш догоняет следующий обычный", async (t) => {
  const sent = [];
  const send = await relay(t, { post: async (_, __, body) => { sent.push(JSON.parse(body)); return { status: 200, text: "" }; } });
  const to = `apns:${app}:${hex}`;
  await send("/send", [{ to, _contentAvailable: true, data: { kind: "dismiss", threadId: "thr_1" } }]);
  await send("/send", [{ ...alert(to), data: { kind: "turn-finished", threadId: "thr_2" } }]);
  assert.deepEqual(Object.keys(sent[1].read), ["thr_1"]);
  assert.ok(sent[1].at >= sent[1].read.thr_1);
});

test("подписи по-русски, слова агента не меняются", () => {
  assert.equal(russian("Approve command: ls"), "Разрешить команду: ls");
  assert.equal(russian("Done, tests pass"), "Done, tests pass");
});

test("подпись верная и не выпускается заново каждый раз", () => {
  let now = 1e12;
  const own = createSigner({ keyId: "KEY", teamId: "TEAM", key: privateKey }, () => now);
  const first = own.token();
  const [head, claims, signature] = first.split(".");
  assert.ok(verify("sha256", Buffer.from(`${head}.${claims}`), { key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(signature, "base64url")));
  now += 30 * 60_000;
  assert.equal(own.token(), first);
  now += 20 * 60_000;
  assert.notEqual(own.token(), first);
});

test("сборка из Xcode: после отказа боевого сервера помним тестовый", async (t) => {
  const calls = [];
  const post = async (url) => { calls.push(url.includes("sandbox") ? "sandbox" : "production"); return calls.at(-1) === "sandbox" ? { status: 200, text: "" } : { status: 400, text: '{"reason":"BadDeviceToken"}' }; };
  const send = await relay(t, { post });
  assert.deepEqual(await send("/send", [alert(`apns:${app}:${hex}`)]), { data: [{ status: "ok" }] });
  await send("/send", [alert(`apns:${app}:${hex}`)]);
  assert.deepEqual(calls, ["production", "sandbox", "sandbox"]);
});

test("удалённое приложение, сбой Apple и обрыв связи", async (t) => {
  let reply;
  const send = await relay(t, { post: async () => { if (!reply) throw new Error("обрыв"); return reply; } });
  const error = async () => (await send("/send", [alert(`apns:${app}:${hex}`)])).data[0].details.error;
  reply = { status: 410, text: '{"reason":"Unregistered"}' };
  assert.equal(await error(), "DeviceNotRegistered");
  reply = { status: 503, text: '{"reason":"ServiceUnavailable"}' };
  assert.equal(await error(), "ServiceUnavailable");
  reply = null;
  assert.equal(await error(), "NetworkError");
});

test("токены Expo уходят в Expo, порядок ответов сохраняется", async (t) => {
  const seen = [];
  const send = await relay(t, {
    post: async () => ({ status: 200, text: "" }),
    fetch: async (url, init) => { seen.push([String(url), JSON.parse(init.body)]); return new Response(JSON.stringify({ data: [{ status: "ok", id: "e1" }] })); },
  });
  const expo = alert("ExponentPushToken[abc]");
  assert.deepEqual(await send("/send", [expo]), { data: [{ status: "ok", id: "e1" }] });
  assert.deepEqual(await send("/send", [alert(`apns:${app}:${hex}`), expo]), { data: [{ status: "ok" }, { status: "ok", id: "e1" }] });
  await send("/getReceipts", { ids: ["e1"] });
  assert.deepEqual(seen.map(([url]) => url.split("/").at(-1)), ["send", "send", "getReceipts"]);
  assert.deepEqual(seen[1][1], [expo]);
});

test("настоящий HTTP/2 запрос", async (t) => {
  let got;
  const apns = createHTTP2((req, res) => {
    let body = "";
    req.on("data", (chunk) => { body += chunk; }).on("end", () => { got = { path: req.url, topic: req.headers["apns-topic"], auth: req.headers.authorization, body: JSON.parse(body) }; res.writeHead(200).end(); });
  }).listen(0, "127.0.0.1");
  await once(apns, "listening");
  t.after(() => apns.close());
  const host = `http://127.0.0.1:${apns.address().port}`;
  const send = await relay(t, { hosts: { production: host, sandbox: host }, post: postHTTP2 });
  assert.deepEqual(await send("/send", [alert(`apns:${app}:${hex}`)]), { data: [{ status: "ok" }] });
  assert.equal(got.path, `/3/device/${hex}`);
  assert.equal(got.topic, app);
  assert.match(got.auth, /^bearer /u);
  assert.equal(got.body.threadId, "thr_1");
});
