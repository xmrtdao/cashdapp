# XMRT PPI reference calculation

This folder contains an off-chain reference implementation for the PPI research prototype.

## Calculation

For item i, let p(i,0) be its base-period price, p(i,t) its current-period price, and w(i) its basket weight. The fixed-base weighted geometric index is:

    I(t) = I(0) * exp(sum_i normalized_w(i) * ln(p(i,t) / p(i,0)))

Weights are normalized within the supplied matched basket. The result is floored to the registry's integer fixed-point scale (default 1e8). The benefit calculator mirrors Solidity's basis-point multiplier, floor/cap and integer rounding.

## Input policy

Each matched item needs a stable item_id, base_price, current_price and non-negative weight. Prices must represent the same item and unit basis across periods. Duplicate IDs, non-positive prices, negative weights and zero total weight are rejected. Missing items are not silently imputed.

Basket selection, weights, item replacement, quality adjustment, missing observations, promotions, taxes, shipping, currency conversion, outlier treatment and geographic assignment must be defined in a separately versioned methodology before publishing a real index.

## Run

    python -m unittest -v

No third-party dependencies are required.

## Limitations

This is a calculation reference, not a production data pipeline. It does not scrape retailers, validate receipts, authenticate enumerators, deduplicate merchants, establish source independence or prove observations truthful. A source-set hash commits to evidence; it does not prove accuracy. Publisher signatures prove authorization, not truth.

Before public publication, add documented basket governance, source-quality tiers, duplicate/outlier review, auditable corrections, reproducible raw-data snapshots, privacy controls and independent methodology review. Do not use this prototype for insurance pricing, medical coverage decisions or consumer financial promises.
