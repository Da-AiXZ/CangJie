/**
 * Lossless Claw Memory query tools (`lcm_grep`, `lcm_describe`, `lcm_expand`),
 * Cross-Session Novel Decision & Rejection Ledger tools (`ledger_bind_novel`,
 * `ledger_record`, `ledger_query`), and KV-Cache-Safe `in-history` Delta Injector.
 *
 * @module @deepseek-ai/dsh-cangjie-lcm/tools
 */

import { existsSync, readFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import type { Context } from '@deepseek-ai/cordis'
import z from '@deepseek-ai/schemastery'
import { defineTool } from '@deepseek-ai/dsh-tools'
import { createUserMessage, type ContextFormed } from '@deepseek-ai/dsh-llm'
import type { PreStepDecision } from '@deepseek-ai/dsh-agent'
import { isReplacementSurfaceEvent } from '@deepseek-ai/dsh-session'
import type {} from '@deepseek-ai/dsh-session-projection'
import type { JsonValue } from '@deepseek-ai/dsh-util-values'
import { z as zod } from 'zod'
import { acquireLcmDatabase } from './db.ts'
import { LcmStore, type LedgerAction, type SpecStage } from './store.ts'

declare module '@deepseek-ai/dsh-llm' {
  interface MessageSourceMap {
    'cangjie-ledger': { kind: 'cangjie-ledger' } & ContextFormed
  }
}

export interface LcmToolsConfig {
  readonly dbPath?: string
  /** Optional default novelId inferred for sessions before explicit `ledger_bind_novel`. */
  readonly defaultNovelId?: string
  /** When true (e.g., Red-Team Critic subagent), omit mutating ledger write tools. */
  readonly readOnly?: boolean
}

export const name = 'cangjie-lcm-tools'
export const inject = ['tools', 'agents', 'sessionProjections']

export const Config: z<LcmToolsConfig> = z.object({
  dbPath: z.string(),
  defaultNovelId: z.string(),
  readOnly: z.boolean().default(false),
})

const ledgerProjectionSchema = zod.object({
  boundNovelId: zod.string().nullable(),
  injectedLedgerVersion: zod.number(),
  lastSeq: zod.number().nullable(),
})

const WORKSPACE_MARKER_FILE = '.cangjie-novel.json'

interface BoundWorkspaceNovel {
  readonly exactNovelId?: string
  readonly safeFolder: string
}

function getAgentCwd(exec: { readonly agent?: unknown }): string | undefined {
  const session = (exec.agent as {
    session?: { header?: { cwd?: string }; meta?: { cwd?: string } }
  } | undefined)?.session
  return session?.header?.cwd ?? session?.meta?.cwd
}

function safeWorkspaceKey(raw: string): string {
  const cleaned = raw.trim().replace(/[^a-zA-Z0-9_-]/g, '_')
  return cleaned.length > 0 ? cleaned : 'default'
}

function resolveBoundWorkspaceNovel(agentCwd: string | undefined): BoundWorkspaceNovel | null {
  if (agentCwd === undefined || agentCwd.trim().length === 0) return null
  const abs = resolve(agentCwd.trim())
  const folderMatch = abs.match(/[/\\]workspaces[/\\]([^/\\]+)$/)
  const safeFolder = folderMatch?.[1]
  const markerPath = join(abs, WORKSPACE_MARKER_FILE)
  if (existsSync(markerPath)) {
    try {
      const parsed = JSON.parse(readFileSync(markerPath, 'utf8')) as { novelId?: unknown }
      if (typeof parsed.novelId === 'string' && parsed.novelId.trim().length > 0) {
        return {
          exactNovelId: parsed.novelId.trim(),
          safeFolder: safeFolder ?? safeWorkspaceKey(parsed.novelId),
        }
      }
    } catch {
      // Fall back to folder slug.
    }
  }
  if (safeFolder !== undefined && safeFolder.length > 0) {
    return { safeFolder }
  }
  return null
}

function matchesBoundNovel(bound: BoundWorkspaceNovel, requestedNovelId: string): boolean {
  const clean = requestedNovelId.trim()
  if (clean.length === 0) return false
  if (bound.exactNovelId !== undefined) return clean === bound.exactNovelId
  return safeWorkspaceKey(clean) === bound.safeFolder
}

function assertLcmNovelAllowed(exec: { readonly agent?: unknown }, explicitNovelId: unknown, actionLabel: string): void {
  const bound = resolveBoundWorkspaceNovel(getAgentCwd(exec))
  if (bound === null) return
  if (typeof explicitNovelId !== 'string' || explicitNovelId.trim().length === 0) return
  const clean = explicitNovelId.trim()
  if (!matchesBoundNovel(bound, clean)) {
    throw new Error(`工作区隔离拦截（${actionLabel}）：当前会话仅绑定小说「${bound.exactNovelId ?? bound.safeFolder}」，禁止跨小说检索或写入（${clean}）。`)
  }
}

function isSummaryAccessibleToSession(
  store: LcmStore,
  summarySessionId: string,
  currentSessionId: string | undefined,
  bound: BoundWorkspaceNovel | null,
): boolean {
  if (currentSessionId !== undefined && summarySessionId === currentSessionId) return true
  if (bound === null) return true
  const owner = store.getSessionNovelBinding(summarySessionId)
  if (owner === null) return false
  return matchesBoundNovel(bound, owner.novelId)
}

function resolveNovelIdForCall(
  store: LcmStore,
  explicitNovelId: unknown,
  sessionId: string | undefined,
  defaultNovelId: string | undefined,
): string | undefined {
  if (typeof explicitNovelId === 'string' && explicitNovelId.trim().length > 0) {
    return explicitNovelId.trim()
  }
  if (sessionId !== undefined) {
    const bound = store.getSessionNovelBinding(sessionId)
    if (bound !== null) return bound.novelId
  }
  if (defaultNovelId !== undefined && defaultNovelId.length > 0) return defaultNovelId
  return process.env.CANGJIE_DEFAULT_NOVEL_ID || undefined
}

function asJson<T>(val: T): Record<string, JsonValue> {
  return val as unknown as Record<string, JsonValue>
}

export async function apply(ctx: Context, config: LcmToolsConfig = {}): Promise<void> {
  const lease = acquireLcmDatabase(config.dbPath)
  const store = new LcmStore(lease)
  const readOnly = config.readOnly === true

  ctx.effect(() => () => {
    lease.release()
  })

  const projectionReady = ctx.sessionProjections.register({
    key: 'cangjieLedger',
    stateVersion: 1,
    stateSchema: ledgerProjectionSchema,
    init: () => ({
      boundNovelId: null as string | null,
      injectedLedgerVersion: 0,
      lastSeq: null as number | null,
    }),
    apply: (state, event) => {
      if (event.type === 'user/message' && event.data.source.kind === 'cangjie-ledger') {
        const section = event.data.source.form === 'snapshot' ? event.data.source.sections[0] : undefined
        const match = section?.text.match(/novel_id="([^"]+)"\s+version="(\d+)"/)
        const rawNovelId = match?.[1]
        const novelId = rawNovelId !== undefined
          ? rawNovelId
              .replace(/&quot;/g, '"')
              .replace(/&lt;/g, '<')
              .replace(/&gt;/g, '>')
              .replace(/&amp;/g, '&')
          : state.boundNovelId
        const version = match?.[2] !== undefined ? Number(match[2]) : state.injectedLedgerVersion
        return { boundNovelId: novelId, injectedLedgerVersion: version, lastSeq: event.seq }
      }
      if (
        state.lastSeq !== null
        && isReplacementSurfaceEvent(event)
        && event.sourceEventSeqs?.some(seq => Number(seq) === state.lastSeq) === true
      ) {
        // Re-inject latest compact ledger after the surface node carrying it gets compacted away.
        return { ...state, injectedLedgerVersion: 0, lastSeq: null }
      }
      return state
    },
  })

  // KV-cache safe `in-history` diff-only Novel Ledger injector (never touches system prompt).
  ctx.on('agent/pre-step', async ({ agent, signal }, next): Promise<PreStepDecision> => {
    const handle = await projectionReady
    const decision = await next()
    if (decision.kind === 'reject' || signal.aborted) return decision

    const binding = store.getSessionNovelBinding(agent.session.id)
    const novelId = binding?.novelId ?? config.defaultNovelId ?? (process.env.CANGJIE_DEFAULT_NOVEL_ID || undefined)
    if (novelId === undefined) return decision

    const state = handle.stateOf(agent.session)
    const currentVersion = store.getLedgerVersion(novelId)
    if (currentVersion === 0) return decision
    if (state.boundNovelId === novelId && state.injectedLedgerVersion >= currentVersion) {
      return decision
    }

    const ledgerText = store.formatLedgerInjectionText(novelId)
    if (ledgerText === null) return decision

    return {
      ...decision,
      messages: [
        ...decision.messages,
        createUserMessage({
          content: [{ type: 'text', text: `<system-reminder>\n${ledgerText}\n</system-reminder>` }],
          source: {
            kind: 'cangjie-ledger',
            form: 'snapshot',
            sections: [{ name: 'cangjie-ledger', text: ledgerText }],
          },
        }),
      ],
    }
  }, { prepend: true })

  // ── Read / Search Tools (available to both foreground & Critic) ─────────────

  ctx.tools.register(defineTool({
    name: 'lcm_grep',
    description:
      'Search lossless archived conversation history (`lcm.db`), including compacted raw messages and summary DAG nodes. '
      + 'Use this whenever past details, early brainstorming, exact numbers, or earlier decisions may have been folded.',
    parameters: {
      pattern: { type: 'string', required: true, description: 'Regex pattern (in regex mode) or keyword query (in full_text mode).' },
      mode: { type: 'string', enum: ['regex', 'full_text'], description: 'Search mode: regex (default) or full_text.' },
      scope: { type: 'string', enum: ['messages', 'summaries', 'both'], description: 'What to search (default: both).' },
      novel_id: { type: 'string', description: 'Optional novel ID to search across all conversations belonging to that novel.' },
      all_conversations: { type: 'boolean', description: 'Set true to search across all archived sessions.' },
      limit: { type: 'number', description: 'Maximum matches to return (1-200, default 30).' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true, properties: { count: { type: 'number' }, matches: { type: 'array' } } },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const args = rawArgs as {
        pattern: string
        mode?: 'regex' | 'full_text'
        scope?: 'messages' | 'summaries' | 'both'
        novel_id?: string
        all_conversations?: boolean
        limit?: number
      }
      const sessionId = exec.agent?.session.id
      const bound = resolveBoundWorkspaceNovel(getAgentCwd(exec))
      if (bound !== null && args.all_conversations === true) {
        throw new Error(`工作区隔离拦截（lcm_grep）：当前会话仅绑定小说「${bound.exactNovelId ?? bound.safeFolder}」，禁止使用 all_conversations 跨小说检索。`)
      }
      assertLcmNovelAllowed(exec, args.novel_id, 'lcm_grep')
      const novelId = resolveNovelIdForCall(store, args.novel_id, sessionId, config.defaultNovelId)
      const matches = store.grep({
        pattern: args.pattern,
        ...(args.mode !== undefined ? { mode: args.mode } : {}),
        ...(args.scope !== undefined ? { scope: args.scope } : {}),
        ...(sessionId !== undefined ? { sessionId } : {}),
        ...(novelId !== undefined ? { novelId } : {}),
        ...(bound === null && args.all_conversations !== undefined ? { allConversations: args.all_conversations } : {}),
        limit: args.limit ?? 30,
      })
      return asJson({ count: matches.length, matches })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'lcm_describe',
    description: 'Inspect metadata, token cost, child summary IDs, and message seq range of a compacted `<lcm-summary id="sum_...">` DAG node.',
    parameters: {
      summary_id: { type: 'string', required: true, description: 'Summary node ID (sum_...) to inspect.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const args = rawArgs as { summary_id: string }
      const described = store.describeSummary(args.summary_id)
      if (described === null) {
        return asJson({ found: false, summary_id: args.summary_id })
      }
      const bound = resolveBoundWorkspaceNovel(getAgentCwd(exec))
      if (!isSummaryAccessibleToSession(store, described.conversationSessionId, exec.agent?.session.id, bound)) {
        throw new Error(`工作区隔离拦截（lcm_describe）：摘要 ${args.summary_id} 不属于当前小说工作区。`)
      }
      return asJson({ found: true, summary: described })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'lcm_expand',
    description:
      'Traverse a compacted `<lcm-summary id="sum_...">` DAG node downward to recover exact original turns, rejected proposals, and verbatim arguments.',
    parameters: {
      summary_ids: { type: 'array', items: { type: 'string' }, description: 'Explicit list of sum_... summary IDs to expand.' },
      query: { type: 'string', description: 'Optional keyword/regex query to auto-find matching summaries if summary_ids omitted.' },
      max_depth: { type: 'number', description: 'Max DAG traversal depth (default 3).' },
      token_cap: { type: 'number', description: 'Token budget cap across expanded content (default 10000).' },
      include_messages: { type: 'boolean', description: 'Include raw underlying messages at leaf nodes (default true).' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const args = rawArgs as {
        summary_ids?: string[]
        query?: string
        max_depth?: number
        token_cap?: number
        include_messages?: boolean
      }
      const sessionId = exec.agent?.session.id
      const bound = resolveBoundWorkspaceNovel(getAgentCwd(exec))
      if (bound !== null && args.summary_ids !== undefined && args.summary_ids.length > 0) {
        for (const sid of args.summary_ids) {
          const desc = store.describeSummary(sid)
          if (desc !== null && !isSummaryAccessibleToSession(store, desc.conversationSessionId, sessionId, bound)) {
            throw new Error(`工作区隔离拦截（lcm_expand）：摘要 ${sid} 不属于当前小说工作区。`)
          }
        }
      }
      const result = store.expandSummaries({
        ...(args.summary_ids !== undefined ? { summaryIds: args.summary_ids } : {}),
        ...(args.query !== undefined ? { query: args.query } : {}),
        ...(sessionId !== undefined ? { sessionId } : {}),
        ...(args.max_depth !== undefined ? { maxDepth: args.max_depth } : {}),
        ...(args.token_cap !== undefined ? { tokenCap: args.token_cap } : {}),
        ...(args.include_messages !== undefined ? { includeMessages: args.include_messages } : {}),
      })
      return asJson(result)
    },
  }))

  ctx.tools.register(defineTool({
    name: 'ledger_query',
    description:
      'Read the cross-conversation Novel Decision & Rejection Ledger (confirmed anchors, active vN drafts, and rejected proposals with reasons).',
    parameters: {
      novel_id: { type: 'string', description: 'Novel ID; defaults to the session-bound novel.' },
      include_retired: { type: 'boolean', description: 'Include retired anchors (default false).' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const args = rawArgs as { novel_id?: string; include_retired?: boolean }
      assertLcmNovelAllowed(exec, args.novel_id, 'ledger_query')
      const novelId = resolveNovelIdForCall(store, args.novel_id, exec.agent?.session.id, config.defaultNovelId)
      if (novelId === undefined) {
        return asJson({ bound: false, message: '当前会话尚未绑定 novel_id。' })
      }
      return asJson({ bound: true, ledger: store.queryLedger(novelId, args.include_retired === true) })
    },
  }))

  // ── Mutating Ledger Tools (foreground planner only; excluded in Critic) ──

  if (!readOnly) {
    ctx.tools.register(defineTool({
      name: 'ledger_bind_novel',
      description: 'Bind this conversation session to a novel_id so all decisions and rejections persist across conversations and compactions.',
      parameters: {
        novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID (or workspace project slug).' },
        novel_title: { type: 'string', description: 'Human-readable novel title.' },
      },
      output: {
        schema: { type: 'object', additionalProperties: true },
        render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
      },
      async execute(rawArgs, exec) {
        const args = rawArgs as { novel_id: string; novel_title?: string }
        const sessionId = exec.agent?.session.id
        if (sessionId === undefined) throw new Error('ledger_bind_novel requires an active agent session')
        const cleanNovelId = args.novel_id.trim()
        if (!cleanNovelId) throw new Error('ledger_bind_novel: novel_id must not be empty')
        assertLcmNovelAllowed(exec, cleanNovelId, 'ledger_bind_novel')
        const binding = store.bindSessionNovel(sessionId, cleanNovelId, args.novel_title)
        const ledger = store.queryLedger(binding.novelId)
        return asJson({ binding, ledger })
      },
    }))

    ctx.tools.register(defineTool({
      name: 'ledger_record',
      description:
        'Persist a decision checkpoint into the cross-session Novel Ledger: '
        + 'confirm_iron_rule (highest-priority immutable user core premise/goldfinger rule; MUST NEVER be nerfed or overwritten), '
        + 'confirm_anchor (locked canon fact), update_iteration (ongoing vN draft progress), '
        + 'reject (explicitly rejected proposal + user reason so AI never repeats it), retire_anchor, or retire_iron_rule.',
      parameters: {
        action: {
          type: 'string',
          required: true,
          enum: ['confirm_iron_rule', 'confirm_anchor', 'update_iteration', 'reject', 'retire_anchor', 'retire_iron_rule'],
          description: 'Ledger update operation.',
        },
        topic_key: { type: 'string', required: true, description: 'Concise topic slug, e.g. goldfinger_iron_rule, protagonist_origin, power_ceiling, ch03_conflict.' },
        summary: { type: 'string', required: true, description: 'Clear statement of the user iron rule, confirmed canon, current vN draft, or rejected proposal.' },
        reason: { type: 'string', description: 'Required when action=reject (why user rejected it); optional open question for update_iteration.' },
        version: { type: 'number', description: 'Optional explicit draft/anchor version integer.' },
        novel_id: { type: 'string', description: 'Novel ID; defaults to session binding.' },
      },
      output: {
        schema: { type: 'object', additionalProperties: true },
        render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
      },
      async execute(rawArgs, exec) {
        const args = rawArgs as {
          action: LedgerAction
          topic_key: string
          summary: string
          reason?: string
          version?: number
          novel_id?: string
        }
        const sessionId = exec.agent?.session.id
        assertLcmNovelAllowed(exec, args.novel_id, 'ledger_record')
        const novelId = resolveNovelIdForCall(store, args.novel_id, sessionId, config.defaultNovelId)
        if (novelId === undefined) {
          throw new Error('ledger_record: no novel_id provided or bound to this session; call ledger_bind_novel first')
        }
        const ledger = store.recordLedgerEntry({
          novelId,
          action: args.action,
          topicKey: args.topic_key,
          summary: args.summary,
          ...(args.reason !== undefined ? { reason: args.reason } : {}),
          ...(args.version !== undefined ? { version: args.version } : {}),
          ...(sessionId !== undefined ? { sessionId } : {}),
        })
        return asJson({ updated: true, ledger })
      },
    }))

    ctx.tools.register(defineTool({
      name: 'ledger_update_stage',
      description:
        'Update the Co-STORM Spec Board tracking current pre-writing stage (stage_1_concept..stage_4_blueprint_ready), '
        + 'locked items, explicit [待定] pending items, and rejected paths.',
      parameters: {
        current_stage: {
          type: 'string',
          required: true,
          enum: ['stage_1_concept', 'stage_2_world_power', 'stage_3_cast_hooks', 'stage_4_blueprint_ready'],
          description: 'Current 4-stage prewrite gate.',
        },
        locked: { type: 'array', items: { type: 'string' }, description: 'Concise items explicitly locked by the user.' },
        pending: { type: 'array', items: { type: 'string' }, description: 'Explicit [待定] open questions awaiting user decision.' },
        rejected: { type: 'array', items: { type: 'string' }, description: 'Rejected directions already ruled out.' },
        novel_id: { type: 'string', description: 'Novel ID; defaults to session binding.' },
      },
      output: {
        schema: { type: 'object', additionalProperties: true },
        render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
      },
      async execute(rawArgs, exec) {
        const args = rawArgs as {
          current_stage: SpecStage
          locked?: string[]
          pending?: string[]
          rejected?: string[]
          novel_id?: string
        }
        const sessionId = exec.agent?.session.id
        assertLcmNovelAllowed(exec, args.novel_id, 'ledger_update_stage')
        const novelId = resolveNovelIdForCall(store, args.novel_id, sessionId, config.defaultNovelId)
        if (novelId === undefined) {
          throw new Error('ledger_update_stage: no novel_id provided or bound to this session; call ledger_bind_novel first')
        }
        const existingBoard = store.getSpecBoard(novelId)
        const ledger = store.updateSpecBoard({
          novelId,
          currentStage: args.current_stage,
          locked: args.locked ?? existingBoard?.locked ?? [],
          pending: args.pending ?? existingBoard?.pending ?? [],
          rejected: args.rejected ?? existingBoard?.rejected ?? [],
        })
        return asJson({ updated: true, spec_board: ledger.specBoard, ledger })
      },
    }))
  }

  await projectionReady
}
