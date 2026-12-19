import asyncio
import json
import sqlite3
import threading
import time
from types import SimpleNamespace

import pytest
from fastapi import HTTPException

from application.ai_invocation.variable_projection import (
    _character_card,
    _characters_brief,
    _locations_brief,
    _worldbuilding_context,
)
from application.blueprint.services.story_structure_service import StoryStructureService
from application.engine.services.autopilot_recovery_policy import AutopilotRecoveryPolicy
from application.engine.services.context_budget_models import ContextSlot, PriorityTier
from application.engine.services.context_budget_policy import truncate_t0_slots
from application.engine.services.query_service import QueryService
from application.engine.services.shared_state_repository import NovelState
from domain.novel.entities.novel import AutopilotStatus
from domain.structure.story_node import NodeType, StoryNode
from engine.runtime.daemon_host import DaemonHostMixin
from infrastructure.persistence.database.write_dispatch import (
    allow_direct_sqlite_writes,
    sqlite_writes_bypass_queue,
)
from interfaces.api.v1.analyst.foreshadow_ledger import _run_sync
from interfaces.api.v1.audit.macro_refactor import scan_breakpoints


class _RecoveryDb:
    def __init__(self):
        self.conn = sqlite3.connect(":memory:")
        self.conn.row_factory = sqlite3.Row
        self.conn.executescript(
            """
            CREATE TABLE novels (
                id TEXT PRIMARY KEY,
                current_stage TEXT DEFAULT 'writing',
                autopilot_status TEXT DEFAULT 'running'
            );
            CREATE TABLE chapters (
                id TEXT PRIMARY KEY,
                novel_id TEXT NOT NULL,
                number INTEGER NOT NULL,
                status TEXT DEFAULT 'draft',
                content TEXT DEFAULT '',
                outline TEXT DEFAULT '',
                word_count INTEGER DEFAULT 0,
                updated_at TEXT DEFAULT CURRENT_TIMESTAMP,
                UNIQUE(novel_id, number)
            );
            CREATE TABLE story_nodes (
                id TEXT PRIMARY KEY,
                novel_id TEXT NOT NULL,
                number INTEGER NOT NULL,
                node_type TEXT NOT NULL,
                outline TEXT DEFAULT '',
                metadata TEXT DEFAULT '{}',
                updated_at TEXT DEFAULT CURRENT_TIMESTAMP
            );
            CREATE TABLE ai_invocation_sessions (
                id TEXT PRIMARY KEY,
                operation TEXT,
                status TEXT,
                context_json TEXT DEFAULT '{}',
                metadata_json TEXT DEFAULT '{}',
                updated_at TEXT DEFAULT CURRENT_TIMESTAMP
            );
            CREATE TABLE variable_values (
                id TEXT PRIMARY KEY,
                variable_key TEXT NOT NULL,
                scope_level TEXT NOT NULL DEFAULT 'global',
                scope_key TEXT NOT NULL DEFAULT 'global',
                value_json TEXT NOT NULL,
                value_hash TEXT NOT NULL DEFAULT '',
                version_number INTEGER NOT NULL DEFAULT 1,
                is_current INTEGER NOT NULL DEFAULT 1,
                source_session_id TEXT NOT NULL DEFAULT '',
                source_attempt_id TEXT NOT NULL DEFAULT '',
                source_trace_id TEXT NOT NULL DEFAULT '',
                source_node_key TEXT NOT NULL DEFAULT '',
                created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                metadata_json TEXT NOT NULL DEFAULT '{}'
            );
            """
        )

    def execute(self, sql, params=()):
        return self.conn.execute(sql, params)

    def fetch_one(self, sql, params=()):
        row = self.conn.execute(sql, params).fetchone()
        return dict(row) if row else None

    def fetch_all(self, sql, params=()):
        return [dict(row) for row in self.conn.execute(sql, params).fetchall()]

    def commit(self):
        self.conn.commit()


def test_daemon_tick_does_not_wipe_draft_chapter_in_writing():
    db = _RecoveryDb()
    db.execute(
        "INSERT INTO novels (id, current_stage, autopilot_status) VALUES ('n1', 'writing', 'running')"
    )
    db.execute(
        "INSERT INTO chapters (id, novel_id, number, status, content) VALUES ('c1', 'n1', 1, 'draft', '手工精修草稿')"
    )
    novel = SimpleNamespace(
        novel_id=SimpleNamespace(value="n1"),
        current_stage=SimpleNamespace(value="writing"),
        autopilot_status=SimpleNamespace(value="running"),
    )

    policy = AutopilotRecoveryPolicy(db, story_pipeline_writing_enabled=True)
    tick_decision = policy.decide_on_daemon_tick(novel)
    assert tick_decision.discard_transient_generation is False

    start_decision = policy.decide_on_start("n1")
    assert start_decision.discard_transient_generation is True


def test_interrupted_audit_review_maps_to_auditing():
    db = _RecoveryDb()
    db.execute(
        "INSERT INTO novels (id, current_stage, autopilot_status) VALUES ('n1', 'paused_for_review', 'stopped')"
    )
    db.execute(
        """
        INSERT INTO ai_invocation_sessions (id, operation, status, context_json, metadata_json)
        VALUES ('s1', 'autopilot.chapter.audit', 'completed', '{"novel_id":"n1"}', '{}')
        """
    )
    decision = AutopilotRecoveryPolicy(db).decide_on_start("n1")
    assert decision.next_stage == "auditing"


def test_merge_status_does_not_revert_terminal_stopped_or_error():
    host = object.__new__(DaemonHostMixin)
    host._read_autopilot_status_ephemeral = lambda _id: AutopilotStatus.RUNNING

    novel_stopped = SimpleNamespace(novel_id=SimpleNamespace(value="n1"), autopilot_status=AutopilotStatus.STOPPED)
    host._merge_autopilot_status_from_db(novel_stopped)
    assert novel_stopped.autopilot_status == AutopilotStatus.STOPPED

    novel_error = SimpleNamespace(novel_id=SimpleNamespace(value="n1"), autopilot_status=AutopilotStatus.ERROR)
    host._merge_autopilot_status_from_db(novel_error)
    assert novel_error.autopilot_status == AutopilotStatus.ERROR

    host._read_autopilot_status_ephemeral = lambda _id: AutopilotStatus.STOPPED
    novel_running = SimpleNamespace(novel_id=SimpleNamespace(value="n1"), autopilot_status=AutopilotStatus.RUNNING)
    host._merge_autopilot_status_from_db(novel_running)
    assert novel_running.autopilot_status == AutopilotStatus.STOPPED


@pytest.mark.asyncio
async def test_story_structure_create_node_is_idempotent():
    class _MemRepo:
        def __init__(self):
            self.nodes = []

        async def get_by_novel(self, novel_id):
            return [n for n in self.nodes if n.novel_id == novel_id]

        async def save(self, node):
            self.nodes.append(node)
            return node

        async def update(self, node):
            for i, n in enumerate(self.nodes):
                if n.id == node.id:
                    self.nodes[i] = node
                    break
            return node

    repo = _MemRepo()
    svc = StoryStructureService(repo)
    vol1 = await svc.create_node("n1", "volume", 1, "第一卷", parent_id=None, description="旧")
    vol1_again = await svc.create_node("n1", "volume", 1, "第一卷·修订", parent_id=None, description="新")
    vol2 = await svc.create_node("n1", "volume", 2, "第二卷", parent_id=None)

    assert vol1["id"] == vol1_again["id"]
    assert vol1_again["title"] == "第一卷·修订"
    assert vol2["order_index"] == 1
    assert len(repo.nodes) == 2


def test_truncate_t0_slots_zeroes_slots_after_cutoff():
    slots = {
        "a": ContextSlot(name="a", tier=PriorityTier.T0_CRITICAL, content="1234", tokens=60),
        "b": ContextSlot(name="b", tier=PriorityTier.T0_CRITICAL, content="5678", tokens=60),
        "c": ContextSlot(name="c", tier=PriorityTier.T0_CRITICAL, content="9012", tokens=60),
    }
    used = truncate_t0_slots(slots, 100, chars_per_token_zh=1.0)
    assert used == 100
    assert slots["b"].tokens == 40
    assert slots["c"].content == ""
    assert slots["c"].tokens == 0


def test_variable_projection_handles_legacy_shapes_and_skips_empty_headings():
    assert _worldbuilding_context({"content": "世界规则正文"}) == "世界规则正文"
    assert _worldbuilding_context({"core_rules": {"power_system": ""}}) == ""
    assert _locations_brief({"list": "雾港、旧钟楼"}) == "雾港、旧钟楼"
    assert _characters_brief(["林烬", {"name": "沈夜", "role": "主角"}]) == "- 林烬\n- 沈夜: 主角"
    assert "声线" not in _character_card({"name": "甲", "voice_profile": {"tone": ""}})


def test_sqlite_writes_bypass_queue_is_context_local(monkeypatch):
    from infrastructure.persistence.database import write_dispatch

    monkeypatch.setattr(
        write_dispatch.SQLiteWriteEnvironmentSettings,
        "from_env",
        classmethod(lambda cls: SimpleNamespace(direct_writes=False)),
    )
    other_thread_seen = []

    def _worker():
        other_thread_seen.append(allow_direct_sqlite_writes())

    with sqlite_writes_bypass_queue():
        assert allow_direct_sqlite_writes() is True
        t = threading.Thread(target=_worker)
        t.start()
        t.join()

    assert other_thread_seen == [False]
    assert allow_direct_sqlite_writes() is False


def test_query_service_reports_real_max_auto_chapters():
    state = NovelState(
        novel_id="n1",
        title="书",
        autopilot_status="running",
        current_stage="writing",
        current_act=1,
        current_chapter_in_act=1,
        current_beat_index=0,
        current_auto_chapters=0,
        target_chapters=50,
        target_words_per_chapter=2500,
        consecutive_error_count=0,
        last_chapter_tension=0.0,
        auto_approve_mode=True,
        needs_review=False,
        max_auto_chapters=3,
    )

    class _FakeShared:
        def get_novel_state(self, _id):
            return state

        def get_raw_state(self, _id):
            return {"max_auto_chapters": 5, "target_chapters": 50}

        def get_chapters(self, _id):
            return []

        def is_daemon_alive(self):
            return True

        def get_daemon_heartbeat(self):
            return time.time()

    qs = QueryService(_FakeShared())
    assert qs.get_novel_status("n1").max_auto_chapters == 3
    assert qs._build_status_from_raw("n1", {"max_auto_chapters": 5, "target_chapters": 50}).max_auto_chapters == 5


@pytest.mark.asyncio
async def test_scan_breakpoints_accepts_optional_trait():
    res = await scan_breakpoints("n1", trait=None, conflict_tags=None, scanner=None)
    assert res == []


@pytest.mark.asyncio
async def test_foreshadow_run_sync_maps_timeout_to_503():
    def _slow():
        time.sleep(0.2)

    with pytest.raises(HTTPException) as exc_info:
        await _run_sync(_slow, timeout=0.02)
    assert exc_info.value.status_code == 503


def test_cliche_scanner_deduplicates_overlapping_spans():
    from application.audit.services.cliche_scanner import ClicheScanner

    scanner = ClicheScanner(use_enhanced=True)
    text = "他嘴角勾起一笑，如同闪电一般掠过，生理性泪水滑落，眼中闪过一丝寒意。"
    hits = scanner.scan_cliches(text)

    for i in range(len(hits)):
        for j in range(i + 1, len(hits)):
            assert hits[j].start >= hits[i].end, f"Overlapping hits: {hits[i]} vs {hits[j]}"
    assert any("嘴角" in h.text for h in hits)
    assert any("如同" in h.text for h in hits)
    assert any("生理性" in h.text for h in hits)


def test_anti_ai_thresholds_match_0_100_scale():
    from application.audit.services.anti_ai_audit import AntiAIAuditor
    from application.audit.services.anti_ai_metrics import AntiAIMetricsService

    auditor = AntiAIAuditor()
    clean = "".join(
        f"第{i}更鼓响，他推开旧木门，把账册压在编号{i}的黑铁镇纸下，灯芯噼啪响了一声。"
        for i in range(60)
    )
    mild_dashes = clean + "——" * 3
    slopped = (
        "他嘴角勾起一笑，眼神冰冷，倒吸一口凉气，如同闪电一般冲出。"
        "声音比冰更冰冷，不容置疑，生理性泪水滑落。"
    ) * 5

    r_clean = auditor.scan_chapter("1", clean)
    r_mild = auditor.scan_chapter("2", mild_dashes)
    r_slop = auditor.scan_chapter("3", slopped)

    assert r_clean.metrics.overall_assessment == "纯净"
    assert r_mild.metrics.overall_assessment in ("纯净", "轻微")
    assert r_slop.metrics.overall_assessment == "严重"

    metrics_svc = AntiAIMetricsService()
    snap = metrics_svc.compute_snapshot("2", 2, mild_dashes, r_mild.hits)
    assert snap.assessment == r_mild.metrics.overall_assessment


@pytest.mark.asyncio
async def test_val_cliche_node_runs_real_scanner():
    from application.engine.dag.nodes.validation_nodes import AntiAINode

    node = AntiAINode()
    slop = "他眼中闪过一丝寒意，嘴角勾起一笑，倒吸一口凉气，如同闪电一般冲出。" * 4
    res = await node.execute({"content": slop}, {})
    assert res.status.value == "success"
    assert res.outputs["severity_score"] > 0.0
    assert len(res.outputs["hits"]) > 0


def test_estimate_tokens_does_not_double_weight_ratios():
    from application.engine.services.context_budget_allocator import ContextBudgetAllocator

    alloc = ContextBudgetAllocator()
    mixed = "林" * 500 + "a" * 500
    expected = int(500 / 1.5 + 500 / 4.0 + 0.5)
    assert alloc.estimate_tokens(mixed) == expected


def test_estimate_total_chapters_prefers_novel_target_over_chapter_count_heuristic():
    from application.engine.services.context_lifecycle import estimate_total_chapters

    class _StructRepo:
        def get_by_novel_sync(self, _novel_id):
            return [
                SimpleNamespace(
                    node_type=SimpleNamespace(value="chapter"),
                    chapter_end=None,
                    suggested_chapter_count=None,
                    number=3,
                )
            ]

    class _NovelRepo:
        def get_by_id(self, _novel_id):
            return SimpleNamespace(target_chapters=100)

    assert estimate_total_chapters(_StructRepo(), "n1", novel_repository=_NovelRepo()) == 100
    assert estimate_total_chapters(_StructRepo(), "n1") == 13


@pytest.mark.asyncio
async def test_foreshadow_ledger_preserves_resolve_window_and_importance():
    from domain.novel.entities.foreshadowing_registry import ForeshadowingRegistry
    from domain.novel.value_objects.foreshadowing import (
        Foreshadowing,
        ForeshadowingStatus,
        ImportanceLevel,
    )
    from domain.novel.value_objects.novel_id import NovelId
    from interfaces.api.v1.analyst.foreshadow_ledger import list_subtext_entries

    reg = ForeshadowingRegistry(id="r1", novel_id=NovelId("n1"))
    reg.register(
        Foreshadowing(
            id="f1",
            planted_in_chapter=1,
            description="碎木牌伏笔",
            importance=ImportanceLevel.CRITICAL,
            status=ForeshadowingStatus.PLANTED,
            suggested_resolve_chapter=7,
        )
    )

    class _FakeRepo:
        def get_by_novel_id(self, _nid):
            return reg

    res = await list_subtext_entries("n1", status=None, repo=_FakeRepo())
    assert len(res) == 1
    assert res[0].suggested_resolve_chapter == 7
    assert res[0].resolve_chapter_window == 6
    assert res[0].importance == "critical"


def test_fuzzy_match_foreshadow_rejects_stopchar_noise():
    from application.world.services.chapter_narrative_sync import _fuzzy_match_foreshadow

    items = [
        SimpleNamespace(id="f1", description="周守拙手里那块没有署名的黑木牌是什么"),
        SimpleNamespace(id="f2", description="城门值守人为何在子时换了一套铜印"),
    ]
    assert _fuzzy_match_foreshadow("这是一个不能说的秘密的开始", items) is None
    matched = _fuzzy_match_foreshadow("黑木牌没有署名到底是谁给的", items)
    assert matched is not None and matched.id == "f1"


def test_persist_foreshadow_blocks_same_chapter_consume_and_dedups():
    from application.world.services.chapter_narrative_sync import (
        persist_bundle_triples_and_foreshadows,
    )
    from domain.novel.entities.foreshadowing_registry import ForeshadowingRegistry
    from domain.novel.value_objects.foreshadowing import ForeshadowingStatus
    from domain.novel.value_objects.novel_id import NovelId

    reg = ForeshadowingRegistry(id="r1", novel_id=NovelId("n1"))

    class _FakeFshRepo:
        def get_by_novel_id(self, _nid):
            return reg

        def save(self, updated):
            nonlocal reg
            reg = updated

    bundle = {
        "foreshadow_hints": [
            {"data": {"description": "周守拙袖中的残破账册", "importance": "high", "suggested_resolve_offset": 4}},
            {"data": {"description": "周守拙袖中的残破账册", "importance": "high", "suggested_resolve_offset": 4}},
        ],
        "consumed_foreshadows": ["周守拙袖中的残破账册"],
    }
    persist_bundle_triples_and_foreshadows("n1", 3, bundle, None, _FakeFshRepo())
    assert len(reg.foreshadowings) == 1
    assert reg.foreshadowings[0].status == ForeshadowingStatus.PLANTED

    # Chapter 4 can validly consume a foreshadow planted in chapter 3
    persist_bundle_triples_and_foreshadows(
        "n1", 4, {"consumed_foreshadows": ["周守拙袖中的残破账册"]}, None, _FakeFshRepo()
    )
    assert reg.foreshadowings[0].status == ForeshadowingStatus.RESOLVED
    assert reg.foreshadowings[0].resolved_in_chapter == 4


def test_anti_ai_auditor_detects_duplicate_dialogue_and_sentence():
    from application.audit.services.anti_ai_audit import AntiAIAuditor

    text = (
        "掌柜低头核对账簿，说：“是。”\n"
        "窗棂上的雨滴顺着木纹慢慢滑落进青石缝隙里。\n"
        "吏员按住印泥，冷声道：“编号无误，印已补。”\n"
        "众人沉默片刻，答：“是。”\n"
        "窗棂上的雨滴顺着木纹慢慢滑落进青石缝隙里。\n"
        "临走前吏员又重复了一句：“编号无误，印已补。”"
    )
    report = AntiAIAuditor().scan_chapter("ch3", text)
    rep_hits = [h for h in report.hits if h.category == "重复"]
    patterns = [h.pattern for h in rep_hits]
    assert "重复台词" in patterns
    assert "重复句式" in patterns
    assert all("“是。”" not in h.text for h in rep_hits)
    assert any("重复台词/句式" in r for r in report.recommendations)


@pytest.mark.asyncio
async def test_auto_approve_unblocks_on_failed_invocation(monkeypatch):
    from domain.novel.entities.novel import AutopilotStatus, NovelStage
    from engine.runtime import novel_lifecycle

    updates = []
    saved = []

    class _Host:
        circuit_breaker = None

        def _is_still_running(self, _novel):
            return True

        def _update_shared_state(self, nid, **kw):
            updates.append((nid, kw))

        def _save_novel_state(self, novel):
            saved.append((novel.autopilot_status, novel.current_stage))

        def _merge_autopilot_status_from_db(self, _novel):
            pass

    novel = SimpleNamespace(
        novel_id=SimpleNamespace(value="n_deadlock"),
        current_stage=NovelStage.PAUSED_FOR_REVIEW,
        autopilot_status=AutopilotStatus.RUNNING,
        auto_approve_mode=True,
        consecutive_error_count=0,
    )
    monkeypatch.setattr(
        novel_lifecycle,
        "_active_invocation_state",
        lambda _nid: {
            "has_active_invocation": True,
            "active_invocation_status": "failed",
            "active_invocation_session_id": "sess_fail",
        },
    )
    await novel_lifecycle.process_novel(_Host(), novel)
    assert novel.autopilot_status == AutopilotStatus.STOPPED
    cleared = [kw for _nid, kw in updates if "has_active_invocation" in kw]
    assert cleared and cleared[-1]["has_active_invocation"] is False
    assert cleared[-1]["autopilot_pause_reason"] == "invocation_failed"
    assert saved and saved[-1][0] == AutopilotStatus.STOPPED


@pytest.mark.asyncio
async def test_start_autopilot_batch_chapters_and_legacy_delta(monkeypatch):
    from interfaces.api.v1.engine import autopilot_routes

    captured = {}

    class _FakeConn:
        def execute(self, _sql, _params=()):
            return SimpleNamespace(fetchone=lambda: (3,))

        def close(self):
            pass

    monkeypatch.setattr(
        autopilot_routes,
        "_open_sqlite_diagnostic_connection",
        lambda _path: _FakeConn(),
    )
    monkeypatch.setattr(
        autopilot_routes,
        "_get_shared_state_for_novel",
        lambda _nid: {
            "_updated_at": 1,
            "current_stage": "writing",
            "target_chapters": 100,
            "target_words_per_chapter": 2500,
            "_cached_completed_chapters": 0,
        },
    )

    def _fake_persist(nid, *, max_auto_chapters, target_chapters, target_words_per_chapter):
        captured["max_auto_chapters"] = max_auto_chapters
        captured["target_chapters"] = target_chapters
        return {"decision": None, "run_epoch": 2}

    monkeypatch.setattr(autopilot_routes, "_persist_autopilot_running_sync", _fake_persist)

    res1 = await autopilot_routes.start_autopilot(
        "n1", autopilot_routes.StartRequest(batch_chapters=5)
    )
    assert res1["max_auto_chapters"] == 8
    assert captured["max_auto_chapters"] == 8

    res2 = await autopilot_routes.start_autopilot(
        "n1", autopilot_routes.StartRequest(max_auto_chapters=2)
    )
    assert res2["max_auto_chapters"] == 5
    assert captured["max_auto_chapters"] == 5

    res3 = await autopilot_routes.start_autopilot(
        "n1", autopilot_routes.StartRequest(max_auto_chapters=120)
    )
    assert res3["max_auto_chapters"] == 120
    assert captured["max_auto_chapters"] == 120

    def _failing_persist(nid, *, max_auto_chapters, target_chapters, target_words_per_chapter):
        raise RuntimeError("database is locked")

    monkeypatch.setattr(autopilot_routes, "_persist_autopilot_running_sync", _failing_persist)
    with pytest.raises(HTTPException) as exc_info:
        await autopilot_routes.start_autopilot(
            "n1", autopilot_routes.StartRequest(batch_chapters=1)
        )
    assert exc_info.value.status_code == 503


def test_chapter_bridge_skips_save_when_novel_deleted(tmp_path, monkeypatch):
    from application.engine.services import chapter_bridge_service
    from infrastructure.persistence.database import connection

    db_file = str(tmp_path / "bridge_race.db")
    db = sqlite3.connect(db_file)
    db.execute("CREATE TABLE novels (id TEXT PRIMARY KEY)")
    db.execute("INSERT INTO novels (id) VALUES ('alive_novel')")
    db.commit()
    db.close()

    class _WrapDb:
        def __init__(self, path):
            self.conn = sqlite3.connect(path)
            self.conn.row_factory = sqlite3.Row

        def execute(self, sql, params=()):
            return self.conn.execute(sql, params)

        def fetch_one(self, sql, params=()):
            r = self.conn.execute(sql, params).fetchone()
            return dict(r) if r else None

        def commit(self):
            self.conn.commit()

    wrapped = _WrapDb(db_file)
    monkeypatch.setattr(connection, "get_database", lambda _p=None: wrapped)

    svc = chapter_bridge_service.ChapterBridgeService(llm_service=None, db_path=db_file)
    b_deleted = chapter_bridge_service.ChapterBridge(chapter_number=1, suspense_hook="晚写")
    b_alive = chapter_bridge_service.ChapterBridge(chapter_number=1, suspense_hook="保留")
    svc._save_bridge("deleted_novel", 1, b_deleted)
    svc._save_bridge("alive_novel", 1, b_alive)

    assert svc.get_bridge("deleted_novel", 1) is None
    assert svc.get_bridge("alive_novel", 1).suspense_hook == "保留"


def test_bible_repo_prevents_cross_novel_pk_collision(tmp_path):
    from domain.bible.entities.bible import (
        Bible,
        Character,
        Location,
        StyleNote,
        TimelineNote,
        WorldSetting,
    )
    from domain.bible.value_objects.character_id import CharacterId
    from domain.novel.value_objects.novel_id import NovelId
    from infrastructure.persistence.database.sqlite_bible_repository import (
        SqliteBibleRepository,
    )

    conn = sqlite3.connect(str(tmp_path / "bible_pk.db"))
    conn.row_factory = sqlite3.Row
    conn.executescript(
        """
        CREATE TABLE bibles (id TEXT PRIMARY KEY, novel_id TEXT NOT NULL, schema_version INTEGER, extensions TEXT, created_at TEXT, updated_at TEXT);
        CREATE TABLE unified_characters (
            id TEXT PRIMARY KEY, novel_id TEXT NOT NULL, name TEXT, description TEXT,
            public_profile TEXT, hidden_profile TEXT, reveal_chapter INTEGER,
            gender TEXT, age TEXT, appearance TEXT, personality TEXT, background TEXT,
            core_motivation TEXT, inner_lack TEXT, role TEXT, verbal_tic TEXT,
            idle_behavior TEXT, voice_style TEXT, sentence_pattern TEXT, speech_tempo TEXT,
            core_belief TEXT, moral_taboos_json TEXT, active_wounds_json TEXT,
            mental_state TEXT, mental_state_reason TEXT, emotional_arc_json TEXT,
            current_state_summary TEXT, last_updated_chapter INTEGER,
            created_at TEXT, updated_at TEXT
        );
        CREATE TABLE bible_world_settings (id TEXT PRIMARY KEY, novel_id TEXT NOT NULL, name TEXT, description TEXT, setting_type TEXT, created_at TEXT, updated_at TEXT);
        CREATE TABLE bible_locations (id TEXT PRIMARY KEY, novel_id TEXT NOT NULL, name TEXT, description TEXT, location_type TEXT, parent_id TEXT, created_at TEXT, updated_at TEXT);
        CREATE TABLE bible_timeline_notes (id TEXT PRIMARY KEY, novel_id TEXT NOT NULL, event TEXT, time_point TEXT, description TEXT, sort_order INTEGER, created_at TEXT, updated_at TEXT);
        CREATE TABLE bible_style_notes (id TEXT PRIMARY KEY, novel_id TEXT NOT NULL, category TEXT, content TEXT, created_at TEXT, updated_at TEXT);
        """
    )

    class _DbWrap:
        def get_connection(self):
            return conn

        def execute(self, sql, params=()):
            return conn.execute(sql, params)

        def fetch_one(self, sql, params=()):
            r = conn.execute(sql, params).fetchone()
            return dict(r) if r else None

        def fetch_all(self, sql, params=()):
            return [dict(r) for r in conn.execute(sql, params).fetchall()]

    repo = SqliteBibleRepository(_DbWrap())
    for nid, cname in [("book_a", "甲"), ("book_b", "乙")]:
        b = Bible(id=f"bible_{nid}", novel_id=NovelId(nid))
        b.add_character(Character(id=CharacterId("char_1"), name=cname, description="d", role="主角"))
        b.add_world_setting(WorldSetting(id="ws_1", name=f"{cname}规则", description="d", setting_type="rule"))
        b.add_location(Location(id="loc_1", name=f"{cname}厅", description="d", location_type="building"))
        b.add_timeline_note(TimelineNote(id="tl_1", event=f"{cname}事", time_point="T1", description="d"))
        b.add_style_note(StyleNote(id="st_1", category="style", content=f"{cname}文风"))
        repo.save(b)

    assert conn.execute("SELECT name FROM unified_characters WHERE novel_id='book_a'").fetchone()[0] == "甲"
    assert conn.execute("SELECT name FROM unified_characters WHERE novel_id='book_b'").fetchone()[0] == "乙"
    assert conn.execute("SELECT COUNT(*) FROM bible_style_notes").fetchone()[0] == 2
    assert conn.execute("SELECT COUNT(*) FROM bible_locations").fetchone()[0] == 2
    conn.close()


def test_anti_ai_audit_repo_commits_insert_and_update(tmp_path):
    from infrastructure.persistence.database.sqlite_anti_ai_audit_repository import (
        SqliteAntiAiAuditRepository,
    )

    db_file = str(tmp_path / "audit_commit.db")
    setup = sqlite3.connect(db_file)
    setup.execute(
        """
        CREATE TABLE anti_ai_audits (
            audit_id TEXT PRIMARY KEY, novel_id TEXT, chapter_number INTEGER,
            total_hits INTEGER, critical_hits INTEGER, warning_hits INTEGER, info_hits INTEGER,
            severity_score REAL, overall_assessment TEXT, hit_density REAL, critical_density REAL,
            category_distribution TEXT, top_patterns TEXT, recommendations TEXT,
            improvement_suggestions TEXT, hits_detail TEXT, created_at TEXT
        )
        """
    )
    setup.commit()
    setup.close()

    writer = sqlite3.connect(db_file)
    writer.row_factory = sqlite3.Row

    class _W:
        def execute(self, sql, params=()):
            return writer.execute(sql, params)

        def fetch_one(self, sql, params=()):
            r = writer.execute(sql, params).fetchone()
            return dict(r) if r else None

        def commit(self):
            writer.commit()

    repo = SqliteAntiAiAuditRepository(_W())
    repo.upsert("n1", 1, 2, 0, 2, 0, 12.0, "轻微")
    # Verify visibility from an independent connection (proves commit() actually ran!)
    reader = sqlite3.connect(db_file)
    assert reader.execute("SELECT total_hits FROM anti_ai_audits WHERE novel_id='n1' AND chapter_number=1").fetchone()[0] == 2
    repo.upsert("n1", 1, 5, 1, 3, 1, 25.0, "中等")
    assert reader.execute("SELECT total_hits FROM anti_ai_audits WHERE novel_id='n1' AND chapter_number=1").fetchone()[0] == 5
    writer.close()
    reader.close()


def test_query_service_calibrates_status_and_triples_from_db(tmp_path, monkeypatch):
    from pathlib import Path
    from application.engine.services import query_service as qs_mod
    from application.engine.services.shared_state_repository import SharedStateRepository
    from infrastructure.persistence.database import connection
    from infrastructure.persistence.database.connection import get_database

    db_file = str(tmp_path / "qs_cal.db")
    schema_sql = (Path(__file__).resolve().parents[2] / "infrastructure/persistence/database/schema.sql").read_text(encoding="utf-8")
    setup = sqlite3.connect(db_file)
    setup.executescript(schema_sql)
    setup.execute(
        "INSERT INTO novels (id, title, slug, target_chapters, autopilot_status, current_stage) VALUES (?, ?, ?, ?, ?, ?)",
        ("n_qs", "灰塔抄梦录", "huitachao", 12, "stopped", "writing"),
    )
    setup.execute(
        "INSERT INTO chapters (id, novel_id, number, title, content, status) VALUES (?, ?, ?, ?, ?, ?)",
        ("c1", "n_qs", 1, "Ch1", "甲" * 100, "completed"),
    )
    setup.execute(
        "INSERT INTO chapters (id, novel_id, number, title, content, status) VALUES (?, ?, ?, ?, ?, ?)",
        ("c2", "n_qs", 2, "Ch2", "乙" * 200, "completed"),
    )
    setup.execute(
        "INSERT INTO triples (id, novel_id, subject, predicate, object, chapter_number, entity_type, confidence, source_type) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
        ("t1", "n_qs", "顾砚", "敌对", "陆承渊", 1, "character", 0.8, "manual"),
    )
    setup.commit()
    setup.close()

    monkeypatch.setattr("application.paths.get_db_path", lambda: db_file)
    monkeypatch.setattr(connection, "_db_instance", None)
    _ = get_database(db_file)

    class _FakeShared:
        def get_novel_state(self, _nid):
            return None

        def get_raw_state(self, _nid):
            return {
                "novel_id": "n_qs",
                "title": "",
                "autopilot_status": "stopped",
                "current_stage": "writing",
                "target_chapters": 12,
                "target_words_per_chapter": 2200,
                "_cached_completed_chapters": 0,
                "_cached_total_words": 0,
            }

        def get_chapters(self, _nid):
            return []

        def get_triples(self, _nid):
            return []

        def is_daemon_alive(self):
            return True

        def get_daemon_heartbeat(self):
            return 1.0

    svc = qs_mod.QueryService(shared_state=_FakeShared())
    st = svc.get_novel_status("n_qs")
    assert st is not None
    assert st.title == "灰塔抄梦录"
    assert st.completed_chapters == 2
    assert st.total_words == 300
    assert st.current_chapter_number == 2

    triples = svc.get_triples("n_qs")
    assert len(triples) == 1
    assert triples[0]["subject"] == "顾砚"
    assert triples[0]["object"] == "陆承渊"
    assert triples[0]["predicate"] == "敌对"


def test_action_extractor_rejects_body_parts_and_action_phrases():
    from application.evolution.services.action_extractor import EvolutionActionExtractor

    assert EvolutionActionExtractor._infer_location("他按在册角不动，灯火微晃。") == ""
    assert EvolutionActionExtractor._infer_location("他把灯牌拍在顾砚掌心里。") == ""
    assert EvolutionActionExtractor._infer_location("印泥浮在纸面上，没有咬痕。") == ""
    assert EvolutionActionExtractor._infer_location("物证在灯下换了个位置。") == ""
    assert EvolutionActionExtractor._infer_location("他回到灰塔第七层抄梦库中，合上门。") == "灰塔第七层抄梦库"


def test_cast_service_and_triple_sync_filter_non_person_entities(tmp_path):
    from application.world.services.cast_service import CastService
    from application.world.services.chapter_narrative_sync import persist_bundle_triples_and_foreshadows

    saved = []

    class _FakeKr:
        def save_triple(self, novel_id, row):
            saved.append((novel_id, row))

    class _FakeTripleRepo:
        _kr = _FakeKr()

    persist_bundle_triples_and_foreshadows(
        "n1",
        1,
        {
            "relation_triples": [
                {"data": {"subject": "顾砚", "predicate": "持有", "object": "印缝中挑出的陈年灯芯灰"}},
            ]
        },
        _FakeTripleRepo(),
        None,
    )
    assert len(saved) == 1
    assert saved[0][1]["entity_type"] != "character"

    svc = CastService(storage_root=tmp_path)
    chars = svc._extract_characters_from_facts(
        [
            {"subject": "顾砚", "predicate": "认识", "object": "陆承渊", "entity_type": "character"},
            {"subject": "禁名（不得书写、只记已销）", "predicate": "是", "object": "规则", "entity_type": "character"},
            {"subject": "签有“中平甲七子九零三”旧印的那页梦录", "predicate": "藏于", "object": "印缝中挑出的陈年灯芯灰", "entity_type": "character"},
        ]
    )
    names = [c.name for c in chars]
    assert "顾砚" in names and "陆承渊" in names
    assert all("禁名" not in n and "灯芯灰" not in n and "梦录" not in n for n in names)


def test_anti_ai_auditor_does_not_flag_webnovel_short_paragraphs():
    from application.audit.services.anti_ai_audit import AntiAIAuditor

    short_lines = [f"他停步看了看第{i}页纸上的印痕。" for i in range(18)]
    short_lines.append("顾砚翻过封面，灯焰微微一晃，青矾气息混在潮湿的松烟墨里慢慢散开，照亮了案角那枚干裂的旧印。")
    report = AntiAIAuditor().scan_chapter("ch_short", "\n".join(short_lines))
    assert not any(h.category == "节奏" and "断句体" in h.pattern for h in report.hits)
