/**
 * Cordis plugin exposing PlotPilot integration tools (`pp_*`).
 *
 * Enforces the Cangjie Anti-Pollution Contract:
 * - When `readOnly: true` (Red-Team Critic subagent), ONLY read/inspection tools mount.
 * - When `readOnly: false` (foreground agent), write & Level 1/2/3 revision tools require
 *   `user_confirmed: true` AND automatically create a defensive PlotPilot snapshot before writes.
 *
 * @module @deepseek-ai/dsh-cangjie-plotpilot
 */

import { existsSync, readFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import type { Context } from '@deepseek-ai/cordis'
import z from '@deepseek-ai/schemastery'
import { defineTool, type PreToolDecision } from '@deepseek-ai/dsh-tools'
import type { JsonValue } from '@deepseek-ai/dsh-util-values'
import { PlotPilotClient, resolvePlotPilotBaseUrl } from './client.ts'
import {
  buildConcisePlanSummary,
  commitBlueprintPlanToPlotPilot,
  computePlanHash,
  createEmptyDraft,
  evaluatePlanReadiness,
  mergeWorldbuildingSlices,
  normalizeDraft,
  readDraftFromDisk,
  renderPlanMarkdown,
  resolveDraftPaths,
  writeDraftToDisk,
  type BlueprintPlanDraft,
} from './drafts.ts'

export { PlotPilotClient, PlotPilotHttpError, resolvePlotPilotBaseUrl, type PlotPilotClientOptions } from './client.ts'
export * from './drafts.ts'

export interface PlotPilotPluginConfig {
  readonly baseUrl?: string
  readonly timeoutMs?: number
  readonly readOnly?: boolean
  readonly draftsRoot?: string
}

export const name = 'cangjie-plotpilot'
export const inject = ['tools']

export const Config: z<PlotPilotPluginConfig> = z.object({
  baseUrl: z.string(),
  timeoutMs: z.number().step(1).min(1000).default(20_000),
  readOnly: z.boolean().default(false),
  draftsRoot: z.string(),
})

function getAgentCwd(exec: { readonly agent?: unknown }): string | undefined {
  const session = (exec.agent as {
    session?: { header?: { cwd?: string }; meta?: { cwd?: string } }
  } | undefined)?.session
  return session?.header?.cwd ?? session?.meta?.cwd
}

const WORKSPACE_MARKER_FILE = '.cangjie-novel.json'

interface BoundWorkspaceNovel {
  readonly exactNovelId?: string
  readonly safeFolder: string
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
      // Fall back to folder slug if marker is unreadable.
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

function assertNovelAllowed(exec: { readonly agent?: unknown }, requestedNovelId: string | undefined, actionLabel: string): void {
  const bound = resolveBoundWorkspaceNovel(getAgentCwd(exec))
  if (bound === null) return
  const target = (requestedNovelId ?? '').trim()
  if (target.length === 0) {
    throw new Error(`工作区隔离拦截（${actionLabel}）：当前会话已绑定小说「${bound.exactNovelId ?? bound.safeFolder}」，禁止执行无目标 novel_id 的跨项目操作。`)
  }
  if (!matchesBoundNovel(bound, target)) {
    throw new Error(`工作区隔离拦截（${actionLabel}）：当前会话仅绑定小说「${bound.exactNovelId ?? bound.safeFolder}」，禁止访问或修改其他小说（${target}）。`)
  }
}

function asJson<T>(v: T): Record<string, JsonValue> {
  return v as unknown as Record<string, JsonValue>
}

function assertUserConfirmed(confirmed: unknown, actionLabel: string): void {
  if (confirmed !== true) {
    throw new Error(
      `Commit Gate blocked "${actionLabel}": set user_confirmed=true ONLY after the user has explicitly agreed to this canon change in chat or ask_user_question.`,
    )
  }
}

export function apply(ctx: Context, config: PlotPilotPluginConfig = {}): void {
  const client = new PlotPilotClient({
    baseUrl: resolvePlotPilotBaseUrl(config.baseUrl),
    ...(config.timeoutMs !== undefined ? { timeoutMs: config.timeoutMs } : {}),
  })
  const readOnly = config.readOnly === true

  // ── Per-Novel Workspace Isolation Gate (applies to BOTH foreground & Critic) ─

  const NOVEL_SCOPED_TOOLS = new Set([
    'pp_get_story_bible',
    'pp_read_chapter',
    'pp_get_blueprint_dag',
    'pp_get_foreshadow_and_kg',
    'pp_get_engine_status',
    'draft_read_plan',
    'draft_update_section',
    'draft_publish_plan',
    'pp_commit_blueprint_plan',
    'pp_commit_setting_update',
    'pp_patch_chapter_prose',
    'pp_revise_chapter_with_hint',
    'pp_replay_evolution_from',
    'pp_autopilot_control',
  ])

  ctx.on('tools/pre-execute', async (exec, next): Promise<PreToolDecision> => {
    if (!NOVEL_SCOPED_TOOLS.has(exec.name)) {
      return next()
    }
    const bound = resolveBoundWorkspaceNovel(getAgentCwd(exec))
    if (bound === null) return next()
    const args = (exec.arguments ?? {}) as Record<string, unknown>
    const requestedNovelId = typeof args.novel_id === 'string' ? args.novel_id.trim() : ''
    if (exec.name === 'pp_commit_setting_update' && args.action === 'create_novel') {
      const payloadNovelId = args.payload && typeof args.payload === 'object'
        ? String((args.payload as Record<string, unknown>).novel_id ?? '').trim()
        : ''
      if (payloadNovelId.length === 0 || !matchesBoundNovel(bound, payloadNovelId)) {
        return {
          kind: 'deny',
          reason: `工作区隔离拦截：当前会话已绑定小说「${bound.exactNovelId ?? bound.safeFolder}」，禁止在当前工作区创建其他小说，请在左侧书库新建项目。`,
        }
      }
      return next()
    }
    if (requestedNovelId.length === 0 || !matchesBoundNovel(bound, requestedNovelId)) {
      return {
        kind: 'deny',
        reason: `工作区隔离拦截：当前会话仅绑定小说「${bound.exactNovelId ?? bound.safeFolder}」，禁止访问或修改其他小说（${requestedNovelId || '未指定'}）。`,
      }
    }
    return next()
  }, { prepend: true })

  // ── Read-Only Discovery Tools (shared by Foreground & Red-Team Critic) ────

  ctx.tools.register(defineTool({
    name: 'pp_list_novels',
    description: 'List the novel bound to the current workspace (isolated from other novels).',
    parameters: {},
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(_args, exec) {
      const novels = await client.listNovels(exec.signal)
      const bound = resolveBoundWorkspaceNovel(getAgentCwd(exec))
      if (bound === null) {
        return asJson({ count: novels.length, novels })
      }
      const filtered = novels.filter((item) => {
        if (typeof item !== 'object' || item === null) return false
        const rec = item as Record<string, unknown>
        const id = String(rec.id ?? rec.novel_id ?? '').trim()
        return id.length > 0 && matchesBoundNovel(bound, id)
      })
      return asJson({ count: filtered.length, novels: filtered, isolated: true })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_get_story_bible',
    description:
      'Read canonical Story Bible, 5D Worldbuilding dimensions (`core_rules`, `geography`, `society`, `culture`, `daily_life`), '
      + 'and Cast graph for a novel from PlotPilot.',
    parameters: {
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const { novel_id } = rawArgs as { novel_id: string }
      assertNovelAllowed(exec, novel_id, 'pp_get_story_bible')
      return asJson(await client.getStoryBibleSnapshot(novel_id, exec.signal))
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_read_chapter',
    description: 'Read chapter metadata list or exact content/micro-beats/generation_hint of a specific chapter.',
    parameters: {
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
      chapter_number: { type: 'number', description: 'Optional specific chapter number; omit to list all chapters.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const { novel_id, chapter_number } = rawArgs as { novel_id: string; chapter_number?: number }
      assertNovelAllowed(exec, novel_id, 'pp_read_chapter')
      if (chapter_number === undefined) {
        const chapters = await client.listChapters(novel_id, exec.signal)
        return asJson({ count: chapters.length, chapters })
      }
      const [chapter, knowledge] = await Promise.all([
        client.getChapter(novel_id, chapter_number, exec.signal),
        client.getKnowledge(novel_id, exec.signal).catch(() => null),
      ])
      const chaptersMeta = Array.isArray((knowledge as { chapters?: unknown } | null)?.chapters)
        ? ((knowledge as { chapters: Array<Record<string, unknown>> }).chapters)
        : []
      const match = chaptersMeta.find((entry) => {
        const rawId = String(entry.chapter_id ?? entry.chapter_number ?? entry.number ?? '').replace(/^chapter_?/, '')
        return Number(rawId) === chapter_number
      })
      const chapterBeats = Array.isArray(chapter.micro_beats) ? chapter.micro_beats : []
      const knowledgeBeats = Array.isArray(match?.micro_beats) ? match!.micro_beats : []
      return asJson({
        ...chapter,
        micro_beats: chapterBeats.length > 0 ? chapterBeats : knowledgeBeats,
        ...(match?.beat_sections !== undefined ? { beat_sections: match.beat_sections } : {}),
        ...(match?.sync_status !== undefined ? { knowledge_sync_status: match.sync_status } : {}),
      })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_get_blueprint_dag',
    description: 'Read PlotPilot volume/act structure tree and DAG workflow nodes/status for a novel.',
    parameters: {
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const { novel_id } = rawArgs as { novel_id: string }
      assertNovelAllowed(exec, novel_id, 'pp_get_blueprint_dag')
      return asJson(await client.getBlueprintAndDag(novel_id, exec.signal))
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_get_foreshadow_and_kg',
    description: 'Read Foreshadowing Ledger, Knowledge Graph entity triples/statistics, and Logic Breakpoint diagnostics.',
    parameters: {
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const { novel_id } = rawArgs as { novel_id: string }
      assertNovelAllowed(exec, novel_id, 'pp_get_foreshadow_and_kg')
      return asJson(await client.getForeshadowAndKg(novel_id, exec.signal))
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_get_engine_status',
    description: 'Read PlotPilot autopilot status, available rollback snapshots, evolution snapshots, or a paused AI invocation session.',
    parameters: {
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
      ai_session_id: { type: 'string', description: 'Optional paused ai-invocations session ID to inspect prompt_snapshot/draft.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const { novel_id, ai_session_id } = rawArgs as { novel_id: string; ai_session_id?: string }
      assertNovelAllowed(exec, novel_id, 'pp_get_engine_status')
      const engineState = await client.getEngineAndSnapshots(novel_id, exec.signal)
      if (ai_session_id !== undefined && ai_session_id.length > 0) {
        const invocation = await client.request('GET', `/api/v1/ai-invocations/${encodeURIComponent(ai_session_id)}`, undefined, exec.signal)
        return asJson({ ...engineState, ai_invocation: invocation })
      }
      return asJson(engineState)
    },
  }))

  ctx.tools.register(defineTool({
    name: 'draft_read_plan',
    description:
      'Read the staged workspace Pre-Write Blueprint Draft (`drafts/blueprint_plan.json` & `.md`), '
      + 'plan_hash, and readiness checklist without touching canonical PlotPilot DB.',
    parameters: {
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID or workspace project ID.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    isConcurrencySafe: () => true,
    async execute(rawArgs, exec) {
      const { novel_id } = rawArgs as { novel_id: string }
      assertNovelAllowed(exec, novel_id, 'draft_read_plan')
      const agentCwd = getAgentCwd(exec)
      const paths = resolveDraftPaths({
        ...(agentCwd !== undefined ? { agentCwd } : {}),
        ...(config.draftsRoot !== undefined ? { configDraftsRoot: config.draftsRoot } : {}),
        novelId: novel_id,
      })
      const { exists, draft } = await readDraftFromDisk(paths, novel_id)
      const readiness = evaluatePlanReadiness(draft)
      return asJson({
        exists,
        draft_path: paths.jsonPath,
        plan_hash: draft.plan_hash ?? '',
        readiness,
        draft,
        markdown_preview: exists ? renderPlanMarkdown(draft) : '',
      })
    },
  }))

  if (readOnly) return

  // ── Engine-Level Approval Guard (LLM cannot bypass via self-reported booleans) ─

  const GUARDED_WRITE_TOOLS = new Set([
    'pp_commit_blueprint_plan',
    'pp_commit_setting_update',
    'pp_patch_chapter_prose',
    'pp_revise_chapter_with_hint',
    'pp_replay_evolution_from',
  ])

  const WRITER_DISPLAY_LABELS: Record<string, string> = {
    pp_commit_blueprint_plan: '批量将立项终稿蓝图（元数据/五维/Bible/伏笔/前三章）写入 PlotPilot 正史库',
    pp_commit_setting_update: '修改 PlotPilot 正史核心设定/书名（将先自动抓取快照）',
    pp_patch_chapter_prose: 'Level 1 章节正文局部精确补丁写入（将先自动抓取快照）',
    pp_revise_chapter_with_hint: 'Level 2 章节回滚并写入强约束导航重绘（将先自动抓取快照）',
    pp_replay_evolution_from: 'Level 3 从指定章节回滚重演世界线/伏笔/知识图谱（将先自动抓取快照）',
    pp_autopilot_control: '启动或恢复 PlotPilot 全自动写章后台引擎',
  }

  const GUARDED_AUTOPILOT_ACTIONS = new Set([
    'start',
    'resume',
    'accept_invocation',
    'reject_invocation',
    'resume_invocation',
    'update_prompt_draft',
  ])

  ctx.on('tools/pre-execute', async (exec, next): Promise<PreToolDecision> => {
    const rawAction = (exec.arguments as { action?: string } | undefined)?.action
    const isGuardedAutopilot =
      exec.name === 'pp_autopilot_control' &&
      rawAction !== undefined &&
      GUARDED_AUTOPILOT_ACTIONS.has(String(rawAction))

    if (!GUARDED_WRITE_TOOLS.has(exec.name) && !isGuardedAutopilot) {
      return next()
    }

    const args = (exec.arguments ?? {}) as Record<string, unknown>
    if (GUARDED_WRITE_TOOLS.has(exec.name) && args.user_confirmed !== true) {
      return {
        kind: 'deny',
        reason: `Commit Gate blocked "${exec.name}": set user_confirmed=true ONLY after user explicitly approves via Plan Card or chat.`,
      }
    }

    const zhReason = WRITER_DISPLAY_LABELS[exec.name] ?? `写入 PlotPilot 正史库（${exec.name}）`
    return {
      kind: 'ask',
      reason: zhReason,
      displayReason: {
        zh: zhReason,
        en: `Authorize canonical PlotPilot write via ${exec.name}`,
      },
    }
  })

  // ── Zero-Popup Workspace Draft Tools (Staging before batch approval) ─────

  ctx.tools.register(defineTool({
    name: 'draft_update_section',
    description:
      'Stage or update pre-writing blueprint sections inside local workspace `drafts/blueprint_plan.{json,md}` '
      + 'with ZERO approval popups or canonical DB pollution. Use continuously during discussion.',
    parameters: {
      novel_id: { type: 'string', required: true, description: 'Novel ID / project slug.' },
      merge_mode: { type: 'string', enum: ['patch', 'replace'], description: 'Default patch (merges provided fields); replace overwrites full draft.' },
      novel_meta: { type: 'object', additionalProperties: true, description: 'title, author, premise, genre, world_preset, story_structure, pacing_control, writing_style, special_requirements, target_chapters, target_words_per_chapter.' },
      iron_rules: { type: 'array', items: { type: 'object', additionalProperties: true }, description: 'Immutable user iron rules: [{ topic_key, summary }].' },
      worldbuilding: {
        type: 'object',
        additionalProperties: true,
        description:
          '5D slices as objects (e.g. core_rules: { power_system, physics_rules, magic_tech }, '
          + 'geography: { terrain, climate, resources, ecology }, society: { politics, economy, class_system }, '
          + 'culture: { history, religion, taboos }, daily_life: { food_clothing, language_slang, entertainment }).',
      },
      characters: {
        type: 'array',
        items: { type: 'object', additionalProperties: true },
        description: 'Characters [{ name, role, description, public_profile, hidden_profile, reveal_chapter, inner_lack, core_motivation, verbal_tic, relationships }].',
      },
      world_settings: { type: 'array', items: { type: 'object', additionalProperties: true }, description: 'Structured world setting entries.' },
      locations: { type: 'array', items: { type: 'object', additionalProperties: true }, description: 'Named world locations.' },
      timeline_notes: { type: 'array', items: { type: 'object', additionalProperties: true }, description: 'Era / historical events.' },
      style_notes: { type: 'array', items: { type: 'object', additionalProperties: true }, description: 'Writing/tone rules.' },
      foreshadows: { type: 'array', items: { type: 'object', additionalProperties: true }, description: 'Initial foreshadow hooks [{ question, chapter, character_id }].' },
      structure_nodes: { type: 'array', items: { type: 'object', additionalProperties: true }, description: 'Volumes & acts [{ node_type, number, title, description, parent_number }].' },
      opening_chapters: {
        type: 'array',
        items: { type: 'object', additionalProperties: true },
        description: 'Opening Ch.1-3 navigation [{ chapter_number, title, generation_hint, micro_beats: [{ description, focus, target_words, active_action, emotion_gap, forbidden_drift }] }].',
      },
      critic_verdict: { type: 'object', additionalProperties: true, description: 'story_critic audit verdict: { status: "PASS"|"REVISE"|"BLOCK", summary }.' },
      pending_items: { type: 'array', items: { type: 'string' }, description: 'Explicit [待定] open questions intentionally kept un-locked.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    async execute(rawArgs, exec) {
      const args = rawArgs as unknown as Partial<BlueprintPlanDraft> & { novel_id: string; merge_mode?: 'patch' | 'replace' }
      assertNovelAllowed(exec, args.novel_id, 'draft_update_section')
      const agentCwd = getAgentCwd(exec)
      const paths = resolveDraftPaths({
        ...(agentCwd !== undefined ? { agentCwd } : {}),
        ...(config.draftsRoot !== undefined ? { configDraftsRoot: config.draftsRoot } : {}),
        novelId: args.novel_id,
      })
      const base = args.merge_mode === 'replace'
        ? createEmptyDraft(args.novel_id)
        : (await readDraftFromDisk(paths, args.novel_id)).draft

      const mergedWorldbuilding = mergeWorldbuildingSlices(
        base.worldbuilding,
        args.worldbuilding as Record<string, unknown> | undefined,
      )

      const prevContentHash = base.version > 0 ? computePlanHash(base) : null
      const candidate = normalizeDraft({
        ...base,
        version: base.version + 1,
        novel_id: args.novel_id,
        novel_meta: args.novel_meta !== undefined ? { ...base.novel_meta, ...args.novel_meta } : base.novel_meta,
        ...(args.iron_rules !== undefined ? { iron_rules: args.iron_rules } : {}),
        worldbuilding: mergedWorldbuilding,
        ...(args.characters !== undefined ? { characters: args.characters } : {}),
        ...(args.world_settings !== undefined ? { world_settings: args.world_settings } : {}),
        ...(args.locations !== undefined ? { locations: args.locations } : {}),
        ...(args.timeline_notes !== undefined ? { timeline_notes: args.timeline_notes } : {}),
        ...(args.style_notes !== undefined ? { style_notes: args.style_notes } : {}),
        ...(args.foreshadows !== undefined ? { foreshadows: args.foreshadows } : {}),
        ...(args.structure_nodes !== undefined ? { structure_nodes: args.structure_nodes } : {}),
        ...(args.opening_chapters !== undefined ? { opening_chapters: args.opening_chapters } : {}),
        ...(args.critic_verdict !== undefined ? { critic_verdict: args.critic_verdict } : {}),
        ...(args.pending_items !== undefined ? { pending_items: args.pending_items } : {}),
      }, args.novel_id)
      // Invalidate stale critic PASS verdict whenever substantive content changes.
      const contentChanged = prevContentHash !== null && computePlanHash(candidate) !== prevContentHash
      const nextDraft: BlueprintPlanDraft =
        contentChanged && args.critic_verdict === undefined && candidate.critic_verdict !== undefined
          ? {
              version: candidate.version,
              updated_at: candidate.updated_at,
              novel_id: candidate.novel_id,
              novel_meta: candidate.novel_meta,
              iron_rules: candidate.iron_rules,
              worldbuilding: candidate.worldbuilding,
              characters: candidate.characters,
              world_settings: candidate.world_settings,
              locations: candidate.locations,
              timeline_notes: candidate.timeline_notes,
              style_notes: candidate.style_notes,
              foreshadows: candidate.foreshadows,
              structure_nodes: candidate.structure_nodes,
              opening_chapters: candidate.opening_chapters,
              pending_items: candidate.pending_items,
            }
          : candidate
      const saved = await writeDraftToDisk(paths, nextDraft)
      return asJson({
        updated: true,
        draft_path: paths.jsonPath,
        version: saved.version,
        plan_hash: saved.plan_hash,
        readiness: evaluatePlanReadiness(saved),
      })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'draft_publish_plan',
    description:
      'Publish the audited Blueprint Draft as an inline Plan Card in the app so the user can review all sections '
      + 'and click Approve to commit atomically into PlotPilot. Enforces prior story_critic PASS verdict.',
    parameters: {
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID or project slug.' },
      custom_summary: { type: 'string', description: 'Optional 1-line summary shown on the inline Plan Card.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    async execute(rawArgs, exec) {
      const { novel_id, custom_summary } = rawArgs as { novel_id: string; custom_summary?: string }
      assertNovelAllowed(exec, novel_id, 'draft_publish_plan')
      const agentCwd = getAgentCwd(exec)
      const paths = resolveDraftPaths({
        ...(agentCwd !== undefined ? { agentCwd } : {}),
        ...(config.draftsRoot !== undefined ? { configDraftsRoot: config.draftsRoot } : {}),
        novelId: novel_id,
      })
      const { exists, draft } = await readDraftFromDisk(paths, novel_id)
      if (!exists) {
        return asJson({
          published: false,
          is_ready: false,
          message: '当前尚未保存任何立项草稿，请先使用 draft_update_section 写入立项各模块后再发布 Plan 卡片。',
        })
      }
      const readiness = evaluatePlanReadiness(draft)
      if (!readiness.has_novel_meta || !readiness.has_world_or_rules || !readiness.has_characters || !readiness.has_opening_chapters) {
        return asJson({
          published: false,
          is_ready: false,
          missing: readiness.missing,
          message: `立项草稿缺少关键模块（${readiness.missing.join('、')}），请先补全后再发布 Plan 卡片。`,
        })
      }
      if (!readiness.critic_passed) {
        return asJson({
          published: false,
          is_ready: false,
          missing: readiness.missing,
          message: '尚未检测到 story_critic 红队二元审计【PASS】结论：请先调用 story_critic 对当前草稿全面审毒，并通过 draft_update_section 写入 critic_verdict={status:"PASS", summary:...} 后再发布。',
        })
      }

      const saved = await writeDraftToDisk(paths, draft)
      const planHash = saved.plan_hash ?? ''
      const summaryText = (custom_summary ?? '').trim() || buildConcisePlanSummary(saved)
      return asJson({
        published: true,
        plan_card: {
          plan_id: `plan_${planHash.slice(0, 8)}`,
          plan_hash: planHash,
          novel_id: saved.novel_id,
          title: `《${(saved.novel_meta.title ?? '').trim() || saved.novel_id}》立项蓝图终稿`,
          summary: summaryText,
          draft_path: paths.jsonPath,
          counts: {
            iron_rules: saved.iron_rules.length,
            characters: saved.characters.length,
            world_settings: saved.world_settings.length,
            foreshadows: saved.foreshadows.length,
            opening_chapters: saved.opening_chapters.length,
          },
          pending_items: saved.pending_items,
          markdown_preview: renderPlanMarkdown(saved),
          draft: saved,
        },
      })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_commit_blueprint_plan',
    description:
      'Atomically commit the approved workspace Blueprint Draft (`drafts/blueprint_plan.json`) into PlotPilot '
      + '(novel metadata -> auto snapshot -> 5D worldbuilding -> bulk Bible -> foreshadow -> structure -> opening Ch.1-3 ensure/hint/micro-beats). '
      + 'Gated by engine-level human approval.',
    parameters: {
      user_confirmed: { type: 'boolean', required: true, description: 'Must be true after explicit user approval.' },
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
      plan_hash: { type: 'string', description: 'Optional expected plan_hash to prevent committing stale drafts.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    async execute(rawArgs, exec) {
      const args = rawArgs as { user_confirmed: boolean; novel_id: string; plan_hash?: string }
      assertUserConfirmed(args.user_confirmed, `pp_commit_blueprint_plan:${args.novel_id}`)
      assertNovelAllowed(exec, args.novel_id, 'pp_commit_blueprint_plan')
      const agentCwd = getAgentCwd(exec)
      const paths = resolveDraftPaths({
        ...(agentCwd !== undefined ? { agentCwd } : {}),
        ...(config.draftsRoot !== undefined ? { configDraftsRoot: config.draftsRoot } : {}),
        novelId: args.novel_id,
      })
      const { exists, draft } = await readDraftFromDisk(paths, args.novel_id)
      if (!exists) {
        throw new Error(`No staged blueprint_plan.json found for novel "${args.novel_id}"`)
      }
      if (!evaluatePlanReadiness(draft).critic_passed) {
        throw new Error('Blueprint draft has not passed story_critic audit (PASS verdict missing or invalidated after edits).')
      }
      if (args.plan_hash !== undefined && args.plan_hash.length > 0 && draft.plan_hash !== args.plan_hash) {
        throw new Error(`Draft hash mismatch (expected ${args.plan_hash}, found ${draft.plan_hash}); publish updated plan first.`)
      }
      return asJson(await commitBlueprintPlanToPlotPilot(client, draft, exec.signal))
    },
  }))

  // ── Guarded Canon Write & Tiered Surgical Correction Tools ───────────────

  ctx.tools.register(defineTool({
    name: 'pp_commit_setting_update',
    description:
      'Commit confirmed settings into PlotPilot canonical DB (`novels`, 5D `worldbuilding`, `bible` characters/world-settings/locations/notes, or `foreshadow-ledger`). '
      + 'Requires `user_confirmed: true` and automatically captures a PlotPilot snapshot before mutation.',
    parameters: {
      user_confirmed: { type: 'boolean', required: true, description: 'Must be true after explicit user approval.' },
      novel_id: { type: 'string', description: 'Required for updates; omit only when action=create_novel.' },
      action: {
        type: 'string',
        required: true,
        enum: ['create_novel', 'rename_novel', 'update_worldbuilding', 'add_character', 'add_world_setting', 'add_location', 'add_timeline_note', 'add_style_note', 'add_foreshadow'],
        description: 'Canonical entity write operation.',
      },
      payload: { type: 'object', required: true, additionalProperties: true, description: 'Exact PlotPilot DTO fields for the chosen action.' },
      snapshot_note: { type: 'string', description: 'Human-readable label for the automatic pre-write snapshot.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    async execute(rawArgs, exec) {
      const args = rawArgs as {
        user_confirmed: boolean
        novel_id?: string
        action: string
        payload: Record<string, unknown>
        snapshot_note?: string
      }
      assertUserConfirmed(args.user_confirmed, `pp_commit_setting_update:${args.action}`)

      if (args.action === 'create_novel') {
        const targetId = String(args.payload.novel_id ?? '').trim()
        assertNovelAllowed(exec, targetId, 'create_novel')
        const created = await client.createNovel(args.payload, exec.signal)
        return asJson({ action: args.action, created })
      }
      if (args.novel_id === undefined || args.novel_id.length === 0) {
        throw new Error(`novel_id is required for action=${args.action}`)
      }
      assertNovelAllowed(exec, args.novel_id, args.action)
      const id = encodeURIComponent(args.novel_id)
      const snapshotId = await client.createAutoSnapshot(
        args.novel_id,
        `pre-cangjie-${args.action}`,
        args.snapshot_note ?? `Auto snapshot before ${args.action}`,
        undefined,
        exec.signal,
      )

      let result: unknown
      switch (args.action) {
        case 'rename_novel': {
          const newTitle = String(args.payload.title ?? '').trim()
          if (newTitle.length === 0) {
            throw new Error('rename_novel requires non-empty payload.title')
          }
          result = await client.updateNovel(args.novel_id, { title: newTitle }, exec.signal)
          break
        }
        case 'update_worldbuilding':
          result = await client.request('PUT', `/api/v1/novels/${id}/worldbuilding`, args.payload, exec.signal)
          break
        case 'add_character':
          result = await client.request('POST', `/api/v1/bible/novels/${id}/bible/characters`, args.payload, exec.signal)
          break
        case 'add_world_setting':
          result = await client.request('POST', `/api/v1/bible/novels/${id}/bible/world-settings`, args.payload, exec.signal)
          break
        case 'add_location':
          result = await client.request('POST', `/api/v1/bible/novels/${id}/bible/locations`, args.payload, exec.signal)
          break
        case 'add_timeline_note':
          result = await client.request('POST', `/api/v1/bible/novels/${id}/bible/timeline-notes`, args.payload, exec.signal)
          break
        case 'add_style_note':
          result = await client.request('POST', `/api/v1/bible/novels/${id}/bible/style-notes`, args.payload, exec.signal)
          break
        case 'add_foreshadow':
          result = await client.request('POST', `/api/v1/novels/${id}/foreshadow-ledger`, args.payload, exec.signal)
          break
        default:
          throw new Error(`Unsupported commit action: ${args.action}`)
      }
      return asJson({ committed: true, pre_snapshot_id: snapshotId, action: args.action, result })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_patch_chapter_prose',
    description:
      'Level 1 Surgical Revision: save targeted prose/dialogue edits for a chapter without full re-generation (`PUT /api/v1/novels/{id}/chapters/{ch}`). '
      + 'Creates an automatic pre-edit snapshot first.',
    parameters: {
      user_confirmed: { type: 'boolean', required: true, description: 'Must be true after user confirms the targeted prose patch.' },
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
      chapter_number: { type: 'number', required: true, description: '1-based chapter number.' },
      content: { type: 'string', required: true, description: 'Complete patched chapter prose text.' },
      micro_beats: {
        type: 'array',
        description: 'Optional updated micro-beats snapshot matching PlotPilot ChapterMicroBeatPayload (each item requires `description`).',
        items: {
          type: 'object',
          properties: {
            description: { type: 'string', required: true, description: 'Required beat action/goal description.' },
            target_words: { type: 'number', description: 'Optional target word count (>=0).' },
            focus: { type: 'string', description: 'Optional focus tag (default: pacing).' },
            location_id: { type: 'string' },
            active_action: { type: 'string' },
            emotion_gap: { type: 'string' },
            forbidden_drift: { type: 'string' },
          },
          additionalProperties: true,
        },
      },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    async execute(rawArgs, exec) {
      const args = rawArgs as {
        user_confirmed: boolean
        novel_id: string
        chapter_number: number
        content: string
        micro_beats?: unknown[]
      }
      assertUserConfirmed(args.user_confirmed, `Level 1 prose patch ch.${args.chapter_number}`)
      assertNovelAllowed(exec, args.novel_id, 'pp_patch_chapter_prose')
      const snapshotId = await client.createAutoSnapshot(
        args.novel_id,
        `pre-l1-patch-ch${args.chapter_number}`,
        `Auto snapshot before Level 1 prose patch on Chapter ${args.chapter_number}`,
        args.chapter_number,
        exec.signal,
      )
      const updated = await client.updateChapterContent(
        args.novel_id,
        args.chapter_number,
        args.content,
        args.micro_beats,
        exec.signal,
      )
      return asJson({ level: 1, pre_snapshot_id: snapshotId, chapter: updated })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_revise_chapter_with_hint',
    description:
      'Level 2 Surgical Revision: optionally roll back to a pre-chapter snapshot, translate user dissatisfaction into concrete `generation_hint` and optional `micro_beats`, '
      + 'and optionally resume/start PlotPilot generation so the engine avoids blind random re-rolls.',
    parameters: {
      user_confirmed: { type: 'boolean', required: true, description: 'Must be true after user approves revision constraints.' },
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
      chapter_number: { type: 'number', required: true, description: 'Target chapter number.' },
      generation_hint: { type: 'string', required: true, description: 'Explicit positive & negative constraints injected into PlotPilot chapter context.' },
      micro_beats: {
        type: 'array',
        description: 'Optional revised micro-beats array matching PlotPilot ChapterMicroBeatPayload (each item requires `description`).',
        items: {
          type: 'object',
          properties: {
            description: { type: 'string', required: true, description: 'Required beat action/goal description.' },
            target_words: { type: 'number', description: 'Optional target word count (>=0).' },
            focus: { type: 'string', description: 'Optional focus tag (default: pacing).' },
            location_id: { type: 'string' },
            active_action: { type: 'string' },
            emotion_gap: { type: 'string' },
            forbidden_drift: { type: 'string' },
          },
          additionalProperties: true,
        },
      },
      rollback_snapshot_id: { type: 'string', description: 'Optional snapshot_id to roll back cleanly before regenerating.' },
      trigger_autopilot_start: { type: 'boolean', description: 'If true, triggers PlotPilot autopilot start after applying constraints (default false).' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    async execute(rawArgs, exec) {
      const args = rawArgs as {
        user_confirmed: boolean
        novel_id: string
        chapter_number: number
        generation_hint: string
        micro_beats?: unknown[]
        rollback_snapshot_id?: string
        trigger_autopilot_start?: boolean
      }
      assertUserConfirmed(args.user_confirmed, `Level 2 chapter constraint revision ch.${args.chapter_number}`)
      assertNovelAllowed(exec, args.novel_id, 'pp_revise_chapter_with_hint')

      const guardSnapshotId = await client.createAutoSnapshot(
        args.novel_id,
        `pre-l2-revise-ch${args.chapter_number}`,
        `Auto safety snapshot before Level 2 hint/micro-beats revision on Chapter ${args.chapter_number}`,
        args.chapter_number,
        exec.signal,
      )

      let rollbackResult: Record<string, unknown> | undefined
      if (args.rollback_snapshot_id !== undefined && args.rollback_snapshot_id.length > 0) {
        rollbackResult = await client.rollbackSnapshot(args.novel_id, args.rollback_snapshot_id, exec.signal)
      }

      const chapterAfterHint = await client.updateChapterHint(args.novel_id, args.chapter_number, args.generation_hint, exec.signal)
      let beatsResult: Record<string, unknown> | undefined
      if (args.micro_beats !== undefined) {
        beatsResult = await client.updateChapterMicroBeats(args.novel_id, args.chapter_number, args.micro_beats, exec.signal)
      }
      let autopilotResult: unknown
      if (args.trigger_autopilot_start === true) {
        autopilotResult = await client.request(
          'POST',
          `/api/v1/autopilot/${encodeURIComponent(args.novel_id)}/start`,
          {},
          exec.signal,
        )
      }

      return asJson({
        level: 2,
        guard_snapshot_id: guardSnapshotId,
        ...(rollbackResult !== undefined ? { rollback: rollbackResult } : {}),
        chapter: chapterAfterHint,
        ...(beatsResult !== undefined ? { micro_beats: beatsResult } : {}),
        ...(autopilotResult !== undefined ? { autopilot: autopilotResult } : {}),
      })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_replay_evolution_from',
    description:
      'Level 3 Causal Replay: replay worldline evolution from `chapter_number` onward (`POST /api/v1/novels/{id}/evolution/replay-from/{ch}`) '
      + 'after fixing upstream Story Bible / foreshadowing causality. Creates an automatic snapshot first.',
    parameters: {
      user_confirmed: { type: 'boolean', required: true, description: 'Must be true after user confirms downstream replay.' },
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
      chapter_number: { type: 'number', required: true, description: 'Starting chapter for evolution replay.' },
      branch_id: { type: 'string', description: 'Branch ID (default "main").' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    async execute(rawArgs, exec) {
      const args = rawArgs as {
        user_confirmed: boolean
        novel_id: string
        chapter_number: number
        branch_id?: string
      }
      assertUserConfirmed(args.user_confirmed, `Level 3 replay from ch.${args.chapter_number}`)
      assertNovelAllowed(exec, args.novel_id, 'pp_replay_evolution_from')
      const guardSnapshotId = await client.createAutoSnapshot(
        args.novel_id,
        `pre-l3-replay-ch${args.chapter_number}`,
        `Auto safety snapshot before Level 3 evolution replay from Chapter ${args.chapter_number}`,
        args.chapter_number,
        exec.signal,
      )
      const replayed = await client.replayEvolutionFrom(args.novel_id, args.chapter_number, args.branch_id ?? 'main', exec.signal)
      return asJson({ level: 3, guard_snapshot_id: guardSnapshotId, replayed })
    },
  }))

  ctx.tools.register(defineTool({
    name: 'pp_autopilot_control',
    description:
      'Control PlotPilot autopilot execution or AI Invocation Review Gate (`start`, `stop`, `resume`, `update_prompt_draft`, `resume_invocation`, `inspect_invocation`, `accept_invocation`, `reject_invocation`). For partial trial runs (e.g. writing Chapter 1 first), pass `max_auto_chapters: 1` while keeping book `target_chapters` unchanged. Never call `stop` while an invocation/daemon is legitimately generating unless the user explicitly asks to abort.',
    parameters: {
      novel_id: { type: 'string', required: true, description: 'PlotPilot novel ID.' },
      action: {
        type: 'string',
        required: true,
        enum: [
          'start',
          'stop',
          'resume',
          'update_prompt_draft',
          'resume_invocation',
          'inspect_invocation',
          'accept_invocation',
          'reject_invocation',
        ],
        description: 'Control action.',
      },
      target_chapters: { type: 'number', description: 'Optional book-level target_chapters when action=start (do not shrink this just to generate 1 chapter).' },
      max_auto_chapters: { type: 'number', description: 'Optional chapter cap for this run when action=start (e.g. 1 to write Chapter 1 first, 3 for opening chapters).' },
      target_words_per_chapter: { type: 'number', description: 'Optional target_words_per_chapter when action=start.' },
      auto_approve_mode: { type: 'boolean', description: 'Optional auto_approve_mode when action=start (defaults to true so PlotPilot runs through to completion without stalling on AI review panels).' },
      ai_session_id: { type: 'string', description: 'Optional invocation session_id for invocation actions (auto-resolved from active engine status if omitted).' },
      attempt_id: { type: 'string', description: 'Optional attempt_id for accept_invocation or reject_invocation.' },
      system_template: { type: 'string', description: 'Prompt draft system_template when updating prompt draft.' },
      user_template: { type: 'string', description: 'Prompt draft user_template when updating prompt draft.' },
    },
    output: {
      schema: { type: 'object', additionalProperties: true },
      render: (_args, value) => [{ type: 'text', text: JSON.stringify(value, null, 2) }],
    },
    async execute(rawArgs, exec) {
      const args = rawArgs as {
        novel_id: string
        action: string
        target_chapters?: number
        max_auto_chapters?: number
        target_words_per_chapter?: number
        auto_approve_mode?: boolean
        ai_session_id?: string
        attempt_id?: string
        system_template?: string
        user_template?: string
      }
      const id = encodeURIComponent(args.novel_id)
      assertNovelAllowed(exec, args.novel_id, `pp_autopilot_control:${args.action}`)
      const resolveSessionId = async (): Promise<string> => {
        if (args.ai_session_id && args.ai_session_id.trim().length > 0) {
          return args.ai_session_id.trim()
        }
        const st = await client.getAutopilotStatus(args.novel_id, exec.signal)
        const gate = (st.review_gate as { session_id?: string } | undefined) ?? {}
        const sid = [st.active_invocation_session_id, gate.session_id]
          .map(v => (typeof v === 'string' ? v.trim() : ''))
          .find(v => v.length > 0) ?? ''
        if (!sid) throw new Error('No active ai_invocation session_id found for this novel')
        return sid
      }
      switch (args.action) {
        case 'start': {
          await client.updateAutoApproveMode(args.novel_id, args.auto_approve_mode ?? true, exec.signal).catch(() => ({}))
          const batchChapters =
            args.max_auto_chapters !== undefined && args.max_auto_chapters > 0
              ? Math.floor(args.max_auto_chapters)
              : undefined
          return asJson(await client.request('POST', `/api/v1/autopilot/${id}/start`, {
            ...(args.target_chapters !== undefined ? { target_chapters: args.target_chapters } : {}),
            ...(batchChapters !== undefined ? { batch_chapters: batchChapters } : {}),
            ...(args.target_words_per_chapter !== undefined ? { target_words_per_chapter: args.target_words_per_chapter } : {}),
          }, exec.signal))
        }
        case 'stop':
          return asJson(await client.request('POST', `/api/v1/autopilot/${id}/stop`, undefined, exec.signal))
        case 'resume':
          return asJson(await client.request('POST', `/api/v1/autopilot/${id}/resume`, undefined, exec.signal))
        case 'inspect_invocation': {
          const sid = await resolveSessionId()
          return asJson(await client.getAiInvocation(sid, exec.signal))
        }
        case 'update_prompt_draft': {
          const sid = await resolveSessionId()
          return asJson(await client.request(
            'PUT',
            `/api/v1/ai-invocations/${encodeURIComponent(sid)}/prompt-draft`,
            {
              system_template: args.system_template ?? '',
              user_template: args.user_template ?? null,
            },
            exec.signal,
          ))
        }
        case 'resume_invocation': {
          const sid = await resolveSessionId()
          return asJson(await client.request(
            'POST',
            `/api/v1/ai-invocations/${encodeURIComponent(sid)}/resume`,
            { resumed_by: 'cangjie_agent' },
            exec.signal,
          ))
        }
        case 'accept_invocation': {
          const sid = await resolveSessionId()
          const detail = await client.getAiInvocation(sid, exec.signal)
          const sess = (detail.session as { status?: string } | undefined) ?? {}
          const att = (detail.attempt as { id?: string } | undefined) ?? {}
          let dec = (detail.decision as { id?: string } | undefined) ?? {}
          let nextAction = String(detail.next_action ?? '')
          if (sess.status !== 'awaiting_acceptance' && sess.status !== 'awaiting_commit' && sess.status !== 'completed') {
            throw new Error(`Cannot accept invocation session ${sid} in status "${String(sess.status ?? 'unknown')}"`)
          }
          if (sess.status === 'awaiting_acceptance') {
            const attemptId = args.attempt_id?.trim() || String(att.id ?? '').trim()
            if (!attemptId) throw new Error(`Missing attempt_id for awaiting_acceptance session ${sid}`)
            const acc = await client.acceptAiInvocation(sid, attemptId, 'cangjie_agent', exec.signal)
            dec = (acc.decision as { id?: string } | undefined) ?? dec
            nextAction = String(acc.next_action ?? 'commit_required')
          }
          let committed: Record<string, unknown> | null = null
          if (nextAction === 'commit_required' || sess.status === 'awaiting_commit') {
            const decisionId = String(dec.id ?? '').trim()
            if (!decisionId) throw new Error(`Missing decision_id for commit on session ${sid}`)
            committed = await client.commitAiInvocation(sid, decisionId, exec.signal)
          }
          const resumed = await client.request('POST', `/api/v1/autopilot/${id}/resume`, undefined, exec.signal).catch(() => null)
          return asJson({ adopted: true, session_id: sid, commit: committed, autopilot_resumed: resumed })
        }
        case 'reject_invocation': {
          const sid = await resolveSessionId()
          const detail = await client.getAiInvocation(sid, exec.signal)
          const att = (detail.attempt as { id?: string } | undefined) ?? {}
          const attemptId = args.attempt_id?.trim() || String(att.id ?? '').trim()
          if (!attemptId) throw new Error(`Missing attempt_id to reject session ${sid}`)
          return asJson(await client.rejectAiInvocation(sid, attemptId, 'cangjie_agent', exec.signal))
        }
        default:
          throw new Error(`Unsupported autopilot action: ${args.action}`)
      }
    },
  }))
}
