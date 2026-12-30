import { execFileSync } from "node:child_process";
// Фиктивный шлюз bb для проверки приложения в симуляторе: вход, сессия, список, живая лента.
// Все данные придуманы. Запуск: node mock-gateway.mjs [порт] [questions|forms|projects]
// С questions ждут ответа ещё два треда: разрешение и план. С forms — четыре треда с формами плагинов.
// С projects проектов шестнадцать: «Диплом» не помещается в недавние, «Курс» за краем ряда.
// Адрес в приложении: http://demo.localhost:<порт>, код ABCD-EFGH.
// CARDS=<папка> добавляет тред «Карточки»: ответ из answer.md, код плагина genui (app.js, app.css) и ответы настоящего bb на его вызовы
// из replies.json вида {"POST /путь {тело}": "ответ"}. В репозитории этой папки нет.
// Управление: POST /mock/{revoke|expire|drop|offline|online|burst|swallow|quiet|talk|long|report|finish|brief-new|brief-old|brief-none|restore|push-…|slow-<мс>}
import { createHash, randomUUID } from "node:crypto";
import { appendFileSync, existsSync, readFileSync } from "node:fs";
import { createServer } from "node:http";
import { deflateSync, crc32 } from "node:zlib";

// Клиент закрывает соединения, когда уходит в фон или его убивает тест.
process.on("unhandledRejection", (error) => { if (error?.code !== "ECONNRESET") throw error; });
const port = Number(process.argv[2] ?? 42998);
const now = Date.now();
let credential = null;
let cookie = null;
let offline = false;
let delay = 0;
let sessionsOpened = 0;
const sockets = new Set();
const thread = (id, title, extra = {}) => ({ id, title, titleFallback: title, providerId: "claude-code", projectId: "proj_1", status: "idle", runtime: { displayStatus: "idle" },
  hasPendingInteraction: false, pinnedAt: null, pinSortKey: null, lastReadAt: now, latestAttentionAt: now - 7200e3, statusChangedAt: now - 12 * 60e3, updatedAt: now - 7200e3, createdAt: now - 9e6, ...extra });
const waiting = { hasPendingInteraction: true };
const working = { status: "active", runtime: { displayStatus: "active" } };
// Список повторяет макет «Список, свайп»: по нему сверяем экран.
const threads = [
  thread("thr_pin", "Координатор", { pinnedAt: now, pinSortKey: "U", latestAttentionAt: now + 1000 }),
  thread("thr_ask", "Ревью открытых PR", { ...waiting, projectId: "proj_personal", latestAttentionAt: now - 60e3 }),
  thread("thr_trip", "План поездки", { ...waiting, projectId: "proj_trip", latestAttentionAt: now - 120e3 }),
  thread("thr_live", "Приложение bb для iPhone", { ...working, projectId: "proj_personal", latestAttentionAt: now - 60e3 }),
  thread("thr_player", "Перемотка записи", { ...working, projectId: "proj_app", latestAttentionAt: now - 120e3 }),
  thread("thr_pr", "Ревью PR #41", { ...working, projectId: "proj_ios", latestAttentionAt: now - 180e3 }),
  thread("thr_vlog", "Влог о походе в горы", { projectId: "proj_vlog", latestAttentionAt: now - 3600e3, lastReadAt: now - 7200e3 }),
  thread("thr_reels", "Идеи для рилсов из секунд года", { projectId: "proj_personal" }),
  thread("thr_perm", "Сборка на симуляторе", { hasPendingInteraction: process.argv[3] === "questions", projectId: "proj_app", latestAttentionAt: now - 4e6 }),
  thread("thr_plan", "План экрана чата", { hasPendingInteraction: process.argv[3] === "questions", projectId: "proj_app", latestAttentionAt: now - 4e6 }),
  ...Array.from({ length: 31 }, (_, i) => thread(`thr_old${i}`, `Старый тред ${i + 1}`, { projectId: ["proj_app", "proj_ios", "proj_work", "proj_study", "proj_vlog"][i % 5], latestAttentionAt: now - (i + 3) * 3600e3 })),
];
// Архив: название совпадает у одного треда, слова из сообщения у другого.
threads.push(thread("thr_arch1", "Нарезка за прошлый год", { projectId: "proj_vlog", archivedAt: now - 9e7, latestAttentionAt: now - 9e7 }),
  thread("thr_arch2", "Музыка к ролику", { projectId: "proj_personal", archivedAt: now - 2e8, latestAttentionAt: now - 2e8 }),
  ...Array.from({ length: 12 }, (_, i) => thread(`thr_arch_old${i}`, `Архивный тред ${i + 1}`, { projectId: "proj_app", archivedAt: now - (i + 3) * 9e7, latestAttentionAt: now - (i + 3) * 9e7 })));
const cards = process.env.CARDS;
if (cards) threads.push(thread("thr_cards", "Карточки", { projectId: "proj_personal", environmentId: "env_1", latestAttentionAt: now - 30e3, lastReadAt: now }));
// Приложение может переставить поля в теле, поэтому сравниваем разобранное.
const replyKey = (method, path, body) => `${method} ${path} ${body ? JSON.stringify(Object.entries(JSON.parse(body) ?? {}).sort()) : ""}`;
const replies = new Map(!cards ? [] : Object.entries(JSON.parse(readFileSync(`${cards}/replies.json`, "utf8"))).map(([key, value]) => { const [method, path, ...rest] = key.split(" "); return [replyKey(method, path, rest.join(" ")), value]; }));
const said = { thr_reels: "Хочу собрать нарезку из секунд за весь год и подписать даты", thr_arch2: "Подбери спокойную музыку, под неё ляжет нарезка из секунд" };
const projects = [["proj_personal", "Personal", "personal"], ["proj_trip", "Eurotrip"], ["proj_app", "notes-app"], ["proj_ios", "podcast iOS"], ["proj_vlog", "Влог"], ["proj_work", "Отчёты"], ["proj_study", "Диплом"]]
  .map(([id, name, kind = "standard"]) => ({ id, name, kind, sources: id === "proj_trip" ? [{ type: "local_path", hostId: "host_vps", path: "/home/demo/Projects/Eurotrip" }] : [] }));
// Машины и папки на них для «Нового проекта».
const machines = [["host_mac", "MacBook Air", "laptop", "macos", "disconnected"], ["host_vps", "vps", "cloud", "linux", "connected"]].map(([id, name, kind, family, status]) => ({ id, name, kind, status, os: { family } }));
const disk = new Set(["/home/demo", ...["Documents", "Projects", "Projects/Eurotrip", "Projects/Mountain trip", "Projects/podcast", "Projects/podcast/ios"].map((p) => `/home/demo/${p}`)]);
const layout = { version: 2, folders: [["studio", "Студия", "violet"], ["apps", "Приложения", "orange"], ["clients", "Клиенты", "yellow"], ["learning", "Учёба", "blue"], ["life", "Личное", "green"], ["tools", "Инструменты", "gray"]].map(([id, name, color]) => ({ id, name, color })),
  children: { root: ["project:proj_personal", "folder:studio", "folder:apps", "folder:clients", "folder:learning", "folder:life", "folder:tools"], "folder:studio": ["project:proj_ios"], "folder:apps": ["project:proj_app"], "folder:clients": ["project:proj_work"], "folder:learning": ["project:proj_study"], "folder:life": ["project:proj_trip", "project:proj_vlog"] },
  collapsed: [], threadOrder: {}, hidden: [], prefs: { sort: "attention", staleDays: 7, showProviderIcons: true } };
// Одноцветный квадрат вместо настоящих логотипов.
const square = (r, g, b) => "data:image/png;base64," + png(64, 64, r, g, b).toString("base64");
function png(width, height, r, g, b) {
  const chunk = (type, data) => { const head = Buffer.alloc(8); head.writeUInt32BE(data.length); head.write(type, 4); const tail = Buffer.alloc(4); tail.writeUInt32BE(crc32(Buffer.concat([head.subarray(4), data]))); return Buffer.concat([head, data, tail]); };
  const header = Buffer.alloc(13); header.writeUInt32BE(width); header.writeUInt32BE(height, 4); header.set([8, 2, 0, 0, 0], 8);
  const line = Buffer.concat([Buffer.from([0]), Buffer.concat(Array(width).fill(Buffer.from([r, g, b])))]);
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", header), chunk("IDAT", deflateSync(Buffer.concat(Array(height).fill(line)))), chunk("IEND", Buffer.alloc(0))]);
}
// Картинки вопросов «Решений»: экран телефона, широкий снимок и та, что загружается только со второго раза.
const pictures = new Map([["img_list", [390, 844, 217, 119, 87]], ["img_cards", [390, 844, 5, 163, 209]], ["img_wide", [1280, 720, 70, 70, 230]], ["img_train", [1200, 800, 230, 180, 60]], ["img_flaky", [800, 600, 40, 160, 90]]]);
let isFlaky = true;
const svg = (body) => "data:image/svg+xml;base64," + Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">${body}</svg>`).toString("base64");
const icons = { "project:proj_personal": "glyph:message", "project:proj_trip": "glyph:plane", "project:proj_vlog": "glyph:mountain", "project:proj_app": square(40, 42, 48), "project:proj_ios": "glyph:smartphone",
  "folder:studio": square(70, 70, 230), "folder:apps": svg('<rect width="24" height="24" rx="6" fill="#05A3D1"/><path d="M7 12h10M12 7v10" stroke="#fff" stroke-width="2"/>'), "folder:clients": square(20, 20, 22), "folder:learning": "glyph:graduation", "folder:life": "glyph:home", "folder:tools": "glyph:wrench" };
if (process.argv[3] === "projects") {
  const more = [["site", "Сайт", "clients", "globe"], ["shop", "Магазин", "clients", "star"], ["course", "Курс", "learning", "graduation"], ["thesis", "Статья", "learning", "message"], ["home", "Ремонт", "life", "home"],
    ["run", "Марафон", "life", "mountain"], ["bot", "Чат-бот", "tools", "wrench"], ["watch", "watch-app", "apps", "smartphone"], ["music", "Музыка", "studio", "message"], ["photo", "Фотоархив 2026", "life", "home"]];
  more.forEach(([id, name, folder, glyph], i) => {
    projects.push({ id: `proj_${id}`, name, kind: "standard", sources: [] });
    (layout.children[`folder:${folder}`] ??= []).push(`project:proj_${id}`);
    icons[`project:proj_${id}`] = `glyph:${glyph}`;
    if (i < 7) threads.push(thread(`thr_${id}`, `Тред: ${name}`, { projectId: `proj_${id}`, latestAttentionAt: now - (i + 65) * 60e3 }));
  });
}
// Проект по словам вместо настоящей модели.
const detect = (text) => {
  const id = /поездк|билет/iu.test(text) ? "proj_trip" : /диплом/iu.test(text) ? "proj_study" : /лекци/iu.test(text) && projects.some((p) => p.id === "proj_course") ? "proj_course" : null;
  return id ? { kind: "project", projectId: id } : { kind: /погод/iu.test(text) ? "none" : "unclear", projectId: null };
};
// Карточки из макетов «Вопрос», «Запрос разрешения», «План» и решение плагина ask-owner.
const option = (value, label, description) => ({ value, label, description });
const interactions = new Map(Object.entries({
  thr_ask: { payload: { kind: "user_question", questions: [{ id: "q", prompt: "Мержить #418 и #421 сейчас или после релиза?", multiSelect: false, allowFreeText: true, required: true,
    options: [option("after", "После релиза", "Советую: сборка уже на проверке, и #421 меняет вход"), option("now", "Сейчас", "Правки попадут в релиз, проверку придётся начать заново"), option("one", "Только #418", "Он не трогает вход")] }] } },
  thr_trip: { origin: { kind: "plugin", pluginId: "ask-owner", rendererId: "decision" }, payload: { kind: "plugin", title: "Решение", data: { id: "dec_trip", ask: { context: "Билеты на поезд дешевле, если взять их сегодня. Цены: [расписание](https://example.com/trains).", questions: [
    { question: "Едем поездом или летим? Оба маршрута есть в [макете](https://example.com/map)", images: [{ id: "img_list", caption: "Маршрут списком" }, { id: "img_cards" }, { id: "img_wide", caption: "Весь путь на карте" }], recommended: 1, why: "дешевле, вот [сравнение](https://example.com/prices)",
      options: [{ label: "Поездом", detail: "Девять часов", image: { id: "img_train" } }, { label: "Самолётом", detail: "Три часа с дорогой, [рейсы](https://example.com/flights)", image: { id: "img_flaky" } }] },
    { question: "Сколько ночей в Вене?", recommended: 2, options: [{ label: "Одна" }, { label: "Две" }] }] } } } },
  thr_perm: { payload: { kind: "approval", reason: null, availableDecisions: ["allow_once", "allow_for_session", "deny"], subject: { kind: "command", itemId: "c", command: "rm -rf build/DerivedData &&\nxcodebuild -scheme DemoApp build", cwd: "~/Projects/DemoApp", actions: [], sessionGrant: null } } },
  thr_plan: { payload: { kind: "approval", reason: null, availableDecisions: ["allow_once", "deny"], subject: { kind: "plan", itemId: "p", planFilePath: null, plan: "# План: лента чата\n\n1. **Модели строк.** Разобрать ответ timeline и собрать сводки\n2. **Лента.** Текст, код, картинки, раскрытие сводок\n3. **Обновления.** Слушать события и дописывать ответ\n4. **Проверка.** Длинный тред на 500 сообщений" } } },
}).map(([threadId, item]) => [threadId, { id: `int_${threadId}`, threadId, status: "pending", createdAt: now, ...item }]));
// Формы плагинов: ключи для .env, поля MCP-сервера, подключение MCP и вызов инструмента Codex.
if (process.argv[3] === "forms") {
  const form = (id, title, payload, plugin, renderer) => {
    threads.push(thread(id, title, { ...waiting, projectId: "proj_app", latestAttentionAt: now - 30e3 }));
    interactions.set(id, { id: `int_${id}`, threadId: id, status: "pending", createdAt: now, payload, ...(renderer ? { origin: { kind: "plugin", pluginId: plugin, rendererId: renderer } } : {}) });
  };
  form("thr_secret", "Ключи для карт", { kind: "plugin", title: "Add secrets", data: { purpose: "Поиск мест и время в пути для карт", destination: { kind: "dotenv", path: "/home/demo/.config/maps/.env" },
    fields: [{ name: "GEOCODER_API_KEY", description: "Ключ геокодера из кабинета разработчика" }, { name: "PLACES_API_KEY", description: "Ключ поиска по организациям, оттуда же" }] } }, "secrets", "secret-request");
  const base = { description: null, required: true };
  form("thr_mcp", "Бронь через MCP", { kind: "provider-claude-code/mcp-elicitation", title: "travel", data: { kind: "form", serverName: "travel", message: "Уточните бронь на выходные", fields: [
    { ...base, name: "guests", title: "Сколько гостей", kind: "integer", defaultValue: null, minimum: 1, maximum: 6 }, { ...base, name: "email", title: "Почта для брони", kind: "string", defaultValue: null, minLength: null, maxLength: null, format: "email" },
    { ...base, name: "breakfast", title: "Завтрак", kind: "boolean", defaultValue: true }, { ...base, name: "room", title: "Номер", kind: "enum", options: [{ value: "std", label: "Стандарт" }, { value: "lux", label: "Люкс" }], defaultValue: null }] } });
  form("thr_connect", "Подключить Linear", { kind: "plugin", title: "Connect Linear", data: { proposalId: "p1", digest: "all-every", title: "Подключить Linear", approveLabel: "Подключить", destructive: false, requestedBy: "Просит агент этого треда", reason: "Нужны задачи спринта", warnings: ["Сервер увидит все запросы агента"],
    rows: [{ label: "Адрес", value: "https://mcp.linear.app/mcp", mono: true, detail: null }], audience: { projects: [option("all", "Все проекты"), option("project", "Только этот проект")], threads: [option("every", "Все треды"), option("thread", "Только этот тред")],
      choices: ["all", "project"].flatMap((projects) => ["every", "thread"].map((threads) => ({ projects, threads, digest: `${projects}-${threads}` }))) } } }, "mcp-gateway", "approval");
  form("thr_tool", "Отчёт через Codex", { kind: "provider-codex/mcp-elicitation", title: "sheets", data: { kind: "tool_approval", serverName: "sheets", message: "Записать строки в таблицу?", toolName: "append_rows", toolDescription: "Добавляет строки в конец листа", params: [{ name: "sheet", label: "Лист", value: "Декабрь" }], omittedParamCount: 0, scopes: ["session", "always"] } });
}
const answers = [];
// Агенты, модели и то, чем отвечает каждый тред и проект.
const efforts = { low: "Low", medium: "Medium", high: "High", xhigh: "Extra high", ultracode: "Ultracode", max: "Max" };
const model = (id, displayName, levels, extra = {}) => ({ id, model: id, displayName, isDefault: false, defaultReasoningEffort: "medium", supportedReasoningEfforts: levels.map((reasoningEffort) => ({ reasoningEffort })), ...extra });
const agent = (id, displayName) => ({ id, displayName, available: true, reasoningLevels: Object.entries(efforts).map(([id, label]) => ({ id, label })), serviceTiers: [{ id: "default", label: "Default" }, { id: "fast", label: "Fast" }], capabilities: { permissionModes: ["accept-edits", "auto", "full"] } });
const everyEffort = Object.keys(efforts), basicEfforts = ["low", "medium", "high"], slow = { supportedServiceTiers: [{ id: "default" }] };
const agents = [agent("claude-code", "Claude Code"), agent("codex", "Codex"), agent("acp-grok", "Grok Build")];
const catalogs = {
  "claude-code": [model("claude-opus-5-6", "Opus 5.6", everyEffort, { isDefault: true }), model("claude-fable-5-2", "Fable 5.2", everyEffort, slow), model("claude-sonnet-5-6", "Sonnet 5.6", everyEffort), model("claude-haiku-5-5", "Haiku 5.5", basicEfforts, slow), model("claude-opus-5-5", "Opus 5.5", everyEffort), model("claude-sonnet-5", "Sonnet 5", basicEfforts, slow)],
  codex: [model("gpt-6.3-astra", "GPT-6.3-Astra", ["low", "medium", "high", "xhigh"], { isDefault: true, defaultReasoningEffort: "low" }), model("gpt-6.2-sol", "GPT-6.2-Sol", basicEfforts), model("gpt-6.1-terra", "GPT-6.1 Terra", basicEfforts, slow)],
};
const usual = { providerId: "claude-code", model: "claude-opus-5-6", reasoningLevel: "xhigh", permissionMode: "auto", serviceTier: "default" };
const executions = new Map();
const choice = ({ providerId, model, reasoningLevel, serviceTier, permissionMode }) => Object.fromEntries(Object.entries({ providerId, model, reasoningLevel, serviceTier, permissionMode }).filter(([, value]) => value !== undefined));
/** Настоящий сервер тоже запоминает последнее исполнение. */
const remember = (id, input) => { const picked = choice(input); if (Object.keys(picked).length) { answers.push({ picked: id, ...picked }); executions.set(id, { ...(executions.get(id) ?? usual), ...picked }); } };
// Вопросы для кнопок в уведомлении: один короткий от ask-owner и команда, которая в уведомление не помещается.
const asked = (threadId, payload, origin) => ({ id: `int_${threadId}_push`, threadId, status: "pending", createdAt: Date.now(), payload, ...(origin ? { origin } : {}) });
const question = {
  decision: (id) => asked(id, { kind: "plugin", title: "Решение", data: { id: "dec_push", ask: { questions: [{ question: "Запускать проверку ночью?", recommended: 1, why: "утром будет готова", options: [{ label: "Да" }, { label: "Нет" }] }] } } }, { kind: "plugin", pluginId: "ask-owner", rendererId: "decision" }),
  long: (id) => asked(id, { kind: "approval", reason: null, availableDecisions: ["allow_once", "deny"], subject: { kind: "command", itemId: "c", command: Array.from({ length: 30 }, (_, i) => `echo ${i}`).join("\n"), cwd: "~", actions: [], sessionGrant: null } }),
};
// Страницы из меню, по макетам «Сегодня», «Решения», «Задачи» и «Расход». Дни считаются от сегодняшнего.
const dayKey = (shift = 0) => { const d = new Date(now + shift * 86400e3); return [d.getFullYear(), d.getMonth() + 1, d.getDate()].map((n) => String(n).padStart(2, "0")).join("-"); };
const kept = new Set(["маша|скинуть фото с дачи"]);
const promiseKey = ({ who, what }) => `${who}|${what}`.toLowerCase().replace(/\s+/gu, " ").trim();
const meal = (kcal) => ({ kcal, goal_kcal: 700 });
const night = (shift, minutes) => ({ date: dayKey(shift), start: `${dayKey(shift)}T01:10`, end: `${dayKey(shift)}T08:50`, minutes, stages: { deep: 84, rem: 102, light: minutes - 186 } });
// Фразы и поручения для дома. /mock/brief-old отдаёт бриф, каким он был до них, /mock/brief-none — никакого.
let briefKind = "new";
const phrase = "До обеда тихо, успеешь [разобрать почту](mail). [Смету подрядчику](unknown) ты обещал к вечеру.";
const homeBrief = {
  phrases: { morning: phrase, day: phrase, evening: phrase },
  errands: [
    { id: "call", title: "Подготовить к созвону", hint: "созвон по макетам", text: "Подготовь меня к созвону по макетам в 15:00: что решили в прошлый раз и какие вопросы остались" },
    { id: "estimate", title: "Написать письмо со сметой", hint: "обещал подрядчику до вечера", text: "Напиши черновик письма подрядчику со сметой" },
    { id: "mail", title: "Разобрать почту", hint: "", text: "Разбери мою почту: что срочно и кому ответить" }],
};
const overview = ({ scope }) => ({
  brief: briefKind === "none" ? null : { scope, date: dayKey(), texts: { lead: scope === "day" ? "До обеда тихо, успеешь **разобрать почту**. **В 15:00 созвон** по макетам, а к ужину нужно **выехать в 18:50**." : "Неделя вышла ровной: сон на месте, а трат меньше обычного.", sleep: "Спал дольше обычного.", promises: "Начни со сметы: её ждали ещё вчера." },
    plan: scope === "week" ? [] : [{ icon: "work", title: "Почта и ответы", hint: "", start: "10:00", end: "11:00" }, { icon: "sport", title: "Тренировка", hint: "", start: "12:00", end: "13:30" }, { icon: "call", title: "Созвон по макетам", hint: "30 минут", start: "15:00" }, { icon: "people", title: "Ужин с друзьями", hint: "ехать 40 минут", start: "19:30" }],
    promises: [{ who: "Подрядчик", what: "Отправить смету подрядчику", late: true }, { who: "Маша", what: "Скинуть фото с дачи", late: false }],
    ...(scope === "day" && briefKind === "new" ? homeBrief : {}),
    ahead: [{ date: dayKey(3), title: "Поезд в Казань", hint: "в 8:10 с Восточного" }, { date: dayKey(5), title: "Новый год", hint: "" }] },
  done: [...kept], build: { running: false, error: null }, morningHour: 7, threads: [], proConnected: true,
  drafts: scope === "week" ? [] : [{ name: "Маша", why: "спросила, где фото с дачи", at: new Date(now).toISOString(), link: "tg://user?id=1" }],
  pulls: scope === "week" ? null : { older: 3, items: [[418, "Тёмная тема настроек", "ok", false], [421, "Вход по коду", "pending", false], [424, "Черновик поиска", null, true]].map(([number, title, checks, draft], i) => ({ repo: "demo/app", number, title, url: `https://example.com/${number}`, draft, updatedAt: new Date(now - (i + 1) * 5400e3).toISOString(), checks, conflict: false, threadId: null })) },
  channels: scope === "week" ? null : { date: dayKey(), items: [{ title: "Apple показала бету iOS 27.2", channel: "Разработка под iOS", why: "", link: "https://example.com/1" }, { title: "Как устроены очереди в Postgres", channel: "Бэкенд", why: "", link: "https://example.com/2" }] },
  nights: Array.from({ length: 14 }, (_, i) => night(-i, i === 0 ? 460 : 410 + (i * 37) % 80)).reverse(),
  workouts: [-9, -1].map((shift) => ({ start: `${dayKey(shift)}T12:05`, minutes: 52, title: "Ноги и спина", sets: 9, volume: 5400, exercises: [{ name: "Присед", sets: 4, best: "60 кг × 8" }, { name: "Тяга в наклоне", sets: 3, best: "45 кг × 10" }, { name: "Планка", sets: 2, best: "1 мин 20 с" }] })),
});
const foodDay = { date: dayKey(-1), status: "ok", kcal: 2140, goal_kcal: 2300, protein: 118, goal_protein: 130, protein_met: false, fat: 74, carb: 231, fiber_g: 24, fiber_estimated: true, goal_fiber_g: 30, produce_g: 310, goal_produce_g: 400, steps: 8420, goal_steps: 10000, over_cause: null, meals: { breakfast: meal(480), lunch: meal(760), snack: meal(180), dinner: meal(720) } };
const foodWeek = () => {
  const statuses = ["ok", "ok", "over", "missing", "under", "ok", "ok"];
  return { from: dayKey(-9), to: dayKey(-3), goal_fiber_g: 30, goal_produce_g: 400, steps: { avg_steps: 9100, goal_steps: 10000, days_with_steps: 7 },
    averages: { logged_days: 6, avg_kcal: 2210, goal_kcal: 2300, avg_protein: 121, goal_protein: 130, avg_fat: 77, avg_carb: 240, avg_fiber_g: 22, fiber_estimated: false, avg_produce_g: 280 },
    days: statuses.map((status, i) => ({ ...foodDay, date: dayKey(i - 9), status, kcal: { over: 2950, missing: 0, under: 1700 }[status] ?? 2150 + i * 30, protein_met: i % 2 === 0 })) };
};
const spentDays = (values, current) => ["пн", "вт", "ср", "чт", "пт", "сб", "вс"].map((label, i) => ({ label, value: values[i], current: i === current }));
const spending = (name, amount, category, extra = {}) => ({ name, amount, negative: true, positive: false, category, hint: category, amount_hint: null, amount_hint_tone: "muted", icon: null, ...extra });
const moneyDay = { spent: 1850, usual: 2300, days: spentDays([2100, 900, 3400, 1200, 0, 2600, 1850], 6), rest_count: 2, rest_amount: 340, rows: [spending("Супермаркет", 1240, "Продукты"), spending("Поездка домой", 610, "Такси")],
  budget: { mode: "left", label: "Можно ещё", limit: 60000, spent: 41000, left: 19000, pace: 0.8, per_day: 3160 } };
const moneyWeek = { spent: 14200, usual: 16800, usual_day: 2400, delta_pct: -15, days: spentDays([2100, 900, 3400, 1200, 0, 4750, 1850], 5),
  rows: [spending("Продукты", 6240, "Продукты", { negative: false, hint: "обычно 5 100", amount_hint: "+1 140", amount_hint_tone: "bad" }), spending("Такси", 1610, "Такси", { negative: false, hint: "обычно 2 400", amount_hint: "−790", amount_hint_tone: "good" })],
  budget: { mode: "pace", label: "Бюджет месяца", limit: 60000, spent: 51000, left: 9000, pace: 0.8, per_day: null } };
const section = ({ source, scope }) => ({ status: "ok", fetchedAt: now, message: null, data: source === "finance" ? scope === "day" ? moneyDay : moneyWeek : scope === "day" ? foodDay : foodWeek() });
const decision = (id, threadId, threadTitle, minutes, questions, extra = {}) => ({ id, threadId, threadTitle, projectId: null, projectName: "", createdAt: now - minutes * 60e3, status: "open", ask: { questions }, answer: null, answeredAt: null, via: null, delivery: "tool", ...extra });
const decisions = [
  decision("dec_merge", "thr_ask", "Ревью открытых PR", 20, [{ question: "Мержить #418 и #421 сейчас или после релиза?", recommended: 1, why: "сборка уже на проверке, и #421 меняет вход", options: [{ label: "После релиза" }, { label: "Сейчас", detail: "Правки попадут в релиз, проверку придётся начать заново" }, { label: "Только #418", detail: "Он не трогает вход" }] }]),
  decision("dec_kazan", "thr_trip", "План поездки", 1440, [{ question: "На чём едем в Казань? Варианты в [таблице](https://example.com/kazan)", images: [{ id: "img_wide", caption: "Маршрут на карте" }], recommended: 1, options: [{ label: "Поезд", image: { id: "img_flaky" } }, { label: "Самолёт" }, { label: "Машина" }] }]),
  decision("dec_name", "thr_live", "Приложение bb для iPhone", 3000, [{ question: "Как назвать раздел с архивом?", recommended: null, options: [{ label: "Архив" }, { label: "Старое" }] }], { status: "answered", answer: { answers: [{ choice: 1, comment: "" }] } }),
  decision("dec_night", "thr_reels", "Идеи для рилсов из секунд года", 4000, [{ question: "Запускать проверку ночью?", recommended: 1, options: [{ label: "Да" }, { label: "Нет" }] }], { status: "cancelled" }),
];
const taskProjects = [["tp_bb", "bb для iPhone", "BBI"], ["tp_notes", "Заметки", "NOTE"]].map(([id, name, prefix]) => ({ id, name, prefix, color: "blue", linkedBbProjectId: id === "tp_notes" ? "proj_app" : null }));
const task = (key, title, status, extra = {}) => ({ id: `task_${key}`, projectId: key.startsWith("BBI") ? "tp_bb" : "tp_notes", number: Number(key.split("-")[1]), key, title, description: "", status, priority: "none", dueDate: null, parentTaskId: null, position: 0, labelIds: [], createdAt: new Date(now).toISOString(), updatedAt: new Date(now).toISOString(), ...extra });
const tasks = [
  task("BBI-21", "Ответы на вопросы агента", "in_progress"), task("BBI-20", "Диктовка в чате", "in_progress"), task("BBI-23", "Фото и файлы в сообщениях", "in_progress"),
  task("NOTE-118", "Перемотка записи пальцем", "in_review"), task("NOTE-121", "Волна в капсуле записи", "in_review"),
  task("BBI-22", "Уведомления о вопросах", "todo", { priority: "high", dueDate: dayKey(4), description: "Агент задал вопрос, а телефон в кармане. Прислать пуш, по нажатию открыть тред сразу на карточке с вопросом." }),
  task("BBI-31", "Подписать телефон на пуши", "done", { parentTaskId: "task_BBI-22" }), task("BBI-32", "Открывать нужный тред", "todo", { parentTaskId: "task_BBI-22" }), task("BBI-33", "Ответ прямо из уведомления", "todo", { parentTaskId: "task_BBI-22" }),
  task("BBI-25", "Иконка приложения", "todo"), task("NOTE-109", "Экспорт заметок в PDF", "todo"), task("NOTE-97", "Тёмная тема виджета", "todo"), task("NOTE-90", "Поиск по папкам", "todo"), task("NOTE-80", "Общие заметки", "backlog"), task("NOTE-70", "Старое", "done"),
];
const taskThread = (taskId, threadId, title, liveStatus, updatedAt = now) => ({ id: `tt_${threadId}`, taskId, threadId, presetName: "Opus", title, liveStatus, attachedAt: new Date(now).toISOString(), updatedAt: new Date(updatedAt).toISOString() });
const taskThreads = [taskThread("task_BBI-21", "thr_live", "Приложение bb для iPhone", "working"), taskThread("task_BBI-20", "thr_trip", "План поездки", "working"), taskThread("task_BBI-22", "thr_reels", "Пуши: проверка на айфоне", "completed", now - 86400e3)];
const limit = (id, providerName, windows) => ({ id, providerId: id, providerName, accountEmail: null, planLabel: null, status: "ok", error: null, lastUpdatedAt: null, machines: [], windows: windows.map(([label, kind, usedPercent, hours]) => ({ label, kind, usedPercent, resetsAt: new Date(now + hours * 3600e3).toISOString() })) });
const spend = [24, 41, 38, 52, 29, 22, 6];
const usage = [["claude-opus-5-6", "Заметки", 0.45], ["claude-opus-5-6", "bb для iPhone", 0.2], ["gpt-6.2-astra", "bb для iPhone", 0.2], ["claude-sonnet-5-6", "thr_demo", 0.15]];
// Виджеты: маршрутки с отсчётом от запуска и список с отметками.
const minute = Math.ceil(now / 60e3) * 60e3;
const buses = [17, 25, 35, 45, 60, 75, 90].map((m) => minute + m * 60e3);
const checks = [{ title: "Отправить смету", done: true }, { title: "Забрать пропуск", done: false }, { title: "Позвонить в банк", done: false }];
const widgets = [{ id: "buses", name: "Маршрутки", description: "12 и 12к: утром до центра, вечером обратно" }, { id: "plan", name: "Дела", description: "Что осталось на сегодня" }];
const faces = {
  buses: () => buses.slice(0, 6).map((at, i) => ({ at: i ? buses[i - 1] + 60e3 : now - 1, view: { title: "До центра", side: "73", hero: { until: at, then: buses[i + 1] }, rows: buses.slice(i + 1).map((until) => ({ until })) } })),
  plan: () => [{ at: now - 1, view: { title: "Дела", side: `${checks.filter((c) => !c.done).length} осталось`, rows: checks.map((c) => ({ title: c.title, check: { action: "toggle", args: { title: c.title }, done: c.done } })) } }],
};
const render = ({ id }) => faces[id] && widgets.some((w) => w.id === id) ? { id, name: widgets.find((w) => w.id === id).name, timeZone: "Europe/Moscow", entries: faces[id](), generatedAt: now, refreshAt: now + 36e5, isStale: false } : undefined;
const pages = {
  "widgets/list": () => ({ widgets: widgets.map((w) => ({ ...w, builtAt: now, error: null })) }), "widgets/render": render,
  "widgets/act": (input) => { const one = checks.find((c) => c.title === input.args.title); one.done = !one.done; answers.push({ widget: input }); return render(input); },
  "widgets/make": (input) => { answers.push({ make: input }); return { threadId: "thr_reels" }; },
  "widgets/remove": ({ id }) => { widgets.splice(widgets.findIndex((w) => w.id === id), 1); answers.push({ removed: id }); return { ok: true }; },
  "today/overview": overview, "today/section": section, "today/build": () => ({ running: true, error: null }),
  "today/promiseDone": (input) => { answers.push({ promise: input }); kept[input.done ? "add" : "delete"](promiseKey(input)); return { done: [...kept] }; },
  "ask-owner/list": () => ({ open: decisions.filter((d) => d.status === "open"), recent: decisions.filter((d) => d.status !== "open") }),
  "tasks/getTaskByKey": ({ taskKey }) => ({ task: tasks.find((t) => t.key === taskKey) ?? null }),
  "tasks/listProjects": () => ({ projects: taskProjects }), "tasks/listAllTasks": () => ({ tasks }),
  "tasks/listTaskCardMeta": () => ({ cards: tasks.map((t) => ({ taskId: t.id, attachmentCount: 0, activeThreads: taskThreads.filter((x) => x.taskId === t.id && x.liveStatus === "working") })).filter((c) => c.activeThreads.length > 0) }),
  "tasks/listTaskThreads": ({ taskId }) => ({ taskThreads: taskThreads.filter((x) => x.taskId === taskId) }),
  "tasks/listTaskPullRequests": ({ taskId }) => ({ unavailableThreadIds: [], pullRequests: { "task_NOTE-118": [41], "task_NOTE-121": [44] }[taskId]?.map((number) => ({ url: `https://example.com/${number}`, number, title: "", state: "open", updatedAt: "", threadIds: ["thr_pr"] })) ?? [] }),
  "tasks/listPresets": () => ({ presets: [{ id: "preset_opus", name: "Opus, своя ветка" }, { id: "preset_astra", name: "Astra, быстро" }] }),
  "tasks/updateTask": ({ taskId, authorName, ...change }) => { const found = tasks.find((t) => t.id === taskId); if (!found || !authorName) return undefined; answers.push({ task: taskId, ...change }); return { ok: true, task: Object.assign(found, change) }; },
  "tasks/createTask": ({ projectId, title, description, status }) => { const prefix = taskProjects.find((p) => p.id === projectId).prefix; const created = task(`${prefix}-${200 + tasks.length}`, title, status, { description }); tasks.push(created); answers.push({ created: title }); return { ok: true, task: created }; },
  "tasks/delegate": ({ taskId, presetId }) => { answers.push({ delegated: taskId, presetId }); taskThreads.push(taskThread(taskId, "thr_vlog", "Уведомления о вопросах", "working")); return { threadId: "thr_vlog" }; },
  "usage-pace/providerLimits": () => ({ accountPoolError: null, limits: [limit("claude", "Claude Code", [["Current session", "five-hour", 86, 3], ["Weekly limit", "weekly", 41, 96]]), limit("codex", "Codex", [["Current session", "five-hour", 18, 1.5], ["Weekly limit", "weekly", 33, 48]])] }),
  "usage-pace/dashboard": () => ({ records: Array.from({ length: 30 }, (_, i) => usage.map(([model, project, part]) => ({ day: dayKey(-i), model, project, costUsd: (spend[6 - i] ?? 10 + (i * 7) % 30) * part }))).flat() }),
};
const uploads = new Map();
const queued = new Map();
const keys = new Map();
let received = [];
let swallow = false;
let finals = 0;
// До /mock/talk лента стоит на кадре из макета.
let quiet = true;
let seq = 0;
const row = (kind, fields) => { seq += 1; return { id: `row-${seq}`, threadId: "thr_live", turnId: "turn", sourceSeqStart: seq, sourceSeqEnd: seq, startedAt: Date.now(), createdAt: Date.now(), kind, ...fields }; };
const user = (text) => row("conversation", { role: "user", messageSeq: seq, text, attachments: null, initiator: "user", mentions: [], turnRequest: { isGrouped: false, kind: "message", status: "accepted" } });
const reply = (text) => row("conversation", { role: "assistant", messageSeq: seq, text, attachments: null, turnRequest: null });
const command = (description, status = "completed", intents = []) => row("work", { workKind: "command", status, command: "make demo", description, output: "", exitCode: status === "completed" ? 0 : null, activityIntents: intents });
const rows = [];
for (let i = 1; i <= 12; i += 1) rows.push(user(`Старый вопрос ${i}`), command(`Проверяет пункт ${i}`), reply(`Старый ответ ${i}. Он нужен, чтобы было что догружать вверх.`));
rows.push(user("Собери демо и расскажи, что получилось"), command("Читает настройки", "completed", [{ type: "read", command: "cat", name: "config.json", path: "/demo/config.json" }]), command("Запускает сборку"),
  reply("## Сборка\n\nГотово, вот что вышло:\n\n- **Экран входа** работает\n- Лента обновляется *на лету*\n- Размер 12 МБ\n\n```swift\nlet demo = Demo()\ndemo.run()\n```\n\n| Проверка | Итог |\n| --- | --- |\n| Вход | да |\n| Лента | да |"));
Object.assign(rows.at(-4), { startedAt: now - 760e3 });
Object.assign(rows.at(-1), { startedAt: now - 40e3, createdAt: now - 40e3 });
const done = (kind, fields) => row("work", { workKind: kind, status: "completed", completedAt: now, ...fields });
rows.push(user("Найди свежие скриншоты ChatGPT и нарисуй список тредов и чат"), reply("Начинаю с референсов: ищу свежие экраны ChatGPT."),
  ...Array.from({ length: 5 }, (_, i) => command(`Проверяет снимок ${i + 1}`)),
  Object.assign(command("Разобрал видео OpenAI на кадры"), { command: 'ffmpeg -i new.mp4 \\\n  -vf "fps=1,tile=7x3" \\\n  new_sheet.jpg', output: "21 кадр, 193 КБ" }),
  ...Array.from({ length: 4 }, (_, i) => done("web-fetch", { url: `https://apps.example.com/${i}`, prompt: null, pattern: null })),
  done("delegation", { toolName: "Agent", description: "Два помощника проверили статьи", output: "", childRows: null, startedAt: now - 180e3 }),
  reply("Нашёл. ChatGPT только что переделали: внизу вкладки, а список чатов открывается сбоку."),
  done("file-change", { change: { path: "/demo/list.fig", kind: "add", movePath: null, diff: null, diffStats: { added: 40, removed: 0 } } }),
  done("file-change", { change: { path: "/demo/chat.fig", kind: "update", movePath: null, diff: null, diffStats: { added: 12, removed: 3 } } }),
  reply("Рисую первые экраны и сразу проверяю их на снимках."));
rows.push(command("Рисует список тредов в Figma", "pending"));
rows.findLast((r) => r.role === "user").startedAt = now - 252e3;
let tag = 0;
const windowSize = 24;
const cursor = (index) => index <= 0 ? null : { anchorSeq: rows[index].sourceSeqStart, anchorId: `a${index}` };
const page = (start, end, kind) => ({ rows: structuredClone(rows.slice(start, end)), contextBoundarySeq: null, completedTurnDisplay: "flat", activePromptMode: null, activeThinking: null, activeWorkflows: [],
  activeBackgroundCommands: [], pendingSteers: [], pendingTodos: null, extensionStates: {}, providerCommands: null, sessionOptions: null, modelFallback: null, maxSeq: seq, tag: `tag-${tag}`,
  timelinePage: { kind, returnedSegmentCount: 1, olderCursor: cursor(start), historySnapshot: "s", olderRowsSourceSeqEnd: start > 0 ? rows[start - 1].sourceSeqEnd : null } });
const latest = () => page(Math.max(0, rows.length - windowSize), rows.length, "latest");
const history = new Map([["tag-0", latest()]]);

function encode(text) {
  const body = Buffer.from(text);
  const head = body.length < 126 ? Buffer.from([0x81, body.length]) : body.length < 65536 ? Buffer.from([0x81, 126, body.length >> 8, body.length & 255])
    : (() => { const b = Buffer.alloc(10); b[0] = 0x81; b[1] = 127; b.writeBigUInt64BE(BigInt(body.length), 2); return b; })();
  return Buffer.concat([head, body]);
}
const send = (socket, message) => socket.write(encode(JSON.stringify(message)));
const target = { kind: "thread-timeline", threadId: "thr_live", segmentLimit: 8, deferContent: true };

// Дельта из сравнения окон: строки меняются через set, порядок задаётся отрезками старых строк.
function diff(before, after) {
  const index = new Map(before.rows.map((r, i) => [r.id, i]));
  const upsertRows = after.rows.filter((r) => !index.has(r.id));
  const patchRows = after.rows.flatMap((r) => {
    const old = index.has(r.id) ? before.rows[index.get(r.id)] : null;
    if (!old) return [];
    const ops = Object.keys(r).filter((k) => JSON.stringify(r[k]) !== JSON.stringify(old[k])).map((k) =>
      typeof r[k] === "string" && typeof old[k] === "string" && old[k] && r[k].startsWith(old[k]) ? ["append", [k], r[k].slice(old[k].length)] : ["set", [k], r[k]]);
    return ops.length ? [{ id: r.id, ops }] : [];
  });
  return { maxSeq: after.maxSeq, tag: after.tag, delta: { afterTag: before.tag, upsertRows, patchRows, rowOrder: after.rows.map((r) => index.has(r.id) ? [index.get(r.id), 1] : r.id), fields: { timelinePage: after.timelinePage } } };
}
function publish() {
  tag += 1;
  const window = latest();
  history.set(window.tag, window);
  if (history.size > 200) history.delete(history.keys().next().value);
  for (const client of sockets) catchUp(client);
}
function catchUp(client) {
  if (!client.watching || client.hidden || client.tag === null) return;
  const window = latest();
  if (client.tag === window.tag) return;
  const before = history.get(client.tag);
  send(client.socket, { type: "thread-timeline", target, timeline: before ? diff(before, window) : window });
  client.tag = window.tag;
}
const extra = new Map();
const read = (count) => Array.from({ length: count }, (_, i) => Object.assign(command(`Читает файл ${i + 1}`, "completed", [{ type: "read", command: "cat", name: `${i}.swift`, path: `/demo/${i}.swift` }]), { command: "cat" }));
const story = (id, ...list) => extra.set(id, list.map((r) => ({ ...r, threadId: id })));
story("thr_ask", user("Посмотри, что можно мержить"), ...read(14), command("Запустил тесты"), reply("Оба PR чистые, тесты проходят. Осталось выбрать момент."));
story("thr_trip", user("Собери маршрут"), reply("Маршрут готов, вот карта:\n\n![Карта](/demo/map.png)\n\nОсталось два вопроса."));
story("thr_perm", user("Собери и проверь на симуляторе"), done("file-change", { change: { path: "/demo/a.swift", kind: "update", movePath: null, diff: null, diffStats: { added: 4, removed: 1 } } }), reply("Чтобы собрать проект заново, нужно удалить старую сборку."));
story("thr_plan", user("Составь план экрана чата"), ...read(9));
story("thr_vlog", user("Собери влог"), ...read(3), reply("Начало влога.\n\n" + Array.from({ length: 30 }, (_, i) => `Сцена ${i + 1}. Едем по серпантину и снимаем из окна, пока не стемнеет.`).join("\n\n") + "\n\nКонец влога."));
const changed = () => { for (const client of sockets) send(client.socket, { type: "changed", entity: "thread", changes: ["status-changed"] }); };
const setIdle = (id) => { Object.assign(threads.find((t) => t.id === id), { status: "idle", runtime: { displayStatus: "idle" }, latestAttentionAt: Date.now() }); changed(); };
// Подсказки ответов: первая просьба запускает подготовку, готовое приходит сигналом, как у настоящего плагина.
const hints = { thr_vlog: "Сделай покороче", thr_live: "Покажи варианты со списком и чатом рядом, а потом соберём лучший из них в Figma" };
const suggestions = new Map();
const suggest = (method, { threadId, generationId }) => {
  const idle = { threadId, generationId: null, status: "idle", suggestion: null };
  const signal = () => { for (const client of sockets) send(client.socket, { type: "plugin-signal", pluginId: "composer-predictions", channel: "prediction-changed", payload: { threadId } }); };
  const state = suggestions.get(threadId);
  if (method === "dismiss" && state?.generationId === generationId) { Object.assign(state, { status: "dismissed", suggestion: null }); answers.push({ dismissed: threadId }); signal(); }
  if (method === "ensure" && !state && hints[threadId]) {
    const next = { threadId, generationId: randomUUID(), status: "generating", suggestion: null };
    suggestions.set(threadId, next);
    setTimeout(() => { Object.assign(next, { status: "ready", suggestion: hints[threadId] }); signal(); }, 1500);
  }
  return suggestions.get(threadId) ?? idle;
};
const phrases = ["Проверяю следующий шаг. ", "Лента идёт дельтами, ", "текст дописывается по кусочкам, ", "а прокрутка остаётся на месте. ", "Осталось сверить итог.\n\n"];
let step = 1;
setInterval(() => {
  if (offline || quiet || ![...sockets].some((c) => c.watching)) return;
  const phase = step % 24;
  if (phase === 0) rows.push(command("Рисует список тредов в Figma", "pending"));
  else if (phase === 5) { seq += 1; const last = rows.at(-1); Object.assign(last, { status: "completed", exitCode: 0, sourceSeqEnd: seq }); }
  else if (phase === 6) rows.push(reply("Шаг " + (Math.floor(step / 24) + 1) + ". "));
  else if (phase > 6 && phase < 20) { seq += 1; const last = rows.at(-1); last.text += phrases[phase % phrases.length]; last.sourceSeqEnd = seq; }
  else { step += 1; return; }
  step += 1;
  publish();
}, 400);

const json = (res, status, body) => { res.writeHead(status, { "content-type": "application/json" }); res.end(JSON.stringify(body)); };
const html = (res, status) => { res.writeHead(status, { "content-type": "text/html; charset=utf-8" }); res.end("<html>Войдите в bb</html>"); };
const authorized = (req) => cookie !== null && (req.headers.cookie ?? "").split("; ").includes(`bb=${cookie}`);
const dropSockets = () => { for (const c of sockets) c.socket.destroy(); };

if (cards) extra.set("thr_cards", [user("Покажи, что получилось"), done("image-view", { path: "/demo/screen.png" }), reply(readFileSync(`${cards}/answer.md`, "utf8"))].map((r) => ({ ...r, threadId: "thr_cards" })));

const server = createServer(async (req, res) => {
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const bytes = Buffer.concat(chunks);
  const isForm = (req.headers["content-type"] ?? "").startsWith("multipart/form-data");
  const body = isForm ? "" : bytes.toString();
  const url = new URL(req.url, "http://x");
  if (!url.pathname.startsWith("/mock/")) console.log(req.method, req.headers.host, url.pathname + url.search);
  // Пуш в симулятор в том виде, в каком его шлёт Server/push-relay: /mock/push-turn-finished-<симулятор>-<тред>. Тихие simctl не умеет.
  const push = url.pathname.match(/^\/mock\/push-(turn-finished|pending-interaction)-([\w-]+)-(thr_\w+)$/u);
  if (push) {
    const [, kind, device, threadId] = push;
    const aps = { alert: { title: threads.find((t) => t.id === threadId).title, body: kind === "turn-finished" ? "Агент закончил" : "Агент ждёт ответа" }, sound: "default", "thread-id": threadId, "mutable-content": 1 };
    // simctl не запускает расширение уведомлений. С PUSH_OUTBOX пуш ложится в файл, а отправляет его через Apple посредник.
    const outbox = process.env.PUSH_OUTBOX;
    const to = JSON.stringify(answers).match(/apns:[\w.]+:[0-9a-f]+/gu)?.at(-1);
    if (outbox) appendFileSync(outbox, JSON.stringify({ to, title: aps.alert.title, body: aps.alert.body, sound: "default", data: { kind, threadId } }) + "\n");
    else execFileSync("xcrun", ["simctl", "push", device, process.env.BUNDLE_ID ?? "SoloSystems.BBApp", "-"], { input: JSON.stringify({ kind, threadId, aps }) });
    return json(res, 200, {});
  }
  // /mock/ask-decision-<тред>, /mock/ask-long-<тред>: агент остановился на вопросе. /mock/unask-<тред>: ответили с компьютера.
  const ask = url.pathname.match(/^\/mock\/(ask-decision|ask-long|unask)-(thr_\w+)$/u);
  if (ask) {
    const [, what, threadId] = ask;
    if (what === "unask") interactions.delete(threadId); else interactions.set(threadId, question[what.slice(4)](threadId));
    Object.assign(threads.find((t) => t.id === threadId), { hasPendingInteraction: what !== "unask" });
    changed();
    return json(res, 200, {});
  }
  // /mock/slow-3000: каждый ответ bb идёт три секунды, как при плохой связи. /mock/slow-0 возвращает как было.
  const slow = url.pathname.match(/^\/mock\/slow-(\d+)$/u);
  if (slow) { delay = Number(slow[1]); return json(res, 200, {}); }
  const theme = url.pathname.match(/^\/mock\/theme-(dark|light)-([\w-]+)$/u);
  if (theme) { execFileSync("xcrun", ["simctl", "ui", theme[2], "appearance", theme[1]]); return json(res, 200, {}); }
  switch (url.pathname) {
    case "/mock/revoke": credential = null; cookie = null; dropSockets(); return json(res, 200, {});
    case "/mock/expire": cookie = null; dropSockets(); return json(res, 200, {});
    case "/mock/drop": dropSockets(); return json(res, 200, {});
    case "/mock/brief-new": case "/mock/brief-old": case "/mock/brief-none": briefKind = url.pathname.split("-").at(-1); return json(res, 200, {});
    case "/mock/offline": offline = true; dropSockets(); return json(res, 200, {});
    case "/mock/online": offline = false; return json(res, 200, {});
    // Сообщение дойдёт, а ответ на него потеряется.
    case "/mock/talk": quiet = false; return json(res, 200, {});
    case "/mock/swallow": swallow = true; return json(res, 200, {});
    // Агент доделал ход и замолчал.
    case "/mock/quiet": { quiet = true; const last = rows.at(-1); if (last.kind === "work") Object.assign(last, { status: "completed", exitCode: 0 }); seq += 1; rows.push(reply("Готово: **шесть экранов списка и шесть экранов чата**. Варианты отличаются устройством, а не цветом.\n\n| Вариант | Что первое на экране |\n| --- | --- |\n| A | Новый тред и кто ждёт ответа |\n| B | Весь список со статусами |\n| C | Микрофон, список в шторке |\n\nЯ бы взял B: все треды видно сразу, а новый начинается из того же экрана.")); setIdle("thr_live"); publish(); return json(res, 200, {}); }
    // Длинный ход: много шагов и ответов сразу, чтобы проверить, как он сворачивается.
    case "/mock/long": for (let i = 0; i < 12; i += 1) rows.push(command(`Длинный шаг ${i + 1}`), reply(`Длинный ответ ${i + 1}. ` + "Текст в несколько строк, чтобы лента выросла на пару экранов. ".repeat(1 + (i % 4)))); publish(); return json(res, 200, {});
    // Сообщение, которому назначили время.
    case "/mock/schedule": queued.set("thr_live", [...(queued.get("thr_live") ?? []), { id: "q_later", threadId: "thr_live", content: [{ type: "text", text: "Проверь сборку утром", mentions: [] }],
      state: "scheduled", sendAt: Date.now() + 86400e3, editable: true, createdAt: Date.now(), updatedAt: Date.now() }]); changed(); return json(res, 200, {});
    // Длинный ответ пришёл, пока телефон показывает список.
    case "/mock/report": { seq += 1; rows.push(reply("Начало отчёта.\n\n" + Array.from({ length: 30 }, (_, i) => `Абзац ${i + 1}. Текст в несколько строк, чтобы отчёт занял пару экранов.`).join("\n\n") + "\n\nКонец отчёта.")); setIdle("thr_live"); publish(); return json(res, 200, {}); }
    case "/mock/finish": { seq += 1; rows.push(reply(`Итог ${finals += 1}. Всё готово.`)); setIdle("thr_live"); publish(); return json(res, 200, {}); }
    case "/mock/burst": for (let i = 0; i < 40; i += 1) rows.push(reply(`Пропущенное сообщение ${i + 1}`)); tag += 1; history.clear(); history.set(`tag-${tag}`, latest()); return json(res, 200, {});
    // Всё из архива, кроме того, что лежало там с начала, возвращается в список.
    case "/mock/restore": for (const t of threads) if (!t.id.startsWith("thr_arch")) t.archivedAt = null; changed(); return json(res, 200, {});
    case "/mock/state": return json(res, 200, { archived: threads.filter((t) => t.archivedAt != null).map((t) => t.id), sessionsOpened, clients: [...sockets].map((c) => ({ tag: c.tag, watching: c.watching, hidden: c.hidden })), tag, last: rows.at(-1).text ?? rows.at(-1).description, rows: rows.length, received, answers, uploads: [...uploads].map(([path, file]) => ({ path, name: file.name, type: file.type, size: file.data.length })) });
    case "/api/connect/redeem-machine": {
      console.log(body);
      if (JSON.parse(body).code !== "ABCD-EFGH") return json(res, 410, { error: "expired" });
      credential = randomUUID();
      return json(res, 200, { credential, machineId: "machine_demo", serverUrl: `http://demo.${req.headers.host}` });
    }
    case "/api/connect/desktop-session": {
      if (credential === null || req.headers["x-bb-connect-machine"] !== credential) return html(res, 401);
      cookie = randomUUID(); sessionsOpened += 1;
      return json(res, 200, { cookie: { name: "bb", value: cookie, domain: req.headers.host.split(":")[0], expiresAt: Date.now() + 3600e3 } });
    }
  }
  if (!authorized(req)) return html(res, 200);
  if (offline) return html(res, 503);
  if (delay > 0) await new Promise((done) => setTimeout(done, delay));
  const input = body ? JSON.parse(body) : null;
  const text = input?.input?.find((item) => item.type === "text")?.text ?? "";
  const files = (input?.input ?? []).filter((item) => item.type !== "text");
  const attachments = files.length === 0 ? null : { webImages: 0, localImages: files.filter((f) => f.type === "localImage").length, localFiles: files.filter((f) => f.type === "localFile").length, imageUrls: [],
    localImagePaths: files.filter((f) => f.type === "localImage").map((f) => f.path), localFilePaths: files.filter((f) => f.type === "localFile").map((f) => f.path), localFileDetails: files.filter((f) => f.type === "localFile").map((f) => ({ path: f.path, name: f.name, sizeBytes: f.sizeBytes ?? null })) };
  if (isForm) {
    // Одно поле file, как у настоящего сервера.
    const head = bytes.indexOf("\r\n\r\n");
    const info = bytes.subarray(0, head).toString();
    const data = bytes.subarray(head + 4, bytes.lastIndexOf("\r\n--"));
    const name = info.match(/filename="([^"]*)"/u)?.[1]; const type = info.match(/Content-Type: (.*)/u)?.[1].trim();
    if (!info.includes('name="file"') || !name) return json(res, 400, { code: "invalid_request" });
    if (url.pathname === "/api/v1/system/voice-transcription") { answers.push({ voice: data.length, type }); return json(res, 200, { text: "Проверь ещё тёмную тему" }); }
    const project = url.pathname.match(/^\/api\/v1\/projects\/([^/]+)\/attachments$/u)?.[1];
    if (!project) return json(res, 404, { code: "not_found" });
    const path = `${uploads.size + 1}-${name}`;
    uploads.set(path, { name, type, data });
    return json(res, 201, { type: type.startsWith("image/") ? "localImage" : "localFile", sourceProjectId: project, path, name, mimeType: type, sizeBytes: data.length });
  }
  if (/^\/api\/v1\/projects\/[^/]+\/attachments\/content$/u.test(url.pathname)) {
    const file = uploads.get(url.searchParams.get("path"));
    if (!file) return json(res, 404, { code: "not_found" });
    res.writeHead(200, { "content-type": file.type }); return res.end(file.data);
  }
  if (url.pathname.includes("/host-files/")) { res.writeHead(200, { "content-type": "image/png" }); return res.end(Buffer.from(square(217, 119, 87).split(",")[1], "base64")); }
  const settle = (threadId, answer) => {
    answers.push({ threadId, answer }); interactions.delete(threadId);
    Object.assign(threads.find((t) => t.id === threadId), { hasPendingInteraction: false, ...working, latestAttentionAt: Date.now() });
    changed();
  };
  if (url.pathname === "/api/v1/plugins/ask-owner/http/image") {
    const id = url.searchParams.get("id"), picture = pictures.get(id);
    if (!picture) return json(res, 404, { ok: false, error: "image not found" });
    if (id === "img_flaky" && isFlaky) { isFlaky = false; return json(res, 500, { ok: false, error: "try again" }); }
    res.writeHead(200, { "content-type": "image/png" }); return res.end(png(...picture));
  }
  if (url.pathname === "/api/v1/plugins/ask-owner/http/answer") {
    if (req.headers.origin !== `http://${req.headers.host}`) return json(res, 403, { ok: false, error: "owner only" });
    const decision = decisions.find((d) => d.id === input.id && d.status === "open");
    if (decision && !input.card) {
      if (input.answer.answers.length !== decision.ask.questions.length) return json(res, 400, { ok: false, error: "bad answer" });
      answers.push({ decision: input.id, answer: input.answer }); Object.assign(decision, { status: "answered", answer: input.answer, answeredAt: Date.now() });
      return json(res, 200, { ok: true });
    }
    const threadId = [...interactions].find(([, i]) => i.payload.data?.id === input.id)?.[0];
    if (!threadId || input.answer.answers.length !== interactions.get(threadId).payload.data.ask.questions.length) return json(res, 400, { ok: false, error: "bad answer" });
    settle(threadId, input.answer);
    return json(res, 200, { ok: true });
  }
  if (cards) {
    const asset = url.pathname.match(/^\/api\/v1\/plugin-app-assets\/\w+\/(app\.(?:js|css))$/u)?.[1];
    if (asset) { res.writeHead(200, { "content-type": asset.endsWith("js") ? "text/javascript" : "text/css" }); return res.end(readFileSync(`${cards}/${asset}`)); }
    const known = replies.get(replyKey(req.method, url.pathname + url.search, body));
    if (known !== undefined) { res.writeHead(200, { "content-type": "application/json" }); return res.end(known); }
    if (url.pathname === "/api/v1/threads/thr_cards/conversation-outline") return json(res, 200, { items: (extra.get("thr_cards") ?? []).map((r) => ({ id: r.id, role: r.role })) });
    if (url.pathname === "/api/v1/environments/env_1/files/docs/weekly.md") { res.writeHead(200, { "content-type": "text/markdown" }); return res.end("# Активность\n\n| Неделя | Веб |\n| --- | --- |\n| Н1 | 820 |\n"); }
  }
  const hint = url.pathname.match(/^\/api\/v1\/plugins\/composer-predictions\/rpc\/(get|ensure|dismiss)$/u)?.[1];
  if (hint) return json(res, 200, { ok: true, result: suggest(hint, input) });
  const plugin = url.pathname.match(/^\/api\/v1\/plugins\/(today|ask-owner|tasks|usage-pace|widgets)\/rpc\/([A-Za-z]+)$/u);
  if (plugin) {
    const result = pages[`${plugin[1]}/${plugin[2]}`]?.(input);
    return result === undefined ? json(res, 404, { ok: false, error: { code: "not_found", message: plugin[2] } }) : json(res, 200, { ok: true, result });
  }
  if (url.pathname === "/api/v1/system/execution-options") {
    const models = catalogs[url.searchParams.get("providerId")] ?? [];
    return json(res, 200, { providers: agents, permissionCeiling: "full", models, selectedOnlyModels: [], modelLoadError: models.length ? null : { code: "missing_executable" } });
  }
  const chosen = url.pathname.match(/^\/api\/v1\/(threads|projects)\/([^/]+)\/(default-execution-options|new-thread-execution)$/u);
  if (chosen?.[3] === "new-thread-execution") return json(res, 200, { providerId: usual.providerId, model: usual.model });
  if (chosen) {
    const { providerId, ...execution } = executions.get(chosen[2]) ?? usual;
    // В «Влоге» ещё не было тредов.
    if (chosen[2] === "proj_vlog" && !executions.has("proj_vlog")) return json(res, 200, null);
    return json(res, 200, chosen[1] === "threads" ? { ...execution, source: "client/turn/requested" } : { providerId, ...execution });
  }
  const [, id, action, item, verb] = url.pathname.match(/^\/api\/v1\/threads\/([^/]+)\/([^/]+)(?:\/([^/]+))?(?:\/([^/]+))?$/u) ?? [];
  if (url.pathname === "/api/v1/threads" && req.method === "POST") {
    const created = thread(`thr_new${threads.length}`, text.slice(0, 60), { projectId: input.projectId, latestAttentionAt: Date.now(), createdAt: Date.now(), ...working, providerId: input.providerId ?? usual.providerId });
    remember(input.projectId, input); remember(created.id, input);
    threads.push(created); received.push(text); answers.push({ thread: created.id, project: input.projectId }); extra.set(created.id, [{ ...user(text), threadId: created.id }]);
    changed();
    return json(res, 200, created);
  }
  if (url.pathname === "/api/v1/threads") return json(res, 200, threads.filter((t) => (t.archivedAt != null) === (url.searchParams.get("archived") === "true")));
  if (url.pathname === "/api/v1/threads/search") {
    const q = url.searchParams.get("query").toLowerCase();
    const group = (archived) => {
      const results = threads.filter((t) => (t.archivedAt != null) === archived).flatMap((t) => {
        const matches = [];
        if (t.title.toLowerCase().includes(q)) matches.push({ sourceKind: "title", text: t.title, highlightRanges: [], sourceSeq: null });
        if (said[t.id]?.toLowerCase().includes(q)) matches.push({ sourceKind: "user_message", text: said[t.id], highlightRanges: [], sourceSeq: 1 });
        return matches.length ? [{ thread: t, matches }] : [];
      });
      return { total: results.length, totalCapped: false, results };
    };
    return json(res, 200, { active: group(false), archived: group(true) });
  }
  if (url.pathname === "/api/v1/hosts") return json(res, 200, machines);
  if (/^\/api\/v1\/hosts\/host_vps\/directory$/u.test(url.pathname)) {
    const directory = url.searchParams.get("path") ?? "/home/demo";
    if (!disk.has(directory)) return json(res, 502, { code: "ENOENT", message: directory, retryable: false });
    const entries = [...disk].filter((p) => p.slice(0, p.lastIndexOf("/")) === directory).sort().map((path) => ({ kind: "directory", name: path.split("/").at(-1), path }));
    return json(res, 200, { directory, parent: directory.slice(0, directory.lastIndexOf("/")) || null, entries, roots: ["/"] });
  }
  if (url.pathname === "/api/v1/files/mkdir" && req.method === "POST") {
    if (disk.has(input.path)) return json(res, 502, { code: "EEXIST", message: input.path, retryable: false });
    disk.add(input.path); answers.push({ mkdir: input.path });
    return json(res, 200, { ok: true });
  }
  if (url.pathname === "/api/v1/projects" && req.method === "POST") {
    const { hostId, path } = input.source;
    const taken = projects.find((p) => p.sources.some((s) => s.hostId === hostId && s.path === path));
    if (taken) return json(res, 200, taken);
    const created = { id: `proj_new${projects.length}`, name: input.name, kind: "standard", sources: [{ type: "local_path", hostId, path }] };
    projects.push(created); answers.push({ project: input.name, path });
    changed();
    return json(res, 201, created);
  }
  if (url.pathname === "/api/v1/projects") return json(res, 200, projects.filter((p) => p.kind !== "personal" || url.searchParams.get("includePersonal") === "true"));
  if (url.pathname.startsWith("/api/v1/plugins/push-notifications/rpc/")) {
    const method = url.pathname.split("/").at(-1);
    answers.push({ [method]: input });
    return json(res, 200, { ok: true, result: method === "pushSubscriptions.add" ? { id: "push_1", created: true } : { ok: true } });
  }
  if (url.pathname.startsWith("/api/v1/plugins/project-folders/rpc/")) return json(res, 200, { ok: true, result: { layout_get: layout, icons_get: icons, activity_get: {}, detect_warm: null, detect: detect(input?.text ?? "") }[url.pathname.split("/").at(-1)] });
  const single = url.pathname.match(/^\/api\/v1\/threads\/([^/]+)$/u)?.[1];
  if (single && req.method === "GET") { const one = threads.find((t) => t.id === single); return one ? json(res, 200, { ...one, canEditMessages: true }) : json(res, 404, { code: "thread_not_found" }); }
  const found = threads.find((t) => t.id === id);
  if (found && req.method !== "GET") {
    if (action === "interactions") {
      if (!interactions.has(id)) return json(res, 409, { code: "interaction_not_pending" });
      // На формы плагинов отвечают через respond, на остальное через resolve, иначе настоящий сервер откажет.
      if (verb !== "cancel" && verb !== (interactions.get(id).payload.kind === "plugin" ? "respond" : "resolve")) return json(res, 409, { code: "invalid_request" });
      settle(id, verb === "cancel" ? "cancel" : input);
      return json(res, 200, {});
    }
    if (action === "send" && interactions.has(id)) return json(res, 409, { code: "awaiting_user_interaction" });
    if (action === "send" && found.archivedAt != null) return json(res, 409, { code: "thread_not_writable", message: "Thread is archived", details: { reason: "archived", archivedAt: found.archivedAt, threadStatus: found.status } });
    if (action === "send") {
      const key = req.headers["idempotency-key"];
      if (!keys.has(key)) {
        received.push(text); remember(id, input);
        if (input.mode === "steer-if-active") answers.push({ threadId: id, steer: text });
        if (id === "thr_live" && found.status === "active") {
          const message = { id: `q${keys.size}`, threadId: id, content: input.input, state: "queued", sendAt: null, editable: true, createdAt: Date.now(), updatedAt: Date.now() };
          queued.set(id, [...(queued.get(id) ?? []), message]);
          keys.set(key, { ok: true, delivery: "queued", queuedMessage: message });
        } else {
          const sent = { ...user(text), threadId: id, attachments };
          if (id === "thr_live") { rows.push(sent); quiet = false; step = 0; Object.assign(found, working); publish(); } else extra.set(id, [...(extra.get(id) ?? []), sent]);
          keys.set(key, { ok: true, delivery: "sent", messageSequence: seq });
        }
        changed();
      }
      if (swallow) { swallow = false; req.socket.destroy(); return; }
      return json(res, 200, keys.get(key));
    }
    if (action === "queued-messages") {
      const message = queued.get(id)?.find((m) => m.id === item);
      if (!message) return json(res, 404, { code: "invalid_request" });
      if (verb === "edit-hold") { answers.push({ hold: req.method, id: item }); return json(res, 200, { leaseMs: 120000 }); }
      if (req.method === "PATCH") {
        if (input.expectedUpdatedAt !== message.updatedAt) return json(res, 409, { code: "invalid_request" });
        Object.assign(message, { content: input.input, updatedAt: Date.now() }); answers.push({ saved: text }); changed();
        return json(res, 200, message);
      }
      if (message.state === "claimed") return json(res, 409, { code: "invalid_request" });
      const leave = () => { queued.set(id, (queued.get(id) ?? []).filter((m) => m !== message)); changed(); };
      if (verb !== "send") { leave(); return json(res, 200, { ok: true }); }
      answers.push({ sentNow: message.content[0].text, mode: input.mode });
      // Пока сообщение отправляется, bb ещё отдаёт его в очереди и сообщает, что она изменилась.
      Object.assign(message, { state: "claimed", editable: false });
      changed();
      setTimeout(() => { rows.push(user(message.content[0].text)); publish(); leave(); json(res, 200, { ok: true, delivery: "sent" }); }, 1000);
      return;
    }
    if (action === "edit-message") {
      const place = rows.findIndex((r) => r.role === "user" && r.sourceSeqStart === input.expectedRequestSequence);
      if (id !== "thr_live" || place < 0 || !input.operationId) return json(res, 409, { code: "invalid_request" });
      rows.splice(place); rows.push(user(text)); answers.push({ edited: text }); quiet = true; Object.assign(found, working); changed(); publish();
      return json(res, 200, { ok: true, operationId: input.operationId, requestSequence: seq });
    }
    if (action === "stop") { quiet = true; const last = rows.at(-1); if (last.kind === "work") Object.assign(last, { status: "interrupted" }); setIdle(id); publish(); }
    if (action === "read") found.lastReadAt = Date.now() + 5000;
    if (action === "unread") found.lastReadAt = 0;
    if (action === "pin") Object.assign(found, { pinnedAt: Date.now(), pinSortKey: "V" });
    if (action === "unpin") found.pinnedAt = null;
    if (action === "archive-all") found.archivedAt = Date.now();
    if (action === "unarchive") found.archivedAt = null;
    changed();
    return json(res, 200, { ok: true });
  }
  if (action === "queued-messages") return json(res, 200, queued.get(id) ?? []);
  if (action === "interactions") return json(res, 200, interactions.has(id) ? [interactions.get(id)] : []);
  if (url.pathname === "/api/v1/threads/thr_live/timeline") {
    const before = url.searchParams.get("beforeAnchorSeq");
    const known = history.get(url.searchParams.get("afterTag"));
    if (before === null) return json(res, 200, known ? diff(known, latest()) : latest());
    const end = rows.findIndex((r) => r.sourceSeqStart === Number(before));
    return end < 0 ? json(res, 400, { code: "invalid_request" }) : json(res, 200, page(Math.max(0, end - 9), end, "older"));
  }
  if (/^\/api\/v1\/threads\/[^/]+\/timeline$/u.test(url.pathname)) return json(res, 200, { ...latest(), rows: extra.get(id) ?? [rows[0], rows[2]], tag: `static-${(extra.get(id) ?? []).length}`, maxSeq: Math.max(3, ...(extra.get(id) ?? []).map((r) => r.sourceSeqEnd)), timelinePage: { kind: "latest", olderCursor: null, historySnapshot: "s", olderRowsSourceSeqEnd: null } });
  return json(res, 404, { code: "not_found" });
});

server.on("upgrade", (req, socket) => {
  // Отказ тоже может прийти в уже закрытое соединение: без обработчика весь шлюз падает.
  socket.on("error", () => {});
  if (!authorized(req) || offline) { socket.end("HTTP/1.1 401 Unauthorized\r\ncontent-length: 0\r\n\r\n"); return; }
  const accept = createHash("sha1").update(req.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
  socket.write(`HTTP/1.1 101 Switching Protocols\r\nupgrade: websocket\r\nconnection: Upgrade\r\nsec-websocket-accept: ${accept}\r\n\r\n`);
  const client = { socket, watching: false, hidden: false, tag: null };
  sockets.add(client);
  let buffer = Buffer.alloc(0);
  socket.on("data", (chunk) => {
    buffer = Buffer.concat([buffer, chunk]);
    while (buffer.length >= 6) {
      let length = buffer[1] & 127; let offset = 2;
      if (length === 126) { length = buffer.readUInt16BE(2); offset = 4; }
      if (buffer.length < offset + 4 + length) return;
      const opcode = buffer[0] & 15; const mask = buffer.subarray(offset, offset + 4);
      const data = Buffer.from(buffer.subarray(offset + 4, offset + 4 + length)).map((b, i) => b ^ mask[i % 4]);
      buffer = buffer.subarray(offset + 4 + length);
      if (opcode === 8) { socket.end(); return; }
      if (opcode !== 1) continue;
      const message = JSON.parse(data.toString());
      if (message.type === "ping") send(socket, { type: "pong" });
      if (message.type === "visibility") { client.hidden = !message.visible; catchUp(client); }
      const targets = message.targets ?? (message.target ? [message.target] : []);
      if (targets.some((t) => t.threadId === "thr_live")) {
        client.watching = message.type === "subscribe";
        const key = message.timelineTags?.["thread-timeline:thr_live:8:deferred"];
        if (key !== undefined) client.tag = key;
        catchUp(client);
      }
    }
  });
  socket.on("close", () => sockets.delete(client));
  socket.on("error", () => sockets.delete(client));
});
server.listen(port, "127.0.0.1", () => console.log(`http://demo.localhost:${port}, код ABCD-EFGH`));
