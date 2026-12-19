/**
 * Lossless Claw Compaction Engine (`ctx.compaction`) with protected fresh tail (`freshTailCount`),
 * hierarchical SQLite DAG persistence (`lcm_summaries` + parents/messages), balanced tool-pair
 * cutting, and cache-reusing prefix summarization.
 *
 * @module @deepseek-ai/dsh-cangjie-lcm/compaction
 */

import { randomUUID } from 'node:crypto'
import { isDeepStrictEqual } from 'node:util'
import { Context, Service } from '@deepseek-ai/cordis'
import z from '@deepseek-ai/schemastery'
import { brandString } from '@deepseek-ai/dsh-brand'
import {
  CompactionEngine,
  ManualCompactionError,
  compactCheckpointSource,
  toolPairingBalancedAfter,
  toolPairingBalancedBefore,
} from '@deepseek-ai/dsh-compaction'
import type { CompactionId, CompactionResult, CompactionTrigger } from '@deepseek-ai/dsh-compaction'
import type { CommandId } from '@deepseek-ai/dsh-commands/types'
import {
  BlockAssembler,
  CONTEXT_WINDOW_EXCEEDED_CODE,
  LlmError,
  createUserMessage,
  errorChain,
} from '@deepseek-ai/dsh-llm'
import type {
  ContentBlock,
  FinishReason,
  GenerateOptions,
  LlmCallConfig,
  Message,
  RequestMessage,
  TokenUsage,
  ToolSchema,
  UserMessage,
} from '@deepseek-ai/dsh-llm'
import type { Agent, PreStepDecision } from '@deepseek-ai/dsh-agent'
import type { EpochHeader, Session, SessionEvent, SessionSeq } from '@deepseek-ai/dsh-session'
import type { ProjectionHandle } from '@deepseek-ai/dsh-session-projection'
import type { TokenMeasurement } from '@deepseek-ai/dsh-token-meter'
import type {} from '@deepseek-ai/dsh-compaction-tool-result-pruner'
import { deepFreeze } from '@deepseek-ai/dsh-util-values'
import { z as zod } from 'zod'
import { acquireLcmDatabase, type LcmDatabaseLease } from './db.ts'
import { LcmStore, extractEmbeddedSummaryIds } from './store.ts'

declare module '@deepseek-ai/dsh-llm' {
  interface LlmRequestPurposeMap {
    compaction: true
  }
}

export interface LcmCompactionConfig {
  readonly dbPath?: string
  readonly thresholdRatio?: number
  readonly retainRatio?: number
  readonly retainTokens?: number
  /** Number of most recent surface nodes preserved verbatim (default 24). */
  readonly freshTailCount?: number
  /** Fallback floor during hard context overflow (default 4). */
  readonly minOverflowTailCount?: number
  readonly headroomTokens?: number
  readonly maxTokens?: number
  readonly compactionRetries?: number
  readonly maxOverflowRetries?: number
  readonly summarizationProvider?: string
  readonly summarizationModel?: string
  readonly auto?: boolean
}

interface SummaryRoute {
  readonly provider: string
  readonly model: string
}

interface ResolvedLcmConfig {
  readonly dbPath?: string
  readonly thresholdRatio: number
  readonly retainRatio: number
  readonly retainTokens?: number
  readonly freshTailCount: number
  readonly minOverflowTailCount: number
  readonly headroomTokens: number
  readonly maxTokens: number
  readonly compactionRetries: number
  readonly maxOverflowRetries: number
  readonly summarizationProvider: string
  readonly summarizationModel: string
  readonly auto: boolean
}

const DEFAULT_THRESHOLD_RATIO = 0.8
const DEFAULT_RETAIN_RATIO = 0.16
const DEFAULT_FRESH_TAIL_COUNT = 24
const DEFAULT_MIN_OVERFLOW_TAIL_COUNT = 4
const DEFAULT_HEADROOM_TOKENS = 65_536

const LCM_COMPACTION_INSTRUCTION = [
  'You are acting as a lossless-memory DAG compaction engine for Cangjie, a Chinese webnovel architecture assistant.',
  'Condense the conversation slice ABOVE into a structured, factual checkpoint preserving EVERY worldbuilding anchor, power/resource constraint, character motive, timeline fact, rejected proposal + rejection reason, and numeric value.',
  '',
  'Output EXACTLY these concise Markdown sections in Chinese or bilingual technical terms:',
  '## 1. 当前核心意图与议题',
  '## 2. 已确认锚点与规则约束',
  '## 3. 否定废案与否决原因（防重提）',
  '## 4. 未决分歧与待推进节点',
  '## 5. 关键工具输出与引擎状态',
  '',
  'Rules:',
  '- Do NOT drop exact names, realms, numbers, chapter indices, snapshot IDs, or PlotPilot IDs.',
  '- If prior `<lcm-summary>` checkpoints appear in the slice, merge still-valid facts upward cleanly so nothing contradicts.',
  '- Output only the summary content; do not invoke tools.',
].join('\n')

function resolveLcmConfig(config: LcmCompactionConfig = {}): ResolvedLcmConfig {
  const headroomTokens = config.headroomTokens ?? DEFAULT_HEADROOM_TOKENS
  return {
    ...(config.dbPath !== undefined ? { dbPath: config.dbPath } : {}),
    thresholdRatio: config.thresholdRatio ?? DEFAULT_THRESHOLD_RATIO,
    retainRatio: config.retainRatio ?? DEFAULT_RETAIN_RATIO,
    ...(config.retainTokens !== undefined ? { retainTokens: config.retainTokens } : {}),
    freshTailCount: Math.max(2, config.freshTailCount ?? DEFAULT_FRESH_TAIL_COUNT),
    minOverflowTailCount: Math.max(0, config.minOverflowTailCount ?? DEFAULT_MIN_OVERFLOW_TAIL_COUNT),
    headroomTokens,
    maxTokens: config.maxTokens ?? headroomTokens,
    compactionRetries: Math.max(0, config.compactionRetries ?? 2),
    maxOverflowRetries: Math.max(0, config.maxOverflowRetries ?? 2),
    summarizationProvider: config.summarizationProvider ?? '',
    summarizationModel: config.summarizationModel ?? '',
    auto: config.auto ?? true,
  }
}

const answeredRouteSchema = zod.object({
  provider: zod.string(),
  model: zod.string(),
}).nullable()

const answeredRouteProjection = {
  key: 'cangjieLcmAnsweredRoute',
  stateVersion: 1,
  stateSchema: answeredRouteSchema,
  init: (): { provider: string; model: string } | null => null,
  apply: (state: { provider: string; model: string } | null, event: SessionEvent) => {
    if (event.type === 'assistant/message') {
      const { provider, model } = event.data.message.source
      return { provider, model }
    }
    return state
  },
}

function completeRoute(route: { provider?: string; model?: string } | undefined): SummaryRoute | undefined {
  if (route?.provider === undefined || route.provider.length === 0
    || route?.model === undefined || route.model.length === 0) return undefined
  return { provider: route.provider, model: route.model }
}

function switchedHeader(previous: EpochHeader | undefined, selection: Readonly<{ provider?: string; model?: string; reasoningEffort?: unknown }>): EpochHeader | undefined {
  if (previous === undefined || completeRoute(previous.config) === undefined) return undefined
  if (previous.config.provider === selection.provider && previous.config.model === selection.model) return undefined
  const config: LlmCallConfig = { ...previous.config, ...(selection as Partial<LlmCallConfig>) }
  if (selection.reasoningEffort === undefined) delete config.reasoningEffort
  if (previous.adapterDefaults?.maxTokens === true) delete config.maxTokens
  const header: EpochHeader = { ...previous, config }
  delete header.adapterDefaults
  return header
}

function routedTarget(session: Session): SummaryRoute | undefined {
  return completeRoute(session.requestHeader()?.config)
}

function finishError(finish: FinishReason): Error | undefined {
  switch (finish.kind) {
    case 'error':
    case 'aborted':
      return LlmError.fromFailure(finish.failure)
    default:
      return undefined
  }
}

function summaryPlainText(blocks: readonly ContentBlock[]): string {
  return blocks
    .filter((b): b is Extract<ContentBlock, { type: 'text' }> => b.type === 'text')
    .map(b => b.text)
    .join('\n')
    .trim()
}

function systemHeadSeq(session: Session, headSeq: SessionSeq): SessionSeq | undefined {
  // oxlint-disable-next-line typescript/no-deprecated -- inspects surface node 0 head
  const head = session.eventAt(headSeq)
  return head?.type === 'system/message' ? headSeq : undefined
}

/** Select `[start, end]` while enforcing BOTH `retainTokens` and minimum `freshTailCount` nodes. */
export function selectCompactableRangeWithFreshTail(
  session: Session,
  measurement: TokenMeasurement,
  retainTokens: number,
  freshTailCount: number,
): { start: SessionSeq; end: SessionSeq } | null {
  const pricedNodes = measurement.nodes
  if (pricedNodes.length === 0) return null
  const surfaceNodes = session.surface.nodes
  if (surfaceNodes.length !== pricedNodes.length
    || surfaceNodes.some((seq, index) => seq !== pricedNodes[index]?.seq)) {
    throw new Error('cangjie-lcm: token-meter surface does not match current session surface')
  }
  const headSeq = surfaceNodes[0]
  if (headSeq === undefined) return null
  const firstIdx = systemHeadSeq(session, headSeq) === undefined ? 0 : 1
  if (surfaceNodes.length - firstIdx <= Math.max(1, freshTailCount)) {
    return null
  }

  let accumulated = 0
  let keepFromIdx = pricedNodes.length
  let keptNodes = 0
  for (let index = pricedNodes.length - 1; index >= firstIdx; index -= 1) {
    const node = pricedNodes[index]
    if (node === undefined) break
    accumulated += node.tokens
    keptNodes += 1
    keepFromIdx = index
    if (keptNodes >= freshTailCount && accumulated >= retainTokens) break
  }

  if (keepFromIdx <= firstIdx) return null
  while (keepFromIdx > firstIdx) {
    const seq = surfaceNodes[keepFromIdx]
    if (seq === undefined) return null
    if (toolPairingBalancedBefore(session, seq)) break
    keepFromIdx -= 1
  }
  if (keepFromIdx <= firstIdx) return null

  const start = surfaceNodes[firstIdx]
  const end = surfaceNodes[keepFromIdx - 1]
  if (start === undefined || end === undefined) return null
  return { start, end }
}

/** Lossless Claw Compaction Engine with SQLite DAG archival and fresh-tail preservation. */
export class CangjieLcmEngine extends CompactionEngine {
  static inject = ['llm', 'tokenMeter', 'sessions', 'sessionProjections']

  static Config: z<LcmCompactionConfig> = z.object({
    dbPath: z.string(),
    thresholdRatio: z.number(),
    retainRatio: z.number(),
    retainTokens: z.number().step(1).min(0),
    freshTailCount: z.number().step(1).min(2),
    minOverflowTailCount: z.number().step(1).min(0),
    headroomTokens: z.number().step(1).min(0),
    maxTokens: z.number().step(1).min(1),
    compactionRetries: z.number().step(1).min(0),
    maxOverflowRetries: z.number().step(1).min(0),
    summarizationProvider: z.string(),
    summarizationModel: z.string(),
    auto: z.boolean(),
  })

  readonly config: ResolvedLcmConfig
  readonly store: LcmStore
  private readonly lease: LcmDatabaseLease
  private readonly answeredRoute: Promise<ProjectionHandle<{ provider: string; model: string } | null>>
  private readonly warnedTargets = new Set<string>()
  private readonly overflowRetries = new WeakMap<Agent, number>()
  private readonly overflowAgents = new WeakMap<Session, Agent>()
  private disposed = false

  constructor(ctx: Context, config: LcmCompactionConfig = {}) {
    super(ctx)
    this.config = resolveLcmConfig(config)
    this.lease = acquireLcmDatabase(this.config.dbPath)
    this.store = new LcmStore(this.lease)
    this.answeredRoute = this.ctx.sessionProjections.register(answeredRouteProjection)

    // Backfill all live sessions and keep archiving every event losslessly.
    this.ctx.effect(() => () => {
      this.disposed = true
      this.lease.release()
    })
    for (const existing of this.ctx.sessions.list()) {
      try {
        this.store.backfillSession(existing)
      } catch (err) {
        this.ctx.logger.warn('cangjie-lcm backfill failed on mount', err)
      }
    }
    this.ctx.on('session/created', (session) => {
      if (this.disposed) return
      try {
        this.store.backfillSession(session)
      } catch (err) {
        this.ctx.logger.warn('cangjie-lcm backfill failed on session/created', err)
      }
    })
    this.ctx.on('session/event', (session, event) => {
      if (this.disposed) return
      try {
        this.store.ingestSessionEvent(session, event)
      } catch (err) {
        this.ctx.logger.warn('cangjie-lcm ingest failed on session/event', err)
      }
    })

    if (this.config.auto) this.registerAutomaticCompaction()
  }

  protected async [Service.init](): Promise<void> {
    await this.answeredRoute
  }

  private registerAutomaticCompaction(): void {
    const { ctx } = this
    ctx.on('agent/pre-step', async ({ agent, signal, modelSelection }, next): Promise<PreStepDecision> => {
      if (signal.aborted) return next()
      const switched = switchedHeader(agent.session.requestHeader(), modelSelection)
      if (switched !== undefined) {
        try {
          await this.compactPressure(agent, switched, signal, true)
        } catch (error: unknown) {
          signal.throwIfAborted()
          const msg = error instanceof Error ? error.message : String(error)
          throw new LlmError(
            `Cannot switch to ${modelSelection.provider}/${modelSelection.model}: context compaction failed: ${msg}`,
            'MODEL_SWITCH_COMPACTION_FAILED',
            { cause: error },
          )
        }
        return next()
      }
      try {
        await this.compactIfNeeded(agent, 'pressure', signal)
      } catch (error: unknown) {
        const msg = error instanceof Error ? error.message : String(error)
        const key = `${agent.session.requestHeader()?.config.provider ?? ''}/${agent.session.requestHeader()?.config.model ?? ''}`
        if (!this.warnedTargets.has(key)) {
          this.warnedTargets.add(key)
          ctx.logger.warn(`cangjie-lcm pre-step compaction skipped: ${msg}`)
        }
      }
      return next()
    })

    ctx.on('agent/status', ({ agent, status }) => {
      if (status === 'idle') this.overflowRetries.delete(agent)
    })

    ctx.on('session/event', (session, event) => {
      if (event.type !== 'assistant/message') return
      const agent = this.overflowAgents.get(session)
      if (agent !== undefined) this.overflowRetries.delete(agent)
    })

    ctx.on('agent/request-error', async ({ agent, failure, signal }, next) => {
      if (failure.code !== CONTEXT_WINDOW_EXCEEDED_CODE || signal.aborted) return next()
      this.overflowAgents.set(agent.session, agent)
      const target = routedTarget(agent.session)
      if (target === undefined) return next()
      const retries = this.overflowRetries.get(agent) ?? 0
      if (retries >= this.config.maxOverflowRetries) return next()
      const generation = agent.session.surface.replaceGeneration
      try {
        await this.compactIfNeeded(agent, 'context-overflow', signal)
      } catch {
        if (!signal.aborted && agent.session.surface.replaceGeneration > generation) {
          this.overflowRetries.set(agent, retries + 1)
          return { kind: 'retry' }
        }
        return next()
      }
      if (signal.aborted || agent.session.surface.replaceGeneration <= generation) return next()
      this.overflowRetries.set(agent, retries + 1)
      return { kind: 'retry' }
    })
  }

  override async compactIfNeeded(
    agent: Agent,
    trigger: CompactionTrigger,
    signal: AbortSignal,
  ): Promise<CompactionResult | null> {
    const header = agent.session.requestHeader()
    if (header === undefined || routedTarget(agent.session) === undefined) return null
    if (trigger === 'pressure') {
      return this.compactPressure(agent, header, signal, false)
    }
    this.ctx.get('toolResultPruner')?.pruneSession(agent.session)
    const measurement = this.ctx.tokenMeter.measure(agent.session)
    const range = selectCompactableRangeWithFreshTail(
      agent.session,
      measurement,
      0,
      this.config.minOverflowTailCount,
    ) ?? selectCompactableRangeWithFreshTail(agent.session, measurement, 0, 1)
    if (range === null) return null
    return this.compactRegion(range.start, range.end, agent, signal)
  }

  private async compactPressure(
    agent: Agent,
    header: EpochHeader,
    signal: AbortSignal,
    requireBelowThreshold: boolean,
  ): Promise<CompactionResult | null> {
    const target = header.config
    const info = await this.ctx.llm.resolveModelInfo(target.provider, target.model, signal)
    if (info.context === undefined) return null

    const reserved = header.config.maxTokens ?? info.defaultMaxTokens ?? 0
    const available = Math.max(1024, info.context.contextWindow - reserved)
    const effectiveHeadroom = Math.min(
      this.config.headroomTokens,
      Math.max(0, Math.floor(available * (1 - this.config.thresholdRatio))),
    )
    const thresholdTokens = Math.min(
      Math.max(1, Math.floor(available * this.config.thresholdRatio)),
      Math.max(1, available - effectiveHeadroom),
    )
    const retainTokens = this.config.retainTokens ?? Math.floor(available * this.config.retainRatio)

    const meter = this.ctx.tokenMeter
    let measurement = meter.measure(agent.session, header)
    if (measurement.totalTokens < thresholdTokens) return null

    const pruner = this.ctx.get('toolResultPruner')
    if (pruner !== undefined) {
      pruner.pruneSession(agent.session)
      measurement = meter.measure(agent.session, header)
    }
    if (measurement.totalTokens < thresholdTokens) return null

    let result: CompactionResult | null = null
    for (let attempt = 0; attempt <= this.config.compactionRetries; attempt += 1) {
      const range = selectCompactableRangeWithFreshTail(
        agent.session,
        measurement,
        retainTokens,
        this.config.freshTailCount,
      )
      if (range === null) {
        if (result === null && !requireBelowThreshold) return null
        throw new Error('cangjie-lcm: no compactable range outside freshTailCount')
      }
      result = await this.compactRegion(range.start, range.end, agent, signal)
      measurement = meter.measure(agent.session, header)
      if (measurement.totalTokens < thresholdTokens) return result
    }
    return result
  }

  override async compactRegion(
    start: SessionSeq,
    end: SessionSeq,
    agent: Agent,
    signal?: AbortSignal,
  ): Promise<CompactionResult> {
    return this.runCompactionTransaction(agent, start, end, { owner: 'current-turn', stability: 'whole-surface' }, signal)
  }

  override async compactNow(
    agent: Agent,
    signal: AbortSignal,
    sourceCommandId?: CommandId,
  ): Promise<CompactionResult | null> {
    signal.throwIfAborted()
    try {
      return await agent.runMaintenance(async (agentSignal) => {
        const combined = AbortSignal.any([agentSignal, signal])
        try {
          combined.throwIfAborted()
          const measured = this.ctx.tokenMeter.measure(agent.session)
          const range = selectCompactableRangeWithFreshTail(
            agent.session,
            measured,
            0,
            this.config.freshTailCount,
          ) ?? selectCompactableRangeWithFreshTail(
            agent.session,
            measured,
            0,
            2,
          )
          if (range === null) return null
          return await this.runCompactionTransaction(
            agent,
            range.start,
            range.end,
            {
              owner: null,
              stability: 'selected-span',
              ...(sourceCommandId !== undefined ? { sourceCommandId } : {}),
              flush: async () => { await this.ctx.sessions.flush(agent.session) },
            },
            combined,
          )
        } catch (error: unknown) {
          if (agentSignal.aborted) {
            throw new ManualCompactionError('cancelled', 'manual compaction was cancelled', { cause: error })
          }
          combined.throwIfAborted()
          throw error
        }
      })
    } catch (error: unknown) {
      if (error instanceof ManualCompactionError) throw error
      throw new ManualCompactionError('busy', 'manual compaction requires an idle agent', { cause: error })
    }
  }

  private async runCompactionTransaction(
    agent: Agent,
    start: SessionSeq,
    end: SessionSeq,
    options: {
      readonly owner: 'current-turn' | null
      readonly stability: 'whole-surface' | 'selected-span'
      readonly sourceCommandId?: CommandId
      readonly flush?: () => Promise<void>
    },
    signal?: AbortSignal,
  ): Promise<CompactionResult> {
    const session = agent.session
    const surfaceNodes = session.surface.nodes
    const startIdx = surfaceNodes.indexOf(start)
    const endIdx = surfaceNodes.indexOf(end)
    if (startIdx < 0 || endIdx < 0 || startIdx > endIdx) {
      throw new Error(`cangjie-lcm: invalid surface range ${start}-${end}`)
    }
    if (!toolPairingBalancedBefore(session, start) || !toolPairingBalancedAfter(session, end)) {
      throw new Error(`cangjie-lcm: unbalanced tool pairs around ${start}-${end}`)
    }
    const firstSeq = surfaceNodes[0]
    if (firstSeq !== undefined && systemHeadSeq(session, firstSeq) === start) {
      throw new Error('cangjie-lcm: cannot compact initial system/message head')
    }

    const shadowedSeqs = surfaceNodes.slice(startIdx, endIdx + 1)
    const measurementBefore = this.ctx.tokenMeter.measure(session)
    const selectedNodes = measurementBefore.nodes.slice(startIdx, endIdx + 1)
    const shadowedTokenCount = selectedNodes.reduce((sum, n) => sum + n.heuristicTokens, 0)
    const shadowedRouteTokenCount = selectedNodes.reduce((sum, n) => sum + n.tokens, 0)

    const compactionId = brandString<CompactionId>(randomUUID())
    const turn = options.owner === null ? null : this.currentOpenTurn(session)
    const lifecycle = {
      compactionId,
      ...(options.sourceCommandId !== undefined ? { sourceCommandId: options.sourceCommandId } : {}),
      turn,
    }
    const startEvent = session.append('compaction/start', lifecycle)

    let closed = false
    try {
      const answered = (await this.answeredRoute).stateOf(session)
      const target = completeRoute(
        this.config.summarizationProvider.length > 0 && this.config.summarizationModel.length > 0
          ? { provider: this.config.summarizationProvider, model: this.config.summarizationModel }
          : undefined,
      ) ?? completeRoute(answered ?? undefined) ?? routedTarget(session) ?? completeRoute(agent.options)
      if (target === undefined) {
        throw new Error('cangjie-lcm: no provider/model resolved for compaction summary')
      }

      const replayInput = this.buildReplayInput(session, shadowedSeqs)
      const childSummaryIds = this.collectEmbeddedSummaryIds(replayInput.messages)

      const summaryResult = await this.summarizeWithPrefixCache(replayInput, target, agent, signal)
      const summaryBody = summaryPlainText(summaryResult.summary)

      // Validate shrink & surface stability BEFORE writing permanent DAG nodes to SQLite.
      const buildFramedText = (summaryId: string, kind: string, depth: number, descendants: number): string => [
        `<lcm-summary id="${summaryId}" kind="${kind}" depth="${depth}" descendants="${descendants}" seqs="${start}-${end}">`,
        summaryBody,
        '</lcm-summary>',
        `[无损记忆提示] 以上为 DAG 折叠节点 ${summaryId}（深度 ${depth}，覆盖 ${descendants} 条明细）。若需查阅被折叠讨论的原话、精确数值或被否决草案，可随时调用 \`lcm_grep\`、\`lcm_describe\` 或 \`lcm_expand(summaryIds=["${summaryId}"])\`。`,
      ].join('\n')

      const estKind = childSummaryIds.length > 0 ? 'condensed' : 'leaf'
      const estCheckpointMessage: UserMessage = createUserMessage({
        content: [{ type: 'text', text: buildFramedText('sum_0000000000000000', estKind, estKind === 'condensed' ? 1 : 0, shadowedSeqs.length) }],
        source: compactCheckpointSource(compactionId),
      })
      const estFramedTokens = this.ctx.tokenMeter.estimateMessage(estCheckpointMessage)
      if (estFramedTokens >= shadowedRouteTokenCount) {
        throw new Error(`cangjie-lcm: checkpoint (${estFramedTokens}) did not shrink span (${shadowedRouteTokenCount})`)
      }

      if (options.stability === 'whole-surface') {
        const nowMeasure = this.ctx.tokenMeter.measure(session)
        if (!isDeepStrictEqual(nowMeasure.nodes, measurementBefore.nodes)) {
          throw new Error('cangjie-lcm: surface changed during summarization')
        }
      }

      // Persist raw messages backfill + immutable DAG node only after checks pass.
      this.store.backfillSession(session)
      const summaryId = this.store.createSummaryNode({
        sessionId: session.id,
        content: summaryBody,
        shadowedSeqs,
        childSummaryIds,
      })
      const described = this.store.describeSummary(summaryId)
      const kind = described?.kind ?? estKind
      const depth = described?.depth ?? 0
      const descendants = described?.descendantCount ?? shadowedSeqs.length

      const framedText = buildFramedText(summaryId, kind, depth, descendants)

      const checkpointMessage: UserMessage = createUserMessage({
        content: [{ type: 'text', text: framedText }],
        source: compactCheckpointSource(compactionId),
      })

      const summaryEvent = session.append('compaction/summary', {
        compactionId,
        ...(options.sourceCommandId !== undefined ? { sourceCommandId: options.sourceCommandId } : {}),
        summary: summaryResult.summary,
        rawOutput: summaryResult.rawOutput,
        llmStreamCall: true,
        shadowedRange: { start, end },
        shadowedSeqs: [...shadowedSeqs],
        shadowedTokenCount,
        provider: summaryResult.provider,
        model: summaryResult.model,
        maxTokens: this.config.maxTokens,
        ...(summaryResult.usage !== undefined ? { usage: summaryResult.usage } : {}),
      })
      session.append('user/message', checkpointMessage, {
        surfaceOp: { op: 'replace', startSeq: start, endSeq: end },
        sourceEventSeqs: [startEvent.seq, summaryEvent.seq, ...shadowedSeqs],
      })
      const endEvent = session.append('compaction/end', lifecycle)
      closed = true
      if (options.flush !== undefined) await options.flush()

      return {
        compactionId,
        ...(options.sourceCommandId !== undefined ? { sourceCommandId: options.sourceCommandId } : {}),
        startSeq: startEvent.seq,
        summarySeq: summaryEvent.seq,
        endSeq: endEvent.seq,
        summary: summaryResult.summary,
        shadowedRange: { start, end },
        shadowedSeqs: [...shadowedSeqs],
        shadowedTokenCount,
      }
    } catch (error: unknown) {
      if (!closed) {
        try {
          session.append('compaction/end', { ...lifecycle, error: errorChain(error) })
        } catch {
          // Best-effort close on failure.
        }
      }
      throw error
    }
  }

  private currentOpenTurn(session: Session): number | null {
    // oxlint-disable-next-line typescript/no-deprecated -- scans latest turn boundary
    const events = session.snapshotEvents()
    for (let i = events.length - 1; i >= 0; i -= 1) {
      const ev = events[i]
      if (ev?.type === 'turn/start') return ev.data.turn
      if (ev?.type === 'turn/end') return null
    }
    return null
  }

  private buildReplayInput(session: Session, shadowedSeqs: readonly SessionSeq[]): {
    tools?: readonly ToolSchema[]
    messages: Message[]
  } {
    const header = session.requestHeader()
    const first = session.surface.nodes[0]
    const headSeq = first !== undefined ? systemHeadSeq(session, first) : undefined
    // oxlint-disable-next-line typescript/no-deprecated -- reads system head event
    const headEvent = headSeq !== undefined ? session.eventAt(headSeq) : undefined
    const systemMsg = headEvent !== undefined ? session.deriveEventMessage(headEvent) : null
    const regionMsgs: Message[] = []
    for (const seq of shadowedSeqs) {
      // oxlint-disable-next-line typescript/no-deprecated -- reads surface slice
      const ev = session.eventAt(seq)
      if (ev === undefined) continue
      const msg = session.deriveEventMessage(ev)
      if (msg !== null) regionMsgs.push(msg)
    }
    return {
      ...(header?.tools !== undefined ? { tools: header.tools } : {}),
      messages: systemMsg !== null ? [systemMsg, ...regionMsgs] : regionMsgs,
    }
  }

  private collectEmbeddedSummaryIds(messages: readonly Message[]): string[] {
    const ids: string[] = []
    for (const msg of messages) {
      if (msg.role !== 'user') continue
      for (const block of msg.content) {
        if (block.type === 'text') {
          ids.push(...extractEmbeddedSummaryIds(block.text))
        }
      }
    }
    return [...new Set(ids)]
  }

  private async summarizeWithPrefixCache(
    input: { tools?: readonly ToolSchema[]; messages: Message[] },
    target: SummaryRoute,
    agent: Agent,
    signal?: AbortSignal,
  ): Promise<{
    summary: ContentBlock[]
    rawOutput: ContentBlock[]
    provider: string
    model: string
    usage?: TokenUsage
  }> {
    const assembler = new BlockAssembler()
    const messages: RequestMessage[] = [
      ...input.messages,
      deepFreeze({
        role: 'user' as const,
        content: [{ type: 'text', text: LCM_COMPACTION_INSTRUCTION }],
      }),
    ]
    const options: GenerateOptions = {
      provider: target.provider,
      model: target.model,
      messages,
      toolHistory: agent.session.toolHistory(),
      ...(input.tools !== undefined ? { tools: [...input.tools] } : {}),
      maxTokens: this.config.maxTokens,
      sessionId: agent.session.id,
      purpose: 'compaction',
      ...(signal !== undefined ? { signal } : {}),
    }
    for await (const chunk of this.ctx.llm.stream(options)) assembler.push(chunk)
    const err = finishError(assembler.finish)
    if (err !== undefined) throw err

    const rawOutput = assembler.blocks()
    const summaryTextBlocks = rawOutput
      .filter((b): b is Extract<ContentBlock, { type: 'text' }> => b.type === 'text')
      .map(b => ({ type: 'text' as const, text: b.text }))
    if (!summaryTextBlocks.some(b => b.text.trim().length > 0)) {
      throw new Error('cangjie-lcm: summarization produced empty text output')
    }
    const summary: ContentBlock[] = summaryTextBlocks
    return {
      summary,
      rawOutput,
      provider: target.provider,
      model: target.model,
      ...(assembler.usage !== undefined ? { usage: assembler.usage } : {}),
    }
  }
}

export default CangjieLcmEngine
