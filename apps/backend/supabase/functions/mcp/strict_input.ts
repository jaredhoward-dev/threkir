/// A tool input schema that names the field it refuses (decisions § 3110).
///
/// The SDK's validator answers an unknown field with "must NOT have
/// additional properties" and no name, so Claude cannot tell which one to
/// drop. This walks the same schema first and says where the field is.

import { fromJsonSchema } from 'npm:@modelcontextprotocol/server@2.5.0';

/// Any JSON Schema, `as const` literals included: the index signature keeps a
/// leaf such as `{ type: 'string' }` from reading as an unrelated type.
type SchemaNode = {
  readonly properties?: { readonly [key: string]: SchemaNode };
  readonly items?: SchemaNode;
  readonly additionalProperties?: unknown;
  readonly [keyword: string]: unknown;
};

/// Where each unknown field sits, e.g. `blocks[0].items[1].weight_kg`, counted
/// as JSON counts.
export function unknownFields(schema: SchemaNode, value: unknown, path = ''): string[] {
  if (Array.isArray(value)) {
    const items = schema.items;
    return items ? value.flatMap((v, i) => unknownFields(items, v, `${path}[${i}]`)) : [];
  }
  if (value === null || typeof value !== 'object' || !schema.properties) return [];
  const known = schema.properties;
  return Object.entries(value).flatMap(([key, v]) => {
    const at = path === '' ? key : `${path}.${key}`;
    if (Object.hasOwn(known, key)) return unknownFields(known[key], v, at);
    return schema.additionalProperties === false ? [at.slice(0, 120)] : [];
  });
}

export function strictInput<T>(schema: Parameters<typeof fromJsonSchema>[0] & SchemaNode): ReturnType<typeof fromJsonSchema<T>> {
  const base = fromJsonSchema<T>(schema);
  const standard = base['~standard'];
  return {
    ...base,
    '~standard': {
      ...standard,
      validate: (value, ...rest) => {
        const unknown = unknownFields(schema, value).slice(0, 10);
        return unknown.length === 0
          ? standard.validate(value, ...rest)
          : { issues: [{ message: `unknown field${unknown.length === 1 ? '' : 's'} ${unknown.join(', ')}; nothing was saved` }] };
      },
    },
  };
}
