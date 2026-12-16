# domain/ai/value_objects/prompt.py
from dataclasses import dataclass
from typing import List, Dict, Any


@dataclass(frozen=True)
class Prompt:
    """提示词值对象（支持无损前缀缓存边界元数据）"""
    system: str
    user: str
    user_cache_prefix: str = ""
    cache_key: str = ""

    def split_user_blocks(self) -> tuple[str, str]:
        """按声明的前缀边界切分 user 文本，保证拼接后与原提示词逐字符一致。"""
        prefix = self.user_cache_prefix or ""
        if prefix and self.user.startswith(prefix):
            return prefix, self.user[len(prefix):]
        return "", self.user

    @classmethod
    def with_shared_prefix(
        cls,
        *,
        system: str,
        shared_prefix: str,
        suffix: str,
        cache_key: str = "",
    ) -> "Prompt":
        """构造带显式共享前缀与后缀任务指令的无损 Prompt。"""
        clean_prefix = (shared_prefix or "").strip()
        clean_suffix = (suffix or "").strip()
        if not clean_prefix:
            return cls(system=system, user=clean_suffix, user_cache_prefix="", cache_key=cache_key)
        if not clean_suffix:
            return cls(system=system, user=clean_prefix, user_cache_prefix=clean_prefix, cache_key=cache_key)
        combined = f"{clean_prefix}\n\n{clean_suffix}"
        return cls(
            system=system,
            user=combined,
            user_cache_prefix=clean_prefix,
            cache_key=cache_key,
        )

    def __post_init__(self):
        if not self.user or not self.user.strip():
            raise ValueError("User message cannot be empty")
        if not self.system or not self.system.strip():
            raise ValueError("System message cannot be empty")

    def to_messages(self) -> List[Dict[str, Any]]:
        """转换为消息列表格式"""
        messages = []
        if self.system:
            messages.append({"role": "system", "content": self.system})
        messages.append({"role": "user", "content": self.user})
        return messages
