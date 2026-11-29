import { defineCollection } from 'astro:content';
import { z } from 'zod';
import { glob } from 'astro/loaders';

const docs = defineCollection({
  loader: glob({ pattern: '**/*.md', base: './src/content/docs' }),
  schema: z.object({
    title: z.string(),
    nav_title: z.string(),
    description: z.string(),
    group: z.enum(['Getting started', 'Guides', 'Production', 'Reference']),
    order: z.number(),
    icon: z.string(),
  }),
});

export const collections = { docs };
