import { readFileSync, readdirSync, mkdirSync, writeFileSync, copyFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { join } from "node:path";
import { marked } from "marked";
import hljs from "highlight.js";

const root = new URL(".", import.meta.url).pathname;
const layout = readFileSync(join(root, "templates", "layout.html"), "utf8");
const SITE_URL = "https://arab-open-source.github.io/Altair";
const EDIT_BASE = "https://github.com/Arab-Open-Source/Altair/blob/main/website/pages";

function markdownSources(dir) {
  const out = [];
  for (const entry of readdirSync(join(root, dir), { withFileTypes: true })) {
    const relative = join(dir, entry.name);
    if (entry.isDirectory()) out.push(...markdownSources(relative));
    else if (entry.name.endsWith(".md")) out.push(relative);
  }
  return out.sort();
}

const assetHash = createHash("sha256")
  .update(readFileSync(join(root, "assets/css/main.css")))
  .update(readFileSync(join(root, "assets/css/docs.css")))
  .update(readFileSync(join(root, "assets/js/docs.js")));
const assetVersion = assetHash.copy().digest("hex").slice(0, 10);
for (const source of ["templates/layout.html", ...markdownSources("pages")]) {
  assetHash.update(readFileSync(join(root, source)));
}
const buildId = assetHash.digest("hex").slice(0, 10);

const meta = {
  "index": { title: "Altair — batteries-included web framework for Crystal", description: "Altair is a batteries-included web framework for Crystal: routing, controllers, views, an ORM, generators and a CLI." },
  "docs/index": { title: "Documentation — Altair", description: "The Altair documentation: install, usage, features, the CLI reference and guides." },
  "docs/install": { title: "Install — Altair", description: "Download and set up Altair on Linux, macOS or Windows with one command and checksum verification." },
  "docs/usage": { title: "Usage — Altair", description: "Create a project, generate a scaffold and run the server with the Altair CLI." },
  "docs/update": { title: "Updating — Altair", description: "Update the Altair binary and a project's framework copy, with checksum verification." },
  "docs/features": { title: "What is implemented — Altair", description: "The current state of the Altair framework, phase by phase." },
  "docs/cli": { title: "CLI reference — Altair", description: "Every Altair command and generator." },
  "docs/routing": { title: "Routing guide — Altair", description: "Routes, parameters, resources and path helpers in Altair." },
  "docs/controllers": { title: "Controllers guide — Altair", description: "Actions, parameters, rendering and templates in Altair." },
  "docs/views": { title: "Views guide — Altair", description: "ECR templates, escaping, layouts, partials, helpers and the form builder." },
  "docs/record": { title: "Record (ORM) guide — Altair", description: "Models, migrations, validations, callbacks and associations in Altair::Record." },
  "docs/sessions": { title: "Sessions and auth guide — Altair", description: "Signed-cookie sessions, flash messages, CSRF protection and login helpers in Altair." },
  "docs/configuration": { title: "Configuration guide — Altair", description: "Altair configuration: .env, config/database.yml, per-environment settings and the config object." },
  "docs/security": { title: "Security guide — Altair", description: "Cookies, CSRF, password hashing, JWT, CORS, rate limits, upload caps and log redaction in Altair." },
  "docs/mail": { title: "Mail guide — Altair", description: "Altair::Mail with Test, File and SMTP adapters, TLS options and header-injection protection." },
  "docs/webhooks": { title: "Webhooks guide — Altair", description: "Verify signed webhook deliveries with constant-time comparison, timestamp tolerance and replay protection." },
  "docs/uploads": { title: "Uploads guide — Altair", description: "Multipart form uploads: reading files from params and saving them with Altair." },
  "docs/console": { title: "Console guide — Altair", description: "Development console: boot banner, request log, colors and slow-request highlighting." },
  "docs/testing": { title: "Testing guide — Altair", description: "Testing Altair applications with Altair::Test helpers." },
  "docs/benchmarks": { title: "Benchmarks — Altair", description: "Altair vs Express and Fiber on PostgreSQL-backed CRUD endpoints under real HTTP load, driven by k6." },
  "docs/deployment": { title: "Deployment — Altair", description: "Deploy a generated Altair project: multi-stage Dockerfile, Compose, non-root runtime, health checks and explicit migrations." },
  "docs/read_replicas": { title: "Read replicas — Altair", description: "Experimental read-replica routing in Altair: routing rules, sticky reads, failover, on_primary and per-target metrics." },
  "docs/observability": { title: "Observability — Altair", description: "Altair /health and /metrics endpoints, Prometheus request and database metrics, structured logs and request ids." },
  "docs/docs_and_examples": { title: "Offline docs and examples — Altair", description: "Use altair docs and altair examples offline from the curated bundle, with --open, --refresh and --with-examples." },
  "404": { title: "Page not found — Altair", description: "The requested page does not exist. Browse the Altair documentation or search the guides." },
};

// Sidebar navigation, grouped. Order here is also the reading order for the
// next/previous pager at the bottom of each guide.
const docsNav = [
  { heading: "Getting started", pages: [
    { page: "docs/install", title: "Install" },
    { page: "docs/usage", title: "Usage" },
    { page: "docs/update", title: "Updating" },
  ]},
  { heading: "Guides", pages: [
    { page: "docs/routing", title: "Routing" },
    { page: "docs/controllers", title: "Controllers" },
    { page: "docs/views", title: "Views" },
    { page: "docs/record", title: "Record (ORM)" },
    { page: "docs/sessions", title: "Sessions and auth" },
    { page: "docs/configuration", title: "Configuration" },
    { page: "docs/security", title: "Security" },
    { page: "docs/mail", title: "Mail" },
    { page: "docs/webhooks", title: "Webhooks" },
    { page: "docs/uploads", title: "Uploads" },
    { page: "docs/console", title: "Console" },
    { page: "docs/testing", title: "Testing" },
  ]},
  { heading: "Production", pages: [
    { page: "docs/deployment", title: "Deployment" },
    { page: "docs/read_replicas", title: "Read replicas" },
    { page: "docs/observability", title: "Observability" },
    { page: "docs/docs_and_examples", title: "Offline docs and examples" },
  ]},
  { heading: "Reference", pages: [
    { page: "docs/features", title: "What is implemented" },
    { page: "docs/cli", title: "CLI reference" },
    { page: "docs/benchmarks", title: "Benchmarks" },
  ]},
];

const icons = {
  "docs/install": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/></svg>',
  "docs/usage": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polygon points="5 3 19 12 5 21 5 3"/></svg>',
  "docs/update": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10"/><path d="M20.49 15a9 9 0 0 1-14.85 3.36L1 14"/></svg>',
  "docs/routing": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="6" cy="6" r="3"/><circle cx="6" cy="18" r="3"/><circle cx="18" cy="12" r="3"/><path d="M8.5 8.5L13.5 9.5"/><path d="M8.5 15.5L13.5 14.5"/></svg>',
  "docs/controllers": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="2" width="20" height="8" rx="2"/><rect x="2" y="14" width="20" height="8" rx="2"/><line x1="6" y1="6" x2="6.01" y2="6"/><line x1="6" y1="18" x2="6.01" y2="18"/></svg>',
  "docs/views": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>',
  "docs/record": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><ellipse cx="12" cy="5" rx="9" ry="3"/><path d="M21 12c0 1.66-4 3-9 3s-9-1.34-9-3"/><path d="M3 5v14c0 1.66 4 3 9 3s9-1.34 9-3V5"/></svg>',
  "docs/sessions": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/><circle cx="12" cy="16" r="1"/></svg>',
  "docs/configuration": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="3"/><path d="M12 1v4"/><path d="M12 19v4"/><path d="M4.22 4.22l2.83 2.83"/><path d="M16.97 16.97l2.83 2.83"/><path d="M1 12h4"/><path d="M19 12h4"/><path d="M4.22 19.78l2.83-2.83"/><path d="M16.97 7.03l2.83-2.83"/></svg>',
  "docs/security": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/></svg>',
  "docs/mail": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="4" width="20" height="16" rx="2"/><polyline points="22 6 12 13 2 6"/></svg>',
  "docs/webhooks": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M18 16.98h1a4 4 0 0 0 .12-7.99 6 6 0 0 0-11.6-1.2A4.5 4.5 0 0 0 6 16.98h1"/><path d="M12 12v9"/><path d="M9 18l3 3 3-3"/></svg>',
  "docs/uploads": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="17 8 12 3 7 8"/><line x1="12" y1="3" x2="12" y2="15"/></svg>',
  "docs/console": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="4 17 10 11 4 5"/><line x1="12" y1="19" x2="20" y2="19"/></svg>',
  "docs/testing": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z"/></svg>',
  "docs/features": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 11l3 3L22 4"/><path d="M21 12v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11"/></svg>',
  "docs/cli": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="4 17 10 11 4 5"/><line x1="12" y1="19" x2="20" y2="19"/></svg>',
  "docs/benchmarks": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><line x1="18" y1="20" x2="18" y2="10"/><line x1="12" y1="20" x2="12" y2="4"/><line x1="6" y1="20" x2="6" y2="14"/></svg>',
  "docs/index": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 19.5A2.5 2.5 0 0 1 6.5 17H20"/><path d="M6.5 2H20v20H6.5A2.5 2.5 0 0 1 4 19.5v-15A2.5 2.5 0 0 1 6.5 2z"/></svg>',
  "docs/deployment": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="3" width="20" height="8" rx="2"/><rect x="2" y="13" width="20" height="8" rx="2"/><line x1="6" y1="7" x2="6.01" y2="7"/><line x1="6" y1="17" x2="6.01" y2="17"/></svg>',
  "docs/read_replicas": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><ellipse cx="12" cy="5" rx="9" ry="3"/><path d="M3 5v14c0 1.66 4 3 9 3s9-1.34 9-3V5"/><path d="M3 12c0 1.66 4 3 9 3s9-1.34 9-3"/></svg>',
  "docs/observability": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>',
  "docs/docs_and_examples": '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 19.5A2.5 2.5 0 0 1 6.5 17H20"/><path d="M6.5 2H20v20H6.5A2.5 2.5 0 0 1 4 19.5v-15A2.5 2.5 0 0 1 6.5 2z"/><path d="M9 7h7"/><path d="M9 11h5"/></svg>',
};

const flatOrder = docsNav.flatMap((group) => group.pages.map((p) => p.page));

function renderSidebar(current) {
  let out = '<nav class="docs-sidebar" id="docs-sidebar" aria-label="Docs">';
  out += '<div class="sidebar-mobile-head"><span>Documentation</span><button type="button" class="icon-btn sidebar-close" data-nav-close aria-label="Close navigation"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg></button></div>';
  for (const group of docsNav) {
    out += `<h4>${group.heading}</h4><ul>`;
    for (const page of group.pages) {
      const active = page.page === current ? ' class="is-active" aria-current="page"' : "";
      const href = page.page === "docs/index" ? "index.html" : `${page.page.replace("docs/", "")}.html`;
      const icon = icons[page.page] || "";
      out += `<li><a href="${href}"${active}><span class="sidebar-icon">${icon}</span>${page.title}</a></li>`;
    }
    out += "</ul>";
  }
  out += "</nav>";
  return out;
}

// Slugify a heading's plain text into a URL-safe anchor id.
function slugify(text) {
  return text
    .toLowerCase()
    .replace(/<[^>]*>/g, "")
    .replace(/&[a-z]+;/g, "")
    .replace(/[^a-z0-9\u00C0-\u024F\u0600-\u06FF\s-]/g, "")
    .trim()
    .replace(/[\s_]+/g, "-")
    .replace(/-+/g, "-");
}

// Add ids + anchor links to h2/h3 headings; return {html, toc}.
// Headings inside links (e.g. card titles like <a><h3>..</h3></a>) are
// skipped: an injected anchor would nest <a> inside <a>, which is invalid
// HTML that browsers split apart, breaking the card layout.
function enhanceHeadings(html) {
  const toc = [];
  const seen = new Map();
  const links = [];
  const masked = html.replace(/<a\b[^>]*>[\s\S]*?<\/a>/g, (m) => {
    links.push(m);
    return `@@LINK${links.length - 1}@@`;
  });
  const out = masked.replace(/<h([23])>([\s\S]*?)<\/h\1>/g, (match, level, inner) => {
    const plain = inner.replace(/<[^>]*>/g, "").trim();
    if (!plain) return match;
    let slug = slugify(plain) || "section";
    const count = seen.get(slug) || 0;
    seen.set(slug, count + 1);
    if (count > 0) slug = `${slug}-${count + 1}`;
    toc.push({ level: Number(level), id: slug, text: plain });
    return `<h${level} id="${slug}">${inner}<a class="anchor" href="#${slug}" aria-label="Link to this section">#</a></h${level}>`;
  });
  return { html: out.replace(/@@LINK(\d+)@@/g, (_, i) => links[Number(i)]), toc };
}

function renderToc(toc) {
  if (toc.length === 0) return "";
  let out = '<aside class="docs-toc" aria-label="On this page"><p class="toc-title">On this page</p><ul>';
  for (const entry of toc) {
    const cls = entry.level === 3 ? ' class="toc-h3"' : "";
    out += `<li${cls}><a href="#${entry.id}">${entry.text}</a></li>`;
  }
  out += "</ul></aside>";
  return out;
}

// Plain-text excerpt for the search index.
function excerptOf(html, maxLen = 220) {
  const text = html
    .replace(/<pre[\s\S]*?<\/pre>/g, " ")
    .replace(/<[^>]*>/g, " ")
    .replace(/\s+/g, " ")
    .trim();
  return text.length > maxLen ? text.slice(0, maxLen).trimEnd() + "..." : text;
}

function renderBreadcrumbs(current) {
  for (const group of docsNav) {
    const hit = group.pages.find((p) => p.page === current);
    if (hit) {
      return `<nav class="breadcrumbs" aria-label="Breadcrumb"><a href="index.html">Docs</a><span class="sep">/</span><span>${group.heading}</span><span class="sep">/</span><span aria-current="page">${hit.title}</span></nav>`;
    }
  }
  return "";
}

function renderPager(current) {
  const idx = flatOrder.indexOf(current);
  if (idx === -1) return "";
  const total = flatOrder.length;
  const prev = idx > 0 ? flatOrder[idx - 1] : null;
  const next = idx < flatOrder.length - 1 ? flatOrder[idx + 1] : null;
  const title = (page) => {
    for (const group of docsNav) {
      const hit = group.pages.find((p) => p.page === page);
      if (hit) return hit.title;
    }
    return "";
  };
  const arrowLeft = '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="15 18 9 12 15 6"/></svg>';
  const arrowRight = '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="9 18 15 12 9 6"/></svg>';
  let out = `<div class="docs-pager"><div class="pager-progress">Page ${idx + 1} of ${total}</div><div class="pager-links">`;
  out += prev
    ? `<a class="pager-card" href="${prev.replace("docs/", "")}.html"><span class="pager-icon">${arrowLeft}</span><span><span class="label">Previous</span><span class="pager-title">${title(prev)}</span></span></a>`
    : '<span></span>';
  out += next
    ? `<a class="pager-card right" href="${next.replace("docs/", "")}.html"><span><span class="label">Next</span><span class="pager-title">${title(next)}</span></span><span class="pager-icon">${arrowRight}</span></a>`
    : '<span></span>';
  out += "</div></div>";
  return out;
}

// Active nav states in the top bar.
function activeTokens(page) {
  const tokens = {
    home_active: "",
    docs_active: "",
    routing_active: "",
    install_active: "",
    usage_active: "",
    benchmarks_active: "",
  };
  if (page === "index") tokens.home_active = ' class="is-active" aria-current="page"';
  if (page === "docs/index") tokens.docs_active = ' class="is-active" aria-current="page"';
  if (page === "docs/routing" || page === "docs/controllers" || page === "docs/views" ||
      page === "docs/record" || page === "docs/sessions" || page === "docs/configuration" ||
      page === "docs/security" || page === "docs/mail" || page === "docs/webhooks" ||
      page === "docs/uploads") {
    tokens.routing_active = ' class="is-active" aria-current="page"';
  }
  if (page === "docs/install") tokens.install_active = ' class="is-active" aria-current="page"';
  if (page === "docs/usage") tokens.usage_active = ' class="is-active" aria-current="page"';
  if (page === "docs/benchmarks") tokens.benchmarks_active = ' class="is-active" aria-current="page"';
  return tokens;
}

function render(page) {
  const source = readFileSync(join(root, "pages", `${page}.md`), "utf8");
  const rootPrefix = page === "index" || page === "404" ? "" : "../";
  const canonical = page === "index" ? `${SITE_URL}/` : `${SITE_URL}/${page}.html`;
  const ogImage = `${SITE_URL}/assets/img/logo.png`;
  const bodyClass = page.startsWith("docs/") ? "has-docs-nav" : "has-site-nav";
  const renderer = new marked.Renderer();
  const link = renderer.link.bind(renderer);
  renderer.link = (href, title, text) =>
    link(String(href).startsWith("/") ? `${rootPrefix}${String(href).slice(1)}` : href, title, text);
  const image = renderer.image.bind(renderer);
  renderer.image = (href, title, text) =>
    image(String(href).startsWith("/") ? `${rootPrefix}${String(href).slice(1)}` : href, title, text);
  // Syntax highlighting with highlight.js — handles both marked APIs
  const code = renderer.code.bind(renderer);
  renderer.code = (...args) => {
    let codeContent, infostring, escaped;
    if (args.length === 1 && typeof args[0] === "object" && args[0] !== null && "text" in args[0]) {
      const token = args[0];
      codeContent = token.text;
      infostring = token.lang || "";
      escaped = token.escaped;
    } else {
      [codeContent, infostring, escaped] = args;
    }
    const lang = (infostring || "").match(/\S*/)[0];
    if (lang && hljs.getLanguage(lang)) {
      try {
        const highlighted = hljs.highlight(codeContent, { language: lang }).value;
        return `<pre><code class="hljs language-${lang}">${highlighted}</code></pre>`;
      } catch (e) {}
    }
    try {
      const highlighted = hljs.highlightAuto(codeContent).value;
      return `<pre><code class="hljs">${highlighted}</code></pre>`;
    } catch (e) {
      return code(...args);
    }
  };
  const body = marked.parse(source, { renderer })
    .replaceAll('href="/', `href="${rootPrefix}`)
    .replaceAll('src="/', `src="${rootPrefix}`)
    .replaceAll("{{root}}", rootPrefix)
    .replace(/<table>([\s\S]*?)<\/table>/g, '<div class="table-wrap"><table>$1</table></div>');
  const m = meta[page];

  // Non-docs pages (the homepage) render the content directly.
  let docsLayout = body;
  let toc = [];
  if (page.startsWith("docs/")) {
    const enhanced = enhanceHeadings(body);
    toc = enhanced.toc;
    const breadcrumbs = renderBreadcrumbs(page);
    const pageIcon = icons[page] ? `<span class="docs-page-icon">${icons[page]}</span>` : "";
    // Wrap the first H1 with icon if present
    let bodyWithHeader = enhanced.html;
    if (pageIcon && bodyWithHeader.includes("<h1>")) {
      bodyWithHeader = bodyWithHeader.replace("<h1>", `<div class="docs-page-header">${pageIcon}<h1>`);
      bodyWithHeader = bodyWithHeader.replace("</h1>", "</h1></div>");
    }
    const tocHtml = renderToc(toc);
    const layoutClass = toc.length === 0 ? "docs-layout no-toc" : "docs-layout";
    const editUrl = `${EDIT_BASE}/${page}.md`;
    const footerMeta = `<div class="docs-footer-meta"><span>Found a mistake? <a href="${editUrl}" rel="noopener">Edit this page on GitHub</a>.</span></div>`;
    docsLayout = `<div class="${layoutClass}">${renderSidebar(page)}<article class="docs-content"><div class="reading-progress" aria-hidden="true"><div class="reading-progress-bar"></div></div>${breadcrumbs}${bodyWithHeader}${footerMeta}${renderPager(page)}</article>${tocHtml}</div>`;
  }

  const tokens = activeTokens(page);
  return layout
    .replaceAll("{{home}}", rootPrefix ? rootPrefix : "index.html")
    .replaceAll("{{root}}", rootPrefix)
    .replaceAll("{{body_class}}", bodyClass)
    .replaceAll("{{title}}", m.title)
    .replaceAll("{{canonical}}", canonical)
    .replaceAll("{{description}}", m.description)
    .replace("  {{robots}}\n", page === "404" ? '  <meta name="robots" content="noindex">\n' : "")
    .replaceAll("{{og_image}}", ogImage)
    .replaceAll("{{og_url}}", canonical)
    .replaceAll("{{og_type}}", page.startsWith("docs/") ? "article" : "website")
    .replaceAll("{{asset_version}}", assetVersion)
    .replaceAll("{{build_id}}", buildId)
    .replaceAll("{{docs_layout}}", docsLayout)
    .replaceAll("{{home_active}}", tokens.home_active)
    .replaceAll("{{docs_active}}", tokens.docs_active)
    .replaceAll("{{routing_active}}", tokens.routing_active)
    .replaceAll("{{install_active}}", tokens.install_active)
    .replaceAll("{{usage_active}}", tokens.usage_active)
    .replaceAll("{{benchmarks_active}}", tokens.benchmarks_active);
}

function groupOf(page) {
  for (const group of docsNav) {
    if (group.pages.some((p) => p.page === page)) return group.heading;
  }
  return "Reference";
}

function pageUrl(page) {
  if (page === "index") return "index.html";
  return `${page}.html`;
}

const indexHtml = render("index");
writeFileSync(join(root, "index.html"), indexHtml);

mkdirSync(join(root, "docs"), { recursive: true });
const pages = ["index", "install", "usage", "update", "features", "cli", "routing", "controllers", "views", "record", "sessions", "configuration", "security", "mail", "webhooks", "uploads", "console", "testing", "benchmarks", "deployment", "read_replicas", "observability", "docs_and_examples"];

// Search index: one entry per page plus one per section (h2/h3).
const searchIndex = [];
for (const page of pages) {
  const key = `docs/${page}`;
  const source = readFileSync(join(root, "pages", `${key}.md`), "utf8");
  const html = marked.parse(source);
  const { toc } = enhanceHeadings(html);
  const title = (meta[key] && meta[key].title.replace(" — Altair", "")) || page;
  searchIndex.push({
    page: key,
    url: pageUrl(key),
    group: groupOf(key),
    title,
    excerpt: excerptOf(html),
    headings: toc.map((t) => ({ id: t.id, text: t.text, level: t.level })),
  });
}
mkdirSync(join(root, "assets"), { recursive: true });
writeFileSync(join(root, "assets", "search-index.json"), JSON.stringify(searchIndex));
for (const page of pages) {
  writeFileSync(join(root, "docs", `${page}.html`), render(`docs/${page}`));
}
writeFileSync(join(root, "404.html"), render("404"));

// Sitemap and robots: the pages that exist, on the published origin.
const sitemapPaths = ["index", ...pages.map((page) => `docs/${page}`)];
const sitemapUrls = sitemapPaths.map((page) =>
  page === "index" ? `${SITE_URL}/` : `${SITE_URL}/${page}.html`
);
const sitemap = [
  '<?xml version="1.0" encoding="UTF-8"?>',
  '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">',
  ...sitemapUrls.map((url) => `  <url><loc>${url}</loc></url>`),
  "</urlset>",
  "",
].join("\n");
writeFileSync(join(root, "sitemap.xml"), sitemap);
writeFileSync(
  join(root, "robots.txt"),
  `User-agent: *\nAllow: /\n\nSitemap: ${SITE_URL}/sitemap.xml\n`
);

// Copy highlight.js theme for syntax highlighting
try {
  const hlTheme = readFileSync(join(root, "node_modules/highlight.js/styles/atom-one-dark.css"), "utf8");
  writeFileSync(join(root, "assets/css/highlight.css"), hlTheme);
} catch (e) {
  console.warn("Could not copy highlight.js theme:", e.message);
}

console.log(`Built website/: index.html, 404.html + docs/{${pages.join(",")}}.html`);
