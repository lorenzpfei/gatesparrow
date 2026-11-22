import { readdirSync, readFileSync } from "node:fs";
import postgres from "postgres";

export type Sql = postgres.Sql;

export const connect = (url: string): Sql =>
  postgres(url, {
    onnotice: () => {},
    types: { bigint: { to: 20, from: [20], parse: (value: string) => Number(value), serialize: (value: number) => String(value) } },
  });

const migrationsDir = new URL("../migrations/", import.meta.url);

export async function migrate(sql: Sql): Promise<string[]> {
  await sql`create table if not exists schema_migrations (name text primary key, applied_at timestamptz not null default now())`;
  const applied = new Set((await sql<{ name: string }[]>`select name from schema_migrations`).map((r) => r.name));
  const pending = readdirSync(migrationsDir)
    .filter((file) => file.endsWith(".sql") && !applied.has(file))
    .sort();
  for (const file of pending) {
    await sql.begin(async (tx) => {
      await tx.unsafe(readFileSync(new URL(file, migrationsDir), "utf8"));
      await tx`insert into schema_migrations (name) values (${file})`;
    });
  }
  return pending;
}
