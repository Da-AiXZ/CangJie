import { existsSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

/** Curated Chinese webnovel lore and PlotPilot craft skill pack IDs. */
export const CANGJIE_SKILL_PACKS = [
  'genre-honghuang',
  'genre-fanren-xiuxian',
  'genre-xuanhuan',
  'genre-kesulu-guaitan',
  'genre-wuxianliu',
  'genre-lishi-jiakong',
  'genre-dushi-yineng',
  'genre-naodong-guize',
  'craft-prewrite-blueprint',
  'craft-divergence-and-simulation',
  'craft-character-and-pacing',
  'craft-plotpilot-protocol',
] as const

/** Resolve the directory containing the bundled Cangjie `SKILL.md` packs. */
export function resolveCangjieSkillsDir(): string {
  let dir = dirname(fileURLToPath(import.meta.url))
  for (let i = 0; i < 4; i += 1) {
    const candidate = join(dir, 'skills')
    if (existsSync(candidate)) {
      return candidate
    }
    dir = dirname(dir)
  }
  return join(dir, 'skills')
}
