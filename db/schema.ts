import { index, integer, primaryKey, sqliteTable, text } from "drizzle-orm/sqlite-core";

export const displaySessions = sqliteTable("display_sessions", {
  writerHash: text("writer_hash").primaryKey(),
  pairCode: text("pair_code").notNull().unique(),
  codeExpiresAt: integer("code_expires_at").notNull(),
  viewerHash: text("viewer_hash").unique(),
  expiresAt: integer("expires_at").notNull(),
  revision: integer("revision").notNull().default(0),
  snapshot: text("snapshot"),
}, table => [index("display_sessions_expiry").on(table.expiresAt)]);

export const displayHistory = sqliteTable("display_history", {
  writerHash: text("writer_hash").notNull().references(() => displaySessions.writerHash, { onDelete: "cascade" }),
  questionId: text("question_id").notNull(),
  revision: integer("revision").notNull(),
  snapshot: text("snapshot").notNull(),
}, table => [
  primaryKey({ columns: [table.writerHash, table.questionId] }),
  index("display_history_room_revision").on(table.writerHash, table.revision),
]);

// Relay is a single-owner vault. Documents and filenames stay inside the
// browser-encrypted payload. The unlock password and key never reach D1.
export const relayBackground = sqliteTable("relay_background", {
  id: integer("id").primaryKey(),
  ownerHash: text("owner_hash").notNull(),
  salt: text("salt").notNull(),
  iv: text("iv").notNull(),
  revision: integer("revision").notNull(),
  writeId: text("write_id").notNull(),
});

export const relayBackgroundChunks = sqliteTable("relay_background_chunks", {
  vaultId: integer("vault_id").notNull().references(() => relayBackground.id, { onDelete: "cascade" }),
  position: integer("position").notNull(),
  ciphertext: text("ciphertext").notNull(),
}, table => [primaryKey({ columns: [table.vaultId, table.position] })]);

// Short-lived WebRTC signaling only. The Relay camera stream and solver
// results travel outside these tables.
export const relayPairs = sqliteTable("relay_pairs", {
  code: text("code").primaryKey(),
  displayHash: text("display_hash").notNull(),
  captureHash: text("capture_hash"),
  offer: text("offer"),
  answer: text("answer"),
  expiresAt: integer("expires_at").notNull(),
}, table => [index("relay_pairs_expiry").on(table.expiresAt)]);

export const relayPairAttempts = sqliteTable("relay_pair_attempts", {
  bucket: text("bucket").primaryKey(),
  attempts: integer("attempts").notNull(),
  expiresAt: integer("expires_at").notNull(),
}, table => [index("relay_pair_attempts_expiry").on(table.expiresAt)]);
