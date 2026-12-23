import { it } from 'vitest';
import * as fs from 'node:fs';
import { chooseByQuery } from '../src/retrieval/routes/m6-router.js';

it('probe', () => {
  const out: Record<string, number> = {};
  const temporal: string[] = [];
  for (const l of fs.readFileSync('eval/evidence-bench/cases.jsonl', 'utf8').trim().split('\n')) {
    const c = JSON.parse(l);
    const r = chooseByQuery({ query: c.query, asOf: c.scope.as_of ?? undefined } as any);
    const k = `${c.category} ${r ? r.route + ' ' + r.motive : '-'}`;
    out[k] = (out[k] ?? 0) + 1;
    if (r?.motive === 'temporal') temporal.push(`${c.id} ${c.query}`);
  }
  console.log(JSON.stringify(out, null, 1) + '\n' + temporal.join('\n'));
});
