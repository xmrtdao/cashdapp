"""Deterministic reference calculations for XMRT PPI (research prototype)."""
from __future__ import annotations
from decimal import Decimal, InvalidOperation, ROUND_FLOOR, localcontext
from typing import Iterable, Mapping, Any

INDEX_SCALE = 100_000_000
BPS = 10_000

class PPIInputError(ValueError):
    """Invalid or incomplete PPI input."""

def _decimal(value: Any, field: str) -> Decimal:
    try:
        result = Decimal(str(value))
    except (InvalidOperation, ValueError, TypeError):
        raise PPIInputError(f"{field} must be a finite decimal") from None
    if not result.is_finite():
        raise PPIInputError(f"{field} must be finite")
    return result

def calculate_geometric_index(observations: Iterable[Mapping[str, Any]], *,
                              base_index: int = INDEX_SCALE, precision: int = 50) -> int:
    """Weighted geometric fixed-base index, floored to INDEX_SCALE integer units.

    Each row requires item_id, base_price, current_price and weight. Missing
    observations must be resolved by a versioned methodology, never silently.
    """
    rows = list(observations)
    if not rows:
        raise PPIInputError("at least one matched item is required")
    if not isinstance(base_index, int) or isinstance(base_index, bool) or base_index <= 0:
        raise PPIInputError("base_index must be a positive integer")
    seen, parsed, total_weight = set(), [], Decimal(0)
    for n, row in enumerate(rows):
        item_id = str(row.get("item_id", "")).strip()
        if not item_id:
            raise PPIInputError(f"row {n}: item_id is required")
        if item_id in seen:
            raise PPIInputError(f"duplicate item_id: {item_id}")
        seen.add(item_id)
        base = _decimal(row.get("base_price"), f"{item_id}.base_price")
        current = _decimal(row.get("current_price"), f"{item_id}.current_price")
        weight = _decimal(row.get("weight"), f"{item_id}.weight")
        if base <= 0 or current <= 0:
            raise PPIInputError(f"{item_id}: prices must be greater than zero")
        if weight < 0:
            raise PPIInputError(f"{item_id}: weight cannot be negative")
        parsed.append((base, current, weight))
        total_weight += weight
    if total_weight <= 0:
        raise PPIInputError("sum of weights must be greater than zero")
    with localcontext() as ctx:
        ctx.prec = precision
        log_change = sum((w / total_weight) * (cur / base).ln()
                         for base, cur, w in parsed)
        value = Decimal(base_index) * log_change.exp()
        return int(value.to_integral_value(rounding=ROUND_FLOOR))

def adjusted_benefit_limit(*, base_limit: int, baseline_index: int, current_index: int,
                           minimum_multiplier_bps: int, maximum_multiplier_bps: int) -> int:
    """Mirror the Solidity calculator's integer floor/cap and rounding."""
    vals = (base_limit, baseline_index, current_index,
            minimum_multiplier_bps, maximum_multiplier_bps)
    if any(not isinstance(v, int) or isinstance(v, bool) for v in vals):
        raise PPIInputError("all calculator inputs must be integers")
    if base_limit <= 0 or baseline_index <= 0 or current_index <= 0:
        raise PPIInputError("limits and indices must be positive")
    if minimum_multiplier_bps < 0 or maximum_multiplier_bps < BPS:
        raise PPIInputError("invalid multiplier bounds")
    if minimum_multiplier_bps > maximum_multiplier_bps:
        raise PPIInputError("minimum multiplier exceeds maximum")
    multiplier = (current_index * BPS) // baseline_index
    multiplier = max(minimum_multiplier_bps, min(multiplier, maximum_multiplier_bps))
    return (base_limit * multiplier) // BPS

def publication_payload(*, basket_id: str, geography_id: str, index_value: int,
                        version: int, observed_at: int, published_at: int, valid_until: int,
                        methodology_hash: str, source_set_hash: str) -> dict[str, Any]:
    """Build JSON-ready fields matching PPIRegistry.Publication (not EIP-712 signing)."""
    for name, value in (("methodology_hash", methodology_hash), ("source_set_hash", source_set_hash)):
        if not isinstance(value, str) or len(value) != 66 or not value.startswith("0x"):
            raise PPIInputError(f"{name} must be a 32-byte 0x-prefixed hex value")
        try:
            bytes.fromhex(value[2:])
        except ValueError:
            raise PPIInputError(f"{name} must be hexadecimal") from None
    if not basket_id or not geography_id:
        raise PPIInputError("basket_id and geography_id are required")
    if not isinstance(index_value, int) or not isinstance(version, int):
        raise PPIInputError("index_value and version must be integers")
    if not (0 < index_value < 2**128 and 0 < version < 2**64):
        raise PPIInputError("index_value/version outside Solidity field range")
    if not all(isinstance(t, int) and 0 < t < 2**64 for t in (observed_at, published_at, valid_until)):
        raise PPIInputError("timestamps outside Solidity field range")
    if not (observed_at <= published_at < valid_until):
        raise PPIInputError("timestamps must satisfy observed_at <= published_at < valid_until")
    return {"basket_id": basket_id, "geography_id": geography_id, "index_value": index_value,
            "version": version, "observed_at": observed_at, "published_at": published_at,
            "valid_until": valid_until, "methodology_hash": methodology_hash.lower(),
            "source_set_hash": source_set_hash.lower()}
