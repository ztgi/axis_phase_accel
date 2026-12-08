# reset_valid addendum — 2026-09-05

The original `BASELINE_20260905.md` and its expected counts are unchanged.
No RTL changed in this addition (verified against the original source hashes).

## Reproduce

```powershell
./scripts/run_integration_regression.ps1 -Cases reset_valid -K 2 -Waves
./scripts/run_integration_regression.ps1 -Cases reset_valid -K 3 -Waves
```

`reset_valid` is also appended to the default matrix. Both full matrices were
rerun, giving **12 PASS, 5 FAIL per K**. Every original case's COUNTS, STAGES,
COVER, DIAG and REGRESSION_RESULT lines match the original baseline exactly.

Final logs/WDBs are in:

- K=2: `bulid/regression/20260905_202631_b2a491/reset_valid_seed1.log` / `.wdb`
- K=3: `bulid/regression/20260905_202631_1d8601/reset_valid_seed1.log` / `.wdb`

## Result

| Observation | K=2 | K=3 |
|---|---|---|
| reset_valid verdict | PASS | PASS |
| Top valid asserted during reset | 8 rising edges | 8 rising edges |
| Spatial input valid asserted during reset | 0 edges | 0 edges |
| hist_count during reset | Always 0 | Always 0 |
| hist[] during reset | [0,0] | [0,0,0] |
| valid_reg during reset | Always 0 | Always 0 |
| First failing reset edge | None (-1 sentinel) | None (-1 sentinel) |
| First post-reset output | Frame 1 bin 2, c32 | Frame 1 bin 3, c34 |
| Spatial inputs accepted before that output edge | 3 | 4 |
| Post-reset final output count | 2 expected, 2 actual | 2 expected, 2 actual |

The top input is held at valid=1, data=64'h1234_5678_1357_2468, last=0 while
rst_n=0. Reset edge 0 is the settled reset-assertion observation. Edges 1..8
are checked before NBA, after NBA and on the following falling edge. Valid
is then withdrawn; edge 9 remains in reset and state is checked again before
release. There is no intervening cleanup reset before the two normal frames.

## Why the known missing-else defect did not reproduce

The top's input valid is not spatial_diff's direct input valid. The latter is
`dut.unwrap_m_tvalid`, driven by phase_unwrap_axis's `valid_reg`. That register
is reset to zero. The history buffer's output valid is also reset to zero, so
the top-level reset-time input does not become valid data further downstream.

Observed throughout the test's reset window:

```text
top_valid=1 top_ready=1
spatial_valid=0 spatial_ready=1 spatial_in_fire=0
hist_count=0 valid_reg=0 hist[]=all_zero
```

Consequently the unguarded `if(in_fire)` in spatial_diff never executes. This
test **does not dynamically reproduce or disprove** its missing-else defect.
The log explicitly records:

```text
RESET_VALID_COVERAGE spatial_valid_during_reset=NOT_REACHED
```

It proves the requested top-input scenario is isolated by upstream reset. A
separate direct spatial-interface test would be needed to exercise local
`s_axis_tvalid=1` during reset; this case does not force or bypass that interface.
