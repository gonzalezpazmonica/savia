import * as fs from 'node:fs';
import * as path from 'node:path';
import YAML from 'yaml';
import { unsafePatternReason } from './pattern-safety.js';

export { unsafePatternReason };

interface PropertyDef {
  type: string;
  required?: boolean;
  vocabulary?: string[];
  pattern?: string;
  description?: string;
}

interface EntitySchema {
  type: string;
  label: string;
  description: string;
  properties: Record<string, PropertyDef>;
}

export interface ValidationError {
  field: string;
  value: unknown;
  rule: string;
}

/** Tope de longitud de un patrón de esquema (L12). */
export const MAX_PATTERN_LENGTH = 256;
/** Tope de longitud de un valor comparado con un patrón (L12). */
export const MAX_PATTERN_VALUE_LENGTH = 1024;

export class SchemaRegistry {
  private schemas: Map<string, EntitySchema> = new Map();
  private patterns: Map<string, Map<string, RegExp>> = new Map();
  private rejected: Map<string, string> = new Map();
  private errors: string[] = [];
  private schemaDir: string;

  constructor(schemaDir: string) {
    this.schemaDir = schemaDir;
    this.loadAll();
  }

  private loadAll(): void {
    if (!fs.existsSync(this.schemaDir)) return;
    const files = fs.readdirSync(this.schemaDir).filter(f => f.endsWith('.yaml') || f.endsWith('.yml'));
    for (const f of files) {
      try {
        const raw = fs.readFileSync(path.join(this.schemaDir, f), 'utf-8');
        const schema = YAML.parse(raw) as EntitySchema;
        if (schema?.type && schema?.properties) {
          const compiled = this.compilePatterns(schema);
          if (typeof compiled === 'string') {
            this.schemas.delete(schema.type);
            this.patterns.delete(schema.type);
            this.rejected.set(schema.type, compiled);
            this.errors.push(`${f}: schema ${schema.type} rejected: ${compiled}`);
            continue;
          }
          this.schemas.set(schema.type, schema);
          this.patterns.set(schema.type, compiled);
        }
      } catch (e) {
        this.errors.push(`${f}: ${(e as Error).message}`);
      }
    }
  }

  /** Compila cada patrón una vez; devuelve el motivo si alguno no es aceptable. */
  private compilePatterns(schema: EntitySchema): Map<string, RegExp> | string {
    const out = new Map<string, RegExp>();
    for (const [propName, propDef] of Object.entries(schema.properties)) {
      if (propDef?.pattern === undefined) continue;
      const p = propDef.pattern;
      const where = `property ${propName} pattern`;
      if (typeof p !== 'string') return `${where} is not a string`;
      if (p.length > MAX_PATTERN_LENGTH) return `${where} longer than ${MAX_PATTERN_LENGTH}`;
      const unsafe = unsafePatternReason(p);
      if (unsafe) return `${where} ${JSON.stringify(p)}: ${unsafe}`;
      try {
        // Patrón dinámico por diseño (lista base L12): validado arriba (tipo, tope, anidamiento, secuencia).
        const re = new RegExp(propDef.pattern);
        out.set(propName, re);
      } catch (e) {
        return `${where} ${JSON.stringify(p)} invalid: ${(e as Error).message}`;
      }
    }
    return out;
  }

  /** Errores de carga (YAML ilegible, esquemas rechazados). */
  loadErrors(): string[] {
    return [...this.errors];
  }

  getSchema(entityType: string): EntitySchema | undefined {
    return this.schemas.get(entityType);
  }

  listTypes(): string[] {
    return [...this.schemas.keys()];
  }

  getTypeInfo(entityType: string): { label: string; description: string; propertyCount: number } | undefined {
    const s = this.schemas.get(entityType);
    if (!s) return undefined;
    return { label: s.label, description: s.description, propertyCount: Object.keys(s.properties).length };
  }

  validate(entityType: string, properties: Record<string, unknown>): ValidationError[] {
    const rejectedReason = this.rejected.get(entityType);
    if (rejectedReason) {
      return [{ field: 'entity.type', value: entityType, rule: `Schema rejected: ${rejectedReason}` }];
    }
    const schema = this.schemas.get(entityType);
    if (!schema) {
      const available = this.listTypes().join(', ');
      return [{ field: 'entity.type', value: entityType, rule: `Unknown entity type. Available: ${available}` }];
    }

    const errors: ValidationError[] = [];

    for (const [propName, propDef] of Object.entries(schema.properties)) {
      const value = properties[propName];

      if (propDef.required && (value === undefined || value === null || value === '')) {
        errors.push({ field: propName, value: value ?? null, rule: `Required property for ${entityType}` });
        continue;
      }

      if (value === undefined || value === null || value === '') continue;

      if (propDef.type === 'number' && typeof value !== 'number') {
        errors.push({ field: propName, value, rule: 'Must be a number' });
      }

      if (propDef.vocabulary && Array.isArray(propDef.vocabulary) && !propDef.vocabulary.includes(String(value))) {
        errors.push({ field: propName, value, rule: `Must be one of: ${propDef.vocabulary.join(', ')}` });
      }

      const re = this.patterns.get(entityType)?.get(propName);
      if (re) {
        const text = String(value);
        if (text.length > MAX_PATTERN_VALUE_LENGTH) {
          errors.push({ field: propName, value, rule: `Too long to match pattern (max ${MAX_PATTERN_VALUE_LENGTH})` });
        } else if (!re.test(text)) {
          errors.push({ field: propName, value, rule: `Must match pattern: ${propDef.pattern}` });
        }
      }
    }

    return errors;
  }

  resolveAliases(name: string, frontmatter: Record<string, unknown>): string[] {
    const aliases = new Set<string>();
    if (typeof name === 'string' && name) aliases.add(name.toLowerCase());
    if (frontmatter.title && typeof frontmatter.title === 'string') aliases.add(frontmatter.title.toLowerCase());
    if (frontmatter.name && typeof frontmatter.name === 'string') aliases.add(frontmatter.name.toLowerCase());
    if (Array.isArray(frontmatter.aliases)) {
      for (const a of frontmatter.aliases) {
        if (typeof a === 'string') aliases.add(a.toLowerCase());
      }
    }
    return [...aliases];
  }
}
