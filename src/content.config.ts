import { defineCollection, z } from 'astro:content';
import { glob } from 'astro/loaders';

const lab = defineCollection({
  loader: glob({ base: './src/content/lab', pattern: '**/*.md' }),
  schema: z.object({
    name: z.string(),
    focus: z.string(),
    audience: z.string(),
  }),
});

const research = defineCollection({
  loader: glob({ base: './src/content/research', pattern: '**/*.md' }),
  schema: z.object({
    title: z.string(),
    description: z.string(),
    date: z.coerce.date().optional(),
    kind: z.enum(['paper', 'note', 'project']).default('note'),
    url: z.string().url().optional(),
    published: z.boolean().default(true),
  }),
});

export const collections = { lab, research };
