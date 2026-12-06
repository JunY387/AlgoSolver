import { index, integer, sqliteTable, text } from "drizzle-orm/sqlite-core";

export const displaySessions = sqliteTable("display_sessions", {
  writerHash: text("writer_hash").primaryKey(),
  pairCode: text("pair_code").notNull().unique(),
  codeExpiresAt: integer("code_expires_at").notNull(),
  viewerHash: text("viewer_hash").unique(),
  expiresAt: integer("expires_at").notNull(),
  revision: integer("revision").notNull().default(0),
  snapshot: text("snapshot"),
}, table => [index("display_sessions_expiry").on(table.expiresAt)]);
