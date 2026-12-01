# Backtest research log (2026-12-01)

All tests: XAUUSD, MetaQuotes-Demo data, deposit 10,000 USD, leverage 1:100, MT5 Strategy Tester on macOS.
2025 uses "1 minute OHLC" (real ticks start 2026-01-02); 2026 uses "Every tick based on real ticks" (99% quality).

## 1. Structure logic (defaults otherwise, M15)

| Logic | 2025 | 2026 (real ticks) |
|---|---|---|
| v2 close-beyond-swing (`STRUCT_CLOSE_BOS`) | -5.0%, PF 0.97, DD 31%, 279 trades | -40.8%, PF 0.64, DD 47%, 222 trades |
| Indicator-faithful (`STRUCT_INDICATOR`, new default) | +6.2%, PF 1.19, DD 9%, 77 trades | -2.7%, PF 0.92, DD 17%, 69 trades |

The indicator-faithful port is the single biggest improvement and is now the default.

## 2. Optimization on 2025 only, validation on 2026

Genetic optimization (364 passes, complex criterion) over entry mode, entry level, TP level,
SL buffer, minimum leg, direction, minimum score and break-even.

2025 patterns: limit entry at 0.618-0.66, TP at the -0.618 extension, break-even at 0.5-1R,
score filter >= 45 loses money, top sets long-only.

Out-of-sample (2026, real ticks), all with TP -0.6, SL buffer 0.25 ATR, score 0:

| Set | 2025 (in-sample) | 2026 (out-of-sample) |
|---|---|---|
| A: entry 0.66, leg 3 ATR, BE 1R, long only | +27.3%, PF 2.04 | -15.8%, PF 0.40, DD 25% |
| A, both directions | - | -14.0%, PF 0.72, DD 29% |
| B: entry 0.618, leg 2 ATR, BE 0.5R, long only | +12.3%, PF 1.73 | -7.5%, PF 0.57, DD 12% |
| B, both directions | - | -11.9%, PF 0.67, DD 18% |

**Conclusion: the optimized sets are overfit to 2025. They do worse on unseen data than the defaults,
so the defaults were NOT changed.**

Model check: the same sets on 2026 with 1-minute OHLC instead of real ticks were 5-13 points better
(A long -7.0%, B both +1.5%). The M1 OHLC model is optimistic for this EA (limit fills, break-even),
so 2025 numbers above are inflated as well.

## 3. Timeframe (defaults, indicator logic)

| TF | 2025 | 2026 (real ticks) |
|---|---|---|
| M15 | +6.2%, PF 1.19 | -2.7%, PF 0.92 |
| M30 | +5.2%, PF 1.30, DD 6% | +0.2%, PF 1.02, DD 7% |
| H1 | -5.2%, PF 0.53 (37 trades) | +1.5%, PF 1.38 (22 trades) |

M30 is the only timeframe not negative in either year, but 2026 is break-even, not an edge.

## What this means

The zone itself (indicator logic) is reproduced. The automatic entry/SL/TP rules around it do not
show a robust edge on 2025-2026 gold. The trader's manual results likely depend on judgement that is
not yet in the rules (which zones to skip, confirmation, where exactly SL/TP go).
Next steps that can be tested honestly:
1. Write down the exact manual entry, SL and TP rules and test them as they are (no optimization).
2. Forward-test on a demo account, with the Claude review and the shadow trader on, and compare
   with the rules-only journal before risking money.
