/**
 * Cordis plugin binding either the Cangjie foreground persona or the read-only
 * Red-Team Critic persona cleanly onto `ctx.systemPrompt`.
 *
 * @module @deepseek-ai/dsh-cangjie-critic
 */

import type { Context } from '@deepseek-ai/cordis'
import z from '@deepseek-ai/schemastery'
import { PERSONA_PREFIX_SECTION, PERSONA_SUFFIX_SECTION } from '@deepseek-ai/dsh-system-prompt'
import { CANGJIE_CRITIC_SYSTEM_PROMPT, CANGJIE_FOREGROUND_SYSTEM_PROMPT } from './prompts.ts'

export { CANGJIE_CRITIC_SYSTEM_PROMPT, CANGJIE_FOREGROUND_SYSTEM_PROMPT } from './prompts.ts'

export type CangjieRole = 'foreground' | 'critic'

export interface Config {
  readonly role?: CangjieRole
  readonly extraSuffix?: string
  readonly complete?: boolean
  readonly suppressRuntimeContext?: boolean
}

export const name = 'cangjie-critic'
export const inject = ['systemPrompt']

export const Config: z<Config> = z.object({
  role: z.union(['foreground', 'critic'] as const).default('foreground'),
  extraSuffix: z.string().default(''),
  complete: z.boolean().default(false),
  suppressRuntimeContext: z.boolean().default(false),
})

export function apply(ctx: Context, config: Config = {}): void {
  const role: CangjieRole = config.role ?? 'foreground'
  const text = role === 'critic' ? CANGJIE_CRITIC_SYSTEM_PROMPT : CANGJIE_FOREGROUND_SYSTEM_PROMPT
  ctx.systemPrompt.section({
    name: PERSONA_PREFIX_SECTION,
    order: ctx.systemPrompt.getSectionOrder('DEPLOYMENT_PERSONA_PREFIX'),
    text,
    complete: config.complete ?? false,
  })
  if ((config.extraSuffix ?? '').length > 0) {
    ctx.systemPrompt.section({
      name: PERSONA_SUFFIX_SECTION,
      order: ctx.systemPrompt.getSectionOrder('DEPLOYMENT_PERSONA_SUFFIX'),
      text: config.extraSuffix ?? '',
    })
  }
  if (config.suppressRuntimeContext === true) {
    ctx.systemPrompt.suppressRuntimeContext()
  }
}
