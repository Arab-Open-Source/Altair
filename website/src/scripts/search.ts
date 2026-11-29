import Fuse from 'fuse.js';
import { BASE_URL } from '../data/site';

interface SearchHeading {
  id : string;
  text : string;
  level : number;
}

interface SearchEntry {
  title : string;
  description : string;
  group : string;
  url : string;
  excerpt : string;
  headings : SearchHeading[];
}

const dialog = document.querySelector<HTMLDialogElement>('[data-search-dialog]');
const input = document.querySelector<HTMLInputElement>('[data-search-input]');
const results = document.querySelector<HTMLDivElement>('[data-search-results]');
const triggers = document.querySelectorAll<HTMLElement>('[data-search-open]');
const closeButtons = document.querySelectorAll<HTMLButtonElement>('[data-search-close]');

let entries : SearchEntry[] = [];
let fuse : Fuse<SearchEntry> | null = null;
let activeIndex = -1;
let lastTrigger : HTMLElement | null = null;
let loading : Promise<void> | null = null;

function indexUrl() : string {
  return `${BASE_URL}search-index.json`;
}

function loadIndex() : Promise<void> {
  if (entries.length > 0) return Promise.resolve();
  if (loading) return loading;
  loading = fetch(indexUrl())
    .then((response) => response.json() as Promise<SearchEntry[]>)
    .then((data) => {
      entries = data;
      fuse = new Fuse(entries, {
        keys: [
          { name: 'title', weight: 0.5 },
          { name: 'headings.text', weight: 0.3 },
          { name: 'description', weight: 0.12 },
          { name: 'excerpt', weight: 0.08 },
        ],
        threshold: 0.32,
        ignoreLocation: true,
        minMatchCharLength: 2,
      });
      renderResults(input?.value ?? '');
    })
    .catch(() => {
      entries = [];
      if (results) results.innerHTML = '<p class="search-empty">Search is unavailable right now.</p>';
    });
  return loading;
}

function appendHighlighted(parent : HTMLElement, text : string, query : string) : void {
  const index = query ? text.toLowerCase().indexOf(query.toLowerCase()) : -1;
  if (index < 0) {
    parent.textContent = text;
    return;
  }
  parent.append(document.createTextNode(text.slice(0, index)));
  const mark = document.createElement('mark');
  mark.textContent = text.slice(index, index + query.length);
  parent.append(mark, document.createTextNode(text.slice(index + query.length)));
}

function createHit(entry : SearchEntry, heading : SearchHeading | null, position : number, query : string) : HTMLAnchorElement {
  const hit = document.createElement('a');
  hit.className = 'search-hit';
  hit.id = `search-hit-${position}`;
  hit.href = heading ? `${entry.url}#${heading.id}` : entry.url;
  hit.setAttribute('role', 'option');
  hit.setAttribute('aria-selected', 'false');

  const title = document.createElement('span');
  title.className = 'hit-title';
  appendHighlighted(title, entry.title, query);

  const excerpt = document.createElement('span');
  excerpt.className = 'hit-excerpt';
  appendHighlighted(excerpt, heading?.text ?? entry.excerpt, query);

  const path = document.createElement('span');
  path.className = 'hit-path';
  path.textContent = heading ? `${entry.group} / ${heading.text}` : entry.group;

  hit.append(title, excerpt, path);
  return hit;
}

function setActive(next : number) : void {
  const hits = Array.from(results?.querySelectorAll<HTMLAnchorElement>('.search-hit') ?? []);
  if (hits.length === 0) return;
  activeIndex = (next + hits.length) % hits.length;
  hits.forEach((hit, index) => {
    const active = index === activeIndex;
    hit.classList.toggle('is-active', active);
    hit.setAttribute('aria-selected', String(active));
  });
  const active = hits[activeIndex];
  input?.setAttribute('aria-activedescendant', active.id);
  active.scrollIntoView({ block: 'nearest' });
}

function renderResults(value : string) : void {
  if (!results) return;
  const query = value.trim();
  results.replaceChildren();
  activeIndex = -1;
  input?.removeAttribute('aria-activedescendant');

  if (!fuse) {
    const empty = document.createElement('p');
    empty.className = 'search-empty';
    empty.textContent = 'Loading search index...';
    results.append(empty);
    return;
  }

  const matches = query.length < 2
    ? entries.slice(0, 6).map((entry) => ({ entry, heading: null }))
    : fuse.search(query).map((result) => ({
        entry: result.item,
        heading: result.item.headings.find((heading) => heading.text.toLowerCase().includes(query.toLowerCase())) ?? null,
      }));

  if (matches.length === 0) {
    const empty = document.createElement('p');
    empty.className = 'search-empty';
    empty.textContent = `No results for “${query}”.`;
    results.append(empty);
    input?.setAttribute('aria-expanded', 'false');
    return;
  }

  if (query.length < 2) {
    const label = document.createElement('p');
    label.className = 'search-group';
    label.textContent = 'Browse';
    results.append(label);
  }

  matches.slice(0, 12).forEach((match, index) => {
    results.append(createHit(match.entry, match.heading, index, query));
  });
  input?.setAttribute('aria-expanded', 'true');
}

function openSearch() : void {
  if (!dialog || !input) return;
  lastTrigger = document.activeElement instanceof HTMLElement ? document.activeElement : null;
  if (!dialog.open) dialog.showModal();
  document.body.classList.add('dialog-open');
  void loadIndex();
  input.value = '';
  renderResults('');
  requestAnimationFrame(() => input.focus());
}

function closeSearch() : void {
  dialog?.close();
}

triggers.forEach((trigger) => trigger.addEventListener('click', openSearch));
closeButtons.forEach((button) => button.addEventListener('click', closeSearch));
dialog?.addEventListener('close', () => {
  document.body.classList.remove('dialog-open');
  lastTrigger?.focus();
});
dialog?.addEventListener('click', (event) => {
  if (event.target === dialog) closeSearch();
});
input?.addEventListener('input', () => renderResults(input.value));
input?.addEventListener('keydown', (event) => {
  if (event.key === 'ArrowDown') {
    event.preventDefault();
    setActive(activeIndex + 1);
  } else if (event.key === 'ArrowUp') {
    event.preventDefault();
    setActive(activeIndex - 1);
  } else if (event.key === 'Enter') {
    const hits = Array.from(results?.querySelectorAll<HTMLAnchorElement>('.search-hit') ?? []);
    const target = hits[activeIndex] ?? hits[0];
    if (target) window.location.href = target.href;
  }
});

document.addEventListener('keydown', (event) => {
  const modifier = event.ctrlKey || event.metaKey;
  if (modifier && event.key.toLowerCase() === 'k') {
    event.preventDefault();
    if (dialog?.open) closeSearch();
    else openSearch();
  } else if (event.key === '/' && !dialog?.open && !(event.target instanceof HTMLInputElement) && !(event.target instanceof HTMLTextAreaElement)) {
    event.preventDefault();
    openSearch();
  }
});
