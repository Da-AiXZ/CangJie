"""PlotPilot 分层无损 Prompt KV Cache 优化与命中观测。

三层设计（严格无损，绝不截断、压缩或删减任何设定/正文内容）：
- 第一层（默认开启）：全局静态 System 固化 + Anthropic `cache_control: ephemeral` 断点 +
  OpenAI/DeepSeek 字节级稳定前缀与可选 `prompt_cache_key`。
- 第二层（默认开启）：同章多步调用（narrative_sync / tension_scoring / chapter_ai_review 等）
  统一把不可变的章节正文置顶为 `user_cache_prefix`，将步骤差异指令后置到 suffix。
- 第三层（设置页可控 AB 开关 `cross_chapter_static_prefix_cache`）：开启后在章节正文生成中
  把跨章不变体裁/声线/核心设定置顶、动态近章上下文与当前节拍约束后置，实现跨章 KV 复用。
"""
from __future__ import annotations

import logging
import os
import threading
from dataclasses import dataclass, asdict
from typing import Any, Dict, Iterable, List, Optional

from domain.ai.value_objects.prompt import Prompt
from domain.ai.value_objects.token_usage import TokenUsage

logger = logging.getLogger(__name__)

_META_PROMPT_CACHE_ENABLED = "kv_cache.prompt_cache_enabled"
_META_INTRA_CHAPTER_ENABLED = "kv_cache.intra_chapter_prefix_cache"
_META_CROSS_CHAPTER_ENABLED = "kv_cache.cross_chapter_static_prefix_cache"
_META_MIN_ANTHROPIC_CHARS = "kv_cache.min_anthropic_cache_chars"

_POLICY_LOCK = threading.Lock()
_STATS_LOCK = threading.Lock()


@dataclass
class PromptCachePolicy:
    """三层无损 KV 缓存策略。"""

    prompt_cache_enabled: bool = True
    intra_chapter_prefix_cache: bool = True
    cross_chapter_static_prefix_cache: bool = False
    min_anthropic_cache_chars: int = 1024

    def to_dict(self) -> Dict[str, Any]:
        return asdict(self)


def _parse_bool(raw: Any, default: bool) -> bool:
    if raw is None or raw == "":
        return default
    if isinstance(raw, bool):
        return raw
    s = str(raw).strip().lower()
    if s in {"1", "true", "yes", "on"}:
        return True
    if s in {"0", "false", "no", "off"}:
        return False
    return default


def _parse_int(raw: Any, default: int, *, minimum: int = 1) -> int:
    if raw is None or raw == "":
        return default
    try:
        val = int(raw)
        return val if val >= minimum else minimum
    except (TypeError, ValueError):
        return default


_POLICY_OVERRIDE: Optional[PromptCachePolicy] = None


def _read_db_meta(key: str) -> str:
    try:
        from infrastructure.persistence.database.connection import get_database

        row = get_database().fetch_one(
            "SELECT value FROM llm_config_meta WHERE key = ?",
            (key,),
        )
        if row:
            return str(row.get("value") or "")
    except Exception:
        return ""
    return ""


def _write_db_meta(key: str, value: str) -> None:
    try:
        from infrastructure.persistence.database.connection import get_database

        get_database().execute(
            "INSERT OR REPLACE INTO llm_config_meta (key, value) VALUES (?, ?)",
            (key, value),
        )
    except Exception as exc:
        logger.debug("写入 KV cache meta 失败 (%s): %s", key, exc)


def get_prompt_cache_policy() -> PromptCachePolicy:
    """读取当前生效的 KV 缓存策略（内存覆盖 > 数据库 meta > 环境变量 > 默认值）。"""
    with _POLICY_LOCK:
        if _POLICY_OVERRIDE is not None:
            return PromptCachePolicy(**asdict(_POLICY_OVERRIDE))

    prompt_enabled = _parse_bool(
        _read_db_meta(_META_PROMPT_CACHE_ENABLED) or os.getenv("PLOTPILOT_PROMPT_CACHE"),
        True,
    )
    intra_enabled = _parse_bool(
        _read_db_meta(_META_INTRA_CHAPTER_ENABLED) or os.getenv("PLOTPILOT_INTRA_CHAPTER_CACHE"),
        True,
    )
    cross_enabled = _parse_bool(
        _read_db_meta(_META_CROSS_CHAPTER_ENABLED) or os.getenv("PLOTPILOT_CROSS_CHAPTER_CACHE"),
        False,
    )
    min_chars = _parse_int(
        _read_db_meta(_META_MIN_ANTHROPIC_CHARS) or os.getenv("PLOTPILOT_MIN_ANTHROPIC_CACHE_CHARS"),
        1024,
        minimum=64,
    )
    return PromptCachePolicy(
        prompt_cache_enabled=prompt_enabled,
        intra_chapter_prefix_cache=intra_enabled,
        cross_chapter_static_prefix_cache=cross_enabled,
        min_anthropic_cache_chars=min_chars,
    )


def update_prompt_cache_policy(
    *,
    prompt_cache_enabled: Optional[bool] = None,
    intra_chapter_prefix_cache: Optional[bool] = None,
    cross_chapter_static_prefix_cache: Optional[bool] = None,
    min_anthropic_cache_chars: Optional[int] = None,
    persist_to_db: bool = True,
) -> PromptCachePolicy:
    """更新 KV 缓存策略（持久化到 llm_config_meta 供桌面/移动端设置界面热切换）。"""
    current = get_prompt_cache_policy()
    updated = PromptCachePolicy(
        prompt_cache_enabled=(
            current.prompt_cache_enabled if prompt_cache_enabled is None else bool(prompt_cache_enabled)
        ),
        intra_chapter_prefix_cache=(
            current.intra_chapter_prefix_cache
            if intra_chapter_prefix_cache is None
            else bool(intra_chapter_prefix_cache)
        ),
        cross_chapter_static_prefix_cache=(
            current.cross_chapter_static_prefix_cache
            if cross_chapter_static_prefix_cache is None
            else bool(cross_chapter_static_prefix_cache)
        ),
        min_anthropic_cache_chars=(
            current.min_anthropic_cache_chars
            if min_anthropic_cache_chars is None
            else max(64, int(min_anthropic_cache_chars))
        ),
    )
    with _POLICY_LOCK:
        global _POLICY_OVERRIDE
        _POLICY_OVERRIDE = updated

    if persist_to_db:
        _write_db_meta(_META_PROMPT_CACHE_ENABLED, "true" if updated.prompt_cache_enabled else "false")
        _write_db_meta(
            _META_INTRA_CHAPTER_ENABLED,
            "true" if updated.intra_chapter_prefix_cache else "false",
        )
        _write_db_meta(
            _META_CROSS_CHAPTER_ENABLED,
            "true" if updated.cross_chapter_static_prefix_cache else "false",
        )
        _write_db_meta(_META_MIN_ANTHROPIC_CHARS, str(updated.min_anthropic_cache_chars))
    return updated


def clear_prompt_cache_policy_override() -> None:
    """清除内存策略覆盖（主要供单元测试隔离使用）。"""
    with _POLICY_LOCK:
        global _POLICY_OVERRIDE
        _POLICY_OVERRIDE = None


@dataclass
class KvCacheStatsSnapshot:
    requests_total: int = 0
    requests_with_cache_hit: int = 0
    total_input_tokens: int = 0
    total_output_tokens: int = 0
    cache_read_input_tokens: int = 0
    cache_creation_input_tokens: int = 0
    last_provider: str = ""
    last_model: str = ""
    last_cache_key: str = ""

    def to_dict(self) -> Dict[str, Any]:
        denom = self.total_input_tokens
        if self.cache_read_input_tokens > 0 and (
            self.cache_creation_input_tokens > 0 or self.cache_read_input_tokens > self.total_input_tokens
        ):
            denom = self.total_input_tokens + self.cache_read_input_tokens + self.cache_creation_input_tokens
        hit_rate = min(1.0, self.cache_read_input_tokens / denom) if denom > 0 else 0.0
        payload = asdict(self)
        payload["cache_hit_ratio"] = round(hit_rate, 4)
        payload["request_hit_ratio"] = (
            round(self.requests_with_cache_hit / self.requests_total, 4)
            if self.requests_total > 0
            else 0.0
        )
        return payload


_STATS = KvCacheStatsSnapshot()


def record_kv_cache_usage(
    *,
    provider: str,
    model: str,
    usage: Optional[TokenUsage],
    cache_key: str = "",
) -> None:
    if usage is None:
        return
    with _STATS_LOCK:
        _STATS.requests_total += 1
        if usage.cache_read_input_tokens > 0:
            _STATS.requests_with_cache_hit += 1
        _STATS.total_input_tokens += max(0, int(usage.input_tokens or 0))
        _STATS.total_output_tokens += max(0, int(usage.output_tokens or 0))
        _STATS.cache_read_input_tokens += max(0, int(usage.cache_read_input_tokens or 0))
        _STATS.cache_creation_input_tokens += max(0, int(usage.cache_creation_input_tokens or 0))
        _STATS.last_provider = provider
        _STATS.last_model = model
        if cache_key:
            _STATS.last_cache_key = cache_key


def get_kv_cache_stats() -> KvCacheStatsSnapshot:
    with _STATS_LOCK:
        return KvCacheStatsSnapshot(**asdict(_STATS))


def reset_kv_cache_stats() -> None:
    with _STATS_LOCK:
        global _STATS
        _STATS = KvCacheStatsSnapshot()


def _field(obj: Any, name: str, default: Any = None) -> Any:
    if obj is None:
        return default
    if isinstance(obj, dict):
        return obj.get(name, default)
    return getattr(obj, name, default)


def _as_int(val: Any) -> int:
    try:
        return max(0, int(val or 0))
    except (TypeError, ValueError):
        return 0


def extract_anthropic_cache_tokens(usage: Any) -> tuple[int, int]:
    """从 Anthropic response/SSE usage 中提取 `(cache_read_input_tokens, cache_creation_input_tokens)`。"""
    if usage is None:
        return 0, 0
    read_tokens = _as_int(_field(usage, "cache_read_input_tokens", 0))
    create_tokens = _as_int(_field(usage, "cache_creation_input_tokens", 0))
    return read_tokens, create_tokens


def extract_openai_cache_tokens(usage: Any) -> tuple[int, int]:
    """从 OpenAI / DeepSeek / Qwen / Ark 兼容 usage 中提取 `(cached_tokens, 0)`。"""
    if usage is None:
        return 0, 0
    # 1. OpenAI 标准 prompt_tokens_details.cached_tokens 或 input_tokens_details.cached_tokens
    for detail_key in ("prompt_tokens_details", "input_tokens_details"):
        details = _field(usage, detail_key, None)
        cached = _as_int(_field(details, "cached_tokens", 0))
        if cached > 0:
            return cached, 0
    # 2. DeepSeek 原生兼容字段 prompt_cache_hit_tokens
    hit = _as_int(_field(usage, "prompt_cache_hit_tokens", 0))
    if hit > 0:
        return hit, 0
    # 3. 部分兼容网关直接在顶层返回 cached_tokens / cache_read_input_tokens
    direct = _as_int(_field(usage, "cached_tokens", 0)) or _as_int(_field(usage, "cache_read_input_tokens", 0))
    return direct, 0


def build_anthropic_system_and_messages(
    *,
    system_text: str,
    prompt: Prompt,
    policy: Optional[PromptCachePolicy] = None,
    allow_cache_control: bool = True,
    allow_system_cache_control: bool = True,
) -> tuple[Any, list[dict[str, Any]]]:
    """按策略为 Anthropic Messages API 构造带 `cache_control` 断点的 system 与 messages。

    当 `allow_cache_control=False` 或提示词过短且无 `user_cache_prefix` 时，退回纯字符串格式，
    确保旧版兼容网关及短单元测试兼容。
    """
    active_policy = policy or get_prompt_cache_policy()
    use_user_cache = bool(allow_cache_control and active_policy.prompt_cache_enabled)
    use_system_cache = bool(use_user_cache and allow_system_cache_control)

    # 第一层：System 块缓存断点（仅当长度达标或显式启用前缀缓存时切换为 content-block list）
    system_payload: Any = system_text
    if use_system_cache and system_text.strip() and (
        len(system_text) >= active_policy.min_anthropic_cache_chars or bool(prompt.user_cache_prefix)
    ):
        system_payload = [
            {
                "type": "text",
                "text": system_text,
                "cache_control": {"type": "ephemeral"},
            }
        ]

    # 第二层 / 第三层：user 共享前缀块断点
    prefix, suffix = prompt.split_user_blocks()
    if use_user_cache and prefix.strip():
        user_blocks: List[Dict[str, Any]] = [
            {
                "type": "text",
                "text": prefix,
                "cache_control": {"type": "ephemeral"},
            }
        ]
        if suffix.strip():
            user_blocks.append({"type": "text", "text": suffix})
        messages: list[dict[str, Any]] = [{"role": "user", "content": user_blocks}]
    else:
        messages = [{"role": "user", "content": prompt.user}]

    return system_payload, messages


def build_intra_chapter_shared_prompt(
    *,
    system: str,
    chapter_content: str,
    task_suffix: str,
    novel_id: str = "",
    chapter_number: int = 0,
    policy: Optional[PromptCachePolicy] = None,
) -> Prompt:
    """第二层（同章共享正文前缀）：构造无损多步共用的 Prompt。"""
    active_policy = policy or get_prompt_cache_policy()
    body = (chapter_content or "").strip()
    shared_prefix = f"【待分析章节正文】\n{body}" if body else ""
    cache_key = (
        f"pp:{novel_id or 'novel'}:ch{int(chapter_number or 0)}"
        if (novel_id or chapter_number)
        else ""
    )
    if not active_policy.intra_chapter_prefix_cache:
        combined = f"{shared_prefix}\n\n{task_suffix.strip()}".strip() if shared_prefix else task_suffix.strip()
        return Prompt(system=system, user=combined, user_cache_prefix="", cache_key="")
    return Prompt.with_shared_prefix(
        system=system,
        shared_prefix=shared_prefix,
        suffix=task_suffix,
        cache_key=cache_key,
    )


def build_cross_chapter_generation_prompt(
    *,
    system: str,
    static_blocks: Iterable[str],
    dynamic_blocks: Iterable[str],
    novel_id: str = "",
    policy: Optional[PromptCachePolicy] = None,
) -> Prompt:
    """第三层（设置可开关）：当开启跨章静态前缀时，把体裁/声线/核心设定置顶并打上缓存断点。"""
    active_policy = policy or get_prompt_cache_policy()
    clean_static = [b.strip() for b in static_blocks if b and b.strip()]
    clean_dynamic = [b.strip() for b in dynamic_blocks if b and b.strip()]
    static_prefix = "\n\n".join(clean_static)
    dynamic_suffix = "\n\n".join(clean_dynamic)
    if not active_policy.cross_chapter_static_prefix_cache:
        all_parts = [p for p in (dynamic_suffix, static_prefix) if p]
        return Prompt(system=system, user="\n\n".join(all_parts))
    return Prompt.with_shared_prefix(
        system=system,
        shared_prefix=static_prefix,
        suffix=dynamic_suffix,
        cache_key=f"pp:{novel_id or 'novel'}:bible_static",
    )


def reorder_chapter_prose_prompt_if_enabled(
    prompt: Prompt,
    *,
    novel_id: str = "",
    genre: str = "",
    style_guide: str = "",
    variables: Optional[Dict[str, Any]] = None,
    policy: Optional[PromptCachePolicy] = None,
) -> Prompt:
    """第三层：为整章正文 Composer 无损重排跨章静态前缀（开关关闭时原样返回）。"""
    active_policy = policy or get_prompt_cache_policy()
    if not active_policy.cross_chapter_static_prefix_cache:
        return prompt

    vars_map = dict(variables or {})
    user_text = prompt.user or ""

    char_block = str(vars_map.get("character_context") or "").strip()
    continuity_block = str(vars_map.get("continuity_context") or "").strip()
    outline_block = str(vars_map.get("chapter_outline") or "").strip()
    target_words = str(vars_map.get("target_words") or "").strip()

    # 若调用方直接改写了 user 模板而未经过 aliases，则保留全文并在前部叠加静态体裁/声线合同，绝不丢内容
    static_parts: List[str] = []
    if genre.strip():
        static_parts.append(f"【小说题材契约】\n{genre.strip()}")
    if style_guide.strip():
        static_parts.append(f"【全书声线与文风锚点】\n{style_guide.strip()}")
    if char_block:
        static_parts.append(
            f"【角色卡设定（必须遵守；角色行为、口吻、职业/身份和关系不得漂移）】\n{char_block}"
        )

    # 提取或复用固定写作硬约束段
    rules_marker = "写作硬约束："
    tail_cta = "请生成正文内容。"
    if rules_marker in user_text:
        rules_start = user_text.index(rules_marker)
        rules_section = user_text[rules_start:].replace(tail_cta, "").strip()
        if rules_section:
            static_parts.append(rules_section)

    dynamic_parts: List[str] = []
    if target_words:
        dynamic_parts.append(f"文章字数：{target_words}")
    if continuity_block:
        dynamic_parts.append(f"【连续性上下文（近3章承接摘要）】\n{continuity_block}")
    if outline_block:
        dynamic_parts.append(f"【正文细纲】\n{outline_block}")

    if not dynamic_parts or not char_block:
        # 兜底：当变量未完整提供时，不破坏原有 user_text，仅把体裁/声线置顶为共享前缀
        static_prefix = "\n\n".join(static_parts)
        return Prompt.with_shared_prefix(
            system=prompt.system,
            shared_prefix=static_prefix,
            suffix=user_text,
            cache_key=f"pp:{novel_id or 'novel'}:bible_static",
        )

    dynamic_parts.append(tail_cta)
    return build_cross_chapter_generation_prompt(
        system=prompt.system,
        static_blocks=static_parts,
        dynamic_blocks=dynamic_parts,
        novel_id=novel_id,
        policy=active_policy,
    )
