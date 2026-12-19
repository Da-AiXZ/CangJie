/**
 * Workspace Draft Staging Box (`<workspace>/drafts/blueprint_plan.{json,md}`),
 * Plan Card publisher, and atomic PlotPilot blueprint batch commit pipeline.
 *
 * @module @deepseek-ai/dsh-cangjie-plotpilot/drafts
 */

import { createHash, randomUUID } from 'node:crypto'
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join, resolve } from 'node:path'
import { PlotPilotClient, PlotPilotHttpError } from './client.ts'

export interface DraftCharacterRelationship {
  readonly target_name?: string
  readonly target?: string
  readonly relation_type?: string
  readonly relation?: string
  readonly description?: string
  readonly tension?: string
}

export interface DraftCharacter {
  readonly character_id?: string
  readonly name: string
  readonly role?: string
  readonly description: string
  readonly gender?: string
  readonly age?: string
  readonly appearance?: string
  readonly personality?: string
  readonly background?: string
  readonly public_profile?: string
  readonly hidden_profile?: string
  readonly reveal_chapter?: number
  readonly inner_lack?: string
  readonly core_motivation?: string
  readonly core_belief?: string
  readonly moral_taboos?: string[]
  readonly verbal_tic?: string
  readonly idle_behavior?: string
  readonly voice_profile?: Record<string, unknown>
  readonly active_wounds?: Array<Record<string, unknown>>
  readonly relationships?: DraftCharacterRelationship[]
}

export interface DraftWorldSetting {
  readonly id?: string
  readonly name: string
  readonly setting_type?: string
  readonly description: string
}

export interface DraftLocation {
  readonly id?: string
  readonly name: string
  readonly location_type?: string
  readonly description: string
  readonly parent_id?: string | null
}

export interface DraftTimelineNote {
  readonly id?: string
  readonly event: string
  readonly time_point: string
  readonly description: string
}

export interface DraftStyleNote {
  readonly id?: string
  readonly category: string
  readonly content: string
}

export interface DraftForeshadow {
  readonly entry_id?: string
  readonly chapter?: number
  readonly character_id?: string
  readonly question: string
}

export interface DraftStructureNode {
  readonly node_type: 'volume' | 'act'
  readonly number: number
  readonly title: string
  readonly description?: string
  readonly parent_number?: number
}

export interface DraftMicroBeat {
  readonly description: string
  readonly target_words?: number
  readonly focus?: string
  readonly location_id?: string
  readonly active_action?: string
  readonly emotion_gap?: string
  readonly forbidden_drift?: string
}

export interface DraftOpeningChapter {
  readonly chapter_number: number
  readonly title?: string
  readonly generation_hint?: string
  readonly micro_beats?: DraftMicroBeat[]
}

export interface DraftCriticVerdict {
  readonly status: 'PASS' | 'REVISE' | 'BLOCK'
  readonly summary: string
  readonly audited_at?: string
}

export interface DraftNovelMeta {
  readonly title?: string
  readonly author?: string
  readonly premise?: string
  readonly genre?: string
  readonly world_preset?: string
  readonly story_structure?: string
  readonly pacing_control?: string
  readonly writing_style?: string
  readonly special_requirements?: string
  readonly target_chapters?: number
  readonly target_words_per_chapter?: number
}

export interface BlueprintPlanDraft {
  readonly version: number
  readonly updated_at: string
  readonly novel_id: string
  readonly novel_meta: DraftNovelMeta
  readonly iron_rules: Array<{ readonly topic_key: string; readonly summary: string }>
  readonly worldbuilding: Record<string, Record<string, string>>
  readonly characters: DraftCharacter[]
  readonly world_settings: DraftWorldSetting[]
  readonly locations: DraftLocation[]
  readonly timeline_notes: DraftTimelineNote[]
  readonly style_notes: DraftStyleNote[]
  readonly foreshadows: DraftForeshadow[]
  readonly structure_nodes: DraftStructureNode[]
  readonly opening_chapters: DraftOpeningChapter[]
  readonly critic_verdict?: DraftCriticVerdict
  readonly pending_items: string[]
  readonly plan_hash?: string
}

export interface PlanReadiness {
  readonly has_novel_meta: boolean
  readonly has_world_or_rules: boolean
  readonly has_characters: boolean
  readonly has_opening_chapters: boolean
  readonly critic_passed: boolean
  readonly ready_to_publish: boolean
  readonly missing: string[]
}

function safeSlug(raw: string): string {
  const trimmed = raw.trim() || 'default'
  const ascii = trimmed.replace(/[^a-zA-Z0-9_-]/g, '_').replace(/_+/g, '_').replace(/^_+|_+$/g, '').slice(0, 32)
  const digest = createHash('sha256').update(trimmed).digest('hex').slice(0, 8)
  return ascii ? `${ascii}_${digest}` : `n_${digest}`
}

export function resolveDraftPaths(options: {
  readonly agentCwd?: string
  readonly configDraftsRoot?: string
  readonly novelId?: string
}): { readonly draftsDir: string; readonly jsonPath: string; readonly mdPath: string } {
  const slug = options.novelId !== undefined && options.novelId.trim().length > 0
    ? safeSlug(options.novelId)
    : undefined
  let draftsDir: string
  if (options.agentCwd !== undefined && options.agentCwd.trim().length > 0) {
    draftsDir = slug !== undefined
      ? join(resolve(options.agentCwd.trim()), 'drafts', slug)
      : join(resolve(options.agentCwd.trim()), 'drafts')
  } else if (options.configDraftsRoot !== undefined && options.configDraftsRoot.trim().length > 0) {
    draftsDir = slug !== undefined
      ? join(resolve(options.configDraftsRoot.trim()), slug, 'drafts')
      : join(resolve(options.configDraftsRoot.trim()), 'drafts')
  } else {
    const home = process.env.DSH_HOME ?? join(homedir(), '.dsh')
    draftsDir = join(home, 'cangjie-drafts', slug ?? 'default', 'drafts')
  }
  return {
    draftsDir,
    jsonPath: join(draftsDir, 'blueprint_plan.json'),
    mdPath: join(draftsDir, 'blueprint_plan.md'),
  }
}

const WORLD_PRIMARY_SUBKEY: Record<string, string> = {
  core_rules: 'power_system',
  geography: 'terrain',
  society: 'politics',
  culture: 'history',
  daily_life: 'food_clothing',
}

const WORLD_VALID_SUBKEYS: Record<string, readonly string[]> = {
  core_rules: ['power_system', 'physics_rules', 'magic_tech'],
  geography: ['terrain', 'climate', 'resources', 'ecology'],
  society: ['politics', 'economy', 'class_system'],
  culture: ['history', 'religion', 'taboos'],
  daily_life: ['food_clothing', 'language_slang', 'entertainment'],
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

/**
 * Reassembles `{ "0": "a", "1": "b", ... }` maps accidentally produced when
 * JS `{ ...stringValue }` spread a string in earlier versions.
 */
function collapseNumericCharDict(obj: Record<string, unknown>): string | undefined {
  const keys = Object.keys(obj)
  if (keys.length === 0 || !keys.every(k => /^\d+$/.test(k))) return undefined
  const sorted = [...keys].sort((a, b) => Number(a) - Number(b))
  const parts: string[] = []
  for (const k of sorted) {
    const val = obj[k]
    if (typeof val !== 'string' || val.length > 2) return undefined
    parts.push(val)
  }
  const joined = parts.join('').trim()
  return joined.length > 0 ? joined : undefined
}

function coerceText(value: unknown): string {
  if (typeof value === 'string') return value.trim()
  if (typeof value === 'number' || typeof value === 'boolean') return String(value)
  if (Array.isArray(value)) {
    return value.map(item => coerceText(item)).filter(s => s.length > 0).join('；')
  }
  if (isPlainRecord(value)) {
    const collapsed = collapseNumericCharDict(value)
    if (collapsed !== undefined) return collapsed
    return Object.entries(value)
      .map(([k, v]) => {
        const inner = coerceText(v)
        return inner.length > 0 ? `${k}: ${inner}` : ''
      })
      .filter(s => s.length > 0)
      .join('；')
  }
  return ''
}

/** Normalizes a single 5D worldbuilding slice (handles string, array, numeric-dict, or field map). */
export function normalizeWorldbuildingSlice(dim: string, raw: unknown): Record<string, string> {
  const primaryKey = WORLD_PRIMARY_SUBKEY[dim] ?? 'summary'
  if (raw === undefined || raw === null) return {}
  if (typeof raw === 'string' || Array.isArray(raw)) {
    const text = coerceText(raw)
    return text.length > 0 ? { [primaryKey]: text } : {}
  }
  if (!isPlainRecord(raw)) return {}
  const collapsed = collapseNumericCharDict(raw)
  if (collapsed !== undefined) {
    return { [primaryKey]: collapsed }
  }
  const normalized: Record<string, string> = {}
  for (const [k, v] of Object.entries(raw)) {
    if (/^\d+$/.test(k)) continue
    const text = coerceText(v)
    if (text.length > 0) normalized[k] = text
  }
  return normalized
}

/** Merges base and incoming 5D worldbuilding slices safely without string spreading. */
export function mergeWorldbuildingSlices(
  base: Record<string, unknown> | undefined,
  patch: Record<string, unknown> | undefined,
): Record<string, Record<string, string>> {
  const merged: Record<string, Record<string, string>> = {}
  for (const [dim, slice] of Object.entries(base ?? {})) {
    const cleaned = normalizeWorldbuildingSlice(dim, slice)
    if (Object.keys(cleaned).length > 0) merged[dim] = cleaned
  }
  for (const [dim, slice] of Object.entries(patch ?? {})) {
    const cleaned = normalizeWorldbuildingSlice(dim, slice)
    if (Object.keys(cleaned).length > 0) {
      merged[dim] = { ...(merged[dim] ?? {}), ...cleaned }
    }
  }
  return merged
}

/** Projects normalized slices onto PlotPilot UpdateWorldbuildingRequest DTO keys without losing custom subkeys. */
function toPlotPilotWorldbuildingPayload(
  wb: Record<string, Record<string, string>>,
): Record<string, Record<string, string>> {
  const payload: Record<string, Record<string, string>> = {}
  for (const [dim, fields] of Object.entries(wb)) {
    const validKeys = WORLD_VALID_SUBKEYS[dim]
    const primaryKey = WORLD_PRIMARY_SUBKEY[dim]
    if (!validKeys || !primaryKey) continue
    const out: Record<string, string> = {}
    const extras: string[] = []
    for (const [k, v] of Object.entries(fields)) {
      const text = v.trim()
      if (text.length === 0) continue
      if (validKeys.includes(k)) {
        out[k] = text
      } else {
        extras.push(k === primaryKey || k === 'summary' ? text : `${k}: ${text}`)
      }
    }
    if (extras.length > 0) {
      out[primaryKey] = out[primaryKey] ? `${out[primaryKey]}\n${extras.join('；')}` : extras.join('；')
    }
    if (Object.keys(out).length > 0) payload[dim] = out
  }
  return payload
}

function normalizeWorldSettingType(raw: unknown): 'item' | 'rule' | 'location' {
  const s = coerceText(raw).toLowerCase()
  if (s === 'item' || s === 'rule' || s === 'location') return s
  if (/(rule|law|system|规|法|制)/.test(s)) return 'rule'
  if (/(item|prop|weapon|artifact|器|宝|物|装)/.test(s)) return 'item'
  if (/(loc|place|region|zone|city|building|地|域|宗)/.test(s)) return 'location'
  return 'rule'
}

function normalizeCharacter(raw: unknown, idx: number): DraftCharacter | null {
  if (!isPlainRecord(raw)) return null
  const desc = [
    raw.description,
    raw.summary,
    raw.bio,
    raw.profile,
    raw.public_profile,
    raw.identity,
    raw.personality,
    raw.background,
    raw.core_motivation,
    raw.motivation,
  ]
    .map(v => coerceText(v))
    .find(s => s.length > 0) ?? ''
  const publicProfile = coerceText(raw.public_profile ?? raw.identity)
  const hiddenProfile = coerceText(raw.hidden_profile ?? raw.hidden)
  const coreMotivation = coerceText(raw.core_motivation ?? raw.motivation)
  const coreBelief = coerceText(raw.core_belief ?? raw.soul)
  const verbalTic = coerceText(raw.verbal_tic ?? raw.voice)
  return {
    ...(raw as unknown as DraftCharacter),
    name: coerceText(raw.name) || `待定角色${idx + 1}`,
    role: coerceText(raw.role) || '配角',
    description: desc,
    ...(publicProfile ? { public_profile: publicProfile } : {}),
    ...(hiddenProfile ? { hidden_profile: hiddenProfile } : {}),
    ...(coreMotivation ? { core_motivation: coreMotivation } : {}),
    ...(coreBelief ? { core_belief: coreBelief } : {}),
    ...(verbalTic ? { verbal_tic: verbalTic } : {}),
  }
}

function normalizeMicroBeat(raw: unknown): DraftMicroBeat | null {
  if (typeof raw === 'string') {
    const desc = raw.trim()
    return desc.length > 0 ? { description: desc, focus: 'pacing' } : null
  }
  if (!isPlainRecord(raw)) return null
  const title = coerceText(raw.title)
  const body = [
    raw.description,
    raw.beat,
    raw.summary,
    raw.content,
    raw.scene,
    raw.action,
    raw.active_action,
  ]
    .map(v => coerceText(v))
    .find(s => s.length > 0) ?? ''
  const desc = title && body && !body.startsWith(title)
    ? `${title}：${body}`
    : (body || title)
  if (desc.length === 0) return null
  const focus = coerceText(raw.focus ?? raw.type ?? raw.beat_type) || 'pacing'
  return {
    ...(raw as unknown as DraftMicroBeat),
    description: desc,
    focus,
  }
}

function normalizeOpeningChapter(raw: unknown, idx: number): DraftOpeningChapter | null {
  if (!isPlainRecord(raw)) return null
  const rawNum = Number(raw.chapter_number ?? raw.chapter ?? idx + 1)
  const chapterNumber = Number.isFinite(rawNum) && rawNum > 0 ? Math.trunc(rawNum) : idx + 1
  const rawBeats = Array.isArray(raw.micro_beats) ? raw.micro_beats : []
  const beats = rawBeats.map(normalizeMicroBeat).filter((b): b is DraftMicroBeat => b !== null)
  const hint = coerceText(raw.generation_hint ?? raw.hint ?? raw.goal)
  const title = coerceText(raw.title)
  return {
    chapter_number: chapterNumber,
    ...(title ? { title } : {}),
    ...(hint ? { generation_hint: hint } : {}),
    micro_beats: beats,
  }
}

/** Normalizes any draft object (from disk or tool input) into consistent canonical shape. */
export function normalizeDraft(raw: Partial<BlueprintPlanDraft>, novelId: string): BlueprintPlanDraft {
  const empty = createEmptyDraft(novelId)
  const characters = Array.isArray(raw.characters)
    ? raw.characters.map((c, idx) => normalizeCharacter(c, idx)).filter((c): c is DraftCharacter => c !== null)
    : empty.characters
  const openingChapters = Array.isArray(raw.opening_chapters)
    ? raw.opening_chapters.map((ch, idx) => normalizeOpeningChapter(ch, idx)).filter((ch): ch is DraftOpeningChapter => ch !== null)
    : empty.opening_chapters
  const rawIronRules: readonly unknown[] = Array.isArray(raw.iron_rules) ? (raw.iron_rules as readonly unknown[]) : []
  const ironRules = Array.isArray(raw.iron_rules)
    ? rawIronRules
      .map((r): { topic_key: string; summary: string } | null => {
        if (typeof r === 'string') {
          const text = r.trim()
          return text ? { topic_key: 'iron_rule', summary: text } : null
        }
        if (!isPlainRecord(r)) return null
        const summary = coerceText(r.summary ?? r.rule ?? r.content ?? r.description)
        if (!summary) return null
        return {
          topic_key: coerceText(r.topic_key ?? r.topic ?? r.key) || 'iron_rule',
          summary,
        }
      })
      .filter((r): r is { topic_key: string; summary: string } => r !== null)
    : empty.iron_rules

  return {
    ...empty,
    ...raw,
    novel_id: (raw.novel_id ?? '').trim() || novelId,
    novel_meta: isPlainRecord(raw.novel_meta) ? raw.novel_meta : empty.novel_meta,
    iron_rules: ironRules,
    worldbuilding: mergeWorldbuildingSlices(undefined, isPlainRecord(raw.worldbuilding) ? raw.worldbuilding : {}),
    characters,
    world_settings: Array.isArray(raw.world_settings) ? raw.world_settings : empty.world_settings,
    locations: Array.isArray(raw.locations) ? raw.locations : empty.locations,
    timeline_notes: Array.isArray(raw.timeline_notes) ? raw.timeline_notes : empty.timeline_notes,
    style_notes: Array.isArray(raw.style_notes) ? raw.style_notes : empty.style_notes,
    foreshadows: Array.isArray(raw.foreshadows) ? raw.foreshadows : empty.foreshadows,
    structure_nodes: Array.isArray(raw.structure_nodes) ? raw.structure_nodes : empty.structure_nodes,
    opening_chapters: openingChapters,
    pending_items: Array.isArray(raw.pending_items)
      ? raw.pending_items.map(coerceText).filter(s => s.length > 0)
      : empty.pending_items,
  }
}

export function createEmptyDraft(novelId: string): BlueprintPlanDraft {
  return {
    version: 0,
    updated_at: new Date().toISOString(),
    novel_id: novelId,
    novel_meta: {},
    iron_rules: [],
    worldbuilding: {},
    characters: [],
    world_settings: [],
    locations: [],
    timeline_notes: [],
    style_notes: [],
    foreshadows: [],
    structure_nodes: [],
    opening_chapters: [],
    pending_items: [],
  }
}

function canonicalizeForHash(value: unknown): unknown {
  if (Array.isArray(value)) {
    return value.map(canonicalizeForHash)
  }
  if (value !== null && typeof value === 'object') {
    const sorted: Record<string, unknown> = {}
    for (const key of Object.keys(value as Record<string, unknown>).sort()) {
      sorted[key] = canonicalizeForHash((value as Record<string, unknown>)[key])
    }
    return sorted
  }
  return value
}

export function computePlanHash(draft: BlueprintPlanDraft): string {
  const canonical = JSON.stringify(canonicalizeForHash({
    novel_id: draft.novel_id,
    novel_meta: draft.novel_meta,
    iron_rules: draft.iron_rules,
    worldbuilding: draft.worldbuilding,
    characters: draft.characters,
    world_settings: draft.world_settings,
    locations: draft.locations,
    timeline_notes: draft.timeline_notes,
    style_notes: draft.style_notes,
    foreshadows: draft.foreshadows,
    structure_nodes: draft.structure_nodes,
    opening_chapters: draft.opening_chapters,
    pending_items: draft.pending_items,
  }))
  return createHash('sha256').update(canonical).digest('hex').slice(0, 16)
}

export function evaluatePlanReadiness(draft: BlueprintPlanDraft): PlanReadiness {
  const hasNovelMeta = Boolean((draft.novel_meta.title ?? '').trim() && (draft.novel_meta.premise ?? '').trim())
  const hasWorldOrRules =
    draft.iron_rules.length > 0 || Object.values(draft.worldbuilding).some(sec => Object.keys(sec ?? {}).length > 0)
  const hasCharacters = draft.characters.length > 0
  const hasOpeningChapters = draft.opening_chapters.length > 0
  const criticPassed = draft.critic_verdict?.status === 'PASS'

  const missing: string[] = []
  if (!hasNovelMeta) missing.push('novel_meta（书名 title 与核心创意 premise）')
  if (!hasWorldOrRules) missing.push('iron_rules 或 worldbuilding（核心规则/世界观）')
  if (!hasCharacters) missing.push('characters（核心人物与反派矩阵）')
  if (!hasOpeningChapters) missing.push('opening_chapters（黄金前三章微节拍）')
  if (!criticPassed) missing.push('story_critic 红队二元审计 PASS 结论')

  return {
    has_novel_meta: hasNovelMeta,
    has_world_or_rules: hasWorldOrRules,
    has_characters: hasCharacters,
    has_opening_chapters: hasOpeningChapters,
    critic_passed: criticPassed,
    ready_to_publish: missing.length === 0,
    missing,
  }
}

export function renderPlanMarkdown(draft: BlueprintPlanDraft): string {
  const m = draft.novel_meta
  const lines: string[] = [
    `# 《${(m.title ?? '').trim() || draft.novel_id}》立项蓝图总稿（v${draft.version}）`,
    `- **小说 ID**: \`${draft.novel_id}\``,
    `- **Plan Hash**: \`${draft.plan_hash ?? computePlanHash(draft)}\``,
    `- **红队审计**: ${draft.critic_verdict ? `${draft.critic_verdict.status} —— ${draft.critic_verdict.summary}` : '尚未审计'}`,
    '',
    '## 1. 定位与核心契约',
    `- **题材 / 基调**: ${m.genre ?? '[待定]'} · ${m.world_preset ?? '[待定]'}`,
    `- **核心创意**: ${m.premise ?? '[待定]'}`,
    `- **剧情结构**: ${m.story_structure ?? '[待定]'}`,
    `- **节奏把控**: ${m.pacing_control ?? '[待定]'}`,
    `- **文风基调**: ${m.writing_style ?? '[待定]'}`,
    `- **特殊红线**: ${m.special_requirements ?? '无'}`,
  ]
  if (draft.iron_rules.length > 0) {
    lines.push('', '## 2. 用户核心铁律（最高优先级）')
    for (const r of draft.iron_rules) {
      lines.push(`- **[${r.topic_key}]** ${r.summary}`)
    }
  }
  const wbEntries = Object.entries(draft.worldbuilding)
    .map(([dim, fields]) => [dim, normalizeWorldbuildingSlice(dim, fields)] as const)
    .filter(([, fields]) => Object.keys(fields).length > 0)
  if (wbEntries.length > 0) {
    lines.push('', '## 3. 五维世界观')
    for (const [dim, fields] of wbEntries) {
      lines.push(`### ${dim}`)
      for (const [k, v] of Object.entries(fields)) {
        if (v.trim().length > 0) lines.push(`- **${k}**: ${v}`)
      }
    }
  }
  if (draft.characters.length > 0) {
    lines.push('', '## 4. 生态人物矩阵')
    for (const c of draft.characters) {
      const summary = c.description.trim() || c.public_profile?.trim() || c.personality?.trim() || c.background?.trim() || ''
      lines.push(`- **${c.name}**（${c.role ?? '角色'}）${summary ? `：${summary}` : ''}`)
      if (c.core_motivation) lines.push(`  - 欲望/缺口：${c.core_motivation}${c.inner_lack ? ` / ${c.inner_lack}` : ''}`)
      if (c.hidden_profile) lines.push(`  - 里层暗线（第 ${c.reveal_chapter ?? '?'} 章揭）：${c.hidden_profile}`)
    }
  }
  if (draft.opening_chapters.length > 0) {
    lines.push('', '## 5. 黄金开篇逐章导航')
    for (const ch of [...draft.opening_chapters].sort((a, b) => a.chapter_number - b.chapter_number)) {
      lines.push(`### 第 ${ch.chapter_number} 章${ch.title ? `：${ch.title}` : ''}`)
      if (ch.generation_hint) lines.push(`- **生成硬约束**: ${ch.generation_hint}`)
      for (const b of ch.micro_beats ?? []) {
        if ((b.description ?? '').trim().length > 0) {
          lines.push(`  - [${b.focus ?? 'pacing'}] ${b.description}`)
        }
      }
    }
  }
  if (draft.pending_items.length > 0) {
    lines.push('', '## 6. 刻意留白 `[待定]` 项')
    for (const p of draft.pending_items) lines.push(`- ${p}`)
  }
  return lines.join('\n')
}

export function buildConcisePlanSummary(draft: BlueprintPlanDraft): string {
  const m = draft.novel_meta
  const parts: string[] = []
  if (m.genre) parts.push(m.genre)
  if (draft.iron_rules.length > 0) parts.push(`${draft.iron_rules.length} 条核心铁律`)
  parts.push(`${draft.characters.length} 名角色`)
  parts.push(`前 ${draft.opening_chapters.length} 章微节拍就绪`)
  if (draft.pending_items.length > 0) parts.push(`${draft.pending_items.length} 项留白待定`)
  return parts.join(' · ')
}

export async function readDraftFromDisk(paths: { readonly jsonPath: string }, novelId: string): Promise<{ exists: boolean; draft: BlueprintPlanDraft }> {
  try {
    const raw = await readFile(paths.jsonPath, 'utf8')
    const parsed = JSON.parse(raw) as BlueprintPlanDraft
    if (typeof parsed.novel_id === 'string' && parsed.novel_id.trim().length > 0 && parsed.novel_id.trim() !== novelId.trim()) {
      throw new Error(`Draft novel_id mismatch: expected "${novelId}", found "${parsed.novel_id}"`)
    }
    return {
      exists: true,
      draft: normalizeDraft(parsed, novelId),
    }
  } catch (err) {
    if ((err as NodeJS.ErrnoException)?.code === 'ENOENT') {
      return { exists: false, draft: createEmptyDraft(novelId) }
    }
    throw err
  }
}

async function atomicWriteFile(filePath: string, content: string): Promise<void> {
  const tmpPath = `${filePath}.${process.pid}.${randomUUID()}.tmp`
  await writeFile(tmpPath, content, 'utf8')
  await rename(tmpPath, filePath)
}

export async function writeDraftToDisk(
  paths: { readonly draftsDir: string; readonly jsonPath: string; readonly mdPath: string },
  draft: BlueprintPlanDraft,
): Promise<BlueprintPlanDraft> {
  await mkdir(paths.draftsDir, { recursive: true })
  const normalized = normalizeDraft(draft, draft.novel_id)
  const withHash: BlueprintPlanDraft = {
    ...normalized,
    updated_at: new Date().toISOString(),
    plan_hash: computePlanHash(normalized),
  }
  await Promise.all([
    atomicWriteFile(paths.jsonPath, JSON.stringify(withHash, null, 2)),
    atomicWriteFile(paths.mdPath, renderPlanMarkdown(withHash)),
  ])
  return withHash
}

function stableEntityId(prefix: string, rawId: string | undefined, seed: string): string {
  if (rawId !== undefined && rawId.trim().length > 0) return rawId.trim()
  return `${prefix}_${createHash('sha256').update(seed).digest('hex').slice(0, 10)}`
}

export async function commitBlueprintPlanToPlotPilot(
  client: PlotPilotClient,
  draft: BlueprintPlanDraft,
  signal?: AbortSignal,
): Promise<Record<string, unknown>> {
  const novelId = draft.novel_id
  const m = draft.novel_meta
  const ironRulesBlock = draft.iron_rules.length > 0
    ? `【用户核心铁律】${draft.iron_rules.map(r => `${r.topic_key}: ${r.summary}`).join('；')}`
    : ''
  const combinedSpecial = [m.special_requirements ?? '', ironRulesBlock].filter(s => s.trim().length > 0).join('\n')

  // 1. Ensure novel record exists and update locked presets & premise
  let novelExists = true
  try {
    await client.getNovel(novelId, signal)
  } catch (err) {
    if (err instanceof PlotPilotHttpError && err.status === 404) {
      novelExists = false
    } else {
      throw err
    }
  }

  if (!novelExists) {
    await client.createNovel({
      novel_id: novelId,
      title: m.title || '未命名小说',
      author: m.author || '用户',
      target_chapters: m.target_chapters ?? 100,
      target_words_per_chapter: m.target_words_per_chapter ?? 3000,
      premise: m.premise || '',
      genre: m.genre || '',
      world_preset: m.world_preset || '',
      story_structure: m.story_structure || '',
      pacing_control: m.pacing_control || '',
      writing_style: m.writing_style || '',
      special_requirements: combinedSpecial,
    }, signal)
  } else {
    await client.updateNovel(novelId, {
      ...(m.title ? { title: m.title } : {}),
      ...(m.author ? { author: m.author } : {}),
      ...(m.target_chapters ? { target_chapters: m.target_chapters } : {}),
      ...(m.target_words_per_chapter ? { target_words_per_chapter: m.target_words_per_chapter } : {}),
      ...(m.premise ? { premise: m.premise } : {}),
      ...(m.genre ? { genre: m.genre } : {}),
      ...(m.world_preset ? { world_preset: m.world_preset } : {}),
      ...(m.story_structure ? { story_structure: m.story_structure } : {}),
      ...(m.pacing_control ? { pacing_control: m.pacing_control } : {}),
      ...(m.writing_style ? { writing_style: m.writing_style } : {}),
      ...(combinedSpecial ? { special_requirements: combinedSpecial } : {}),
    }, signal)
  }
  await client.updateAutoApproveMode(novelId, true, signal).catch(() => ({}))

  // 2. Capture pre-commit safety snapshot
  const snapshotId = await client.createAutoSnapshot(
    novelId,
    'pre-cangjie-blueprint-commit',
    `Auto snapshot before committing Plan v${draft.version} (${draft.plan_hash ?? 'draft'})`,
    undefined,
    signal,
  )

  // 3. 5D Worldbuilding
  let worldbuildingUpdated = false
  const wbPayload = toPlotPilotWorldbuildingPayload(draft.worldbuilding)
  if (Object.keys(wbPayload).length > 0) {
    await client.updateWorldbuilding(novelId, wbPayload, signal)
    worldbuildingUpdated = true
  }

  // 4. Bulk Story Bible (characters + world_settings + locations + timeline + style) — merge existing to avoid wiping prior entries
  const existingBible = await client.ensureBible(novelId, signal)
  const mergeById = <T extends Record<string, unknown>>(existingRaw: unknown, incoming: T[]): T[] => {
    const existingList = Array.isArray(existingRaw)
      ? existingRaw.filter((e): e is T => Boolean(e && typeof e === 'object'))
      : []
    const incomingIds = new Set(incoming.map(item => String(item.id ?? '')))
    return [...existingList.filter(e => !incomingIds.has(String(e.id ?? ''))), ...incoming]
  }
  const characters = draft.characters.map((c, idx) => {
    const rawAny = c as unknown as Record<string, unknown>
    const rawRels = c.relationships ?? (typeof rawAny.relations === 'string'
      ? rawAny.relations.split(/[；;\n]+/).map(s => s.trim()).filter(s => s.length > 0)
      : [])
    const relationships = rawRels
      .filter(r => r !== null && r !== undefined && (typeof r === 'string' || typeof r === 'object'))
      .map(r => (
        typeof r === 'string'
          ? r
          : {
              target: r.target ?? r.target_name ?? '',
              relation: r.relation ?? r.relation_type ?? '',
              description: r.description ?? r.tension ?? '',
            }
      ))
    return {
      id: stableEntityId('char', c.character_id, `${novelId}:${c.name}:${idx}`),
      name: c.name,
      description: c.description || c.public_profile || c.role || c.name,
      role: c.role ?? '配角',
      ...(c.gender !== undefined ? { gender: c.gender } : {}),
      ...(c.age !== undefined ? { age: c.age } : {}),
      ...(c.appearance !== undefined ? { appearance: c.appearance } : {}),
      ...(c.personality !== undefined ? { personality: c.personality } : {}),
      ...(c.background !== undefined ? { background: c.background } : {}),
      ...(c.public_profile !== undefined ? { public_profile: c.public_profile } : {}),
      ...(c.hidden_profile !== undefined ? { hidden_profile: c.hidden_profile } : {}),
      ...(typeof c.reveal_chapter === 'number' && c.reveal_chapter >= 1 ? { reveal_chapter: c.reveal_chapter } : {}),
      ...(c.inner_lack !== undefined ? { inner_lack: c.inner_lack } : {}),
      ...(c.core_motivation !== undefined ? { core_motivation: c.core_motivation } : {}),
      ...(c.core_belief !== undefined ? { core_belief: c.core_belief } : {}),
      ...(c.moral_taboos !== undefined ? { moral_taboos: c.moral_taboos } : {}),
      ...(c.verbal_tic !== undefined ? { verbal_tic: c.verbal_tic } : {}),
      ...(c.idle_behavior !== undefined ? { idle_behavior: c.idle_behavior } : {}),
      ...(c.voice_profile !== undefined ? { voice_profile: c.voice_profile } : {}),
      ...(c.active_wounds !== undefined ? { active_wounds: c.active_wounds } : {}),
      relationships,
    }
  })

  const normalizedLocs = draft.locations
    .map((l, i) => ({
      id: stableEntityId('loc', l.id, `${novelId}:${l.name}:${i}`),
      name: coerceText(l.name),
      location_type: coerceText(l.location_type) || 'other',
      description: coerceText(l.description) || coerceText(l.name),
      rawParentId: l.parent_id,
    }))
    .filter(l => l.name.length > 0)
  const existingLocIds = new Set(
    Array.isArray(existingBible?.locations)
      ? (existingBible.locations as Array<Record<string, unknown>>).map(l => String(l?.id ?? '')).filter(Boolean)
      : [],
  )
  const validLocIds = new Set([...existingLocIds, ...normalizedLocs.map(l => l.id)])
  const worldSettings = draft.world_settings
    .map((w, i) => {
      const wAny = w as unknown as Record<string, unknown>
      const name = coerceText(w.name)
      const desc = coerceText(w.description ?? wAny.content ?? wAny.summary ?? wAny.rule ?? wAny.note) || name
      return {
        id: stableEntityId('ws', w.id, `${novelId}:${name}:${i}`),
        name,
        setting_type: normalizeWorldSettingType(w.setting_type),
        description: desc,
      }
    })
    .filter(w => w.name.length > 0)
  const locationsPayload = normalizedLocs.map(({ rawParentId, ...loc }) => ({
    ...loc,
    ...(typeof rawParentId === 'string' && rawParentId !== loc.id && validLocIds.has(rawParentId) ? { parent_id: rawParentId } : {}),
  }))
  const timelineNotes = draft.timeline_notes
    .map((t, i) => {
      const tAny = t as unknown as Record<string, unknown>
      const noteText = coerceText(tAny.note ?? tAny.time)
      const desc = coerceText(t.description ?? tAny.content) || noteText
      const event = coerceText(t.event ?? tAny.title) || noteText || desc.slice(0, 48)
      const timePoint = coerceText(t.time_point) || noteText || `阶段${i + 1}`
      return {
        id: stableEntityId('tl', t.id, `${novelId}:${event}:${i}`),
        event,
        time_point: timePoint,
        description: desc,
      }
    })
    .filter(t => t.event.length > 0)
  const styleNotes = draft.style_notes
    .map((s, i) => {
      const sAny = s as unknown as Record<string, unknown>
      const content = coerceText(s.content ?? sAny.note ?? sAny.rule ?? sAny.summary ?? sAny.description)
      const category = coerceText(s.category ?? sAny.type) || 'style'
      return {
        id: stableEntityId('st', s.id, `${novelId}:${category}:${i}`),
        category,
        content,
      }
    })
    .filter(s => s.content.length > 0)

  await client.bulkUpdateBible(novelId, {
    characters: mergeById(existingBible?.characters, characters),
    world_settings: mergeById(existingBible?.world_settings, worldSettings),
    locations: mergeById(existingBible?.locations, locationsPayload),
    timeline_notes: mergeById(existingBible?.timeline_notes, timelineNotes),
    style_notes: mergeById(existingBible?.style_notes, styleNotes),
  }, signal)

  // 5. Foreshadow Ledger (idempotent against existing entry_ids)
  let foreshadowCount = 0
  if (draft.foreshadows.length > 0) {
    const existingLedger = await client.listForeshadows(novelId, signal).catch((err) => {
      if (err instanceof PlotPilotHttpError && err.status === 404) return []
      throw err
    })
    const existingFshList = Array.isArray(existingLedger)
      ? existingLedger
      : Array.isArray((existingLedger as { entries?: unknown })?.entries)
        ? (existingLedger as { entries: unknown[] }).entries
        : []
    const existingFshIds = new Set(
      existingFshList
        .filter((e): e is Record<string, unknown> => Boolean(e && typeof e === 'object'))
        .map(e => String(e.entry_id ?? e.id ?? ''))
        .filter(Boolean),
    )
    for (let i = 0; i < draft.foreshadows.length; i += 1) {
      const f = draft.foreshadows[i]!
      const entryId = stableEntityId('fsh', f.entry_id, `${novelId}:${f.question}:${i}`)
      if (existingFshIds.has(entryId)) continue
      await client.addForeshadow(novelId, {
        entry_id: entryId,
        chapter: f.chapter ?? 1,
        character_id: f.character_id ?? characters[0]?.id ?? 'protagonist',
        question: f.question,
      }, signal)
      existingFshIds.add(entryId)
      foreshadowCount += 1
    }
  }

  // 6. Structure Tree (idempotent recursive traversal of Volumes -> Acts -> Chapter StoryNodes)
  const existingStructure = await client.getStructure(novelId, signal).catch((err) => {
    if (err instanceof PlotPilotHttpError && err.status === 404) return null
    throw err
  })
  const existingTree = (existingStructure?.tree as { nodes?: unknown } | undefined)
  const existingNodesRaw = Array.isArray(existingTree?.nodes)
    ? existingTree!.nodes
    : Array.isArray(existingStructure?.nodes)
      ? existingStructure!.nodes
      : []

  const volumeIdsByNumber = new Map<number, string>()
  const actIdsByNumber = new Map<number, string>()
  const existingChapterNumbers = new Set<number>()
  const visitStructureNodes = (nodes: unknown[]): void => {
    for (const rawNode of nodes) {
      if (!rawNode || typeof rawNode !== 'object') continue
      const node = rawNode as Record<string, unknown>
      const nodeType = String(node.node_type ?? '')
      const num = Number(node.number ?? 0)
      const id = typeof node.id === 'string' ? node.id : ''
      if (nodeType === 'volume' && id && num > 0 && !volumeIdsByNumber.has(num)) {
        volumeIdsByNumber.set(num, id)
      } else if (nodeType === 'act' && id && num > 0 && !actIdsByNumber.has(num)) {
        actIdsByNumber.set(num, id)
      } else if (nodeType === 'chapter' && num > 0) {
        existingChapterNumbers.add(num)
      }
      if (Array.isArray(node.children)) {
        visitStructureNodes(node.children)
      }
    }
  }
  visitStructureNodes(existingNodesRaw)

  let structureCount = 0
  for (const node of draft.structure_nodes.filter(n => n.node_type === 'volume')) {
    if (volumeIdsByNumber.has(node.number)) continue
    const res = await client.createStructureNode(novelId, {
      node_type: 'volume',
      number: node.number,
      title: node.title,
      description: node.description ?? '',
    }, signal)
    const createdNode = (res.node ?? res) as { id?: string }
    if (createdNode.id) volumeIdsByNumber.set(node.number, createdNode.id)
    structureCount += 1
  }
  const sortedChapters = [...draft.opening_chapters].sort((a, b) => a.chapter_number - b.chapter_number)
  if (sortedChapters.length > 0 && volumeIdsByNumber.size === 0) {
    const res = await client.createStructureNode(novelId, {
      node_type: 'volume',
      number: 1,
      title: '第一卷',
      description: draft.novel_meta.premise ?? '',
    }, signal)
    const createdNode = (res.node ?? res) as { id?: string }
    if (createdNode.id) volumeIdsByNumber.set(1, createdNode.id)
    structureCount += 1
  }
  for (const node of draft.structure_nodes.filter(n => n.node_type === 'act')) {
    if (actIdsByNumber.has(node.number)) continue
    const res = await client.createStructureNode(novelId, {
      node_type: 'act',
      number: node.number,
      title: node.title,
      parent_id: volumeIdsByNumber.get(node.parent_number ?? 1) ?? null,
      description: node.description ?? '',
    }, signal)
    const createdNode = (res.node ?? res) as { id?: string }
    if (createdNode.id) actIdsByNumber.set(node.number, createdNode.id)
    structureCount += 1
  }
  if (sortedChapters.length > 0 && actIdsByNumber.size === 0) {
    const vol1Id = volumeIdsByNumber.get(1) ?? [...volumeIdsByNumber.values()][0] ?? null
    const res = await client.createStructureNode(novelId, {
      node_type: 'act',
      number: 1,
      title: '第一幕：开篇立局',
      parent_id: vol1Id,
      description: draft.novel_meta.story_structure ?? '',
    }, signal)
    const createdNode = (res.node ?? res) as { id?: string }
    if (createdNode.id) actIdsByNumber.set(1, createdNode.id)
    structureCount += 1
  }
  const act1Id = actIdsByNumber.get(1) ?? [...actIdsByNumber.values()][0] ?? null

  // 7. Ensure opening chapters + hints + micro-beats + chapter StoryNodes under Act 1
  let chaptersInitialized = 0
  for (const ch of sortedChapters) {
    const chapterTitle = ch.title ?? `第${ch.chapter_number}章`
    await client.ensureChapter(novelId, ch.chapter_number, chapterTitle, signal)
    if (ch.generation_hint && ch.generation_hint.trim().length > 0) {
      await client.updateChapterHint(novelId, ch.chapter_number, ch.generation_hint, signal)
    }
    if (ch.micro_beats && ch.micro_beats.length > 0) {
      await client.updateChapterMicroBeats(
        novelId,
        ch.chapter_number,
        ch.micro_beats.map(b => ({
          description: b.description,
          target_words: b.target_words ?? 800,
          focus: b.focus ?? 'pacing',
          location_id: b.location_id ?? '',
          active_action: b.active_action ?? '',
          emotion_gap: b.emotion_gap ?? '',
          forbidden_drift: b.forbidden_drift ?? '',
        })),
        signal,
      )
    }
    if (act1Id && !existingChapterNumbers.has(ch.chapter_number)) {
      const description = [
        ch.generation_hint?.trim() || '',
        ...(ch.micro_beats ?? []).map((b, idx) => `${idx + 1}. [${b.focus ?? 'pacing'}] ${b.description}`),
      ]
        .filter(Boolean)
        .join('\n')
      await client.createStructureNode(novelId, {
        node_type: 'chapter',
        number: ch.chapter_number,
        title: chapterTitle,
        parent_id: act1Id,
        description,
      }, signal)
      existingChapterNumbers.add(ch.chapter_number)
      structureCount += 1
    }
    chaptersInitialized += 1
  }

  return {
    committed: true,
    novel_id: novelId,
    plan_hash: draft.plan_hash ?? computePlanHash(draft),
    pre_snapshot_id: snapshotId,
    worldbuilding_updated: worldbuildingUpdated,
    characters_committed: characters.length,
    foreshadows_committed: foreshadowCount,
    structure_nodes_committed: structureCount,
    opening_chapters_initialized: chaptersInitialized,
  }
}
