import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { describe, expect, it, onTestFinished } from 'vitest'
import { Context } from '@deepseek-ai/cordis'
import { brandString } from '@deepseek-ai/dsh-brand'
import AgentLoop from '@deepseek-ai/dsh-agent-loop'
import type { Agent } from '@deepseek-ai/dsh-agent'
import { mountAgentLoopTestDependencies } from '@deepseek-ai/dsh-agent-loop-testkit'
import TokenMeter from '@deepseek-ai/dsh-token-meter'
import {
  LlmAdapter,
  createMessage,
  createSystemMessage,
  createUserMessage,
  type GenerateOptions,
  type LlmResolvedModelInfo,
  type StreamChunk,
  type ToolCallId,
} from '@deepseek-ai/dsh-llm'
import type { SessionId } from '@deepseek-ai/dsh-session'
import {
  CangjieLcmEngine,
  LcmStore,
  acquireLcmDatabase,
  applyLcmTools,
} from '../src/index.ts'

class CapturingSummaryAdapter extends LlmAdapter {
  readonly requests: GenerateOptions[] = []
  constructor(private readonly contextWindow = 4000) {
    super()
  }

  override resolveModel(provider: string, model: string): Promise<LlmResolvedModelInfo> {
    return Promise.resolve({
      provider,
      id: model,
      name: model,
      context: { contextWindow: this.contextWindow },
    })
  }

  override async * stream(options: GenerateOptions): AsyncIterable<StreamChunk> {
    this.requests.push(options)
    const text = options.purpose === 'compaction'
      ? [
          '## 1. 当前核心意图与议题\n- 洪荒流时间线与紫霄宫分宝设计',
          '## 2. 已确认锚点与规则约束\n- 保留红云因果；采用天地人三道并立',
          '## 3. 否定废案与否决原因（防重提）\n- [否决] 主角刚化形就单挑祖巫（战力膨胀）',
          '## 4. 未决分歧与待推进节点\n- 第 3 章落脚不周山外围',
          '## 5. 关键工具输出与引擎状态\n- 无报错',
        ].join('\n')
      : `已收到第 ${this.requests.length} 轮方案探讨，继续梳理细节。`
    yield { type: 'block-start', index: 0, blockType: 'text' }
    yield { type: 'text-delta', index: 0, text }
    yield { type: 'block-end', index: 0, block: { type: 'text', text } }
    yield { type: 'usage', usage: { inputTokens: 120, outputTokens: text.length } }
    yield { type: 'finish', reason: { kind: 'stop' } }
  }
}

async function execTool(ctx: Context, agent: Agent, name: string, args: unknown) {
  const batch = await ctx.tools.execute({
    calls: [{
      type: 'tool-call',
      id: brandString<ToolCallId>(`tc-${Math.random().toString(36).slice(2)}`),
      name,
      arguments: JSON.stringify(args),
    }],
    agent,
    signal: new AbortController().signal,
  })
  return batch.results[0]!.result
}

describe('Cangjie Lossless Claw Memory (LCM) & Cross-Session Novel Ledger', () => {
  it('archives 50 turns losslessly, protects freshTailCount across multi-level DAG compactions, and recovers early details', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'cangjie-lcm-50-'))
    const dbPath = join(dir, 'cangjie-lcm.db')
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await rm(dir, { recursive: true, force: true })
    })

    await mountAgentLoopTestDependencies(ctx)
    await ctx.plugin(TokenMeter)
    const adapter = new CapturingSummaryAdapter(8000)
    ctx.llm.registerAdapter(['mock'], adapter)
    await ctx.plugin(AgentLoop, { agents: [] })
    await ctx.plugin(CangjieLcmEngine, {
      dbPath,
      freshTailCount: 10,
      auto: false,
    })
    await ctx.plugin({ name: 'cangjie-lcm-tools', inject: ['tools', 'agents', 'sessionProjections'], apply: applyLcmTools }, {
      dbPath,
      readOnly: false,
    })

    const sessionId = brandString<SessionId>('honghuang-50-turns')
    const agent = await ctx.agentLoop.create(sessionId, { provider: 'mock', model: 'mock' })
    const { session } = agent

    session.append('system/message', {
      turn: 1,
      step: 1,
      message: createSystemMessage('Immutable Cangjie Persona Anchor'),
    }, { surfaceOp: 'append' })

    for (let turn = 1; turn <= 50; turn += 1) {
      session.append('turn/start', { turn })
      const specialFact = turn === 3
        ? '秘宝暗号：青萍剑胎藏于昆仑山阴寒泉底第9层阵眼'
        : `常规推演要点-${turn}`
      session.append('user/message', createUserMessage({
        content: [{ type: 'text', text: `第 ${turn} 轮讨论：${specialFact} ${'洪荒设定细节'.repeat(8)}` }],
        source: { kind: 'user' },
      }), { surfaceOp: 'append' })
      session.append('step/start', { turn, step: 1 })
      if (turn === 1) {
        session.append('request/header', {
          header: { config: { provider: 'mock', model: 'mock' } },
          reason: 'initial',
        })
      }
      session.append('assistant/message', {
        stream: [],
        turn,
        step: 1,
        message: createMessage({
          role: 'assistant',
          content: [{ type: 'text', text: `第 ${turn} 轮回复：记录${specialFact}。` }],
          source: { kind: 'model', provider: 'mock', model: 'mock' },
        }),
      }, { surfaceOp: 'append' })
      session.append('step/end', { turn, step: 1 })
      session.append('turn/end', { turn, reason: { kind: 'completed' } })
    }

    const round1 = await ctx.compaction.compactNow(agent, new AbortController().signal)
    expect(round1).not.toBeNull()
    expect(agent.session.surface.nodes.length).toBeGreaterThanOrEqual(11)

    for (let turn = 51; turn <= 62; turn += 1) {
      session.append('turn/start', { turn })
      session.append('user/message', createUserMessage({
        content: [{ type: 'text', text: `第 ${turn} 轮续聊：补充三清分宝条款 ${'细节'.repeat(15)}` }],
        source: { kind: 'user' },
      }), { surfaceOp: 'append' })
      session.append('step/start', { turn, step: 1 })
      session.append('assistant/message', {
        stream: [],
        turn,
        step: 1,
        message: createMessage({
          role: 'assistant',
          content: [{ type: 'text', text: `第 ${turn} 轮确认三清分宝完成。` }],
          source: { kind: 'model', provider: 'mock', model: 'mock' },
        }),
      }, { surfaceOp: 'append' })
      session.append('step/end', { turn, step: 1 })
      session.append('turn/end', { turn, reason: { kind: 'completed' } })
    }

    const round2 = await ctx.compaction.compactNow(agent, new AbortController().signal)
    expect(round2).not.toBeNull()

    const grepRes = await execTool(ctx, agent, 'lcm_grep', { pattern: '青萍剑胎藏于昆仑山阴寒泉底第9层阵眼' })
    expect(grepRes.isError).toBe(false)
    if (!grepRes.isError) {
      const val = grepRes.value as { count: number; matches: Array<{ id: string }> }
      expect(val.count).toBeGreaterThanOrEqual(1)
    }

    const lease = acquireLcmDatabase(dbPath)
    try {
      const store = new LcmStore(lease)
      const allSums = lease.db.prepare('SELECT summary_id, kind, depth FROM lcm_summaries ORDER BY depth ASC').all() as Array<{
        summary_id: string
        kind: string
        depth: number
      }>
      expect(allSums.some(s => s.kind === 'leaf' && s.depth === 0)).toBe(true)
      expect(allSums.some(s => s.kind === 'condensed' && s.depth >= 1)).toBe(true)

      const topCondensed = allSums.find(s => s.depth >= 1)!
      const described = store.describeSummary(topCondensed.summary_id)
      expect(described?.childSummaryIds.length).toBeGreaterThanOrEqual(1)

      const expanded = store.expandSummaries({ summaryIds: [topCondensed.summary_id], includeMessages: true })
      expect(expanded.expansions.length).toBeGreaterThanOrEqual(2)
      expect(expanded.expansions.some(n => (n.messages ?? []).some(m => m.content.includes('青萍剑胎藏于昆仑山阴寒泉底第9层阵眼')))).toBe(true)
    } finally {
      lease.release()
    }

    expect(session.eventAt(session.surface.nodes[0]!)?.type).toBe('system/message')
  })

  it('preserves KV prefix (zero redundant injection when unchanged) and transfers rejections across new conversations', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'cangjie-ledger-'))
    const dbPath = join(dir, 'cangjie-lcm.db')
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await rm(dir, { recursive: true, force: true })
    })

    await mountAgentLoopTestDependencies(ctx)
    await ctx.plugin(TokenMeter)
    const adapter = new CapturingSummaryAdapter(16000)
    ctx.llm.registerAdapter(['mock'], adapter)
    await ctx.plugin(AgentLoop, { agents: [] })
    await ctx.plugin(CangjieLcmEngine, { dbPath, auto: false })
    await ctx.plugin({ name: 'cangjie-lcm-tools', inject: ['tools', 'agents', 'sessionProjections'], apply: applyLcmTools }, {
      dbPath,
      readOnly: false,
    })

    const agent1 = await ctx.agentLoop.create(brandString<SessionId>('conv-alpha'), { provider: 'mock', model: 'mock' })

    const b1 = await execTool(ctx, agent1, 'ledger_bind_novel', { novel_id: 'novel_honghuang_01', novel_title: '太初劫主' })
    expect(b1.isError).toBe(false)
    await execTool(ctx, agent1, 'ledger_record', {
      action: 'confirm_anchor',
      topic_key: 'dao_architecture',
      summary: '采用天道/地道/人道三道分立格局',
    })
    await execTool(ctx, agent1, 'ledger_record', {
      action: 'reject',
      topic_key: 'protagonist_origin',
      summary: '主角直接出身圣地大能亲传弟子',
      reason: '用户要求草根散修苦熬出身，严禁高起点背景',
    })

    agent1.followup(createUserMessage({ content: [{ type: 'text', text: '继续细化第1卷大纲' }], source: { kind: 'user' } }))
    await agent1.whenIdle()
    const injectedCountAfterT1 = agent1.session.snapshotEvents().filter(
      e => e.type === 'user/message' && e.data.source.kind === 'cangjie-ledger',
    ).length
    expect(injectedCountAfterT1).toBe(1)

    agent1.followup(createUserMessage({ content: [{ type: 'text', text: '反派动机再打磨一下' }], source: { kind: 'user' } }))
    await agent1.whenIdle()
    const injectedCountAfterT2 = agent1.session.snapshotEvents().filter(
      e => e.type === 'user/message' && e.data.source.kind === 'cangjie-ledger',
    ).length
    expect(injectedCountAfterT2).toBe(1)

    const agent2 = await ctx.agentLoop.create(brandString<SessionId>('conv-beta'), { provider: 'mock', model: 'mock' })
    await execTool(ctx, agent2, 'ledger_bind_novel', { novel_id: 'novel_honghuang_01', novel_title: '太初劫主' })
    agent2.followup(createUserMessage({ content: [{ type: 'text', text: '我们新开一个会话重新设计主角前期机缘' }], source: { kind: 'user' } }))
    await agent2.whenIdle()

    const latestRequest = adapter.requests[adapter.requests.length - 1]
    const requestTexts = latestRequest!.messages.flatMap(m => m.content).map(b => (b.type === 'text' ? b.text : '')).join('\n')
    expect(requestTexts).toContain('采用天道/地道/人道三道分立格局')
    expect(requestTexts).toContain('主角直接出身圣地大能亲传弟子')
    expect(requestTexts).toContain('用户要求草根散修苦熬出身')
  })

  it('persists iron_rule above anchors, tracks spec_board stages, and migrates legacy DBs without iron_rule CHECK', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'cangjie-iron-rule-'))
    const dbPath = join(dir, 'cangjie-lcm.db')
    const { DatabaseSync } = await import('node:sqlite')
    const legacyDb = new DatabaseSync(dbPath)
    legacyDb.exec(`
      CREATE TABLE ledger_entries (
        id TEXT PRIMARY KEY,
        novel_id TEXT NOT NULL,
        entry_type TEXT NOT NULL CHECK(entry_type IN ('anchor', 'iteration', 'rejection')),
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
      INSERT INTO ledger_entries VALUES (
        'anc_old_1', 'novel_rule_01', 'anchor', 'old_fact', 1, 'confirmed',
        '旧事实锚点保留', '', NULL, NULL, 1, '2026-01-01T00:00:00.000Z'
      );
    `)
    legacyDb.close()

    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await rm(dir, { recursive: true, force: true })
    })

    await mountAgentLoopTestDependencies(ctx)
    await ctx.plugin(TokenMeter)
    const adapter = new CapturingSummaryAdapter(16000)
    ctx.llm.registerAdapter(['mock'], adapter)
    await ctx.plugin(AgentLoop, { agents: [] })
    await ctx.plugin(CangjieLcmEngine, { dbPath, auto: false })
    await ctx.plugin({ name: 'cangjie-lcm-tools', inject: ['tools', 'agents', 'sessionProjections'], apply: applyLcmTools }, {
      dbPath,
      readOnly: false,
    })

    const agent = await ctx.agentLoop.create(brandString<SessionId>('conv-iron'), { provider: 'mock', model: 'mock' })
    await execTool(ctx, agent, 'ledger_bind_novel', { novel_id: 'novel_rule_01', novel_title: '我的武器都是规则系' })

    const ironRes = await execTool(ctx, agent, 'ledger_record', {
      action: 'confirm_iron_rule',
      topic_key: 'weapon_rule_system',
      summary: '所有武器附带真实规则（概念/因果/逻辑），规则生效无视修为境界差；绝不添加边界封顶或道格削弱',
    })
    expect(ironRes.isError).toBe(false)

    const stageRes = await execTool(ctx, agent, 'ledger_update_stage', {
      current_stage: 'stage_1_concept',
      locked: ['核心规则系金手指铁律'],
      pending: ['初始武器类型', '主角出身与开篇危机'],
      rejected: ['物不逾境削弱条款'],
    })
    expect(stageRes.isError).toBe(false)

    agent.followup(createUserMessage({ content: [{ type: 'text', text: '推进第二阶段设计' }], source: { kind: 'user' } }))
    await agent.whenIdle()

    const latestRequest = adapter.requests[adapter.requests.length - 1]
    const requestTexts = latestRequest!.messages.flatMap(m => m.content).map(b => (b.type === 'text' ? b.text : '')).join('\n')
    expect(requestTexts).toContain('### 0. 用户核心铁律')
    expect(requestTexts).toContain('规则生效无视修为境界差')
    expect(requestTexts).toContain('旧事实锚点保留')
    expect(requestTexts).toContain('stage_1_concept')
    expect(requestTexts.indexOf('### 0. 用户核心铁律')).toBeLessThan(requestTexts.indexOf('### 1. 已拍板锚点'))
  })

  it('handles CJK full_text grep, delimited cross-novel ledger hashes, XML escaping, and partial spec board updates', () => {
    const lease = acquireLcmDatabase(':memory:')
    onTestFinished(() => lease.release())
    const store = new LcmStore(lease)

    store.bindSessionNovel('s-cjk', 'novel"a<b')
    store.recordLedgerEntry({
      novelId: 'ab',
      action: 'confirm_iron_rule',
      topicKey: 'c',
      summary: '书AB铁律',
    })
    store.recordLedgerEntry({
      novelId: 'a',
      action: 'confirm_iron_rule',
      topicKey: 'bc',
      summary: '书A铁律',
    })
    expect(store.queryLedger('ab').ironRules[0]?.summary).toBe('书AB铁律')
    expect(store.queryLedger('a').ironRules[0]?.summary).toBe('书A铁律')

    store.recordLedgerEntry({
      novelId: 'novel"a<b',
      action: 'confirm_anchor',
      topicKey: 'origin',
      summary: '锚点正文',
    })
    const xml = store.formatLedgerInjectionText('novel"a<b')
    expect(xml).toContain('novel_id="novel&quot;a&lt;b"')

    // Insert message & summary containing Chinese substring and test full_text search + expand plain text
    lease.db.prepare(
      'INSERT INTO lcm_messages (conversation_id, seq, role, source_kind, content, raw_json, token_count, created_at) VALUES (?, 1, ?, ?, ?, ?, 10, ?)',
    ).run(
      store.ensureConversation('s-cjk', 'novel"a<b'),
      'user',
      'user',
      '秘宝暗号：青萍剑胎藏于昆仑山阴寒泉底第9层阵眼',
      '{}',
      new Date().toISOString(),
    )
    const msgHits = store.grep({ pattern: '青萍剑胎', mode: 'full_text', sessionId: 's-cjk' })
    expect(msgHits.length).toBe(1)

    const sumId = store.createSummaryNode({
      sessionId: 's-cjk',
      content: '摘要含括号(测试)[未闭合',
      shadowedSeqs: [1],
      childSummaryIds: [],
    })
    const expanded = store.expandSummaries({ query: '括号(测试)[未闭合', sessionId: 's-cjk' })
    expect(expanded.citedSummaryIds).toEqual([sumId])
    expect(() => store.grep({ pattern: '[unclosed', mode: 'regex', sessionId: 's-cjk' })).toThrow('Invalid regex')
  })

  it('blocks cross-novel grep, describe, expand, and ledger access inside a bound novel workspace', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'cangjie-lcm-iso-'))
    const wsA = join(dir, 'workspaces', 'novel_a')
    const { mkdir, writeFile } = await import('node:fs/promises')
    await mkdir(wsA, { recursive: true })
    await writeFile(join(wsA, '.cangjie-novel.json'), JSON.stringify({ novelId: 'novel_a' }), 'utf8')
    const dbPath = join(dir, 'lcm.db')
    const ctx = new Context()
    onTestFinished(async () => {
      await ctx.fiber.dispose()
      await rm(dir, { recursive: true, force: true })
    })

    await mountAgentLoopTestDependencies(ctx)
    await ctx.plugin(TokenMeter)
    ctx.llm.registerAdapter(['mock'], new CapturingSummaryAdapter(16000))
    await ctx.plugin(AgentLoop, { agents: [] })
    await ctx.plugin({ name: 'cangjie-lcm-tools', inject: ['tools', 'agents', 'sessionProjections'], apply: applyLcmTools }, {
      dbPath,
      readOnly: false,
    })

    const agentA = await ctx.agentLoop.create(brandString<SessionId>('conv-a'), { provider: 'mock', model: 'mock' }, { cwd: wsA })
    const agentB = await ctx.agentLoop.create(brandString<SessionId>('conv-b'), { provider: 'mock', model: 'mock' })
    const lease = acquireLcmDatabase(dbPath)
    let sumB = ''
    try {
      const store = new LcmStore(lease)
      store.bindSessionNovel(agentA.session.id, 'novel_a', '甲书')
      store.bindSessionNovel(agentB.session.id, 'novel_b', '乙书')
      lease.db.prepare(
        'INSERT INTO lcm_messages (conversation_id, seq, role, source_kind, content, raw_json, token_count, created_at) VALUES (?, 1, ?, ?, ?, ?, 10, ?)',
      ).run(store.ensureConversation(agentB.session.id, 'novel_b'), 'user', 'user', '乙书绝密伏笔', '{}', new Date().toISOString())
      sumB = store.createSummaryNode({
        sessionId: agentB.session.id,
        content: '乙书摘要机密',
        shadowedSeqs: [1],
        childSummaryIds: [],
      })
    } finally {
      lease.release()
    }

    const rAll = await execTool(ctx, agentA, 'lcm_grep', { pattern: '绝密', all_conversations: true })
    expect(rAll.isError).toBe(true)
    const rCrossGrep = await execTool(ctx, agentA, 'lcm_grep', { pattern: '绝密', novel_id: 'novel_b' })
    expect(rCrossGrep.isError).toBe(true)
    const rCrossDesc = await execTool(ctx, agentA, 'lcm_describe', { summary_id: sumB })
    expect(rCrossDesc.isError).toBe(true)
    const rCrossExpand = await execTool(ctx, agentA, 'lcm_expand', { summary_ids: [sumB] })
    expect(rCrossExpand.isError).toBe(true)
    const rCrossLedger = await execTool(ctx, agentA, 'ledger_query', { novel_id: 'novel_b' })
    expect(rCrossLedger.isError).toBe(true)
    const rCrossBind = await execTool(ctx, agentA, 'ledger_bind_novel', { novel_id: 'novel_b' })
    expect(rCrossBind.isError).toBe(true)
  })
})
