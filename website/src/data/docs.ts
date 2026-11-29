import type { CollectionEntry } from 'astro:content';
import { BASE_URL } from './site';

export type DocEntry = CollectionEntry<'docs'>;

export const GROUP_ORDER = ['Getting started', 'Guides', 'Production', 'Reference'] as const;

export function docHref(id : string) : string {
  if (id === 'index') return `${BASE_URL}docs/index.html`;
  return `${BASE_URL}docs/${id}.html`;
}

export function orderedDocs(docs : DocEntry[]) : DocEntry[] {
  return [...docs].sort((a, b) => a.data.order - b.data.order);
}

export function docGroups(docs : DocEntry[]) : Array<{ heading : string; docs : DocEntry[] }> {
  return GROUP_ORDER.map((heading) => ({
    heading,
    docs: orderedDocs(docs.filter((entry) => entry.data.group === heading && entry.id !== 'index')),
  })).filter((group) => group.docs.length > 0);
}

export function pagerFor(docs : DocEntry[], currentId : string) : { previous : DocEntry | null; next : DocEntry | null; position : number; total : number } {
  const ordered = orderedDocs(docs.filter((entry) => entry.id !== 'index'));
  const index = ordered.findIndex((entry) => entry.id === currentId);
  return {
    previous: index > 0 ? ordered[index - 1] : null,
    next: index >= 0 && index < ordered.length - 1 ? ordered[index + 1] : null,
    position: index + 1,
    total: ordered.length,
  };
}
