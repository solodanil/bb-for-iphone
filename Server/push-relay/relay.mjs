// Посредник между плагином push-notifications в bb и приложением bb для iPhone.
// Плагин умеет слать пуши только через Expo, а у приложения свой ключ Apple. Поэтому плагин настроен
// на этот адрес (expoPushUrl): токены вида apns:<bundle id>:<токен> уходят прямо в APNs,
// остальные без изменений в Expo. Когда и о чём уведомлять, по-прежнему решает плагин.
import { randomUUID, sign } from "node:crypto";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { connect as connectHTTP2 } from "node:http2";
import { connect as connectTCP } from "node:net";
import { homedir } from "node:os";
import { join } from "node:path";
import { connect as connectTLS } from "node:tls";
import { pathToFileURL } from "node:url";

const EXPO = "https://exp.host/--/api/v2/push/";
const HOSTS = { production: "https://api.push.apple.com", sandbox: "https://api.sandbox.push.apple.com" };
const DEAD = new Set(["Unregistered", "BadDeviceToken", "DeviceTokenNotForTopic", "ExpiredToken"]);
const DAY = 24 * 3600;
const TIMEOUT = 15_000;
const READ_LIMIT = 40;
/// Уведомление больше этого APNs не принимает совсем.
const PAYLOAD_LIMIT = 4096;

// Подписи самого плагина. Названия тредов и слова агента идут как есть.
const RUSSIAN = new Map(Object.entries({
  "Waiting for your input": "Агент ждёт ответа",
  "The thread hit an error": "Агент остановился из-за ошибки",
  "Finished and waiting for you": "Агент закончил",
  "The agent has a question for you": "У агента есть вопрос",
  "Approve file changes": "Разрешить изменения в файлах?",
  "Grant additional permissions": "Агент просит дополнительные права",
  "Review the plan before the agent continues": "План готов, агент ждёт решения",
}));

export function russian(text) {
  return RUSSIAN.get(text)
    ?? text.replace(/^Approve command: /u, "Разрешить команду: ").replace(/^Grant permissions to /u, "Разрешить доступ: ");
}

export function parseToken(to, bundleIds) {
  const [scheme, bundleId, token, ...rest] = String(to).split(":");
  if (scheme !== "apns") return null;
  const isValid = rest.length === 0 && bundleIds.includes(bundleId) && /^[0-9a-f]{64,200}$/iu.test(token ?? "");
  return isValid ? { bundleId, token } : { invalid: true };
}

/// Без заголовка и текста это тихий пуш: приложение убирает прочитанное.
const isQuiet = (message) => message._contentAvailable === true && message.title === undefined && message.body === undefined;

/// Что и когда прочитали за сутки. iOS доставляет не каждый тихий пуш, поэтому список целиком едет в каждом следующем.
export function createReadLog() {
  const devices = new Map();
  return (message, token, now = Date.now()) => {
    const read = devices.get(token) ?? new Map();
    devices.set(token, read);
    const thread = message.data?.threadId;
    if (isQuiet(message) && thread) {
      read.delete(thread);
      read.set(thread, now);
    }
    for (const [id, at] of read) if (read.size > READ_LIMIT || now - at > DAY * 1000) read.delete(id);
    return Object.fromEntries(read);
  };
}

/// Сообщение Expo превращается в запрос к APNs. По `at` приложение отличает новое уведомление от прочитанного.
export function apnsRequest(message, bundleId, now = Date.now(), read = {}) {
  const data = message.data ?? {};
  const isSilent = isQuiet(message);
  const aps = isSilent ? { "content-available": 1 } : {
    alert: { title: message.title ?? "bb", body: russian(message.body ?? "") },
    ...(message.sound ? { sound: "default" } : {}),
    // Приложение само допишет в уведомление вопрос целиком и кнопки ответа.
    ...(data.threadId ? { "thread-id": data.threadId, "mutable-content": 1 } : {}),
  };
  return {
    headers: {
      "apns-topic": bundleId,
      "apns-push-type": isSilent ? "background" : "alert",
      "apns-priority": isSilent ? "5" : "10",
      "apns-expiration": String(Math.floor(now / 1000) + DAY),
    },
    payload: fitted({ ...data, at: now, ...(Object.keys(read).length ? { read: { ...read } } : {}), aps }),
  };
}

const letters = new Intl.Segmenter("ru", { granularity: "grapheme" });

/// Длинный текст режется с конца, но сначала не до пустоты: старые отметки о прочитанном нужны меньше, чем первые слова.
function fitted(payload) {
  const size = () => Buffer.byteLength(JSON.stringify(payload));
  const { alert } = payload.aps;
  const shorten = (key, least) => {
    if (!alert || size() <= PAYLOAD_LIMIT) return;
    const parts = Array.from(letters.segment(alert[key]), ({ segment }) => segment);
    let [fits, over] = [Math.min(least, parts.length), parts.length];
    if (fits === over) return;
    const cut = (count) => { alert[key] = `${parts.slice(0, count).join("").trimEnd()}…`; };
    while (over - fits > 1) {
      const middle = (fits + over) >> 1;
      cut(middle);
      if (size() <= PAYLOAD_LIMIT) fits = middle; else over = middle;
    }
    cut(fits);
  };
  shorten("body", 200);
  for (const [id] of Object.entries(payload.read ?? {}).sort((a, b) => a[1] - b[1])) {
    if (size() <= PAYLOAD_LIMIT) break;
    delete payload.read[id];
  }
  if (payload.read && Object.keys(payload.read).length === 0) delete payload.read;
  shorten("title", 40);
  shorten("body", 0);
  return payload;
}

/// Apple просит обновлять подпись не чаще раза в 20 минут и не реже раза в час.
export function createSigner({ keyId, teamId, key }, now = Date.now) {
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  let cached = null;
  return {
    token() {
      if (cached && now() - cached.at < 45 * 60_000) return cached.jwt;
      const head = `${encode({ alg: "ES256", kid: keyId })}.${encode({ iss: teamId, iat: Math.floor(now() / 1000) })}`;
      cached = { at: now(), jwt: `${head}.${sign("sha256", Buffer.from(head), { key, dsaEncoding: "ieee-p1363" }).toString("base64url")}` };
      return cached.jwt;
    },
  };
}

/// Весь трафик машины идёт через прокси, а node:http2 сам им не пользуется.
async function tunnel(target, proxy) {
  const host = target.hostname;
  const port = Number(target.port || 443);
  let socket;
  if (proxy) {
    const { hostname, port: proxyPort, username, password } = new URL(proxy);
    socket = connectTCP(Number(proxyPort || 80), hostname);
    const auth = username ? `Proxy-Authorization: Basic ${Buffer.from(`${decodeURIComponent(username)}:${decodeURIComponent(password)}`).toString("base64")}\r\n` : "";
    await new Promise((resolve, reject) => {
      let answer = "";
      const fail = (error) => { socket.destroy(); reject(error); };
      socket.setTimeout(TIMEOUT, () => fail(new Error("прокси не ответил")));
      socket.once("error", fail);
      socket.once("close", () => reject(new Error("прокси закрыл соединение")));
      socket.once("connect", () => socket.write(`CONNECT ${host}:${port} HTTP/1.1\r\nHost: ${host}:${port}\r\n${auth}\r\n`));
      socket.on("data", function read(chunk) {
        answer += chunk.toString("latin1");
        if (!answer.includes("\r\n\r\n")) return;
        socket.off("data", read);
        if (!/^HTTP\/1\.[01] 200/u.test(answer)) return fail(new Error(`прокси отказал: ${answer.split("\r\n")[0]}`));
        socket.removeAllListeners("close");
        socket.off("error", fail);
        socket.setTimeout(0);
        resolve();
      });
    });
  }
  return connectTLS({ ...(socket ? { socket } : { host, port }), servername: host, ALPNProtocols: ["h2"] });
}

/// Уведомления редкие, а прокси молча рвёт простаивающие соединения: на каждую отправку открываем новое.
export async function postHTTP2(url, headers, body, proxy) {
  const target = new URL(url);
  const createConnection = target.protocol === "https:" ? await tunnel(target, proxy).then((socket) => () => socket) : undefined;
  return new Promise((resolve, reject) => {
    const session = connectHTTP2(target.origin, createConnection ? { createConnection } : {});
    const timer = setTimeout(() => finish(reject, new Error("APNs не ответил")), TIMEOUT);
    function finish(settle, value) {
      clearTimeout(timer);
      settle(value);
      session.destroy();
    }
    session.on("error", (error) => finish(reject, error));
    session.on("close", () => finish(reject, new Error("APNs закрыл соединение")));
    const request = session.request({ ":method": "POST", ":path": target.pathname, "content-type": "application/json", ...headers });
    let status = 0;
    let text = "";
    request.setEncoding("utf8");
    request.on("response", (head) => { status = head[":status"]; });
    request.on("data", (chunk) => { text += chunk; });
    request.on("error", (error) => finish(reject, error));
    request.on("end", () => finish(resolve, { status, text }));
    request.end(body);
  });
}

const failure = (error, message = error) => ({ status: "error", message, details: { error } });

export function createRelay({ bundleIds, signer, hosts = HOSTS, expo = EXPO, proxy, post = postHTTP2, fetch = globalThis.fetch, log = console.log }) {
  // Сборка из Xcode живёт на тестовом сервере Apple, из TestFlight на боевом. Токен этого не говорит, поэтому пробуем и запоминаем.
  const environments = new Map();
  const readLog = createReadLog();

  async function sendOnce(environment, token, request) {
    const headers = { ...request.headers, authorization: `bearer ${signer.token()}`, "apns-id": randomUUID() };
    const url = `${hosts[environment]}/3/device/${token}`;
    const body = JSON.stringify(request.payload);
    const { status, text } = await post(url, headers, body, proxy).catch(() => post(url, headers, body, proxy));
    if (status === 200) return null;
    try { return JSON.parse(text).reason ?? `HTTP ${status}`; } catch { return `HTTP ${status}`; }
  }

  async function deliver(message, { bundleId, token }) {
    const now = Date.now();
    const request = apnsRequest(message, bundleId, now, readLog(message, token, now));
    const known = environments.get(token);
    const order = known === "sandbox" ? ["sandbox", "production"] : ["production", "sandbox"];
    const label = `${message.data?.kind ?? "?"} …${token.slice(-6)}`;
    try {
      let reason = null;
      for (const environment of order) {
        reason = await sendOnce(environment, token, request);
        if (reason === null) {
          environments.set(token, environment);
          log(`APNs ${environment}: ${label}`);
          return { status: "ok" };
        }
        if (reason !== "BadDeviceToken") break;
      }
      log(`APNs отказал: ${label}: ${reason}`);
      return DEAD.has(reason) ? failure("DeviceNotRegistered", reason) : failure(reason);
    } catch (error) {
      log(`APNs недоступен: ${label}: ${error.message}`);
      return failure("NetworkError", error.message);
    }
  }

  async function forward(path, body) {
    const response = await fetch(new URL(path, expo), {
      method: "POST", headers: { accept: "application/json", "content-type": "application/json" }, body: JSON.stringify(body), signal: AbortSignal.timeout(TIMEOUT),
    });
    return { status: response.status, text: await response.text() };
  }

  async function forwardMixed(messages) {
    if (messages.length === 0) return [];
    try {
      const { data } = JSON.parse((await forward("send", messages)).text);
      return messages.map((_, index) => data?.[index] ?? failure("ExpoRejected"));
    } catch (error) {
      log(`Expo недоступен: ${error.message}`);
      return messages.map(() => failure("NetworkError", error.message));
    }
  }

  async function send(messages) {
    const targets = messages.map((message) => parseToken(message.to, bundleIds));
    if (targets.every((target) => target === null)) return forward("send", messages);
    const [expoTickets, tickets] = await Promise.all([
      forwardMixed(messages.filter((_, index) => targets[index] === null)),
      Promise.all(messages.map((message, index) => {
        const target = targets[index];
        if (target === null) return null;
        return target.invalid ? failure("DeviceNotRegistered", "Непонятный токен") : deliver(message, target);
      })),
    ]);
    return { status: 200, text: JSON.stringify({ data: tickets.map((ticket) => ticket ?? expoTickets.shift()) }) };
  }

  return createServer(async (req, res) => {
    const answer = (status, text) => res.writeHead(status, { "content-type": "application/json" }).end(text);
    try {
      if (req.method === "GET" && req.url === "/health") return answer(200, '{"ok":true}');
      if (req.method !== "POST" || !["/send", "/getReceipts"].includes(req.url)) return answer(404, '{"ok":false}');
      const chunks = [];
      for await (const chunk of req) chunks.push(chunk);
      let body;
      try { body = JSON.parse(Buffer.concat(chunks).toString("utf8")); } catch { return answer(400, '{"errors":[{"code":"BAD_JSON"}]}'); }
      const { status, text } = req.url === "/send" ? await send([body].flat()) : await forward("getReceipts", body);
      answer(status, text);
    } catch (error) {
      log(`Ошибка: ${error.message}`);
      answer(502, '{"errors":[{"code":"RELAY_FAILED"}]}');
    }
  });
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const folder = process.env.BB_PUSH_CONFIG ?? join(homedir(), ".config/bb-push");
  const config = JSON.parse(readFileSync(join(folder, "config.json"), "utf8"));
  const signer = createSigner({ ...config, key: readFileSync(join(folder, config.keyFile), "utf8") });
  createRelay({ bundleIds: config.bundleIds, signer, proxy: process.env.HTTPS_PROXY || process.env.https_proxy })
    .listen(config.port, "127.0.0.1", () => console.log(`Посредник пушей: 127.0.0.1:${config.port}`));
}
