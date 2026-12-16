# domain/ai/value_objects/token_usage.py
from dataclasses import dataclass


@dataclass(frozen=True)
class TokenUsage:
    """Token 使用量值对象（含 KV 缓存命中统计）"""

    input_tokens: int
    output_tokens: int
    cache_read_input_tokens: int = 0
    cache_creation_input_tokens: int = 0

    def __post_init__(self):
        if (
            self.input_tokens < 0
            or self.output_tokens < 0
            or self.cache_read_input_tokens < 0
            or self.cache_creation_input_tokens < 0
        ):
            raise ValueError("Token counts cannot be negative")

    @property
    def total_tokens(self) -> int:
        """总 token 数"""
        return self.input_tokens + self.output_tokens

    @property
    def cache_hit_ratio(self) -> float:
        """KV 缓存读取占比（兼容 OpenAI cached_tokens 与 Anthropic cache_read_input_tokens）。"""
        denom = max(self.input_tokens, self.cache_read_input_tokens)
        if denom <= 0:
            return 0.0
        # 若 cache_read 超过未命中 input_tokens（Anthropic 将 cache_read 与 uncached input_tokens 分别计入），用之和作分母
        if self.cache_read_input_tokens > 0 and (
            self.cache_creation_input_tokens > 0 or self.cache_read_input_tokens > self.input_tokens
        ):
            denom = self.input_tokens + self.cache_read_input_tokens + self.cache_creation_input_tokens
        return min(1.0, self.cache_read_input_tokens / denom) if denom > 0 else 0.0

    def __add__(self, other: 'TokenUsage') -> 'TokenUsage':
        """相加两个 TokenUsage"""
        return TokenUsage(
            input_tokens=self.input_tokens + other.input_tokens,
            output_tokens=self.output_tokens + other.output_tokens,
            cache_read_input_tokens=self.cache_read_input_tokens + other.cache_read_input_tokens,
            cache_creation_input_tokens=self.cache_creation_input_tokens + other.cache_creation_input_tokens,
        )
