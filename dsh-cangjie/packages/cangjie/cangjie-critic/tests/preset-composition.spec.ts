import { existsSync, readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { describe, expect, it, onTestFinished } from 'vitest'
import { Context } from '@deepseek-ai/cordis'
import SystemPrompt from '@deepseek-ai/dsh-system-prompt'
import SessionStore from '@deepseek-ai/dsh-session'
import SessionProjectionRegistry from '@deepseek-ai/dsh-session-projection'
import ToolsService from '@deepseek-ai/dsh-tools'
import * as NativeToolRegistry from '@deepseek-ai/dsh-tool-registry-native'
import * as criticPlugin from '../src/index.ts'
import {
  CANGJIE_CRITIC_SYSTEM_PROMPT,
  CANGJIE_FOREGROUND_SYSTEM_PROMPT,
} from '../src/index.ts'

describe('Cangjie presets, skills, and immutable prompts', () => {
  const repoRoot = resolve(import.meta.dirname, '../../../..')

  it('keeps static prompts free of per-turn wall-clock mutations and ships curated Chinese genre skills', () => {
    expect(CANGJIE_FOREGROUND_SYSTEM_PROMPT).toContain('{{model}}')
    expect(CANGJIE_FOREGROUND_SYSTEM_PROMPT).toContain('story_critic')
    expect(CANGJIE_FOREGROUND_SYSTEM_PROMPT).toContain('ledger_record')
    expect(CANGJIE_FOREGROUND_SYSTEM_PROMPT).toContain('confirm_iron_rule')
    expect(CANGJIE_CRITIC_SYSTEM_PROMPT).toContain('时间线')
    expect(CANGJIE_CRITIC_SYSTEM_PROMPT).toContain('战力')
    expect(CANGJIE_CRITIC_SYSTEM_PROMPT).toContain('用户铁律保真度')

    const skillsDir = resolve(repoRoot, 'packages/cangjie/cangjie-skills/skills')
    for (const skillName of [
      'genre-honghuang',
      'genre-fanren-xiuxian',
      'genre-xuanhuan',
      'genre-kesulu-guaitan',
      'genre-wuxianliu',
      'genre-lishi-jiakong',
      'genre-dushi-yineng',
      'genre-naodong-guize',
      'craft-plotpilot-protocol',
      'craft-prewrite-blueprint',
      'craft-divergence-and-simulation',
      'craft-character-and-pacing',
    ]) {
      const mdPath = resolve(skillsDir, skillName, 'SKILL.md')
      expect(existsSync(mdPath), `missing skill ${skillName}`).toBe(true)
      const content = readFileSync(mdPath, 'utf8')
      expect(content).toContain(`name: ${skillName}`)
      expect(content).toContain('description:')
    }
  })

  it('registers foreground and critic personas cleanly on SystemPrompt', async () => {
    const ctx = new Context()
    onTestFinished(() => ctx.fiber.dispose())
    await ctx.plugin(SessionStore)
    await ctx.plugin(SessionProjectionRegistry)
    await ctx.plugin(SystemPrompt)
    await ctx.plugin(ToolsService)
    await ctx.plugin(NativeToolRegistry)
    await ctx.plugin(criticPlugin, { role: 'critic', complete: true, suppressRuntimeContext: true })

    const assembled = await ctx.systemPrompt.assemble({})
    const rendered = assembled.sections.map(s => s.text).join('\n')
    expect(rendered).toContain('仓颉红队审毒官')
  })

  it('mounts cangjie preset as web default and isolates read-only cangjie-critic subagent', () => {
    const webPatchText = readFileSync(resolve(repoRoot, 'packages/bundle/web-app/cordis.patch.yml'), 'utf8')
    expect(webPatchText).toContain('default: cangjie')

    const cangjieYml = readFileSync(resolve(repoRoot, 'packages/bundle/web-app/presets/cangjie.patch.yml'), 'utf8')
    expect(cangjieYml).toContain('id: cangjie')
    expect(cangjieYml).toContain('complete: true')
    expect(cangjieYml).toContain('suppressRuntimeContext: true')
    expect(cangjieYml).toContain('toolName: story_critic')
    expect(cangjieYml).toContain('agentPreset: cangjie-critic')
    expect(cangjieYml).toContain('maxDepth: 1')
    expect(cangjieYml).not.toContain('maxDepth: 0')
    expect(cangjieYml).not.toContain('command-goal')
    expect(cangjieYml).not.toContain('tool-todo')
    expect(cangjieYml).toContain('@deepseek-ai/dsh-cangjie-lcm')
    expect(cangjieYml).toContain('@deepseek-ai/dsh-cangjie-plotpilot')
    expect(cangjieYml).toContain('@deepseek-ai/dsh-tool-ask-user')

    const criticYml = readFileSync(resolve(repoRoot, 'packages/bundle/web-app/presets/cangjie-critic.patch.yml'), 'utf8')
    expect(criticYml).toContain('id: cangjie-critic')
    expect(criticYml).toContain('readOnly: true')
    expect(criticYml).not.toContain('readOnly: false')
  })

  it('exports all 12 bundled skill packs in CANGJIE_SKILL_PACKS', async () => {
    const { CANGJIE_SKILL_PACKS } = await import('../../cangjie-skills/src/index.ts')
    expect(CANGJIE_SKILL_PACKS).toHaveLength(12)
    expect(CANGJIE_SKILL_PACKS).toContain('genre-naodong-guize')
    expect(CANGJIE_SKILL_PACKS).toContain('craft-prewrite-blueprint')
    expect(CANGJIE_SKILL_PACKS).toContain('craft-divergence-and-simulation')
    expect(CANGJIE_SKILL_PACKS).toContain('craft-character-and-pacing')
  })
})
