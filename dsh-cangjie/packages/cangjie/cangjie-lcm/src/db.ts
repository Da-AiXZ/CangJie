/**
 * SQLite database manager for Lossless Claw Memory (LCM) and Novel Decision Ledger.
 * Uses Node.js built-in `node:sqlite` (zero native compilation needed) with WAL sharing.
 *
 * @module @deepseek-ai/dsh-cangjie-lcm/db
 */

import { mkdirSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { resolveDshHome } from '@deepseek-ai/dsh-home-paths'

export interface LcmDbFeatures {
  readonly fts5Available: boolean
}

interface PooledDb {
  readonly db: DatabaseSync
  readonly features: LcmDbFeatures
  refCount: number
}

const sharedPools = new Map<string, PooledDb>()

/** Resolve default `cangjie-lcm.db` path inside `$DSH_HOME`. */
export function resolveDefaultLcmDbPath(explicitPath?: string): string {
  if (explicitPath !== undefined && explicitPath.length > 0) {
    return explicitPath === ':memory:' ? ':memory:' : resolve(explicitPath)
  }
  const fromEnv = process.env.CANGJIE_LCM_DB_PATH
  if (fromEnv !== undefined && fromEnv.length > 0) {
    return fromEnv === ':memory:' ? ':memory:' : resolve(fromEnv)
  }
  return resolve(resolveDshHome(), 'cangjie-lcm.db')
}

function probeFts5(db: DatabaseSync): boolean {
  try {
    db.exec('DROP TABLE IF EXISTS temp.__lcm_probe_fts')
    db.exec('CREATE VIRTUAL TABLE temp.__lcm_probe_fts USING fts5(content)')
    db.exec('DROP TABLE temp.__lcm_probe_fts')
    return true
  } catch {
    try {
      db.exec('DROP TABLE IF EXISTS temp.__lcm_probe_fts')
    } catch {
      // Ignore probe cleanup failure.
    }
    return false
  }
}

function runInImmediateTransaction<T>(db: DatabaseSync, fn: () => T): T {
  db.exec('BEGIN IMMEDIATE')
  try {
    const result = fn()
    db.exec('COMMIT')
    return result
  } catch (err) {
    try {
      db.exec('ROLLBACK')
    } catch {
      // Ignore rollback error if transaction already aborted.
    }
    throw err
  }
}

function runMigrations(db: DatabaseSync, features: LcmDbFeatures): void {
  db.exec(`
    PRAGMA busy_timeout = 5000;
    PRAGMA journal_mode = WAL;
    PRAGMA foreign_keys = ON;

    CREATE TABLE IF NOT EXISTS lcm_conversations (
      conversation_id INTEGER PRIMARY KEY AUTOINCREMENT,
      session_id TEXT NOT NULL UNIQUE,
      novel_id TEXT,
      title TEXT,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );

    CREATE INDEX IF NOT EXISTS idx_lcm_conversations_novel
      ON lcm_conversations(novel_id);

    CREATE TABLE IF NOT EXISTS lcm_messages (
      message_id INTEGER PRIMARY KEY AUTOINCREMENT,
      conversation_id INTEGER NOT NULL REFERENCES lcm_conversations(conversation_id) ON DELETE CASCADE,
      seq INTEGER NOT NULL,
      role TEXT NOT NULL,
      source_kind TEXT NOT NULL,
      content TEXT NOT NULL,
      raw_json TEXT NOT NULL,
      token_count INTEGER NOT NULL DEFAULT 0,
      turn INTEGER,
      created_at TEXT NOT NULL,
      UNIQUE(conversation_id, seq)
    );

    CREATE INDEX IF NOT EXISTS idx_lcm_messages_conv_seq
      ON lcm_messages(conversation_id, seq);

    CREATE TABLE IF NOT EXISTS lcm_summaries (
      summary_id TEXT PRIMARY KEY,
      conversation_id INTEGER NOT NULL REFERENCES lcm_conversations(conversation_id) ON DELETE CASCADE,
      kind TEXT NOT NULL CHECK(kind IN ('leaf', 'condensed')),
      depth INTEGER NOT NULL DEFAULT 0,
      content TEXT NOT NULL,
      token_count INTEGER NOT NULL DEFAULT 0,
      descendant_count INTEGER NOT NULL DEFAULT 0,
      earliest_seq INTEGER,
      latest_seq INTEGER,
      created_at TEXT NOT NULL
    );

    CREATE INDEX IF NOT EXISTS idx_lcm_summaries_conv
      ON lcm_summaries(conversation_id, depth, created_at);

    CREATE TABLE IF NOT EXISTS lcm_summary_messages (
      summary_id TEXT NOT NULL REFERENCES lcm_summaries(summary_id) ON DELETE CASCADE,
      message_id INTEGER NOT NULL REFERENCES lcm_messages(message_id) ON DELETE CASCADE,
      ordinal INTEGER NOT NULL,
      PRIMARY KEY(summary_id, message_id)
    );

    CREATE TABLE IF NOT EXISTS lcm_summary_parents (
      summary_id TEXT NOT NULL REFERENCES lcm_summaries(summary_id) ON DELETE CASCADE,
      parent_summary_id TEXT NOT NULL REFERENCES lcm_summaries(summary_id) ON DELETE CASCADE,
      ordinal INTEGER NOT NULL,
      PRIMARY KEY(summary_id, parent_summary_id)
    );

    CREATE TABLE IF NOT EXISTS ledger_session_bindings (
      session_id TEXT PRIMARY KEY,
      novel_id TEXT NOT NULL,
      novel_title TEXT,
      updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS ledger_entries (
      id TEXT PRIMARY KEY,
      novel_id TEXT NOT NULL,
      entry_type TEXT NOT NULL CHECK(entry_type IN ('iron_rule', 'anchor', 'iteration', 'rejection')),
      topic_key TEXT NOT NULL,
      version INTEGER NOT NULL DEFAULT 1,
      status TEXT NOT NULL,
      summary TEXT NOT NULL,
      reason TEXT NOT NULL DEFAULT '',
      source_session_id TEXT,
      source_turn INTEGER,
      active INTEGER NOT NULL DEFAULT 1,
      updated_at TEXT NOT NULL
    );

    CREATE INDEX IF NOT EXISTS idx_ledger_entries_novel
      ON ledger_entries(novel_id, entry_type, active, updated_at);

    CREATE TABLE IF NOT EXISTS ledger_versions (
      novel_id TEXT PRIMARY KEY,
      ledger_version INTEGER NOT NULL DEFAULT 1,
      updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS ledger_spec_boards (
      novel_id TEXT PRIMARY KEY,
      current_stage TEXT NOT NULL DEFAULT 'stage_1_concept',
      board_json TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );
  `)

  // Upgrade legacy ledger_entries CHECK constraint in-place when opening an older DB.
  runInImmediateTransaction(db, () => {
    const existingLedgerSql = db
      .prepare("SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'ledger_entries'")
      .get() as { sql?: string } | undefined
    if (existingLedgerSql?.sql !== undefined && !existingLedgerSql.sql.includes("'iron_rule'")) {
      db.exec(`
        ALTER TABLE ledger_entries RENAME TO ledger_entries_v1_backup;
        CREATE TABLE ledger_entries (
          id TEXT PRIMARY KEY,
          novel_id TEXT NOT NULL,
          entry_type TEXT NOT NULL CHECK(entry_type IN ('iron_rule', 'anchor', 'iteration', 'rejection')),
          topic_key TEXT NOT NULL,
          version INTEGER NOT NULL DEFAULT 1,
          status TEXT NOT NULL,
          summary TEXT NOT NULL,
          reason TEXT NOT NULL DEFAULT '',
          source_session_id TEXT,
          source_turn INTEGER,
          active INTEGER NOT NULL DEFAULT 1,
          updated_at TEXT NOT NULL
        );
        INSERT INTO ledger_entries SELECT * FROM ledger_entries_v1_backup;
        DROP TABLE ledger_entries_v1_backup;
        CREATE INDEX IF NOT EXISTS idx_ledger_entries_novel
          ON ledger_entries(novel_id, entry_type, active, updated_at);
      `)
    }
  })

  if (features.fts5Available) {
    db.exec(`
      CREATE VIRTUAL TABLE IF NOT EXISTS lcm_messages_fts USING fts5(
        content,
        content='lcm_messages',
        content_rowid='message_id'
      );
      CREATE TRIGGER IF NOT EXISTS trg_lcm_messages_ai AFTER INSERT ON lcm_messages BEGIN
        INSERT INTO lcm_messages_fts(rowid, content) VALUES (new.message_id, new.content);
      END;
      CREATE TRIGGER IF NOT EXISTS trg_lcm_messages_ad AFTER DELETE ON lcm_messages BEGIN
        INSERT INTO lcm_messages_fts(lcm_messages_fts, rowid, content) VALUES('delete', old.message_id, old.content);
      END;

      CREATE VIRTUAL TABLE IF NOT EXISTS lcm_summaries_fts USING fts5(
        summary_id UNINDEXED,
        content
      );
    `)
  }
}

export interface LcmDatabaseLease {
  readonly path: string
  readonly db: DatabaseSync
  readonly features: LcmDbFeatures
  release(): void
}

/**
 * Acquire a pooled (or dedicated `:memory:`) SQLite handle for `dbPath`.
 * Ref-counting prevents closing an active database while sibling agent scopes remain mounted.
 */
export function acquireLcmDatabase(dbPath?: string): LcmDatabaseLease {
  const resolvedPath = resolveDefaultLcmDbPath(dbPath)
  if (resolvedPath !== ':memory:') {
    mkdirSync(dirname(resolvedPath), { recursive: true, mode: 0o700 })
    const existing = sharedPools.get(resolvedPath)
    if (existing !== undefined) {
      existing.refCount += 1
      let released = false
      return {
        path: resolvedPath,
        db: existing.db,
        features: existing.features,
        release() {
          if (released) return
          released = true
          existing.refCount -= 1
          if (existing.refCount <= 0) {
            sharedPools.delete(resolvedPath)
            existing.db.close()
          }
        },
      }
    }
  }

  const db = new DatabaseSync(resolvedPath)
  let features: LcmDbFeatures
  try {
    features = { fts5Available: probeFts5(db) }
    runMigrations(db, features)
  } catch (err) {
    try {
      db.close()
    } catch {
      // Ignore close error while propagating init failure.
    }
    throw err
  }

  if (resolvedPath === ':memory:') {
    let released = false
    return {
      path: resolvedPath,
      db,
      features,
      release() {
        if (released) return
        released = true
        db.close()
      },
    }
  }

  const entry: PooledDb = { db, features, refCount: 1 }
  sharedPools.set(resolvedPath, entry)
  let released = false
  return {
    path: resolvedPath,
    db,
    features,
    release() {
      if (released) return
      released = true
      entry.refCount -= 1
      if (entry.refCount <= 0) {
        sharedPools.delete(resolvedPath)
        db.close()
      }
    },
  }
}
