// Собирает страницу карточек в ресурсы приложения. Результат лежит в git, поэтому сборке в Xcode Node не нужен.
import { readdir, readFile, writeFile } from "node:fs/promises";
import { build } from "esbuild";

const out = new URL("../BBApp/Resources/Cards/", import.meta.url);
const source = (name) => new URL(`src/${name}`, import.meta.url).pathname;
const common = {
  bundle: true,
  format: "esm",
  minify: true,
  jsx: "automatic",
  target: "safari26",
  define: { "process.env.NODE_ENV": '"production"' },
  legalComments: "eof",
  metafile: true,
};
const bundles = await Promise.all([
  build({ ...common, entryPoints: [source("main.tsx")], outfile: new URL("card.js", out).pathname, external: ["./agentic.js", "./mermaid.js"] }),
  build({ ...common, entryPoints: [source("agentic.ts")], outfile: new URL("agentic.js", out).pathname }),
  build({ ...common, entryPoints: [source("mermaid.ts")], outfile: new URL("mermaid.js", out).pathname }),
]);
const preflight = await readFile(new URL("node_modules/tailwindcss/preflight.css", import.meta.url), "utf8");
const [host, look] = await Promise.all(["host.css", "look.css"].map((name) => readFile(new URL(`src/${name}`, import.meta.url), "utf8")));
// Порядок слоёв как в bb: сброс стилей слабее классов плагина, а токены темы — сильнее всего.
await writeFile(new URL("card.css", out), `@layer theme, base, components, utilities;\n@layer base {\n${preflight}\n}\n${host}\n${look}`);

// Лицензии всего, что попало в сборку: файл едет внутри приложения вместе с кодом.
// ELK (EPL-2.0) уже собран внутри agentic-mermaid, поэтому в списке входных файлов его нет.
const folders = new Set(["node_modules/tailwindcss", "node_modules/elkjs"]);
for (const { metafile } of bundles) {
  for (const path of Object.keys(metafile.inputs)) {
    const folder = path.match(/^(?:.*\/)?node_modules\/(?:@[^/]+\/)?[^/]+/u)?.[0];
    if (folder) folders.add(folder);
  }
}
const notices = new Map();
for (const folder of folders) {
  const root = new URL(`${folder}/`, import.meta.url);
  const { name, version, license, repository } = JSON.parse(await readFile(new URL("package.json", root), "utf8"));
  const files = await readdir(root);
  const texts = files.filter((file) => /^(licen[cs]e(?!s)|copying|notice|third_party_notices)/iu.test(file)).sort();
  if (files.includes("LICENSES")) texts.push(...(await readdir(new URL("LICENSES/", root))).sort().map((file) => `LICENSES/${file}`));
  const source = (typeof repository === "string" ? repository : repository?.url ?? "").replace(/^git\+/u, "").replace(/\.git$/u, "").replace(/^github:/u, "https://github.com/") || `https://www.npmjs.com/package/${name}`;
  const text = await Promise.all(texts.map((file) => readFile(new URL(file, root), "utf8")));
  // У некоторых пакетов лицензия только в README.
  const readme = text.length ? undefined : files.find((file) => /^readme/iu.test(file));
  const part = readme && (await readFile(new URL(readme, root), "utf8")).match(/^#+ licen[cs]e[\s\S]*/imu)?.[0];
  if (part) text.push(part);
  if (text.length === 0) console.warn(`Нет текста лицензии: ${name} (${license})`);
  notices.set(`${name} ${version}`, `${name} ${version}\nLicense: ${license ?? "see below"}\nSource: ${source}\n\n${text.map((part) => part.trim().replace(/\r\n/gu, "\n")).join("\n\n")}`.trim());
}
const bb = await readFile(new URL("../Licenses/bb.txt", import.meta.url), "utf8");
await writeFile(new URL("LICENSES.txt", out), [`Third-party code in these files.`, `bb\nLicense: MIT\nSource: https://github.com/get-bb/bb\n\n${bb.trim()}`,
  ...[...notices].sort(([a], [b]) => (a < b ? -1 : 1)).map(([, text]) => text)].join(`\n\n${"-".repeat(72)}\n\n`) + "\n");
