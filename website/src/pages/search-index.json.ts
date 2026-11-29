import { getCollection, render } from 'astro:content';
import type { APIRoute } from 'astro';
import { docHref, orderedDocs } from '../data/docs';

function excerptOf(markdown : string) : string {
  const text = markdown
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/!\[[^\]]*\]\([^)]*\)/g, ' ')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/[#>*_`~-]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  return text.length > 240 ? `${text.slice(0, 240).trimEnd()}...` : text;
}

export const GET : APIRoute = async () => {
  const docs = orderedDocs(await getCollection('docs'));
  const index = await Promise.all(docs.map(async (entry) => {
    const { headings } = await render(entry);
    return {
      title: entry.data.nav_title,
      description: entry.data.description,
      group: entry.data.group,
      url: docHref(entry.id),
      excerpt: excerptOf(entry.body ?? ''),
      headings: headings
        .filter((heading) => heading.depth >= 2 && heading.depth <= 3)
        .map((heading) => ({ id: heading.slug, text: heading.text, level: heading.depth })),
    };
  }));

  return new Response(JSON.stringify(index), {
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'public, max-age=3600',
    },
  });
};

export const prerender = true;
