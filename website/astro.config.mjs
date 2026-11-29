import { defineConfig } from 'astro/config';
import sitemap from '@astrojs/sitemap';
import { unified } from '@astrojs/markdown-remark';
import rehypeCodeBlocks from './plugins/rehype-code-blocks.mjs';

export default defineConfig({
  site: 'https://arab-open-source.github.io/Altair',
  base: '/Altair',
  output: 'static',
  trailingSlash: 'never',
  build: {
    format: 'file',
  },
  integrations: [sitemap({
    filter: (page) => !page.endsWith('/search-index.json'),
    serialize(item) {
      const url = new URL(item.url);
      if (url.pathname === '/Altair/') url.pathname = '/Altair';
      if (url.pathname.startsWith('/Altair/docs/') && !url.pathname.endsWith('.html')) {
        url.pathname += '.html';
      }
      item.url = url.href;
      return item;
    },
  })],
  markdown: {
    processor: unified({ rehypePlugins: [rehypeCodeBlocks] }),
    shikiConfig: {
      theme: 'github-dark',
    },
  },
});
