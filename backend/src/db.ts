import postgres from "postgres";
import { migrations } from "./migrations.ts";

export type Sql = postgres.Sql;

export const connect = (url: string): Sql =>
  postgres(url, {
    onnotice: () => {},
    prepare: false,
    max: 5,
    idle_timeout: 20,
    types: { bigint: { to: 20, from: [20], parse: (value: string) => Number(value), serialize: (value: number) => String(value) } },
  });

const MIGRATION_LOCK = 724_301;

export async function migrate(sql: Sql): Promise<string[]> {
  return sql.begin(async (tx) => {
    await tx`select pg_advisory_xact_lock(${MIGRATION_LOCK})`;
    await tx`create table if not exists schema_migrations (name text primary key, applied_at timestamptz not null default now())`;
    const applied = new Set((await tx<{ name: string }[]>`select name from schema_migrations`).map((r) => r.name));
    const pending = migrations.filter((m) => !applied.has(m.name));
    for (const migration of pending) {
      await tx.unsafe(migration.sql);
      await tx`insert into schema_migrations (name) values (${migration.name})`;
    }
    return pending.map((m) => m.name);
  });
}
