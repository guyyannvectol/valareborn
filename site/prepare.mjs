import { cp, mkdir, readFile, readdir, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import MarkdownIt from "markdown-it";
import hljs from "highlight.js/lib/core";
import bash from "highlight.js/lib/languages/bash";
import c from "highlight.js/lib/languages/c";
import javascript from "highlight.js/lib/languages/javascript";
import sql from "highlight.js/lib/languages/sql";

// This step transforms documentation inputs; the Vala exporter owns pages and routing.
const site = fileURLToPath(new URL(".", import.meta.url));
const [data, vapi] = process.argv.slice(2);
const manifest = await readFile(join(site, "chapters.tsv"), "utf8");
const md = new MarkdownIt();
const escape = md.utils.escapeHtml;
const slug = value => value.toLowerCase().normalize("NFD").replace(/\p{M}/gu, "")
  .replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");

for (const [name, grammar] of Object.entries({ bash, c, javascript, sql, vala: c })) {
  hljs.registerLanguage(name, grammar);
}
hljs.registerAliases(["sh", "shell"], { languageName: "bash" });
function snippet(source, language, label = language) {
  const highlighted = hljs.getLanguage(language)
    ? hljs.highlight(source.trimEnd(), { language, ignoreIllegals: true }).value
    : escape(source.trimEnd());
  return `<div class="code-box"><div class="code-bar"><span>${escape(label || "Code")}</span><button class="copy" type="button" aria-label="Copier le code" hidden><span>Copier</span></button></div><pre tabindex="0"><code>${highlighted}</code></pre></div>`;
}
md.renderer.rules.fence = (tokens, i) => {
  const [language = "", ...label] = tokens[i].info.trim().split(/\s+/);
  return snippet(tokens[i].content, language, label.join(" ") || language);
};

const pages = manifest.trimEnd().split("\n").map(line => {
  const [group, name, title, description, ...extra] = line.split("\t");
  if (!group || !/^[a-z0-9-]+$/.test(name) || !title || !description || extra.length) {
    throw new Error(`Entrée du sommaire invalide : ${line}`);
  }
  return { group, name, title, description, url: name === "index" ? "/docs/" : `/docs/${name}/` };
});
const chapters = new Set(pages.map(page => `${page.name}.md`));
const sources = await readdir(join(site, "content"));
if (chapters.size !== pages.length || sources.some(name => name.endsWith(".md") && !chapters.has(name))) {
  throw new Error("Un chapitre est en double ou manque dans chapters.tsv.");
}

const signatures = (await readFile(vapi, "utf8")).split("\n")
  .filter(line => !/^\s*(?:\[CCode\b|\/\*)/.test(line)).join("\n").replace(/\t/g, "    ").trim();
if (!signatures.includes("namespace ValaReborn")) throw new Error("VAPI ValaReborn non reconnu.");

await mkdir(join(data, "articles"), { recursive: true });
await cp(join(site, "assets"), join(data, "assets"), { recursive: true });
const manrope = join(site, "node_modules/@fontsource-variable/manrope");
await cp(join(manrope, "files/manrope-latin-wght-normal.woff2"), join(data, "assets/manrope.woff2"));
await cp(join(manrope, "LICENSE"), join(data, "assets/manrope-license.txt"));
await writeFile(join(data, "chapters.tsv"), manifest);
const index = [];
for (const { name, title, description, url } of pages) {
  let source = await readFile(join(site, "content", `${name}.md`), "utf8");
  if (name === "api") {
    source += `\n\n## Signatures générées\n\nCet extrait est produit à partir du VAPI compilé pour cette publication.\n\n\`\`\`vala valareborn.vapi\n${signatures}\n\`\`\`\n`;
  }
  const tokens = md.parse(source, {});
  const used = new Set();
  const toc = [];
  for (const [i, token] of tokens.entries()) {
    if (token.type !== "heading_open") continue;
    const heading = tokens[i + 1].children.map(child => child.content).join("");
    const base = slug(heading);
    let id = base;
    for (let n = 2; used.has(id); n++) id = `${base}-${n}`;
    used.add(id);
    token.attrSet("id", id);
    if (token.tag === "h2") toc.push(`<a href="#${id}">${escape(heading)}</a>`);
  }
  const text = tokens.filter(token => token.type === "inline" || token.type === "fence")
    .map(token => token.content).join(" ");
  index.push({ title, description, url, text });
  await writeFile(join(data, "articles", `${name}.html`), md.renderer.render(tokens, md.options, {}));
  await writeFile(join(data, "articles", `${name}.toc`), toc.join(""));
}
await writeFile(join(data, "assets/search.json"), JSON.stringify(index));
await writeFile(join(data, "example.html"), snippet(`using ValaReborn;

var app = new ValaReborn.Application ();

app.add_page ("/", "Mon compteur", () =>
    new ValaReborn.Mount (new Counter ()),
    RenderMode.INTERACTIVE_SERVER
);

app.listen (8080);
new MainLoop ().run ();`, "vala", "app.vala"));
