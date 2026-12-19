import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const doc = readFileSync(resolve(__dirname, '../../../docs/diseno-vault-domes-acl-cuota.md'), 'utf8');
const rows = doc.split('\n').filter((l) => /^\| \d+ \|/.test(l));
const row = (n: number) => rows.find((l) => l.startsWith(`| ${n} |`)) ?? '';
const cells = (n: number) => row(n).split('|').slice(1, -1).map((c) => c.trim());
// columnas: 0 #, 1 caso, 2 resultado, 3 error, 4 cobra, 5 HOLD
const result = (n: number) => cells(n)[2] ?? '';
const errCol = (n: number) => cells(n)[3] ?? '';
const cobra = (n: number) => cells(n)[4] ?? '';
const holdCol = (n: number) => cells(n)[5] ?? '';
const errorCodes = (doc.match(/^\| `(\w+)`/gm) ?? []).map((m) => m.replace(/[| `]/g, ''));

describe('diseno-vault-domes-acl-cuota: coherencia con el codigo y los HOLD', () => {
  it('caso 5 no filtra en silencio un unauthorized (HOLD 64)', () => {
    expect(row(5)).toContain('`unauthorized`');
    expect(row(5)).not.toMatch(/Solo las N1/);
  });

  it('no declara una lista de casos rojos sin medirla', () => {
    expect(doc).not.toMatch(/deben fallar hoy/);
  });

  it('caso 30 se acota a excepciones en tiempo de ejecucion y el fichero de cuotas corrupto es un caso propio fail-closed', () => {
    expect(row(30)).toMatch(/tiempo de ejecuci/);
    expect(doc).toMatch(/\|\s*\d+\s*\|[^\n]*fichero de cuotas corrupto[^\n]*(error interno|fail-closed)/i);
  });

  it('caso 1 matiza la salida a nube de N3+', () => {
    expect(row(1)).toMatch(/N3\+/);
  });

  it('cubre registro ausente y registro en error', () => {
    expect(doc).toMatch(/\|[^\n]*Sin registro de c[uú]pulas[^\n]*\|/);
    expect(doc).toMatch(/\|[^\n]*Registro en estado de error[^\n]*\|/);
  });

  it('precedencia unauthorized antes que forbidden y unauthorized solo si alguna cupula exige identidad', () => {
    expect(doc).toMatch(/`unauthorized` antes que `forbidden`/);
    expect(doc).toMatch(/solo cuenta si alguna c[uú]pula exige identidad/);
  });

  it('no incluye identificadores de ejecucion privados', () => {
    expect(doc).not.toMatch(/fusion\d+/i);
    expect(doc).not.toMatch(/HOLD\s*\d+/i);
    expect(doc).not.toMatch(/HOLD\s+(6[0-9])\b/);
    expect(doc).toMatch(/HOLD-A/);
    expect(doc).toMatch(/HOLD-B/);
    expect(doc).toMatch(/HOLD-C/);
  });

  it('caso 33 sigue SE-480 R1: ultimo registro valido mas aviso de estado saneado, sin excepcion', () => {
    expect(row(33)).toMatch(/[uú]ltimo registro v[aá]lido/);
    expect(row(33)).toMatch(/publicRegistryState/);
    expect(row(33)).not.toMatch(/\| Error;/);
  });

  it('caso 32 cobra 1 solo con autenticacion activa; si no, como el caso 1', () => {
    expect(row(32)).toMatch(/1 si hay autenticaci[oó]n activa/);
    expect(row(32)).toMatch(/como el caso 1/);
  });

  it('la lista de cambios de comportamiento incluye los casos 32 y 33', () => {
    const line = doc.split('\n').find((l) => l.startsWith('Decisiones que este documento fija')) ?? '';
    expect(line).toMatch(/caso 32/);
    expect(line).toMatch(/caso 33/);
  });
});

describe('diseno-vault-domes-acl-cuota: propiedades de la tabla', () => {
  it('tiene los casos 1..33 consecutivos, cada uno con 6 celdas', () => {
    expect(rows.length).toBe(33);
    for (let n = 1; n <= 33; n++) expect(cells(n).length, `caso ${n}`).toBe(6);
  });

  it('todo codigo de error citado en la tabla existe en la tabla de errores del cliente', () => {
    expect(errorCodes).toEqual(expect.arrayContaining(['unauthorized', 'forbidden', 'quota_exceeded']));
    for (let n = 1; n <= 33; n++) {
      for (const m of errCol(n).matchAll(/`(\w+)`/g)) expect(errorCodes, `caso ${n}`).toContain(m[1]);
    }
  });

  it('solo el caso 3 devuelve [] y ninguna fila con error devuelve lista', () => {
    for (let n = 1; n <= 33; n++) {
      if (n === 3) expect(result(n)).toBe('`[]`');
      else expect(result(n), `caso ${n}`).not.toMatch(/^`\[\]`$/);
    }
  });

  it('los casos con error incondicional dicen Error en el resultado y llevan codigo', () => {
    for (const n of [2, 5, 6, 8, 14, 21, 22, 23]) {
      expect(result(n), `caso ${n}`).toMatch(/^Error/);
      expect(errCol(n), `caso ${n}`).toMatch(/`(unauthorized|forbidden|quota_exceeded)`/);
    }
  });

  it('la cobertura HOLD del texto coincide con la columna HOLD de la tabla', () => {
    for (const h of ['A', 'B', 'C']) {
      const fromCol = [...Array(33).keys()].map((i) => i + 1).filter((n) => holdCol(n) === `HOLD-${h}`);
      const m = doc.match(new RegExp(`HOLD-${h} → (?:casos )?([0-9, ]+)`));
      expect(m, `HOLD-${h}`).not.toBeNull();
      const fromText = m![1].split(',').map((x) => Number(x.trim())).filter(Boolean);
      expect(fromText).toEqual(fromCol);
    }
  });

  it('un error de auth o cuota nunca cobra (columna Cobra = 0)', () => {
    for (const n of [2, 5, 6, 8, 14, 21, 22, 23, 29, 30, 31]) expect(cobra(n), `caso ${n}`).toBe('0');
  });

  it('caso 19: la carrera que vacia el resultado da error explicito, nunca [], sin contradecir unauthorized/forbidden', () => {
    expect(result(19)).toMatch(/omite/);
    expect(result(19)).toMatch(/no `\[\]`/);
    // unauthorized solo si queda una cupula que exige identidad (regla de alcance)
    expect(errCol(19)).toMatch(/`unauthorized`[^;]*queda alguna no N1/);
    // vaciado total: error interno, ni unauthorized ni forbidden
    expect(errCol(19)).toMatch(/error interno/);
    expect(errCol(19)).toMatch(/ni `unauthorized` ni `forbidden`/);
    // solo N1 restantes: lista, como casos 4 y 7
    expect(result(19)).toMatch(/solo N1.*casos 4 y 7/);
    expect(cobra(19)).toBe('0 si no queda ninguna no N1; si no, 1');
  });

  it('la regla de precedencia acota unauthorized a que quede una cupula que exige identidad', () => {
    const rule = doc.split('\n').find((l) => l.startsWith('- Precedencia'))!;
    expect(rule).toMatch(/queda alguna cúpula no N1/);
    expect(rule).toMatch(/caso 19/);
  });

  it('caso 33: aviso incluido, ultimo registro conservado y aviso sin cobrar', () => {
    expect(result(33)).toMatch(/se lista el [uú]ltimo registro v[aá]lido/);
    expect(result(33)).toMatch(/m[aá]s un aviso de estado/);
    expect(result(33)).toMatch(/sin cobrar por el aviso/);
    expect(errCol(33)).toBe('—');
    expect(cobra(33)).toBe('según el resto');
  });

  it('el modelo cobra una sola vez, solo si queda una no N1, y ACL antes que cuota', () => {
    expect(doc).toMatch(/se cobra una sola solicitud/);
    expect(doc).toMatch(/ACL antes que cuota/);
    expect(result(23)).toMatch(/Error de permiso, no de cuota/);
    expect(errCol(23)).toMatch(/`forbidden`/);
    expect(errCol(21)).toMatch(/`quota_exceeded`/);
  });
});
