/**
 * Lossless Claw Memory store: atomic conversation archival, hierarchical summary DAG
 * (`lcm_summaries` + parents/messages), FTS5/regex search, bounded recursive expansion,
 * and Novel-Scoped Decision & Rejection Ledger persistence.
 *
 * @module @deepseek-ai/dsh-cangjie-lcm/store
 */

import { createHash, randomUUID } from 'node:crypto'
import type { ContentBlock } from '@deepseek-ai/dsh-llm'
import type { Session, SessionEvent } from '@deepseek-ai/dsh-session'
import type { LcmDatabaseLease } from './db.ts'

export type LedgerAction =
  | 'confirm_iron_rule'
  | 'confirm_anchor'
  | 'update_iteration'
  | 'reject'
  | 'retire_anchor'
  | 'retire_iron_rule'

export type SpecStage =
  | 'stage_1_concept'
  | 'stage_2_world_power'
  | 'stage_3_cast_hooks'
  | 'stage_4_blueprint_ready'

export interface SpecBoardState {
  readonly novelId: string
  readonly currentStage: SpecStage
  readonly locked: readonly string[]
  readonly pending: readonly string[]
  readonly rejected: readonly string[]
  readonly updatedAt: string
}

export interface LedgerEntryRecord {
  readonly id: string
  readonly novelId: string
  readonly entryType: 'iron_rule' | 'anchor' | 'iteration' | 'rejection'
  readonly topicKey: string
  readonly version: number
  readonly status: string
  readonly summary: string
  readonly reason: string
  readonly sourceSessionId?: string
  readonly sourceTurn?: number
  readonly active: boolean
  readonly updatedAt: string
}

export interface LedgerSnapshot {
  readonly novelId: string
  readonly ledgerVersion: number
  readonly ironRules: readonly LedgerEntryRecord[]
  readonly anchors: readonly LedgerEntryRecord[]
  readonly iterations: readonly LedgerEntryRecord[]
  readonly rejections: readonly LedgerEntryRecord[]
  readonly specBoard: SpecBoardState | null
}

export interface NovelBinding {
  readonly sessionId: string
  readonly novelId: string
  readonly novelTitle?: string
  readonly updatedAt: string
}

export interface GrepMatch {
  readonly matchType: 'message' | 'summary'
  readonly id: string
  readonly seq?: number
  readonly conversationSessionId: string
  readonly role?: string
  readonly depth?: number
  readonly createdAt: string
  readonly snippet: string
}

export interface DescribeSummaryResult {
  readonly summaryId: string
  readonly conversationSessionId: string
  readonly kind: 'leaf' | 'condensed'
  readonly depth: number
  readonly content: string
  readonly tokenCount: number
  readonly descendantCount: number
  readonly earliestSeq?: number
  readonly latestSeq?: number
  readonly childSummaryIds: readonly string[]
  readonly messageSeqs: readonly number[]
  readonly createdAt: string
}

export interface ExpandSummaryNode {
  readonly summaryId: string
  readonly kind: 'leaf' | 'condensed'
  readonly depth: number
  readonly content: string
  readonly tokenCount: number
  readonly messages?: readonly {
    readonly messageId: number
    readonly seq: number
    readonly role: string
    readonly content: string
  }[]
}

export interface ExpandResult {
  readonly expansions: readonly ExpandSummaryNode[]
  readonly citedSummaryIds: readonly string[]
  readonly totalTokens: number
  readonly truncated: boolean
}

const SUMMARY_TAG_RE = /<lcm-summary\s+id="(sum_[a-f0-9]+)"/g

/** Rough heuristic token estimator aligned with 3-4 chars / token + CJK safety. */
export function estimateTextTokens(text: string): number {
  if (text.length === 0) return 0
  return Math.max(1, Math.ceil(text.length / 3))
}

/** Extract prior LCM summary IDs embedded inside compacted messages. */
export function extractEmbeddedSummaryIds(text: string): string[] {
  const found: string[] = []
  const seen = new Set<string>()
  SUMMARY_TAG_RE.lastIndex = 0
  let match: RegExpExecArray | null
  while ((match = SUMMARY_TAG_RE.exec(text)) !== null) {
    const id = match[1]
    if (id !== undefined && !seen.has(id)) {
      seen.add(id)
      found.push(id)
    }
  }
  return found
}

function renderBlocksText(blocks: readonly ContentBlock[]): string {
  const parts: string[] = []
  for (const block of blocks) {
    if (block.type === 'text' || block.type === 'reasoning') {
      if (block.text.length > 0) parts.push(block.text)
    } else if (block.type === 'tool-call') {
      parts.push(`[tool-call ${block.name}] ${JSON.stringify(block.arguments)}`)
    } else if (block.type === 'image') {
      parts.push('[image]')
    } else if (block.type === 'file') {
      parts.push(`[file ${block.attachment.name}]`)
    }
  }
  return parts.join('\n')
}

function extractEventSearchText(event: SessionEvent): {
  role: string
  sourceKind: string
  text: string
  turn?: number
} | null {
  switch (event.type) {
    case 'user/message': {
      const sourceKind = event.data.source.kind
      if (sourceKind === 'compact-checkpoint' || sourceKind === 'cangjie-ledger') {
        return null
      }
      const text = renderBlocksText(event.data.content)
      return { role: 'user', sourceKind, text }
    }
    case 'assistant/message': {
      const text = renderBlocksText(event.data.message.content)
      return {
        role: 'assistant',
        sourceKind: 'assistant',
        text,
        turn: event.data.turn,
      }
    }
    case 'tool/result': {
      const rendered = renderBlocksText(event.data.message.content)
      const hasErr = event.data.error !== undefined || event.data.message.isError === true
      const prefix = `[tool-result ${event.data.message.toolCallId}${hasErr ? ' ERROR' : ''}]`
      return {
        role: 'tool',
        sourceKind: 'tool-result',
        text: rendered.length > 0 ? `${prefix}\n${rendered}` : prefix,
        turn: event.data.turn,
      }
    }
    default:
      return null
  }
}

function sanitizeFtsQuery(query: string): string {
  const tokens = query
    .trim()
    .split(/\s+/)
    .map(part => part.replace(/["*^():]/g, '').trim())
    .filter(part => part.length > 0)
  if (tokens.length === 0) return '""'
  return tokens.map(token => `"${token.replace(/"/g, '""')}"`).join(' OR ')
}

function truncateSnippet(text: string, maxLen = 220): string {
  const single = text.replace(/\s+/g, ' ').trim()
  if (single.length <= maxLen) return single
  return `${single.slice(0, maxLen - 3)}...`
}

function mapLedgerRow(row: Record<string, unknown>): LedgerEntryRecord {
  const sourceSessionId = typeof row.source_session_id === 'string' ? row.source_session_id : undefined
  const sourceTurn = typeof row.source_turn === 'number' ? row.source_turn : undefined
  return {
    id: String(row.id),
    novelId: String(row.novel_id),
    entryType: row.entry_type as 'iron_rule' | 'anchor' | 'iteration' | 'rejection',
    topicKey: String(row.topic_key),
    version: Number(row.version),
    status: String(row.status),
    summary: String(row.summary),
    reason: String(row.reason ?? ''),
    ...(sourceSessionId !== undefined ? { sourceSessionId } : {}),
    ...(sourceTurn !== undefined ? { sourceTurn } : {}),
    active: Number(row.active) === 1,
    updatedAt: String(row.updated_at),
  }
}

/** Core persistent store over `LcmDatabaseLease`. */
export class LcmStore {
  constructor(readonly lease: LcmDatabaseLease) {}

  private get db() {
    return this.lease.db
  }

  /** Ensure a conversation row exists for `sessionId` and return its numeric PK. */
  ensureConversation(sessionId: string, novelId?: string, title?: string): number {
    const now = new Date().toISOString()
    const existing = this.db
      .prepare('SELECT conversation_id, novel_id, title FROM lcm_conversations WHERE session_id = ?')
      .get(sessionId) as { conversation_id: number; novel_id: string | null; title: string | null } | undefined
    if (existing !== undefined) {
      if ((novelId !== undefined && existing.novel_id !== novelId) || (title !== undefined && existing.title !== title)) {
        this.db.prepare(
          'UPDATE lcm_conversations SET novel_id = COALESCE(?, novel_id), title = COALESCE(?, title), updated_at = ? WHERE conversation_id = ?',
        ).run(novelId ?? null, title ?? null, now, existing.conversation_id)
      }
      return existing.conversation_id
    }
    const inserted = this.db.prepare(
      'INSERT INTO lcm_conversations (session_id, novel_id, title, created_at, updated_at) VALUES (?, ?, ?, ?, ?)',
    ).run(sessionId, novelId ?? null, title ?? null, now, now)
    return Number(inserted.lastInsertRowid)
  }

  /** Backfill all model-visible historical events of a Session idempotently. */
  backfillSession(session: Session): void {
    // oxlint-disable-next-line typescript/no-deprecated -- lossless archival reads complete history once at mount/create
    const events = session.snapshotEvents()
    for (const event of events) {
      this.ingestSessionEvent(session, event)
    }
  }

  /** Losslessly archive one session event into `lcm_messages` (idempotent on `(conversation_id, seq)`). */
  ingestSessionEvent(session: Session, event: SessionEvent): void {
    const extracted = extractEventSearchText(event)
    if (extracted === null) return
    const binding = this.getSessionNovelBinding(session.id)
    const convId = this.ensureConversation(session.id, binding?.novelId)
    const createdAt = typeof event.time === 'number'
      ? new Date(event.time).toISOString()
      : new Date().toISOString()
    const rawJson = JSON.stringify(event)
    const tokens = estimateTextTokens(extracted.text)
    this.db.prepare(
      `INSERT OR IGNORE INTO lcm_messages
        (conversation_id, seq, role, source_kind, content, raw_json, token_count, turn, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).run(
      convId,
      event.seq,
      extracted.role,
      extracted.sourceKind,
      extracted.text,
      rawJson,
      tokens,
      extracted.turn ?? null,
      createdAt,
    )
  }

  private runInTransaction<T>(fn: () => T): T {
    this.db.exec('BEGIN IMMEDIATE')
    try {
      const result = fn()
      this.db.exec('COMMIT')
      return result
    } catch (err) {
      try {
        this.db.exec('ROLLBACK')
      } catch {
        // Ignore rollback error if transaction already aborted.
      }
      throw err
    }
  }

  /** Persist a compacted DAG summary node linking source messages and child summaries. */
  createSummaryNode(params: {
    readonly sessionId: string
    readonly content: string
    readonly shadowedSeqs: readonly number[]
    readonly childSummaryIds: readonly string[]
  }): string {
    return this.runInTransaction(() => {
      const convId = this.ensureConversation(params.sessionId)
      const now = new Date().toISOString()
      const uniqueChildren = [...new Set(params.childSummaryIds)]
      let maxChildDepth = -1
      let childDescendantTotal = 0

      for (const childId of uniqueChildren) {
        const childRow = this.db
          .prepare('SELECT depth, descendant_count FROM lcm_summaries WHERE summary_id = ?')
          .get(childId) as { depth: number; descendant_count: number } | undefined
        if (childRow !== undefined) {
          if (childRow.depth > maxChildDepth) maxChildDepth = childRow.depth
          childDescendantTotal += childRow.descendant_count + 1
        }
      }

      const kind: 'leaf' | 'condensed' = uniqueChildren.length > 0 ? 'condensed' : 'leaf'
      const depth = kind === 'condensed' ? maxChildDepth + 1 : 0
      const hash = createHash('sha256')
        .update(params.sessionId)
        .update('\0')
        .update(now)
        .update('\0')
        .update(params.shadowedSeqs.join(','))
        .update('\0')
        .update(params.content)
        .update('\0')
        .update(randomUUID())
        .digest('hex')
        .slice(0, 16)
      const summaryId = `sum_${hash}`
      const tokenCount = estimateTextTokens(params.content)

      const seqs = params.shadowedSeqs
      let earliestSeq: number | null = null
      let latestSeq: number | null = null
      for (const seq of seqs) {
        if (earliestSeq === null || seq < earliestSeq) earliestSeq = seq
        if (latestSeq === null || seq > latestSeq) latestSeq = seq
      }

      const msgRows: Array<{ message_id: number; seq: number }> = []
      const CHUNK_SIZE = 500
      for (let i = 0; i < seqs.length; i += CHUNK_SIZE) {
        const chunk = seqs.slice(i, i + CHUNK_SIZE)
        const batch = this.db
          .prepare(
            `SELECT message_id, seq FROM lcm_messages
             WHERE conversation_id = ? AND seq IN (${chunk.map(() => '?').join(',')})
             ORDER BY seq ASC`,
          )
          .all(convId, ...chunk) as Array<{ message_id: number; seq: number }>
        msgRows.push(...batch)
      }
      msgRows.sort((a, b) => a.seq - b.seq)

      const descendantCount = msgRows.length + childDescendantTotal

      this.db.prepare(
        `INSERT INTO lcm_summaries
          (summary_id, conversation_id, kind, depth, content, token_count, descendant_count, earliest_seq, latest_seq, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      ).run(
        summaryId,
        convId,
        kind,
        depth,
        params.content,
        tokenCount,
        descendantCount,
        earliestSeq,
        latestSeq,
        now,
      )

      const insertMsg = this.db.prepare(
        'INSERT OR IGNORE INTO lcm_summary_messages (summary_id, message_id, ordinal) VALUES (?, ?, ?)',
      )
      msgRows.forEach((row, index) => {
        insertMsg.run(summaryId, row.message_id, index)
      })

      const insertParent = this.db.prepare(
        'INSERT OR IGNORE INTO lcm_summary_parents (summary_id, parent_summary_id, ordinal) VALUES (?, ?, ?)',
      )
      uniqueChildren.forEach((childId, index) => {
        insertParent.run(summaryId, childId, index)
      })

      if (this.lease.features.fts5Available) {
        this.db.prepare('INSERT INTO lcm_summaries_fts (summary_id, content) VALUES (?, ?)').run(summaryId, params.content)
      }

      return summaryId
    })
  }

  /** Grep across archived raw messages and/or DAG summaries scoped by session, novel, or all conversations. */
  grep(options: {
    readonly pattern: string
    readonly mode?: 'regex' | 'full_text'
    readonly scope?: 'messages' | 'summaries' | 'both'
    readonly sessionId?: string
    readonly novelId?: string
    readonly allConversations?: boolean
    readonly limit?: number
  }): GrepMatch[] {
    const mode = options.mode ?? 'regex'
    const scope = options.scope ?? 'both'
    const limit = Math.max(1, Math.min(200, options.limit ?? 50))
    const matches: GrepMatch[] = []

    const convFilter = this.buildConversationScopeClause(options)
    let matcher: RegExp | null = null
    if (mode === 'regex') {
      try {
        matcher = new RegExp(options.pattern, 'iu')
      } catch (err) {
        throw new Error(`Invalid regex pattern "${options.pattern}": ${err instanceof Error ? err.message : String(err)}`)
      }
    }
    const containsCjk = /[\u3400-\u9fff\uf900-\ufaff]/.test(options.pattern)
    const likePattern = `%${options.pattern.toLowerCase().replace(/[\\%_]/g, '\\$&')}%`

    if (scope === 'messages' || scope === 'both') {
      let rows: Array<{
        message_id: number
        seq: number
        role: string
        content: string
        created_at: string
        session_id: string
      }>
      if (mode === 'full_text' && this.lease.features.fts5Available && !containsCjk) {
        const ftsQuery = sanitizeFtsQuery(options.pattern)
        rows = this.db.prepare(
          `SELECT m.message_id, m.seq, m.role, m.content, m.created_at, c.session_id
           FROM lcm_messages_fts f
           JOIN lcm_messages m ON m.message_id = f.rowid
           JOIN lcm_conversations c ON c.conversation_id = m.conversation_id
           WHERE lcm_messages_fts MATCH ? ${convFilter.sql}
           ORDER BY m.message_id DESC
           LIMIT ?`,
        ).all(ftsQuery, ...convFilter.params, limit) as typeof rows
      } else if (mode === 'full_text') {
        rows = this.db.prepare(
          `SELECT m.message_id, m.seq, m.role, m.content, m.created_at, c.session_id
           FROM lcm_messages m
           JOIN lcm_conversations c ON c.conversation_id = m.conversation_id
           WHERE 1=1 ${convFilter.sql} AND lower(m.content) LIKE ? ESCAPE '\\'
           ORDER BY m.message_id DESC
           LIMIT ?`,
        ).all(...convFilter.params, likePattern, limit) as typeof rows
      } else {
        const candidateRows = this.db.prepare(
          `SELECT m.message_id, m.seq, m.role, m.content, m.created_at, c.session_id
           FROM lcm_messages m
           JOIN lcm_conversations c ON c.conversation_id = m.conversation_id
           WHERE 1=1 ${convFilter.sql}
           ORDER BY m.message_id DESC
           LIMIT ?`,
        ).all(...convFilter.params, 2000) as Array<{
          message_id: number
          seq: number
          role: string
          content: string
          created_at: string
          session_id: string
        }>
        rows = candidateRows
          .filter(row => matcher!.test(row.content))
          .slice(0, limit)
      }
      for (const row of rows) {
        matches.push({
          matchType: 'message',
          id: `msg_${row.message_id}`,
          seq: row.seq,
          conversationSessionId: row.session_id,
          role: row.role,
          createdAt: row.created_at,
          snippet: truncateSnippet(row.content),
        })
      }
    }

    if (scope === 'summaries' || scope === 'both') {
      const remaining = limit - matches.length
      if (remaining > 0) {
        const filtered = mode === 'full_text'
          ? (this.db.prepare(
              `SELECT s.summary_id, s.depth, s.content, s.created_at, c.session_id
               FROM lcm_summaries s
               JOIN lcm_conversations c ON c.conversation_id = s.conversation_id
               WHERE 1=1 ${convFilter.sql} AND lower(s.content) LIKE ? ESCAPE '\\'
               ORDER BY s.created_at DESC
               LIMIT ?`,
            ).all(...convFilter.params, likePattern, remaining) as Array<{
              summary_id: string
              depth: number
              content: string
              created_at: string
              session_id: string
            }>)
          : (this.db.prepare(
              `SELECT s.summary_id, s.depth, s.content, s.created_at, c.session_id
               FROM lcm_summaries s
               JOIN lcm_conversations c ON c.conversation_id = s.conversation_id
               WHERE 1=1 ${convFilter.sql}
               ORDER BY s.created_at DESC
               LIMIT 500`,
            ).all(...convFilter.params) as Array<{
              summary_id: string
              depth: number
              content: string
              created_at: string
              session_id: string
            }>)
              .filter(row => matcher!.test(row.content))
              .slice(0, remaining)
        for (const row of filtered) {
          matches.push({
            matchType: 'summary',
            id: row.summary_id,
            conversationSessionId: row.session_id,
            depth: row.depth,
            createdAt: row.created_at,
            snippet: truncateSnippet(row.content),
          })
        }
      }
    }

    return matches.slice(0, limit)
  }

  /** Inspect metadata and immediate DAG edges for one summary ID. */
  describeSummary(summaryId: string): DescribeSummaryResult | null {
    const row = this.db.prepare(
      `SELECT s.*, c.session_id
       FROM lcm_summaries s
       JOIN lcm_conversations c ON c.conversation_id = s.conversation_id
       WHERE s.summary_id = ?`,
    ).get(summaryId) as {
      summary_id: string
      session_id: string
      kind: 'leaf' | 'condensed'
      depth: number
      content: string
      token_count: number
      descendant_count: number
      earliest_seq: number | null
      latest_seq: number | null
      created_at: string
    } | undefined
    if (row === undefined) return null

    const childRows = this.db.prepare(
      'SELECT parent_summary_id FROM lcm_summary_parents WHERE summary_id = ? ORDER BY ordinal ASC',
    ).all(summaryId) as Array<{ parent_summary_id: string }>
    const msgRows = this.db.prepare(
      `SELECT m.seq FROM lcm_summary_messages sm
       JOIN lcm_messages m ON m.message_id = sm.message_id
       WHERE sm.summary_id = ?
       ORDER BY sm.ordinal ASC`,
    ).all(summaryId) as Array<{ seq: number }>

    return {
      summaryId: row.summary_id,
      conversationSessionId: row.session_id,
      kind: row.kind,
      depth: row.depth,
      content: row.content,
      tokenCount: row.token_count,
      descendantCount: row.descendant_count,
      ...(row.earliest_seq !== null ? { earliestSeq: row.earliest_seq } : {}),
      ...(row.latest_seq !== null ? { latestSeq: row.latest_seq } : {}),
      childSummaryIds: childRows.map(r => r.parent_summary_id),
      messageSeqs: msgRows.map(r => r.seq),
      createdAt: row.created_at,
    }
  }

  /** Traverse DAG summary tree downward with cycle protection and token cap. */
  expandSummaries(options: {
    readonly summaryIds?: readonly string[]
    readonly query?: string
    readonly sessionId?: string
    readonly maxDepth?: number
    readonly tokenCap?: number
    readonly includeMessages?: boolean
  }): ExpandResult {
    const maxDepth = Math.max(1, options.maxDepth ?? 3)
    const tokenCap = Math.max(500, options.tokenCap ?? 12_000)
    const includeMessages = options.includeMessages ?? true

    let seeds = options.summaryIds ? [...options.summaryIds] : []
    if (seeds.length === 0 && options.query !== undefined && options.query.trim().length > 0) {
      const found = this.grep({
        pattern: options.query,
        mode: 'full_text',
        scope: 'summaries',
        ...(options.sessionId !== undefined ? { sessionId: options.sessionId } : {}),
        limit: 5,
      })
      seeds = found.map(m => m.id)
    }

    const visited = new Set<string>()
    const expandedIds: string[] = []
    const expansions: ExpandSummaryNode[] = []
    let totalTokens = 0
    let truncated = false

    const visit = (summaryId: string, currentDepth: number): void => {
      if (visited.has(summaryId) || truncated) return
      visited.add(summaryId)

      const row = this.db.prepare('SELECT * FROM lcm_summaries WHERE summary_id = ?').get(summaryId) as {
        summary_id: string
        kind: 'leaf' | 'condensed'
        depth: number
        content: string
        token_count: number
      } | undefined
      if (row === undefined) return

      if (totalTokens + row.token_count > tokenCap && expansions.length > 0) {
        truncated = true
        return
      }
      totalTokens += row.token_count

      let messages: Array<{ messageId: number; seq: number; role: string; content: string }> | undefined
      if (includeMessages) {
        const rawMsgs = this.db.prepare(
          `SELECT m.message_id, m.seq, m.role, m.content, m.token_count
           FROM lcm_summary_messages sm
           JOIN lcm_messages m ON m.message_id = sm.message_id
           WHERE sm.summary_id = ?
           ORDER BY sm.ordinal ASC`,
        ).all(summaryId) as Array<{
          message_id: number
          seq: number
          role: string
          content: string
          token_count: number
        }>
        if (rawMsgs.length > 0) {
          messages = []
          for (const msg of rawMsgs) {
            if (totalTokens + msg.token_count > tokenCap) {
              truncated = true
              break
            }
            totalTokens += msg.token_count
            messages.push({
              messageId: msg.message_id,
              seq: msg.seq,
              role: msg.role,
              content: msg.content,
            })
          }
        }
      }

      expandedIds.push(row.summary_id)
      expansions.push({
        summaryId: row.summary_id,
        kind: row.kind,
        depth: row.depth,
        content: row.content,
        tokenCount: row.token_count,
        ...(messages !== undefined && messages.length > 0 ? { messages } : {}),
      })

      if (currentDepth < maxDepth && !truncated) {
        const children = this.db.prepare(
          'SELECT parent_summary_id FROM lcm_summary_parents WHERE summary_id = ? ORDER BY ordinal ASC',
        ).all(summaryId) as Array<{ parent_summary_id: string }>
        for (const child of children) {
          visit(child.parent_summary_id, currentDepth + 1)
          if (truncated) break
        }
      }
    }

    for (const seed of seeds) {
      visit(seed, 1)
    }

    return {
      expansions,
      citedSummaryIds: expandedIds,
      totalTokens,
      truncated,
    }
  }

  /** Bind a chat session to a `novelId` so ledger updates sync across conversations. */
  bindSessionNovel(sessionId: string, novelId: string, novelTitle?: string): NovelBinding {
    return this.runInTransaction(() => {
      const now = new Date().toISOString()
      this.db.prepare(
        `INSERT INTO ledger_session_bindings (session_id, novel_id, novel_title, updated_at)
         VALUES (?, ?, ?, ?)
         ON CONFLICT(session_id) DO UPDATE SET
           novel_id = excluded.novel_id,
           novel_title = COALESCE(excluded.novel_title, ledger_session_bindings.novel_title),
           updated_at = excluded.updated_at`,
      ).run(sessionId, novelId, novelTitle ?? null, now)
      this.ensureConversation(sessionId, novelId, novelTitle)
      return {
        sessionId,
        novelId,
        ...(novelTitle !== undefined ? { novelTitle } : {}),
        updatedAt: now,
      }
    })
  }

  /** Read the current novel binding for `sessionId`, if bound. */
  getSessionNovelBinding(sessionId: string): NovelBinding | null {
    const row = this.db.prepare(
      'SELECT session_id, novel_id, novel_title, updated_at FROM ledger_session_bindings WHERE session_id = ?',
    ).get(sessionId) as { session_id: string; novel_id: string; novel_title: string | null; updated_at: string } | undefined
    if (row === undefined) return null
    return {
      sessionId: row.session_id,
      novelId: row.novel_id,
      ...(row.novel_title !== null ? { novelTitle: row.novel_title } : {}),
      updatedAt: row.updated_at,
    }
  }

  /** Record or update an iron rule, anchor, iteration draft vN, or rejected proposal + reason, bumping ledger version. */
  recordLedgerEntry(params: {
    readonly novelId: string
    readonly action: LedgerAction
    readonly topicKey: string
    readonly summary: string
    readonly reason?: string
    readonly version?: number
    readonly sessionId?: string
    readonly turn?: number
  }): LedgerSnapshot {
    return this.runInTransaction(() => {
      const now = new Date().toISOString()
      const cleanTopic = params.topicKey.trim() || 'general'
      const entryType: 'iron_rule' | 'anchor' | 'iteration' | 'rejection' =
        params.action === 'reject'
          ? 'rejection'
          : params.action === 'update_iteration'
            ? 'iteration'
            : params.action === 'confirm_iron_rule' || params.action === 'retire_iron_rule'
              ? 'iron_rule'
              : 'anchor'

      if (params.action === 'retire_anchor' || params.action === 'retire_iron_rule') {
        const targetType = params.action === 'retire_iron_rule' ? 'iron_rule' : 'anchor'
        this.db.prepare(
          `UPDATE ledger_entries SET active = 0, status = 'retired', updated_at = ?
           WHERE novel_id = ? AND topic_key = ? AND entry_type = ?`,
        ).run(now, params.novelId, cleanTopic, targetType)
      } else if (entryType === 'rejection') {
        const id = `rej_${createHash('sha256').update(JSON.stringify([params.novelId, cleanTopic, params.summary.trim()])).digest('hex').slice(0, 12)}`
        this.db.prepare(
          `INSERT INTO ledger_entries
            (id, novel_id, entry_type, topic_key, version, status, summary, reason, source_session_id, source_turn, active, updated_at)
           VALUES (?, ?, 'rejection', ?, 1, 'rejected', ?, ?, ?, ?, 1, ?)
           ON CONFLICT(id) DO UPDATE SET
             reason = excluded.reason,
             source_session_id = COALESCE(excluded.source_session_id, ledger_entries.source_session_id),
             source_turn = COALESCE(excluded.source_turn, ledger_entries.source_turn),
             active = 1,
             updated_at = excluded.updated_at`,
        ).run(
          id,
          params.novelId,
          cleanTopic,
          params.summary.trim(),
          (params.reason ?? '用户否决').trim(),
          params.sessionId ?? null,
          params.turn ?? null,
          now,
        )
      } else {
        const existing = this.db.prepare(
          'SELECT id, version FROM ledger_entries WHERE novel_id = ? AND entry_type = ? AND topic_key = ? LIMIT 1',
        ).get(params.novelId, entryType, cleanTopic) as { id: string; version: number } | undefined
        const nextVer = params.version ?? (existing !== undefined ? existing.version + 1 : 1)
        const id = existing?.id ?? `${entryType}_${createHash('sha256').update(JSON.stringify([params.novelId, entryType, cleanTopic])).digest('hex').slice(0, 12)}`
        const status =
          entryType === 'iron_rule'
            ? 'iron_rule'
            : entryType === 'anchor'
              ? 'confirmed'
              : `draft_v${nextVer}`
        this.db.prepare(
          `INSERT INTO ledger_entries
            (id, novel_id, entry_type, topic_key, version, status, summary, reason, source_session_id, source_turn, active, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?)
           ON CONFLICT(id) DO UPDATE SET
             version = excluded.version,
             status = excluded.status,
             summary = excluded.summary,
             reason = excluded.reason,
             source_session_id = COALESCE(excluded.source_session_id, ledger_entries.source_session_id),
             source_turn = COALESCE(excluded.source_turn, ledger_entries.source_turn),
             active = 1,
             updated_at = excluded.updated_at`,
        ).run(
          id,
          params.novelId,
          entryType,
          cleanTopic,
          nextVer,
          status,
          params.summary.trim(),
          (params.reason ?? '').trim(),
          params.sessionId ?? null,
          params.turn ?? null,
          now,
        )
      }

      this.bumpLedgerVersion(params.novelId, now)

      return this.queryLedger(params.novelId)
    })
  }

  private bumpLedgerVersion(novelId: string, now = new Date().toISOString()): void {
    this.db.prepare(
      `INSERT INTO ledger_versions (novel_id, ledger_version, updated_at)
       VALUES (?, 1, ?)
       ON CONFLICT(novel_id) DO UPDATE SET
         ledger_version = ledger_versions.ledger_version + 1,
         updated_at = excluded.updated_at`,
    ).run(novelId, now)
  }

  /** Read Co-STORM Spec Board state for a novel (`null` if not initialized yet). */
  getSpecBoard(novelId: string): SpecBoardState | null {
    const row = this.db
      .prepare('SELECT novel_id, current_stage, board_json, updated_at FROM ledger_spec_boards WHERE novel_id = ?')
      .get(novelId) as { novel_id: string; current_stage: string; board_json: string; updated_at: string } | undefined
    if (row === undefined) return null
    try {
      const parsed = JSON.parse(row.board_json) as {
        locked?: string[]
        pending?: string[]
        rejected?: string[]
      }
      return {
        novelId: row.novel_id,
        currentStage: row.current_stage as SpecStage,
        locked: Array.isArray(parsed.locked) ? parsed.locked.map(String) : [],
        pending: Array.isArray(parsed.pending) ? parsed.pending.map(String) : [],
        rejected: Array.isArray(parsed.rejected) ? parsed.rejected.map(String) : [],
        updatedAt: row.updated_at,
      }
    } catch {
      return null
    }
  }

  /** Update Co-STORM Spec Board stage & slot status, bumping ledger version so history delta updates. */
  updateSpecBoard(params: {
    readonly novelId: string
    readonly currentStage: SpecStage
    readonly locked: readonly string[]
    readonly pending: readonly string[]
    readonly rejected?: readonly string[]
  }): LedgerSnapshot {
    return this.runInTransaction(() => {
      const now = new Date().toISOString()
      const payload = {
        locked: params.locked.map(s => s.trim()).filter(Boolean),
        pending: params.pending.map(s => s.trim()).filter(Boolean),
        rejected: (params.rejected ?? []).map(s => s.trim()).filter(Boolean),
      }
      this.db.prepare(
        `INSERT INTO ledger_spec_boards (novel_id, current_stage, board_json, updated_at)
         VALUES (?, ?, ?, ?)
         ON CONFLICT(novel_id) DO UPDATE SET
           current_stage = excluded.current_stage,
           board_json = excluded.board_json,
           updated_at = excluded.updated_at`,
      ).run(params.novelId, params.currentStage, JSON.stringify(payload), now)
      this.bumpLedgerVersion(params.novelId, now)
      return this.queryLedger(params.novelId)
    })
  }

  /** Read current ledger version (`0` when novel has no ledger entries yet). */
  getLedgerVersion(novelId: string): number {
    const row = this.db
      .prepare('SELECT ledger_version FROM ledger_versions WHERE novel_id = ?')
      .get(novelId) as { ledger_version: number } | undefined
    return row?.ledger_version ?? 0
  }

  /** Return all active (or all) iron rules, anchors, iterations, rejected options, and spec board for `novelId`. */
  queryLedger(novelId: string, includeRetired = false): LedgerSnapshot {
    const ledgerVersion = this.getLedgerVersion(novelId)
    const rows = this.db.prepare(
      `SELECT * FROM ledger_entries
       WHERE novel_id = ? ${includeRetired ? '' : 'AND active = 1'}
       ORDER BY updated_at ASC, id ASC`,
    ).all(novelId) as Array<Record<string, unknown>>
    const mapped = rows.map(mapLedgerRow)
    return {
      novelId,
      ledgerVersion,
      ironRules: mapped.filter(e => e.entryType === 'iron_rule'),
      anchors: mapped.filter(e => e.entryType === 'anchor'),
      iterations: mapped.filter(e => e.entryType === 'iteration'),
      rejections: mapped.filter(e => e.entryType === 'rejection'),
      specBoard: this.getSpecBoard(novelId),
    }
  }

  /** Render compact KV-cache-friendly delta block for in-history tail injection. */
  formatLedgerInjectionText(novelId: string): string | null {
    const snap = this.queryLedger(novelId, false)
    if (snap.ledgerVersion === 0 && snap.specBoard === null) return null
    const escapedNovelId = snap.novelId
      .replace(/&/g, '&amp;')
      .replace(/"/g, '&quot;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
    const lines: string[] = [
      `<cangjie-novel-ledger novel_id="${escapedNovelId}" version="${snap.ledgerVersion}">`,
      '【跨会话不可变小说决策与否决账本】以下铁律、锚点与否决记录在多次压缩与切换新对话后依然有效，取代此前旧草案：',
    ]
    if (snap.ironRules.length > 0) {
      lines.push('\n### 0. 用户核心铁律（USER IRON RULES —— 最高优先级，严禁违背 / 削弱 / 擅自加限制）')
      lines.push('> 规则铁律优先于任何流派惯例或防膨胀建议；严禁借“防崩/平衡”篡改或新增限制，仅可协助推演规则边界与爽点展开。')
      for (const rule of snap.ironRules) {
        lines.push(`- [IRON RULE · ${rule.topicKey} · v${rule.version}] ${rule.summary}`)
      }
    }
    if (snap.specBoard !== null) {
      lines.push(`\n### 0.5 立项状态盘（Spec Board · ${snap.specBoard.currentStage}）`)
      if (snap.specBoard.locked.length > 0) {
        lines.push(`- 已定：${snap.specBoard.locked.join('；')}`)
      }
      if (snap.specBoard.pending.length > 0) {
        lines.push(`- [待定]：${snap.specBoard.pending.join('；')}`)
      }
      if (snap.specBoard.rejected.length > 0) {
        lines.push(`- 已否决：${snap.specBoard.rejected.join('；')}`)
      }
    }
    if (snap.anchors.length > 0) {
      lines.push('\n### 1. 已拍板锚点（Confirmed Anchors）')
      for (const a of snap.anchors) {
        lines.push(`- [${a.topicKey} · v${a.version}] ${a.summary}`)
      }
    }
    if (snap.iterations.length > 0) {
      lines.push('\n### 2. 进行中打磨草案（Active Iterations）')
      for (const it of snap.iterations) {
        const note = it.reason.length > 0 ? `（分歧/待定：${it.reason}）` : ''
        lines.push(`- [${it.topicKey} · v${it.version}] ${it.summary}${note}`)
      }
    }
    if (snap.rejections.length > 0) {
      lines.push('\n### 3. 已否决废案（DO NOT RE-PROPOSE / 严禁重提）')
      for (const rej of snap.rejections) {
        lines.push(`- [否决 · ${rej.topicKey}] ${rej.summary} —— 否决原因：${rej.reason}`)
      }
    }
    lines.push('</cangjie-novel-ledger>')
    return lines.join('\n')
  }

  private buildConversationScopeClause(options: {
    readonly sessionId?: string
    readonly novelId?: string
    readonly allConversations?: boolean
  }): { readonly sql: string; readonly params: string[] } {
    if (options.allConversations === true) {
      return { sql: '', params: [] }
    }
    if (options.novelId !== undefined && options.novelId.length > 0) {
      return { sql: 'AND c.novel_id = ?', params: [options.novelId] }
    }
    if (options.sessionId !== undefined && options.sessionId.length > 0) {
      const binding = this.getSessionNovelBinding(options.sessionId)
      if (binding !== null) {
        return {
          sql: 'AND (c.session_id = ? OR c.novel_id = ?)',
          params: [options.sessionId, binding.novelId],
        }
      }
      return { sql: 'AND c.session_id = ?', params: [options.sessionId] }
    }
    return { sql: '', params: [] }
  }
}
