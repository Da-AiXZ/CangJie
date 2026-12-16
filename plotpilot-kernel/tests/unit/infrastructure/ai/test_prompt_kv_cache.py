from __future__ import annotations

import builtins
import json
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock, Mock, patch

import pytest
from fastapi.testclient import TestClient

from application.ai.llm_control_service import LLMControlConfig, LLMControlService, LLMProfile
from application.analyst.services.tension_scoring_service import TensionScoringService
from application.audit.services.chapter_ai_review_service import ChapterAIReviewService
from application.world.services.chapter_narrative_sync import llm_chapter_extract_bundle
from domain.ai.services.llm_service import GenerationConfig, GenerationResult, LLMService
from domain.ai.value_objects.prompt import Prompt
from domain.ai.value_objects.token_usage import TokenUsage
from engine.pipeline.prose_composer import ChapterProseInvocationComposer, ProseCompositionRequest
from infrastructure.ai.chromadb_vector_store import ChromaDBVectorStore
from infrastructure.ai.config.settings import Settings
from infrastructure.ai.prompt_cache import (
    PromptCachePolicy,
    clear_prompt_cache_policy_override,
    get_kv_cache_stats,
    get_prompt_cache_policy,
    reorder_chapter_prose_prompt_if_enabled,
    reset_kv_cache_stats,
    update_prompt_cache_policy,
)
from infrastructure.ai.provider_factory import DynamicLLMService
from infrastructure.ai.providers.anthropic_provider import AnthropicProvider
from infrastructure.ai.providers.openai_provider import OpenAIProvider


@pytest.fixture(autouse=True)
def _reset_cache_state():
    clear_prompt_cache_policy_override()
    reset_kv_cache_stats()
    yield
    clear_prompt_cache_policy_override()
    reset_kv_cache_stats()


class _FakeStream:
    def __init__(self, chunks):
        self._chunks = iter(chunks)

    def __aiter__(self):
        return self

    async def __anext__(self):
        try:
            return next(self._chunks)
        except StopIteration as exc:
            raise StopAsyncIteration from exc


@pytest.mark.asyncio
async def test_lightweight_mode_app_creation_and_vector_store_without_heavy_deps(monkeypatch, tmp_path):
    """requirements.txt 轻量模式下，缺失 torch/faiss/numpy 时应用与向量检索均不崩溃。"""
    real_import = builtins.__import__

    def _guarded_import(name, globals=None, locals=None, fromlist=(), level=0):
        top = (name or "").split(".")[0]
        if top in {"torch", "faiss", "numpy", "sentence_transformers"}:
            raise ImportError(f"blocked heavy optional dependency: {name}")
        return real_import(name, globals, locals, fromlist, level)

    monkeypatch.setattr(builtins, "__import__", _guarded_import)

    from interfaces.main import create_app

    app = create_app()
    assert len(app.routes) > 20

    store = ChromaDBVectorStore(persist_directory=str(tmp_path / "vec"))
    await store.create_collection("chapters", dimension=3)
    await store.insert(
        collection="chapters",
        id="ch1",
        vector=[0.9, 0.1, 0.0],
        payload={"text": "林墨踏入太虚古殿，掌心仙印微亮。", "chapter": 1},
    )
    results = await store.search(
        collection="chapters",
        query_vector=[0.9, 0.1, 0.0],
        limit=1,
    )
    assert results and results[0]["id"] == "ch1"


def test_builtin_hot_system_prompts_have_no_dynamic_placeholders():
    """Layer 1：热门抽提/评分节点 system.md 不应混入每章动态占位符。"""
    nodes_dir = (
        Path(__file__).resolve().parents[4]
        / "infrastructure"
        / "ai"
        / "prompt_packages"
        / "nodes"
    )
    sync_sys = (nodes_dir / "chapter-narrative-sync" / "system.md").read_text(encoding="utf-8")
    sync_user = (nodes_dir / "chapter-narrative-sync" / "user.md").read_text(encoding="utf-8")
    tension_sys = (nodes_dir / "tension-scoring" / "system.md").read_text(encoding="utf-8")
    tension_user = (nodes_dir / "tension-scoring" / "user.md").read_text(encoding="utf-8")

    assert "{foreshadow_context}" not in sync_sys
    assert "{foreshadow_context}" in sync_user
    assert "{prev_tension}" not in tension_sys
    assert "{prev_tension}" in tension_user


@pytest.mark.asyncio
async def test_anthropic_provider_emits_layer1_and_layer2_cache_control_blocks():
    """Layer 1 & 2：长系统提示词与共享前缀在 Anthropic 下生成 cache_control ephemeral 断点。"""
    update_prompt_cache_policy(
        prompt_cache_enabled=True,
        intra_chapter_prefix_cache=True,
        min_anthropic_cache_chars=64,
        persist_to_db=False,
    )
    provider = AnthropicProvider(Settings(api_key="test-key", default_model="claude-sonnet"))
    long_system = "你是严谨的小说架构审校专家。" * 10
    prompt = Prompt.with_shared_prefix(
        system=long_system,
        shared_prefix="【待分析章节正文】\n第一章 太虚初开，少年持剑入观。" * 10,
        suffix="请检查主角行为是否符合人设。",
        cache_key="pp:novel1:ch1",
    )
    provider.async_client.messages.create = AsyncMock(
        return_value=Mock(
            content=[Mock(type="text", text="审校通过")],
            usage=Mock(input_tokens=100, output_tokens=20),
        )
    )
    await provider.generate(prompt, GenerationConfig(model="claude-sonnet", max_tokens=1024))

    call_kwargs = provider.async_client.messages.create.call_args[1]
    assert isinstance(call_kwargs["system"], list)
    assert call_kwargs["system"][0]["cache_control"] == {"type": "ephemeral"}
    user_blocks = call_kwargs["messages"][0]["content"]
    assert isinstance(user_blocks, list)
    assert user_blocks[0]["cache_control"] == {"type": "ephemeral"}
    assert "太虚初开" in user_blocks[0]["text"]
    assert "符合人设" in user_blocks[1]["text"]

    # SSE message_start / message_delta 也记录缓存命中统计
    provider._parse_sse_event(
        'data: {"type":"message_start","message":{"usage":{"input_tokens":120,"cache_read_input_tokens":960,"cache_creation_input_tokens":200}}}\n'
    )
    stats = get_kv_cache_stats()
    assert stats.cache_read_input_tokens == 960
    assert stats.cache_creation_input_tokens == 200


@pytest.mark.asyncio
async def test_openai_provider_stream_parses_cached_tokens_and_handles_unsupported_cache_key():
    """OpenAIProvider 解析 DeepSeek/OpenAI cached_tokens，遇不支持 prompt_cache_key 网关自动降级重连。"""
    provider = OpenAIProvider(
        Settings(api_key="test-key", base_url="https://api.deepseek.com/v1", default_model="deepseek-chat")
    )
    provider.__class__._prompt_cache_key_unsupported_cache.clear()
    prompt = Prompt.with_shared_prefix(
        system="system",
        shared_prefix="共享前缀内容",
        suffix="具体任务指令",
        cache_key="pp:n1:ch1",
    )
    config = GenerationConfig(model="deepseek-chat", cache_key="pp:n1:ch1")

    chunk1 = SimpleNamespace(choices=[SimpleNamespace(delta=SimpleNamespace(content="片段"))], usage=None)
    chunk2 = SimpleNamespace(
        choices=[],
        usage=SimpleNamespace(prompt_tokens=1000, completion_tokens=50, prompt_cache_hit_tokens=800),
    )

    mock_create = AsyncMock(
        side_effect=[
            RuntimeError("BadRequestError: unknown field prompt_cache_key"),
            _FakeStream([chunk1, chunk2]),
        ]
    )
    with patch.object(provider.async_client.chat.completions, "create", mock_create):
        req_kwargs = provider._build_chat_request_kwargs(
            [{"role": "system", "content": prompt.system}, {"role": "user", "content": prompt.user}],
            config,
            stream=True,
        )
        assert req_kwargs["prompt_cache_key"] == "pp:n1:ch1"
        content, usage = await provider._generate_via_stream(req_kwargs)

    assert mock_create.call_count == 2
    assert "prompt_cache_key" not in mock_create.call_args_list[1].kwargs
    assert "https://api.deepseek.com/v1" in provider.__class__._prompt_cache_key_unsupported_cache
    assert content == "片段"
    assert usage.cache_read_input_tokens == 800
    assert get_kv_cache_stats().cache_read_input_tokens == 800


@pytest.mark.asyncio
async def test_layer2_intra_chapter_calls_share_exact_byte_prefix(monkeypatch):
    """Layer 2：同章 narrative_sync / tension_scoring / chapter_ai_review 产生完全一致的章节前缀。"""
    recorded_prompts: list[Prompt] = []

    class _RecordingLLM(LLMService):
        async def generate(self, prompt: Prompt, config: GenerationConfig) -> GenerationResult:
            recorded_prompts.append(prompt)
            text = prompt.user
            if "剧情张力" in prompt.system or "tension" in prompt.system.lower() or "前章张力基准" in text:
                payload = {
                    "plot_tension": 72,
                    "emotional_tension": 65,
                    "pacing_tension": 68,
                    "plot_justification": "危机显露",
                    "emotional_justification": "师徒决裂",
                    "pacing_justification": "节奏紧凑",
                }
            elif "责任编辑" in prompt.system or "审阅" in text:
                payload = {
                    "status": "approved",
                    "score": 88,
                    "summary": "节奏扎实",
                    "issues": [],
                    "suggestions": ["补充第三段动作细节"],
                }
            else:
                payload = {
                    "summary": "林墨入阵夺宝。",
                    "key_events": "夺取残图",
                    "open_threads": "长老追杀",
                    "relation_triples": [],
                    "foreshadow_hints": [],
                    "consumed_foreshadows": [],
                    "storyline_progress": [],
                    "dialogues": [],
                    "timeline_events": [],
                    "causal_edges": [],
                    "character_mutations": [],
                    "character_states": [],
                }
            return GenerationResult(
                content=json.dumps(payload, ensure_ascii=False),
                token_usage=TokenUsage(input_tokens=1500, output_tokens=100, cache_read_input_tokens=1200),
            )

        async def stream_generate(self, prompt: Prompt, config: GenerationConfig):
            yield ""

    llm = _RecordingLLM()
    chapter_text = "寒风卷起山巅松雪，林墨攥紧袖中青铜残片，踏步迈入太虚古阵。" * 8

    # 1. Chapter narrative sync
    await llm_chapter_extract_bundle(
        llm=llm,
        chapter_content=chapter_text,
        chapter_number=3,
        pending_foreshadows=["青铜残片来历"],
    )

    # 2. Tension scoring (mock PromptGateway returning static system prompt)
    monkeypatch.setattr(
        "application.analyst.services.tension_scoring_service.get_prompt_gateway",
        lambda: SimpleNamespace(
            render=lambda contract, vars: SimpleNamespace(
                prompt=Prompt(system="你是资深网文叙事诊断师。", user=vars["content"])
            )
        ),
    )
    await TensionScoringService(llm).score_chapter(chapter_text, chapter_number=3, prev_chapter_tension=62.0)

    # 3. Chapter AI review
    monkeypatch.setattr(
        "application.audit.services.chapter_ai_review_service.render_required_prompt",
        lambda key, vars: Prompt(system="你是严格但务实的小说责任编辑。", user=vars["chapter_content"]),
    )
    await ChapterAIReviewService(llm).review(
        chapter_number=3,
        chapter_title="太虚入阵",
        chapter_content=chapter_text,
        chapter_outline="林墨入阵遇险",
        generation_hint="突出压迫感",
    )

    assert len(recorded_prompts) == 3
    prefixes = [p.user_cache_prefix for p in recorded_prompts]
    assert all(prefixes)
    assert prefixes[0] == prefixes[1] == prefixes[2]
    assert chapter_text in prefixes[0]
    assert all(p.user.startswith(prefixes[0]) for p in recorded_prompts)
    assert "青铜残片来历" in recorded_prompts[0].user
    assert "62/100" in recorded_prompts[1].user
    assert "突出压迫感" in recorded_prompts[2].user


@pytest.mark.asyncio
async def test_layer3_cross_chapter_static_prefix_toggle_and_lossless_reorder():
    """Layer 3：AB 开关关闭时保持兼容，开启后无损将体裁/声线/角色设定置顶，跨章共享精确前缀。"""
    update_prompt_cache_policy(cross_chapter_static_prefix_cache=False, persist_to_db=False)
    shared_char = "主角：林墨，性格谨慎果断，习惯摩挲左手戒痕。"
    shared_rules = "写作硬约束：\n1. 按七段细纲推进。\n2. 保持对话独立成段。"
    prompt_off = Prompt(
        system="静态写作系统规则",
        user=f"文章字数：3000\n\n【连续性上下文】\n第一章承接\n\n【角色卡设定（必须遵守；角色行为、口吻、职业/身份和关系不得漂移）】\n{shared_char}\n\n【正文细纲】\n细纲1\n\n{shared_rules}\n\n请生成正文内容。",
    )
    unchanged = reorder_chapter_prose_prompt_if_enabled(
        prompt_off,
        novel_id="novel-hh",
        genre="洪荒流",
        style_guide="冷峻克制",
        variables={
            "target_words": "3000",
            "continuity_context": "第一章承接",
            "character_context": shared_char,
            "chapter_outline": "细纲1",
        },
    )
    assert unchanged is prompt_off

    update_prompt_cache_policy(cross_chapter_static_prefix_cache=True, persist_to_db=False)
    ch1 = reorder_chapter_prose_prompt_if_enabled(
        prompt_off,
        novel_id="novel-hh",
        genre="洪荒流",
        style_guide="冷峻克制",
        variables={
            "target_words": "3000",
            "continuity_context": "第一章：紫霄宫初开",
            "character_context": shared_char,
            "chapter_outline": "第一章细纲：争蒲团",
        },
    )
    ch2 = reorder_chapter_prose_prompt_if_enabled(
        prompt_off,
        novel_id="novel-hh",
        genre="洪荒流",
        style_guide="冷峻克制",
        variables={
            "target_words": "3200",
            "continuity_context": "第二章：分宝岩出世",
            "character_context": shared_char,
            "chapter_outline": "第二章细纲：入劫",
        },
    )
    assert ch1.cache_key == "pp:novel-hh:bible_static"
    assert ch1.user_cache_prefix == ch2.user_cache_prefix
    assert "洪荒流" in ch1.user_cache_prefix
    assert "冷峻克制" in ch1.user_cache_prefix
    assert shared_char in ch1.user_cache_prefix
    assert shared_rules in ch1.user_cache_prefix
    # 无损校验：动态章信息完整保存在后缀中
    assert "紫霄宫初开" in ch1.user
    assert "分宝岩出世" in ch2.user
    assert ch1.user.index(shared_char) < ch1.user.index("紫霄宫初开")


def test_kv_cache_settings_endpoint_and_llm_control_meta_preservation(monkeypatch):
    """KV Cache 策略可通过 /api/v1/llm-control/kv-cache 读写，且 save_config 不擦除其持久化记录。"""
    meta_store: dict[str, str] = {}

    class _FakeDb:
        def fetch_all(self, _sql):
            return []

        def fetch_one(self, _sql, params):
            k = params[0]
            return {"value": meta_store[k]} if k in meta_store else None

        def execute(self, sql, params=()):
            low = sql.strip().lower()
            if low.startswith("insert or replace into llm_config_meta"):
                meta_store[params[0]] = params[1]
            elif low.startswith("delete from llm_config_meta where key in"):
                meta_store.pop("active_profile_id", None)
                meta_store.pop("endpoint_mode", None)

        def execute_many(self, _sql, _params):
            pass

    fake_db = _FakeDb()
    monkeypatch.setattr("infrastructure.persistence.database.connection.get_database", lambda: fake_db)
    monkeypatch.setattr(LLMControlService, "_db", lambda self: fake_db)

    from interfaces.main import create_app

    client = TestClient(create_app())
    put_resp = client.put(
        "/api/v1/llm-control/kv-cache",
        json={"cross_chapter_static_prefix_cache": True},
    )
    assert put_resp.status_code == 200
    assert put_resp.json()["policy"]["cross_chapter_static_prefix_cache"] is True

    # 模拟用户在设置页保存新 LLM Profile，校验 kv_cache.* 未被清空
    ctrl = LLMControlService()
    ctrl.save_config(
        LLMControlConfig(
            active_profile_id="p1",
            endpoint_mode="unified",
            profiles=[LLMProfile(id="p1", name="主力模型", api_key="k", model="gpt-4o")],
        )
    )
    clear_prompt_cache_policy_override()
    assert get_prompt_cache_policy().cross_chapter_static_prefix_cache is True

    get_resp = client.get("/api/v1/llm-control/kv-cache")
    assert get_resp.status_code == 200
    assert get_resp.json()["policy"]["cross_chapter_static_prefix_cache"] is True
