from __future__ import annotations

import hashlib
import re
from typing import Any, Dict, List, Optional

from domain.evolution.contracts import ActionType
from domain.evolution.models import EvolutionAction


class EvolutionActionExtractor:
    """First-stage action dispatcher.

    This deterministic adapter consumes chapter text and existing evidence refs.
    Later versions can replace internals with an LLM JSON action extractor while
    keeping the action contract stable.
    """

    def extract(
        self,
        novel_id: str,
        chapter_number: int,
        content: str,
        evidence: Optional[Dict[str, Any]] = None,
    ) -> List[EvolutionAction]:
        text = (content or "").strip()
        if not text:
            return []

        refs = [{"type": "chapter", "novel_id": novel_id, "chapter_number": chapter_number}]
        if evidence:
            refs.append({"type": "aftermath_flags", "payload": evidence})

        actions: List[EvolutionAction] = []
        tail = text[-500:]
        actions.append(
            EvolutionAction(
                action_id=self._aid(novel_id, chapter_number, "scene", tail),
                type=ActionType.SET_SCENE_STATE.value,
                payload={
                    "time_anchor": f"chapter:{chapter_number}",
                    "location": self._infer_location(tail),
                    "unresolved_actions": self._infer_unresolved_actions(tail),
                },
                confidence=0.45,
                source_refs=refs,
            )
        )
        residue = self._infer_emotional_residue(tail)
        if residue:
            actions.append(
                EvolutionAction(
                    action_id=self._aid(novel_id, chapter_number, "residue", residue),
                    type=ActionType.SET_EMOTIONAL_RESIDUE.value,
                    payload={"description": residue},
                    confidence=0.5,
                    source_refs=refs,
                )
            )

        actions.append(
            EvolutionAction(
                action_id=self._aid(novel_id, chapter_number, "complete", str(len(text))),
                type=ActionType.COMPLETE_EVENT.value,
                payload={
                    "event_id": f"chapter:{chapter_number}:saved:{hashlib.sha1(text.encode('utf-8')).hexdigest()[:12]}"
                },
                confidence=1.0,
                source_refs=refs,
            )
        )
        return actions

    @staticmethod
    def _aid(novel_id: str, chapter_number: int, kind: str, value: str) -> str:
        raw = f"{novel_id}:{chapter_number}:{kind}:{value}"
        return hashlib.sha1(raw.encode("utf-8")).hexdigest()

    _NON_LOCATION_TOKENS = (
        "掌心", "手心", "手里", "手中", "指尖", "指缝", "袖口", "袖里", "怀里",
        "心头", "心里", "眼里", "眼中", "眉间", "面上", "脸上", "嘴角", "胸口",
        "纸上", "册角", "书页", "页角", "桌上", "案上", "半空", "不动", "原处",
        "原地", "身上", "脚下", "耳边", "耳畔", "喉间", "喉头", "脑海",
    )
    _LOCATION_SUFFIX_RE = re.compile(r"(库|铺|阁|堂|殿|楼|院|厅|房|室|巷|街|市|桥|门|塔|宫|谷|山|峰|林|河|湖|城|府|庄|寺|观|窟|营|寨|坞|港|站|馆|店|牢|狱|穴|坪|台|廊|岸|船)$")
    _ACTION_BEFORE_ZAI = set("按拍压落搁卡贴塞藏放捏攥记写刻画摔扔抓握搭扶靠坐立停留")

    @classmethod
    def _infer_location(cls, text: str) -> str:
        for match in re.finditer(r"(回到|来到|踏入|走进|步入|位于|处于|在|于)([^，。！？；\n]{2,18}?)(?:里|中|前|后|外|内|。|，|；)", text):
            prep = match.group(1)
            if prep == "在" and match.start() > 0 and text[match.start() - 1] in cls._ACTION_BEFORE_ZAI:
                continue
            cand = match.group(2).strip()
            if not cand or len(cand) < 2:
                continue
            if any(tok in cand for tok in cls._NON_LOCATION_TOKENS):
                continue
            if re.search(r"^[他她它们我你这那]", cand):
                continue
            if not cls._LOCATION_SUFFIX_RE.search(cand):
                continue
            return cand
        return ""

    @staticmethod
    def _infer_unresolved_actions(text: str) -> List[str]:
        if any(mark in text[-80:] for mark in ["？", "?", "拔剑", "冲向", "推开", "正要", "尚未"]):
            return [text[-120:].strip()]
        return []

    @staticmethod
    def _infer_emotional_residue(text: str) -> str:
        cues = ["沉默", "杀机", "戒备", "不信任", "愤怒", "恐惧", "痛苦", "犹豫", "僵住"]
        hits = [cue for cue in cues if cue in text]
        if not hits:
            return ""
        return "章末残留情绪/张力：" + "、".join(hits[:4])
