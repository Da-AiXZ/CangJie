/**
 * Typed HTTP REST client for PlotPilot FastAPI kernel (default `http://127.0.0.1:8005`).
 * Routes mirror `interfaces/api/routes.py` verbatim.
 *
 * @module @deepseek-ai/dsh-cangjie-plotpilot/client
 */

export interface PlotPilotClientOptions {
  readonly baseUrl: string
  readonly timeoutMs?: number
}

export class PlotPilotHttpError extends Error {
  constructor(
    readonly status: number,
    readonly path: string,
    readonly detail: string,
  ) {
    super(`PlotPilot HTTP ${status} on ${path}: ${detail}`)
    this.name = 'PlotPilotHttpError'
  }
}

export function resolvePlotPilotBaseUrl(explicit?: string): string {
  const candidates = [explicit, process.env.PLOTPILOT_URL, 'http://127.0.0.1:8005']
  const raw = candidates.find(v => typeof v === 'string' && v.trim().length > 0)!.trim()
  return raw.replace(/\/+$/, '')
}

/** Lightweight fetch wrapper for PlotPilot API v1. */
export class PlotPilotClient {
  readonly baseUrl: string
  readonly timeoutMs: number

  constructor(options: PlotPilotClientOptions) {
    this.baseUrl = options.baseUrl.replace(/\/+$/, '')
    this.timeoutMs = options.timeoutMs ?? 20_000
  }

  async request<T = unknown>(
    method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE',
    path: string,
    body?: unknown,
    signal?: AbortSignal,
  ): Promise<T> {
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(new Error(`PlotPilot timeout after ${this.timeoutMs}ms`)), this.timeoutMs)
    const onParentAbort = (): void => controller.abort(signal?.reason)
    if (signal !== undefined) {
      if (signal.aborted) {
        clearTimeout(timer)
        throw signal.reason ?? new Error('Aborted')
      }
      signal.addEventListener('abort', onParentAbort, { once: true })
    }
    try {
      const headers: Record<string, string> = { Accept: 'application/json' }
      const init: RequestInit = {
        method,
        headers,
        signal: controller.signal,
      }
      if (body !== undefined) {
        headers['Content-Type'] = 'application/json'
        init.body = JSON.stringify(body)
      }
      const res = await fetch(`${this.baseUrl}${path}`, init)
      const text = await res.text()
      if (!res.ok) {
        throw new PlotPilotHttpError(res.status, path, text.slice(0, 600))
      }
      if (text.length === 0) return {} as T
      try {
        return JSON.parse(text) as T
      } catch (err) {
        throw new PlotPilotHttpError(res.status, path, `Invalid JSON response: ${text.slice(0, 200)} (${err instanceof Error ? err.message : String(err)})`)
      }
    } finally {
      clearTimeout(timer)
      if (signal !== undefined) signal.removeEventListener('abort', onParentAbort)
    }
  }

  listNovels(signal?: AbortSignal): Promise<unknown[]> {
    return this.request<unknown[]>('GET', '/api/v1/novels/', undefined, signal)
  }

  createNovel(payload: Record<string, unknown>, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('POST', '/api/v1/novels/', payload, signal)
  }

  getNovel(novelId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('GET', `/api/v1/novels/${encodeURIComponent(novelId)}`, undefined, signal)
  }

  updateNovel(novelId: string, payload: Record<string, unknown>, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('PUT', `/api/v1/novels/${encodeURIComponent(novelId)}`, payload, signal)
  }

  updateAutoApproveMode(novelId: string, autoApprove: boolean, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('PATCH', `/api/v1/novels/${encodeURIComponent(novelId)}/auto-approve-mode`, {
      auto_approve_mode: autoApprove,
    }, signal)
  }

  getAutopilotStatus(novelId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('GET', `/api/v1/autopilot/${encodeURIComponent(novelId)}/status`, undefined, signal)
  }

  getAiInvocation(sessionId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('GET', `/api/v1/ai-invocations/${encodeURIComponent(sessionId)}`, undefined, signal)
  }

  acceptAiInvocation(sessionId: string, attemptId: string, acceptedBy = 'cangjie_agent', signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('POST', `/api/v1/ai-invocations/${encodeURIComponent(sessionId)}/accept`, {
      attempt_id: attemptId,
      accepted_by: acceptedBy,
    }, signal)
  }

  commitAiInvocation(sessionId: string, decisionId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('POST', `/api/v1/ai-invocations/${encodeURIComponent(sessionId)}/commits`, {
      decision_id: decisionId,
    }, signal)
  }

  rejectAiInvocation(sessionId: string, attemptId: string, rejectedBy = 'cangjie_agent', signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('POST', `/api/v1/ai-invocations/${encodeURIComponent(sessionId)}/reject`, {
      attempt_id: attemptId,
      accepted_by: rejectedBy,
    }, signal)
  }

  async ensureBible(novelId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    const id = encodeURIComponent(novelId)
    try {
      return await this.request('GET', `/api/v1/bible/novels/${id}/bible`, undefined, signal)
    } catch (err) {
      if (err instanceof PlotPilotHttpError && err.status === 404) {
        return this.request('POST', `/api/v1/bible/novels/${id}/bible`, {
          bible_id: `bible_${novelId}`,
          novel_id: novelId,
        }, signal)
      }
      throw err
    }
  }

  bulkUpdateBible(novelId: string, payload: Record<string, unknown>, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('PUT', `/api/v1/bible/novels/${encodeURIComponent(novelId)}/bible`, payload, signal)
  }

  updateWorldbuilding(novelId: string, payload: Record<string, unknown>, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('PUT', `/api/v1/novels/${encodeURIComponent(novelId)}/worldbuilding`, payload, signal)
  }

  listForeshadows(novelId: string, signal?: AbortSignal): Promise<unknown> {
    return this.request('GET', `/api/v1/novels/${encodeURIComponent(novelId)}/foreshadow-ledger`, undefined, signal)
  }

  addForeshadow(novelId: string, payload: Record<string, unknown>, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('POST', `/api/v1/novels/${encodeURIComponent(novelId)}/foreshadow-ledger`, payload, signal)
  }

  createStructureNode(novelId: string, payload: Record<string, unknown>, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('POST', `/api/v1/novels/${encodeURIComponent(novelId)}/structure/nodes`, payload, signal)
  }

  ensureChapter(novelId: string, chapterNumber: number, title = '', signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request(
      'POST',
      `/api/v1/novels/${encodeURIComponent(novelId)}/chapters/${chapterNumber}/ensure`,
      { title },
      signal,
    )
  }

  async getStoryBibleSnapshot(novelId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    const id = encodeURIComponent(novelId)
    const [novel, bible, worldbuilding, cast] = await Promise.all([
      this.getNovel(novelId, signal),
      this.request<Record<string, unknown>>('GET', `/api/v1/bible/novels/${id}/bible`, undefined, signal).catch(() => null),
      this.request<Record<string, unknown>>('GET', `/api/v1/novels/${id}/worldbuilding`, undefined, signal).catch(() => null),
      this.request<Record<string, unknown>>('GET', `/api/v1/novels/${id}/cast`, undefined, signal).catch(() => null),
    ])
    return { novel, bible, worldbuilding, cast }
  }

  listChapters(novelId: string, signal?: AbortSignal): Promise<unknown[]> {
    return this.request<unknown[]>('GET', `/api/v1/novels/${encodeURIComponent(novelId)}/chapters`, undefined, signal)
  }

  getChapter(novelId: string, chapterNumber: number, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('GET', `/api/v1/novels/${encodeURIComponent(novelId)}/chapters/${chapterNumber}`, undefined, signal)
  }

  getKnowledge(novelId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('GET', `/api/v1/novels/${encodeURIComponent(novelId)}/knowledge`, undefined, signal)
  }

  getStructure(novelId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request('GET', `/api/v1/novels/${encodeURIComponent(novelId)}/structure`, undefined, signal)
  }

  async getBlueprintAndDag(novelId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    const id = encodeURIComponent(novelId)
    const [structure, dag, dagStatus] = await Promise.all([
      this.request<unknown>('GET', `/api/v1/novels/${id}/structure`, undefined, signal).catch(() => null),
      this.request<unknown>('GET', `/api/v1/dag/${id}`, undefined, signal).catch(() => null),
      this.request<unknown>('GET', `/api/v1/dag/${id}/status`, undefined, signal).catch(() => null),
    ])
    return { structure, dag, dag_status: dagStatus }
  }

  async getForeshadowAndKg(novelId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    const id = encodeURIComponent(novelId)
    const [foreshadow, triples, kgStats, breakpoints] = await Promise.all([
      this.request<unknown>('GET', `/api/v1/novels/${id}/foreshadow-ledger`, undefined, signal).catch(() => []),
      this.request<unknown>('GET', `/api/v1/knowledge-graph/novels/${id}/triples`, undefined, signal).catch(() => []),
      this.request<unknown>('GET', `/api/v1/knowledge-graph/novels/${id}/statistics`, undefined, signal).catch(() => null),
      this.request<unknown>('GET', `/api/v1/novels/${id}/macro-refactor/breakpoints`, undefined, signal).catch(() => []),
    ])
    return { foreshadow_ledger: foreshadow, kg_triples: triples, kg_statistics: kgStats, logic_breakpoints: breakpoints }
  }

  async getEngineAndSnapshots(novelId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    const id = encodeURIComponent(novelId)
    const [autopilot, snapshots, evolutionSnapshots] = await Promise.all([
      this.request<unknown>('GET', `/api/v1/autopilot/${id}/status`, undefined, signal).catch(() => null),
      this.request<unknown>('GET', `/api/v1/novels/${id}/snapshots`, undefined, signal).catch(() => ({ snapshots: [] })),
      this.request<unknown>('GET', `/api/v1/novels/${id}/evolution/snapshots`, undefined, signal).catch(() => null),
    ])
    return { autopilot, snapshots, evolution_snapshots: evolutionSnapshots }
  }

  async createAutoSnapshot(
    novelId: string,
    name: string,
    description: string,
    chapterNumber?: number,
    signal?: AbortSignal,
  ): Promise<string> {
    const res = await this.request<{ snapshot_id: string }>(
      'POST',
      `/api/v1/novels/${encodeURIComponent(novelId)}/snapshots`,
      {
        trigger_type: 'AUTO',
        name,
        description,
        ...(chapterNumber !== undefined ? { chapter_number: chapterNumber } : {}),
      },
      signal,
    )
    return res.snapshot_id
  }

  rollbackSnapshot(novelId: string, snapshotId: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
    return this.request(
      'POST',
      `/api/v1/novels/${encodeURIComponent(novelId)}/snapshots/${encodeURIComponent(snapshotId)}/rollback`,
      undefined,
      signal,
    )
  }

  updateChapterContent(
    novelId: string,
    chapterNumber: number,
    content: string,
    microBeats?: unknown[],
    signal?: AbortSignal,
  ): Promise<Record<string, unknown>> {
    return this.request(
      'PUT',
      `/api/v1/novels/${encodeURIComponent(novelId)}/chapters/${chapterNumber}`,
      { content, ...(microBeats !== undefined ? { micro_beats: microBeats } : {}) },
      signal,
    )
  }

  updateChapterHint(
    novelId: string,
    chapterNumber: number,
    generationHint: string,
    signal?: AbortSignal,
  ): Promise<Record<string, unknown>> {
    return this.request(
      'PATCH',
      `/api/v1/novels/${encodeURIComponent(novelId)}/chapters/${chapterNumber}/hint`,
      { generation_hint: generationHint },
      signal,
    )
  }

  updateChapterMicroBeats(
    novelId: string,
    chapterNumber: number,
    microBeats: unknown[],
    signal?: AbortSignal,
  ): Promise<Record<string, unknown>> {
    return this.request(
      'PUT',
      `/api/v1/novels/${encodeURIComponent(novelId)}/chapters/${chapterNumber}/micro-beats`,
      { micro_beats: microBeats },
      signal,
    )
  }

  replayEvolutionFrom(
    novelId: string,
    chapterNumber: number,
    branchId = 'main',
    signal?: AbortSignal,
  ): Promise<Record<string, unknown>> {
    return this.request(
      'POST',
      `/api/v1/novels/${encodeURIComponent(novelId)}/evolution/replay-from/${chapterNumber}`,
      { branch_id: branchId },
      signal,
    )
  }
}
