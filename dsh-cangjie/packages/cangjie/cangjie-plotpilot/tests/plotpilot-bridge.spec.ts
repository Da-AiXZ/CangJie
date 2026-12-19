import { mkdtemp, rm } from 'node:fs/promises'
import { createServer, type IncomingMessage, type ServerResponse } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { describe, expect, it, onTestFinished } from 'vitest'
import { Context } from '@deepseek-ai/cordis'
import { mountAgentLoopTestDependencies } from '@deepseek-ai/dsh-agent-loop-testkit'
import { brandString } from '@deepseek-ai/dsh-brand'
import type { ToolCallId } from '@deepseek-ai/dsh-llm'
import type { SessionId } from '@deepseek-ai/dsh-session'
import * as plotpilotPlugin from '../src/index.ts'

async function startMockPlotPilotServer(): Promise<{
  baseUrl: string
  calls: Array<{ method: string; url: string; body: unknown }>
  close: () => Promise<void>
}> {
  const calls: Array<{ method: string; url: string; body: unknown }> = []
  const createdNovels = new Set<string>(['n1'])
  const createdBibles = new Set<string>(['n1'])
  const server = createServer((req: IncomingMessage, res: ServerResponse) => {
    const chunks: Buffer[] = []
    req.on('data', c => chunks.push(c as Buffer))
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8')
      let body: unknown = undefined
      if (raw.length > 0) {
        try { body = JSON.parse(raw) } catch { body = raw }
      }
      const method = req.method ?? 'GET'
      const url = req.url ?? '/'
      calls.push({ method, url, body })

      res.setHeader('Content-Type', 'application/json')
      if (method === 'GET' && url === '/api/v1/novels/') {
        res.end(JSON.stringify([{ id: 'n1', title: '太初劫主' }, { id: 'n2', title: '隔离测试书' }]))
        return
      }
      if (method === 'GET' && url.endsWith('/structure')) {
        res.end(JSON.stringify({ tree: { nodes: [] } }))
        return
      }
      if (method === 'GET' && url.endsWith('/knowledge')) {
        res.end(JSON.stringify({ chapters: [{ chapter_id: 'chapter_5', micro_beats: [{ description: '节拍1', focus: 'hook' }], beat_sections: [] }] }))
        return
      }
      if (method === 'GET' && url === '/api/v1/autopilot/n1/status') {
        res.end(JSON.stringify({ autopilot_status: 'running', current_stage: 'paused_for_review', active_invocation_session_id: 'sess_1' }))
        return
      }
      if (method === 'GET' && url === '/api/v1/ai-invocations/sess_1') {
        res.end(JSON.stringify({
          session: { id: 'sess_1', status: 'awaiting_acceptance', operation: 'autopilot.chapter.prose' },
          attempt: { id: 'att_1', status: 'succeeded', content: '第一章生成正文预览。' },
          decision: null,
          next_action: 'acceptance_required',
        }))
        return
      }
      if (method === 'POST' && url === '/api/v1/ai-invocations/sess_1/accept') {
        res.end(JSON.stringify({ decision: { id: 'dec_1' }, next_action: 'commit_required' }))
        return
      }
      if (method === 'POST' && url === '/api/v1/ai-invocations/sess_1/commits') {
        res.end(JSON.stringify({ commit: { id: 'cmt_1', status: 'succeeded' }, next_action: 'completed' }))
        return
      }
      if (method === 'GET' && url.startsWith('/api/v1/novels/')) {
        const id = decodeURIComponent(url.split('/')[4] ?? '')
        if (!createdNovels.has(id)) {
          res.statusCode = 404
          res.end(JSON.stringify({ detail: 'Not found' }))
          return
        }
        res.end(JSON.stringify({ id, title: 'mock' }))
        return
      }
      if (method === 'POST' && url === '/api/v1/novels/') {
        const b = body as { novel_id: string }
        createdNovels.add(b.novel_id)
        res.statusCode = 201
        res.end(JSON.stringify({ id: b.novel_id, ...b }))
        return
      }
      if (method === 'GET' && url.endsWith('/bible')) {
        const id = decodeURIComponent(url.split('/')[5] ?? '')
        if (!createdBibles.has(id)) {
          res.statusCode = 404
          res.end(JSON.stringify({ detail: 'Bible not found' }))
          return
        }
        res.end(JSON.stringify({ novel_id: id }))
        return
      }
      if (method === 'POST' && url.endsWith('/bible')) {
        const id = decodeURIComponent(url.split('/')[5] ?? '')
        createdBibles.add(id)
        res.statusCode = 201
        res.end(JSON.stringify({ novel_id: id, bible_id: `bible_${id}` }))
        return
      }
      if (method === 'POST' && /\/api\/v1\/novels\/[^/]+\/snapshots$/.test(url)) {
        res.statusCode = 201
        res.end(JSON.stringify({ snapshot_id: 'snap_auto_001', message: 'ok' }))
        return
      }
      if (method === 'POST' && url.endsWith('/structure/nodes')) {
        const b = body as { node_type: string; number: number; title: string }
        res.end(JSON.stringify({ success: true, node: { id: `${b.node_type}_${b.number}`, ...b } }))
        return
      }
      if (method === 'POST' && url === '/api/v1/novels/n1/snapshots/snap_0/rollback') {
        res.end(JSON.stringify({ deleted_chapter_ids: ['c5'], deleted_count: 1, has_engine_state: true }))
        return
      }
      if (method === 'PUT' && url === '/api/v1/novels/n1/chapters/5') {
        res.end(JSON.stringify({ novel_id: 'n1', chapter_number: 5, content: (body as { content: string }).content }))
        return
      }
      if (method === 'PATCH' && url === '/api/v1/novels/n1/chapters/5/hint') {
        res.end(JSON.stringify({ novel_id: 'n1', chapter_number: 5, generation_hint: (body as { generation_hint: string }).generation_hint }))
        return
      }
      if (method === 'PUT' && url === '/api/v1/novels/n1/chapters/5/micro-beats') {
        res.end(JSON.stringify({ ok: true, count: 1 }))
        return
      }
      if (method === 'POST' && url === '/api/v1/novels/n1/evolution/replay-from/4') {
        res.end(JSON.stringify({ replayed_from: 4, branch_id: 'main' }))
        return
      }
      if (method === 'PUT' && url === '/api/v1/novels/n1') {
        const b = (body ?? {}) as { title?: string }
        res.end(JSON.stringify({ id: 'n1', title: b.title ?? '太初劫主' }))
        return
      }
      if (method === 'PUT' && url === '/api/v1/novels/n1/worldbuilding') {
        res.end(JSON.stringify({ novel_id: 'n1', updated: true }))
        return
      }
      res.end(JSON.stringify({ ok: true }))
    })
  })
  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', () => resolve()))
  const addr = server.address() as { port: number }
  return {
    baseUrl: `http://127.0.0.1:${addr.port}`,
    calls,
    close: () => new Promise<void>(resolve => server.close(() => resolve())),
  }
}

async function execTool(ctx: Context, name: string, args: unknown, cwd?: string) {
  const fakeAgent = {
    session: {
      id: brandString<SessionId>('test-session'),
      meta: cwd ? { cwd } : {},
    },
  }
  const batch = await ctx.tools.execute({
    calls: [{
      type: 'tool-call',
      id: brandString<ToolCallId>(`tc-${Math.random().toString(36).slice(2)}`),
      name,
      arguments: JSON.stringify(args),
    }],
    agent: fakeAgent as never,
    signal: new AbortController().signal,
  })
  return batch.results[0]!.result
}

describe('PlotPilot bridge plugin', () => {
  it('exposes ONLY read & draft inspection tools when readOnly=true (Critic isolation)', async () => {
    const mock = await startMockPlotPilotServer()
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await mock.close()
    })

    await mountAgentLoopTestDependencies(ctx)
    await ctx.plugin(plotpilotPlugin, { baseUrl: mock.baseUrl, readOnly: true })

    const tools = ctx.tools.getAll()
    const names = tools.map(t => t.name)
    expect(names).toContain('pp_list_novels')
    expect(names).toContain('pp_get_story_bible')
    expect(names).toContain('draft_read_plan')
    expect(names).not.toContain('draft_update_section')
    expect(names).not.toContain('draft_publish_plan')
    expect(names).not.toContain('pp_commit_blueprint_plan')
    expect(names).not.toContain('pp_commit_setting_update')
    expect(names).not.toContain('pp_patch_chapter_prose')
    expect(names).not.toContain('pp_revise_chapter_with_hint')
    expect(names).not.toContain('pp_replay_evolution_from')
  })

  it('enforces engine-level human approval even if LLM passes user_confirmed=true, and executes L1/L2/L3 when allowed', async () => {
    const mock = await startMockPlotPilotServer()
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await mock.close()
    })

    await mountAgentLoopTestDependencies(ctx)
    let nextApproval: 'allowed-once' | 'rejected' = 'rejected'
    ctx.provide('approval' as never)
    ctx.set('approval' as never, {
      request: async () => nextApproval,
    } as never)
    await ctx.plugin(plotpilotPlugin, { baseUrl: mock.baseUrl, readOnly: false })

    // Even when LLM sets user_confirmed=true, user rejecting approval blocks write!
    const rejectedByHuman = await execTool(ctx, 'pp_commit_setting_update', {
      user_confirmed: true,
      novel_id: 'n1',
      action: 'update_worldbuilding',
      payload: { core_rules: { power_system: 'test' } },
    })
    expect(rejectedByHuman.isError).toBe(true)
    expect(mock.calls).toHaveLength(0)

    nextApproval = 'allowed-once'
    const l1 = await execTool(ctx, 'pp_patch_chapter_prose', {
      user_confirmed: true,
      novel_id: 'n1',
      chapter_number: 5,
      content: '修改后的精准正文',
    })
    expect(l1.isError).toBe(false)
    expect(mock.calls.slice(0, 2).map(c => `${c.method} ${c.url}`)).toEqual([
      'POST /api/v1/novels/n1/snapshots',
      'PUT /api/v1/novels/n1/chapters/5',
    ])

    mock.calls.length = 0
    const l2 = await execTool(ctx, 'pp_revise_chapter_with_hint', {
      user_confirmed: true,
      novel_id: 'n1',
      chapter_number: 5,
      generation_hint: '禁止主角妥协，必须以因果律反杀',
      rollback_snapshot_id: 'snap_0',
      micro_beats: [{ description: '反杀立威', focus: 'conflict' }],
    })
    expect(l2.isError).toBe(false)
    expect(mock.calls.map(c => `${c.method} ${c.url}`)).toEqual([
      'POST /api/v1/novels/n1/snapshots',
      'POST /api/v1/novels/n1/snapshots/snap_0/rollback',
      'PATCH /api/v1/novels/n1/chapters/5/hint',
      'PUT /api/v1/novels/n1/chapters/5/micro-beats',
    ])

    mock.calls.length = 0
    const l3 = await execTool(ctx, 'pp_replay_evolution_from', {
      user_confirmed: true,
      novel_id: 'n1',
      chapter_number: 4,
    })
    expect(l3.isError).toBe(false)
    expect(mock.calls.map(c => `${c.method} ${c.url}`)).toEqual([
      'POST /api/v1/novels/n1/snapshots',
      'POST /api/v1/novels/n1/evolution/replay-from/4',
    ])
  })

  it('stages drafts without popups, enforces critic PASS before draft_publish_plan, and atomically commits Blueprint into PlotPilot', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'cangjie-drafts-'))
    const mock = await startMockPlotPilotServer()
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await mock.close()
      await rm(dir, { recursive: true, force: true })
    })

    await mountAgentLoopTestDependencies(ctx)
    ctx.provide('approval' as never)
    ctx.set('approval' as never, {
      request: async () => 'allowed-once',
    } as never)
    await ctx.plugin(plotpilotPlugin, { baseUrl: mock.baseUrl, readOnly: false })

    // Zero approval prompt during drafting
    const upd1 = await execTool(ctx, 'draft_update_section', {
      novel_id: 'p_rule_01',
      novel_meta: {
        title: '我的武器都是规则系',
        premise: '打造的每件武器附带无视境界差的绝对规则',
        genre: '脑洞 / 规则系',
        writing_style: '节奏明快、信息差反转',
      },
      iron_rules: [{ topic_key: 'weapon_rule', summary: '武器规则无视境界差，绝不加边界限制' }],
      worldbuilding: { core_rules: { power_system: '规则武器锻造体系' } },
      characters: [
        { name: '陆沉', role: '主角', description: '锻器少年', core_motivation: '破局自保', hidden_profile: '前世守炉人', reveal_chapter: 18 },
      ],
      structure_nodes: [
        { node_type: 'volume', number: 1, title: '第一卷：锈剑立规' },
        { node_type: 'act', number: 1, title: '第一幕：血债铁匠铺', parent_number: 1 },
      ],
      opening_chapters: [
        { chapter_number: 1, title: '欠债三文', generation_hint: '保留无视境界铁律', micro_beats: [{ description: '反派讨债逼近', focus: 'conflict' }] },
        { chapter_number: 2, title: '错愕的宗师', generation_hint: '展现敌方错误推演', micro_beats: [{ description: '外部误判余波', focus: 'hook' }] },
      ],
      pending_items: ['女配身份待定'],
    }, dir)
    expect(upd1.isError).toBe(false)
    expect(mock.calls).toHaveLength(0)

    // Publishing before story_critic PASS must fail deterministically
    const pubBlocked = await execTool(ctx, 'draft_publish_plan', { novel_id: 'p_rule_01' }, dir)
    expect(pubBlocked.isError).toBe(false)
    expect((pubBlocked.value as { published: boolean }).published).toBe(false)

    // Record critic PASS verdict -> publish succeeds with structured plan_card
    await execTool(ctx, 'draft_update_section', {
      novel_id: 'p_rule_01',
      critic_verdict: { status: 'PASS', summary: '铁律保真且试戏通过' },
    }, dir)
    const pubOk = await execTool(ctx, 'draft_publish_plan', { novel_id: 'p_rule_01' }, dir)
    expect(pubOk.isError).toBe(false)
    const planCard = (pubOk.value as { published: boolean; plan_card: { plan_hash: string; counts: { opening_chapters: number } } }).plan_card
    expect(planCard.counts.opening_chapters).toBe(2)

    // Batch atomic commit via pp_commit_blueprint_plan
    const committed = await execTool(ctx, 'pp_commit_blueprint_plan', {
      user_confirmed: true,
      novel_id: 'p_rule_01',
      plan_hash: planCard.plan_hash,
    }, dir)
    expect(committed.isError).toBe(false)
    expect(mock.calls.map(c => `${c.method} ${c.url}`)).toEqual([
      'GET /api/v1/novels/p_rule_01',
      'POST /api/v1/novels/',
      'PATCH /api/v1/novels/p_rule_01/auto-approve-mode',
      'POST /api/v1/novels/p_rule_01/snapshots',
      'PUT /api/v1/novels/p_rule_01/worldbuilding',
      'GET /api/v1/bible/novels/p_rule_01/bible',
      'POST /api/v1/bible/novels/p_rule_01/bible',
      'PUT /api/v1/bible/novels/p_rule_01/bible',
      'GET /api/v1/novels/p_rule_01/structure',
      'POST /api/v1/novels/p_rule_01/structure/nodes',
      'POST /api/v1/novels/p_rule_01/structure/nodes',
      'POST /api/v1/novels/p_rule_01/chapters/1/ensure',
      'PATCH /api/v1/novels/p_rule_01/chapters/1/hint',
      'PUT /api/v1/novels/p_rule_01/chapters/1/micro-beats',
      'POST /api/v1/novels/p_rule_01/structure/nodes',
      'POST /api/v1/novels/p_rule_01/chapters/2/ensure',
      'PATCH /api/v1/novels/p_rule_01/chapters/2/hint',
      'PUT /api/v1/novels/p_rule_01/chapters/2/micro-beats',
      'POST /api/v1/novels/p_rule_01/structure/nodes',
    ])
    const chapterNodeCalls = mock.calls.filter(c => c.url.endsWith('/structure/nodes') && (c.body as { node_type?: string })?.node_type === 'chapter')
    expect(chapterNodeCalls.map(c => (c.body as { number?: number }).number)).toEqual([1, 2])
  })

  it('coerces string/numeric-char worldbuilding slices, alias character descriptions, and string/beat micro_beats without undefined or char-spread', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'cangjie-coerce-'))
    const mock = await startMockPlotPilotServer()
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await mock.close()
      await rm(dir, { recursive: true, force: true })
    })

    await mountAgentLoopTestDependencies(ctx)
    ctx.provide('approval' as never)
    ctx.set('approval' as never, {
      request: async () => 'allowed-once',
    } as never)
    await ctx.plugin(plotpilotPlugin, { baseUrl: mock.baseUrl, readOnly: false })

    // Simulate common LLM schema drift: string worldbuilding, legacy numeric-char map, missing description (summary/public_profile only), beat/string micro_beats
    const res = await execTool(ctx, 'draft_update_section', {
      novel_id: 'p_coerce_01',
      novel_meta: {
        title: '规则铁匠铺',
        premise: '打造的兵器无视修为境界直接触发绝对概念规则',
      },
      iron_rules: [{ topic_key: 'weapon_rule', summary: '绝不加境界衰减限制' }],
      worldbuilding: {
        core_rules: '锻出的武器规则绝对生效，代价与境界无关。',
        geography: { '0': '废', '1': '铁', '2': '镇' },
        society: { custom_law: '铁匠公会垄断矿脉' },
      },
      characters: [
        { name: '陆沉', role: '主角', public_profile: '表面欠债三文的废柴铁匠' },
      ],
      opening_chapters: [
        {
          chapter_number: 1,
          title: '生锈剪刀',
          micro_beats: [
            '恶霸上门强收铁匠铺',
            { beat: '陆沉随手剪断对方灵器', focus: 'hook' },
          ],
        },
      ],
      critic_verdict: { status: 'PASS', summary: '规则保真' },
    }, dir)
    expect(res.isError).toBe(false)

    const pub = await execTool(ctx, 'draft_publish_plan', { novel_id: 'p_coerce_01' }, dir)
    expect(pub.isError).toBe(false)
    const pubVal = pub.value as {
      published: boolean
      plan_card: {
        markdown_preview: string
        draft: {
          worldbuilding: Record<string, Record<string, string>>
          characters: Array<{ description: string }>
          opening_chapters: Array<{ micro_beats: Array<{ description: string }> }>
        }
      }
    }
    expect(pubVal.published).toBe(true)
    expect(pubVal.plan_card.draft.worldbuilding.core_rules).toEqual({ power_system: '锻出的武器规则绝对生效，代价与境界无关。' })
    expect(pubVal.plan_card.draft.worldbuilding.geography).toEqual({ terrain: '废铁镇' })
    expect(pubVal.plan_card.draft.characters[0]!.description).toBe('表面欠债三文的废柴铁匠')
    expect(pubVal.plan_card.draft.opening_chapters[0]!.micro_beats.map(b => b.description)).toEqual([
      '恶霸上门强收铁匠铺',
      '陆沉随手剪断对方灵器',
    ])
    expect(pubVal.plan_card.markdown_preview).not.toContain('undefined')
    expect(pubVal.plan_card.markdown_preview).not.toContain('**0**:')

    const committed = await execTool(ctx, 'pp_commit_blueprint_plan', {
      user_confirmed: true,
      novel_id: 'p_coerce_01',
    }, dir)
    expect(committed.isError).toBe(false)
    const wbCall = mock.calls.find(c => c.url.endsWith('/worldbuilding'))
    expect(wbCall?.body).toEqual({
      core_rules: { power_system: '锻出的武器规则绝对生效，代价与境界无关。' },
      geography: { terrain: '废铁镇' },
      society: { politics: 'custom_law: 铁匠公会垄断矿脉' },
    })
  })

  it('maps world_settings setting_type to valid {item,rule,location} enum and coerces LLM aliases for Bible timeline/style/character notes', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'cangjie-bible-alias-'))
    const mock = await startMockPlotPilotServer()
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await mock.close()
      await rm(dir, { recursive: true, force: true })
    })

    await mountAgentLoopTestDependencies(ctx)
    ctx.provide('approval' as never)
    ctx.set('approval' as never, {
      request: async () => 'allowed-once',
    } as never)
    await ctx.plugin(plotpilotPlugin, { baseUrl: mock.baseUrl, readOnly: false })

    await execTool(ctx, 'draft_update_section', {
      novel_id: 'p_alias_01',
      novel_meta: { title: '别名校验书', premise: '测试全量别名映射' },
      iron_rules: [{ topic_key: 'r1', summary: '不削弱' }],
      characters: [
        {
          name: '陆沉',
          role: 'protagonist',
          description: '后厨杂役',
          identity: '外门帮厨',
          hidden: '规则锻器师',
          motivation: '先活下来',
          soul: '绝不跪死',
          voice: '短句自嘲',
          relations: '执事是第一对手；掌事者是首位买家',
        },
      ],
      world_settings: [
        { name: '三问钉', description: '问答除名规则', setting_type: 'weapon_rule' },
        { name: '因果秤', description: '称重缴械', setting_type: '神器' },
      ],
      timeline_notes: [
        { note: '第一日', description: '毒案爆发与摘巾立规' },
      ],
      style_notes: [
        { note: '荒诞先行，冷汗收尾' },
      ],
      opening_chapters: [
        { chapter_number: 1, title: '摘巾', micro_beats: [{ description: '按碎木勺', focus: 'hook' }] },
      ],
      critic_verdict: { status: 'PASS', summary: 'pass' },
    }, dir)

    const committed = await execTool(ctx, 'pp_commit_blueprint_plan', {
      user_confirmed: true,
      novel_id: 'p_alias_01',
    }, dir)
    expect(committed.isError).toBe(false)
    const bibleCall = mock.calls.find(c => c.method === 'PUT' && c.url.endsWith('/bible'))
    const body = bibleCall?.body as {
      world_settings: Array<{ setting_type: string }>
      timeline_notes: Array<{ event: string; time_point: string; description: string }>
      style_notes: Array<{ category: string; content: string }>
      characters: Array<{ public_profile: string; hidden_profile: string; core_motivation: string; core_belief: string; verbal_tic: string; relationships: string[] }>
    }
    expect(body.world_settings.map(w => w.setting_type)).toEqual(['rule', 'item'])
    expect(body.timeline_notes[0]).toMatchObject({ event: '第一日', time_point: '第一日', description: '毒案爆发与摘巾立规' })
    expect(body.style_notes[0]).toMatchObject({ category: 'style', content: '荒诞先行，冷汗收尾' })
    expect(body.characters[0]).toMatchObject({
      public_profile: '外门帮厨',
      hidden_profile: '规则锻器师',
      core_motivation: '先活下来',
      core_belief: '绝不跪死',
      verbal_tic: '短句自嘲',
      relationships: ['执事是第一对手', '掌事者是首位买家'],
    })

    // pp_read_chapter merges micro_beats from /knowledge and pp_autopilot_control forwards max_auto_chapters
    const chRead = await execTool(ctx, 'pp_read_chapter', { novel_id: 'n1', chapter_number: 5 }, dir)
    expect(chRead.isError).toBe(false)
    expect((chRead.value as { micro_beats: Array<{ description: string }> }).micro_beats[0]?.description).toBe('节拍1')

    const startRes = await execTool(ctx, 'pp_autopilot_control', {
      user_confirmed: true,
      novel_id: 'n1',
      action: 'start',
      max_auto_chapters: 1,
    }, dir)
    expect(startRes.isError).toBe(false)
    const startCall = mock.calls.find(c => c.url === '/api/v1/autopilot/n1/start')
    expect(startCall?.body).toEqual({ batch_chapters: 1 })
    const autoApproveCall = mock.calls.find(c => c.url === '/api/v1/novels/n1/auto-approve-mode')
    expect(autoApproveCall?.body).toEqual({ auto_approve_mode: true })

    // pp_autopilot_control inspect_invocation & accept_invocation resolve paused awaiting_acceptance gates
    const insp = await execTool(ctx, 'pp_autopilot_control', {
      novel_id: 'n1',
      action: 'inspect_invocation',
    }, dir)
    expect(insp.isError).toBe(false)
    expect((insp.value as { attempt: { content: string } }).attempt.content).toContain('第一章生成正文')

    const acc = await execTool(ctx, 'pp_autopilot_control', {
      novel_id: 'n1',
      action: 'accept_invocation',
    }, dir)
    expect(acc.isError).toBe(false)
    expect((acc.value as { adopted: boolean; session_id: string }).adopted).toBe(true)
    expect(mock.calls.some(c => c.url === '/api/v1/ai-invocations/sess_1/accept')).toBe(true)
    expect(mock.calls.some(c => c.url === '/api/v1/ai-invocations/sess_1/commits')).toBe(true)
  })

  it('guards autopilot mutation actions, isolates Unicode novel drafts, invalidates stale critic PASS, and deduplicates nested structure nodes', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'cangjie-review-'))
    const mock = await startMockPlotPilotServer()
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await mock.close()
      await rm(dir, { recursive: true, force: true })
    })

    await mountAgentLoopTestDependencies(ctx)
    let approvalDecision: 'allowed-once' | 'rejected' = 'rejected'
    ctx.provide('approval' as never)
    ctx.set('approval' as never, { request: async () => approvalDecision } as never)
    await ctx.plugin(plotpilotPlugin, { baseUrl: mock.baseUrl, readOnly: false })

    // Guarded autopilot actions reject when human denies
    for (const action of ['accept_invocation', 'reject_invocation', 'resume_invocation', 'update_prompt_draft']) {
      const blocked = await execTool(ctx, 'pp_autopilot_control', { novel_id: 'n1', action }, dir)
      expect(blocked.isError, `${action} must require approval`).toBe(true)
    }

    // Unicode novel drafts stay isolated under agentCwd with collision-free slugs
    await execTool(ctx, 'draft_update_section', {
      novel_id: '书一',
      novel_meta: { title: '第一本书', premise: '测试一' },
      iron_rules: [{ topic_key: 'r1', summary: '规则一' }],
      characters: [{ name: '甲', description: '主角' }],
      opening_chapters: [{ chapter_number: 1, title: '开篇一', micro_beats: [{ description: '钩子' }] }],
      critic_verdict: { status: 'PASS', summary: 'ok' },
    }, dir)
    await execTool(ctx, 'draft_update_section', {
      novel_id: '书二',
      novel_meta: { title: '第二本书', premise: '测试二' },
    }, dir)
    const r1 = await execTool(ctx, 'draft_read_plan', { novel_id: '书一' }, dir)
    const r2 = await execTool(ctx, 'draft_read_plan', { novel_id: '书二' }, dir)
    expect((r1.value as { draft: { novel_meta: { title: string } } }).draft.novel_meta.title).toBe('第一本书')
    expect((r2.value as { draft: { novel_meta: { title: string }; iron_rules: unknown[] } }).draft.novel_meta.title).toBe('第二本书')
    expect((r2.value as { draft: { iron_rules: unknown[] } }).draft.iron_rules).toHaveLength(0)

    // Editing draft content invalidates prior critic_verdict PASS
    await execTool(ctx, 'draft_update_section', {
      novel_id: '书一',
      novel_meta: { premise: '篡改后的核心创意' },
    }, dir)
    const pubAfterEdit = await execTool(ctx, 'draft_publish_plan', { novel_id: '书一' }, dir)
    expect((pubAfterEdit.value as { published: boolean }).published).toBe(false)

    // Nested structure children deduplication + Bible merge
    const { PlotPilotClient, commitBlueprintPlanToPlotPilot, createEmptyDraft } = await import('../src/index.ts')
    const client = new PlotPilotClient({ baseUrl: mock.baseUrl })
    const customMock = createServer((req, res) => {
      const chunks: Buffer[] = []
      req.on('data', c => chunks.push(c as Buffer))
      req.on('end', () => {
        const url = req.url ?? '/'
        const method = req.method ?? 'GET'
        res.setHeader('Content-Type', 'application/json')
        if (method === 'GET' && url === '/api/v1/novels/n_dup') return res.end(JSON.stringify({ id: 'n_dup' }))
        if (method === 'GET' && url === '/api/v1/bible/novels/n_dup/bible') {
          return res.end(JSON.stringify({
            novel_id: 'n_dup',
            characters: [{ id: 'char_keep', name: '旧角色', description: '保留' }],
            world_settings: [],
            locations: [],
            timeline_notes: [],
            style_notes: [],
          }))
        }
        if (method === 'GET' && url === '/api/v1/novels/n_dup/structure') {
          return res.end(JSON.stringify({
            tree: {
              nodes: [{
                id: 'vol_1', node_type: 'volume', number: 1, title: 'V1',
                children: [{
                  id: 'act_1', node_type: 'act', number: 1, title: 'A1',
                  children: [{ id: 'ch_1', node_type: 'chapter', number: 1, title: 'C1', children: [] }],
                }],
              }],
            },
          }))
        }
        if (method === 'POST' && url.endsWith('/snapshots')) {
          res.statusCode = 201
          return res.end(JSON.stringify({ snapshot_id: 'snap_1' }))
        }
        if (method === 'PUT' && url.endsWith('/bible')) {
          const b = JSON.parse(Buffer.concat(chunks).toString('utf8')) as { characters: Array<{ id: string }> }
          expect(b.characters.map(c => c.id)).toContain('char_keep')
          return res.end(JSON.stringify({ ok: true }))
        }
        if (method === 'POST' && url.endsWith('/structure/nodes')) {
          throw new Error('Should not create duplicate nested structure nodes')
        }
        if (method === 'GET' && url.endsWith('/foreshadow-ledger')) {
          return res.end(JSON.stringify([{ entry_id: 'fsh_existing' }]))
        }
        if (method === 'POST' && url.endsWith('/foreshadow-ledger')) {
          throw new Error('Should not re-POST existing foreshadow entry_id')
        }
        res.end(JSON.stringify({ ok: true }))
      })
    })
    await new Promise<void>(resolve => customMock.listen(0, '127.0.0.1', () => resolve()))
    onTestFinished(() => new Promise<void>(resolve => customMock.close(() => resolve())))
    const port = (customMock.address() as { port: number }).port
    const c2 = new PlotPilotClient({ baseUrl: `http://127.0.0.1:${port}` })
    const dupDraft = {
      ...createEmptyDraft('n_dup'),
      novel_meta: { title: '重入库测试', premise: '测试' },
      characters: [{ name: '新角色', description: '新增' }],
      foreshadows: [{ entry_id: 'fsh_existing', chapter: 1, question: '已存在伏笔' }],
      structure_nodes: [
        { node_type: 'volume' as const, number: 1, title: 'V1' },
        { node_type: 'act' as const, number: 1, title: 'A1', parent_number: 1 },
      ],
      opening_chapters: [{ chapter_number: 1, title: 'C1', micro_beats: [{ description: 'b1' }] }],
    }
    const res = await commitBlueprintPlanToPlotPilot(c2, dupDraft)
    expect(res.structure_nodes_committed).toBe(0)
    expect(res.foreshadows_committed).toBe(0)
    void client
  })

  it('enforces per-novel workspace isolation and supports guarded rename_novel', async () => {
    const root = await mkdtemp(join(tmpdir(), 'cangjie-iso-'))
    const wsA = join(root, 'workspaces', 'n1')
    const { mkdir, writeFile } = await import('node:fs/promises')
    await mkdir(wsA, { recursive: true })
    await writeFile(join(wsA, '.cangjie-novel.json'), JSON.stringify({ novelId: 'n1' }), 'utf8')
    const mock = await startMockPlotPilotServer()
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await mock.close()
      await rm(root, { recursive: true, force: true })
    })

    await mountAgentLoopTestDependencies(ctx)
    ctx.provide('approval' as never)
    ctx.set('approval' as never, {
      request: async () => 'allowed-once',
    } as never)
    await ctx.plugin(plotpilotPlugin, { baseUrl: mock.baseUrl, readOnly: false })

    const listed = await execTool(ctx, 'pp_list_novels', {}, wsA)
    expect(listed.isError).toBe(false)
    const listedVal = listed.value as { count: number; novels: Array<{ id: string }>; isolated?: boolean }
    expect(listedVal.isolated).toBe(true)
    expect(listedVal.count).toBe(1)
    expect(listedVal.novels.map(n => n.id)).toEqual(['n1'])

    const crossRead = await execTool(ctx, 'pp_read_chapter', { novel_id: 'n2' }, wsA)
    expect(crossRead.isError).toBe(true)
    expect(JSON.stringify(crossRead.content ?? crossRead.value)).toContain('工作区隔离拦截')

    const crossRename = await execTool(ctx, 'pp_commit_setting_update', {
      user_confirmed: true,
      novel_id: 'n2',
      action: 'rename_novel',
      payload: { title: '篡改书名' },
    }, wsA)
    expect(crossRename.isError).toBe(true)

    const renamed = await execTool(ctx, 'pp_commit_setting_update', {
      user_confirmed: true,
      novel_id: 'n1',
      action: 'rename_novel',
      payload: { title: '定稿书名' },
    }, wsA)
    expect(renamed.isError).toBe(false)
    const callTrail = mock.calls.map(c => `${c.method} ${c.url}`)
    expect(callTrail).toContain('POST /api/v1/novels/n1/snapshots')
    const putNovelCall = mock.calls.find(c => c.method === 'PUT' && c.url === '/api/v1/novels/n1')
    expect(putNovelCall?.body).toEqual({ title: '定稿书名' })
  })
})
