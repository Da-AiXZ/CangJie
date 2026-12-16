/**
 * @module @deepseek-ai/dsh-cangjie-lcm
 */

export { acquireLcmDatabase, resolveDefaultLcmDbPath, type LcmDatabaseLease, type LcmDbFeatures } from './db.ts'
export {
  LcmStore,
  estimateTextTokens,
  extractEmbeddedSummaryIds,
  type DescribeSummaryResult,
  type ExpandResult,
  type ExpandSummaryNode,
  type GrepMatch,
  type LedgerAction,
  type LedgerEntryRecord,
  type LedgerSnapshot,
  type NovelBinding,
  type SpecBoardState,
  type SpecStage,
} from './store.ts'
export { CangjieLcmEngine, selectCompactableRangeWithFreshTail, type LcmCompactionConfig } from './compaction.ts'
export { apply as applyLcmTools, Config as LcmToolsConfigSchema, type LcmToolsConfig } from './tools.ts'
export { CangjieLcmEngine as default } from './compaction.ts'
