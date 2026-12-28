// Эталоны для тестов ленты: синтетические данные прогоняются через настоящий код bb.
// Запуск: node BBAppTests/Tools/generate-fixtures.mjs <путь к исходникам bb>
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const repo = process.argv[2];
const work = mkdtempSync(join(tmpdir(), "bb-fixtures-"));
const read = (path) => readFileSync(join(repo, path), "utf8");
const contract = read("packages/server-contract/src/api/threads.ts");
const keys = (name) => contract.match(new RegExp(`export const ${name} = \\[[^\\]]*\\]`, "u"))[0];
const withoutImports = (source) => source.replace(/^import[\s\S]*?from "[^"]+";$/gmu, "");
const load = async (name, source) => {
  const path = join(work, name);
  writeFileSync(path, source);
  return import(pathToFileURL(path).href);
};
const delta = await load("delta.ts", [keys("THREAD_TIMELINE_WINDOW_FIELD_KEYS"), keys("TIMELINE_PAGE_FIELD_KEYS"),
  withoutImports(read("packages/server-contract/src/thread-timeline-delta.ts"))].join(";\n"));
const merge = await load("merge.ts", "const isOptimisticTimelineRowId = (id: string) => id.startsWith('optimistic');\n"
  + withoutImports(read("packages/client-core/src/timeline/timeline-merge.ts")));

let seed = 20261226;
const random = () => {
  seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};
const int = (n) => Math.floor(random() * n);
const chance = (p) => random() < p;
const words = ["лента", "сборка", "тест", "👩🏽‍💻", "\"кавычки\"", "a\nb", "é", "дельта", "0.5", "готово"];
const text = () => Array.from({ length: 1 + int(4) }, () => words[int(words.length)]).join(" ");
const clone = (value) => JSON.parse(JSON.stringify(value));

function makeRow(id, seq) {
  const base = { id, threadId: "thr_test", turnId: chance(0.2) ? null : "turn", sourceSeqStart: seq, sourceSeqEnd: seq, startedAt: seq * 10, createdAt: seq * 10 + 0.5 };
  switch (int(5)) {
    case 0: return { ...base, kind: "conversation", role: "assistant", messageSeq: seq, text: text(), attachments: null, turnRequest: null };
    case 1: return { ...base, kind: "conversation", role: "user", messageSeq: seq, text: text(), attachments: null, turnRequest: { isGrouped: false, kind: "message", status: "accepted" } };
    case 2: return { ...base, kind: "work", workKind: "command", status: "pending", command: "ls", output: "", exitCode: null, activityIntents: [] };
    case 3: return { ...base, kind: "turn", summaryCount: 1, children: [{ ...base, id: `${id}-c0`, kind: "conversation", role: "assistant", text: text() }] };
    default: return { ...base, kind: "hologram", payload: { nested: [1, 2, { deep: text() }] } };
  }
}

function mutate(row, seq) {
  const next = clone(row);
  next.sourceSeqEnd = seq;
  if ("text" in next) next.text = chance(0.7) ? next.text + text() : text();
  if (next.workKind === "command") {
    next.output += text();
    next.activityIntents.push({ type: "read", command: "cat", name: text(), path: null });
    if (chance(0.4)) Object.assign(next, { status: "completed", exitCode: 0, contentDeferred: true });
    else delete next.contentDeferred;
  }
  if (next.children) {
    next.children.push({ ...next.children[0], id: `${next.id}-c${seq}`, text: text() });
    next.summaryCount = next.children.length;
    if (chance(0.2)) next.children = next.children.slice(1);
  }
  if (next.payload) next.payload.nested[2].deep += chance(0.5) ? "!" : "";
  return next;
}

function scenario() {
  const log = [];
  let seq = 0;
  let tag = 0;
  let boundary = null;
  let windowSize = 4 + int(4);
  const add = () => { seq += 1 + int(3); log.push(makeRow(`row-${seq}`, seq)); };
  for (let i = 0; i < 12; i += 1) add();
  const cursor = (index) => index <= 0 ? null : { anchorSeq: log[index].sourceSeqStart, anchorId: `anchor-${log[index].id}` };
  let updated = [];
  const windowAt = () => {
    const start = Math.max(0, log.length - windowSize);
    const older = log.slice(0, start);
    return clone({
      rows: log.slice(start), contextBoundarySeq: boundary, completedTurnDisplay: "flat", activePromptMode: null,
      activeThinking: chance(0.5) ? { startedAt: seq } : null, activeWorkflows: [], activeBackgroundCommands: [], pendingSteers: [],
      pendingTodos: chance(0.5) ? { items: [text()] } : null, extensionStates: {}, providerCommands: null, sessionOptions: null, modelFallback: null,
      ...(chance(0.5) ? { contextWindowUsage: { used: int(1000) } } : {}), futureField: { kept: true },
      maxSeq: seq, tag: `tag-${tag}`,
      timelinePage: { kind: "latest", returnedSegmentCount: log.length - start, olderCursor: cursor(start), historySnapshot: "snapshot",
        olderRowsSourceSeqEnd: older.length ? Math.max(...older.map((row) => row.sourceSeqEnd)) : null,
        ...(updated.length ? { olderRowUpdates: updated } : {}) },
    });
  };
  let current = windowAt();
  const surface = (window) => merge.resolveLoadedTimelineSurfaceKey("x", window);
  let loaded = merge.buildLoadedTimelineState({ historySnapshot: "snapshot", latestWindowEndSequence: current.maxSeq, latestRows: current.rows, olderCursor: current.timelinePage.olderCursor, surfaceKey: surface(current) });
  const view = () => ({ rows: clone(loaded.rows), olderCursor: loaded.olderCursor, windowEnd: loaded.latestWindowEndSequence });
  const result = { initial: current, steps: [] };
  for (let step = 0; step < 14; step += 1) {
    if (loaded.olderCursor && chance(0.3)) {
      const before = loaded.olderCursor;
      const end = log.findIndex((row) => row.sourceSeqStart === before.anchorSeq);
      const start = Math.max(0, end - 3);
      const page = clone({ ...current, rows: log.slice(start, end), timelinePage: { ...current.timelinePage, kind: "older", olderCursor: cursor(start) } });
      loaded = merge.prependLoadedTimelinePage({ current: loaded, olderCursor: page.timelinePage.olderCursor, olderRows: page.rows });
      result.steps.push({ kind: "older", cursor: before, page, loaded: view() });
      continue;
    }
    const previousStart = Math.max(0, log.length - windowSize);
    updated = [];
    for (let i = 0; i < 1 + int(3); i += 1) {
      if (chance(0.5)) add();
      else {
        const index = chance(0.85) ? previousStart + int(log.length - previousStart) : int(log.length);
        seq += 1;
        log[index] = mutate(log[index], seq);
      }
    }
    if (chance(0.06)) for (let i = 0; i < 12; i += 1) add();
    if (chance(0.06)) boundary = seq;
    if (chance(0.15)) windowSize = 3 + int(6);
    const start = Math.max(0, log.length - windowSize);
    updated = log.slice(0, start).filter((row) => row.sourceSeqEnd > current.maxSeq);
    tag += 1;
    const next = windowAt();
    const message = clone(delta.computeThreadTimelineDelta(current, next));
    const applied = delta.applyThreadTimelineDelta(current, message);
    if (JSON.stringify(sorted(applied)) !== JSON.stringify(sorted(next))) throw new Error("эталон расходится сам с собой");
    current = next;
    loaded = merge.mergeLoadedTimelineWithLatest({ current: loaded, latestTimeline: current, surfaceKey: surface(current) });
    result.steps.push({ kind: "delta", message, window: current, loaded: view() });
  }
  return result;
}

function sorted(value) {
  if (Array.isArray(value)) return value.map(sorted);
  if (value === null || typeof value !== "object") return value;
  return Object.fromEntries(Object.keys(value).sort().map((key) => [key, sorted(value[key])]));
}

const scenarios = Array.from({ length: 14 }, scenario);
const out = join(dirname(fileURLToPath(import.meta.url)), "../Fixtures/timeline-scenarios.json");
writeFileSync(out, JSON.stringify(scenarios));
const steps = scenarios.flatMap((item) => item.steps);
console.log(`${scenarios.length} сценариев, дельт ${steps.filter((s) => s.kind === "delta").length}, старых страниц ${steps.filter((s) => s.kind === "older").length}`);
