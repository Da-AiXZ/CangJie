"""Environment-backed streaming runtime configuration."""
from __future__ import annotations

import os
from dataclasses import dataclass


def _env_flag(name: str, default: str = "") -> bool:
    return (os.getenv(name, default) or "").strip().lower() in {"1", "true", "yes"}


def enable_thread_daemon_fallback() -> None:
    """Record thread-daemon fallback across streaming/persistence/runtime boundaries."""
    os.environ["PLOTPILOT_THREAD_DAEMON"] = "1"


@dataclass(frozen=True)
class StreamingEnvironmentSettings:
    """Typed view of streaming runtime flags."""

    verbose_chunks: bool = False
    thread_daemon: bool = False

    @classmethod
    def from_env(cls) -> "StreamingEnvironmentSettings":
        return cls(
            verbose_chunks=_env_flag("PLOTPILOT_VERBOSE_STREAMING"),
            thread_daemon=_env_flag("PLOTPILOT_THREAD_DAEMON"),
        )
