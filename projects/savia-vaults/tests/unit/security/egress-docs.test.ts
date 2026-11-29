// Revisión r1 P2-1 (SE-436 §5): sin SAVIA_VAULTS_CLIENT el servidor trata a todo cliente como nube y deja de
// devolver N3+. Quien opera con modelo local tiene que encontrarlo en el README, en ambos idiomas, con el valor
// exacto y dónde se fija en el carril local (opencode.json, bloque `environment` del MCP savia-vaults).
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { CLIENT_ENV } from '../../../src/security/egress.js';

const ROOT = join(__dirname, '..', '..', '..');

describe.each(['README.md', 'README.es.md'])('%s documenta el cliente local de SE-436 §5', (file) => {
  const text = readFileSync(join(ROOT, file), 'utf8');

  it('nombra la variable con su valor exacto', () => {
    expect(text).toContain(`${CLIENT_ENV}=local`);
  });

  it('dice dónde se fija en OpenCode y en Claude Code', () => {
    expect(text).toContain('opencode.json');
    expect(text).toContain('"environment"');
    expect(text).toContain('.mcp.json');
  });

  it('avisa del cambio al actualizar: sin la variable, N3+ deja de verse', () => {
    expect(text).toMatch(/N3/);
    expect(text).toMatch(/nube|cloud/i);
  });

  // Revisión r1 P1-A: el guard del motor no ve el entorno del servidor MCP; no puede prometer que deniega «*».
  // La protección real es del servidor: «*» nunca incluye N3+ y la N3 se lee nombrándola.
  it('no promete que el guard deniega «*» contra un servidor declarado local, y explica que «*» excluye N3', () => {
    expect(text).not.toMatch(/guard[^.]*(deniega|denies)[^.]*"\*"/i);
    expect(text).toMatch(/"\*"[^.]*(nunca|never)[^.]*N3/i);
  });

  // Revisión r1 P2-A: opencode.json está versionado; el override va fuera de git por OPENCODE_CONFIG con la
  // entrada completa del servidor (OpenCode rechaza una entrada parcial y fusiona `environment` en profundidad).
  it('avisa de que opencode.json está versionado y da el override local por OPENCODE_CONFIG', () => {
    expect(text).toContain('OPENCODE_CONFIG');
    expect(text).toMatch(/versionado|versioned/i);
  });
});
