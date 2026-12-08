# axis_phase_datapath integration regression

Run from the repository root in PowerShell (Vivado 2022.2 / XSim tested):

```powershell
./scripts/run_integration_regression.ps1 -Waves
./scripts/run_integration_regression.ps1 -K 3 -Waves
./scripts/run_integration_regression.ps1 -Cases smoke,stall_last -Waves -TraceSignals
./scripts/run_integration_regression.ps1 -Cases random -Seeds 1,7,42
./scripts/run_integration_regression.ps1 -Cases reset_valid -K 2 -Waves
./scripts/run_integration_regression.ps1 -Cases reset_valid -K 3 -Waves
```

If `vivado.bat` is not on PATH, supply `-VivadoBin 'D:/Vivado/2022.2/bin'`.
`-TraceSignals` prints transaction records; `-Waves` enables recursive WDB logging.
Each invocation compiles into a new `bulid/regression/<timestamp>_<id>/` directory,
so stale snapshots cannot be reused. The command does not change the GUI project.

The testbench **directly instantiates `rtl/top/axis_phase_datapath.sv`**. Neither
`axis_phase_datapath_debug_dut.sv` nor the older debug TB is in the source list.
The only permitted RTL edit is the missing `u_spatial_diff` instance name.

## Exit status and artifacts

- Exit 0: every selected simulation emitted one explicit PASS with zero errors.
- Exit 1: a self-check, timeout, compilation or elaboration failed. No known bug
  is converted to PASS/XFAIL and no expected output count is lowered.
- XSim can return zero after `$fatal`; the runner additionally checks the result
  marker and fatal/error text, and continues running other test cases.
- `manifest.json`: source paths and SHA256, K, selected cases/seeds and tool path.
  Sources are rehashed after simulation to detect concurrent edits.
- `results.csv`, `results.json`: machine-readable PASS/FAIL for each case/seed.
- `<case>_seed<n>.log`, `.console.log`: first mismatches, counts, coverage,
  drain failure, and final verdict.
- `<case>_seed<n>.wdb`: wave database (internal signals recorded with `-Waves`).

## Test matrix

N is the number of input handshakes in one frame. Every scenario uses a fixed
frame length internally; changing lengths across frames is not assumed supported.
The first frame after reset establishes history and produces zero compute beats.

| Case | Frames / N | Stimulus and required behavior |
|---|---|---|
| warmup | 1 / 16 | All PB `m_prev_valid=0`, no compute/output |
| smoke | 2 / K+2 | Back-to-back inputs, always ready, exactly 2 final outputs |
| short_lt | 2 / 1 | No final outputs for K>=1 |
| short_eq | 2 / K | No final outputs |
| short_gt | 2 / K+1 | One final output, with TLAST |
| continuous | 6 / 16 | Consecutive frames without driver-inserted gaps, FIFO credit reaches capacity, real input stalls |
| math_edges | 6 / 16 | Signed extremes, unit vectors, zero vectors, quadrants, positive and negative phase-wrap crossings |
| bubbles | 6 / 16 | Deterministic random source gaps, always-ready sink; seeds 1,7,42 |
| stall | 2 / K+6 | Sink initially blocked; hold first output for 60 clocks, then drain |
| stall_last | 3 / K+3 | Stall window targets the computed frame's last result, then send another frame |
| random | 8 / 16 | Independent seeded source gaps and 60%-ready sink; seeds 1,7,42 |
| reset_pending | aborted epoch + 2 / 16 | Reset with core/wrapper/top data pending; discard pre-reset expectations explicitly, observe 64 quiet cycles, then re-establish history |
| reset_valid | reset stimulus + 2 / K+2 | Hold real top valid high for eight reset clocks, check spatial reset state, withdraw valid before release, then re-establish history and check first output alignment |

Default: K=2, IQ=16, phase=16, unwrap=32, history depth=16, CORDIC latency=16,
FIFO depth=8. The deliberately small FIFO exercises credit backpressure even
with an always-ready external sink. `-K 3` additionally covers the production
top's default spatial interval. Other numerical widths/latencies are not claimed
as covered by this baseline.

## Self-checking architecture

The driver changes source fields only on falling edges and holds them until a
rising-edge `valid && ready`. A separate offered-transaction queue checks the
actual source handshakes, including data and TLAST. Monitors sample **before NBA**
on rising edges; result checks occur on falling edges. There are no `#1` output
handshake counts that could mix pre-edge and post-edge state.

The golden model is updated only on **external input fire**. It stores completed
frames independently of the DUT, computes signed 64-bit conjugate products and
polarization sums, models the specified 16-iteration fixed-point phase encoding,
unwraps that expected phase sequence per frame, and computes `phase[n]-phase[n-K]`.
The fixed-point phase oracle is also checked against real `$atan2` to within
8 phase codes for nonzero vectors. Zero vectors use the current core's code 0.
This tolerance applies only to the oracle sanity check: DUT comparisons are exact.
Future intentional numerical changes require an explicit golden-model review.

Expected queues are **not** built from observed DUT results. In particular, a
lost unwrap result does not silently shorten the expected spatial sequence.

Checks include:

- Raw PB current/previous data, per-transaction history-valid flag and TLAST.
  Previous data is ignored only during the first frame, when it is undefined.
- X/Y inputs and outputs, polarization input and output, CORDIC core and FIFO
  output, unwrap core and wrapper output: ordered data/TLAST comparisons against
  the corresponding input-derived expected transaction.
- Final output ordered data/TLAST scoreboard plus independent count formulas:
  raw PB=`frames*N`, compute=`(frames-1)*N`, final=`(frames-1)*max(N-K,0)`.
  Empty output frames have no TLAST transaction.
- Fork and join atomic-fire equalities; ready/valid unknown-state checks and
  data/last/valid hold checks at source and registered stage outputs.
- CORDIC credits=`accepted-pop`, FIFO occupancy=`push-pop`, capacity bounds,
  and no core result dropped at FIFO.
- A bounded 1600-cycle drain, then 64 extra clocks to catch late/extra output;
  global 2 ms simulation watchdog also terminates a deadlocked driver.
- Required stall/full-credit/phase-wrap coverage in directed cases. Coverage
  counters distinguish a tested corner from an unexercised stimulus pattern.

Hierarchical core probes are diagnostic interfaces specific to the current RTL.
If internal core names or their valid-pulse contract change, update these probes
while preserving the external input-derived end-to-end scoreboard.

## Expected current limitation

The existing `phase_unwrap_axis` can lose a result under backpressure. The stall
and random scenarios are deliberately strict and may FAIL on the current RTL.
They must become normal PASS cases after the RTL is fixed; do not change the
expected transaction counts or waive missing TLAST. `DIAG` identifies the edge
where a core result meets a full wrapper, but is not by itself a failure: missing
or incorrect real transactions and conservation checks determine the verdict.

## reset_valid coverage boundary

`reset_valid` drives `s_axis_tvalid=1`, data=`64'h1234_5678_1357_2468`, last=0
on the **real top** while reset remains active. It checks all spatial history
entries, history count and output valid after reset assertion settles, before
and after NBA on each of eight rising edges, and on intervening falling edges.
Valid is then withdrawn for a complete clock before reset release. No second
reset is applied to conceal possible contamination. Reset-time valid/ready
levels are recorded but not counted as normal transactions.

The case logs BOTH top valid and actual `u_spatial_diff.s_axis_tvalid`, plus
local ready/in_fire. These are not assumed equal. The current pipeline resets
unwrap output valid to zero, so top valid does not reach spatial_diff during
reset. The log explicitly reports `spatial_valid_during_reset=NOT_REACHED`.
A PASS verifies this top-level scenario; it does **not** dynamically disprove
the missing-else defect with spatial's own input valid high.

After release, the existing independent reference model checks two frames.
An additional first-output assertion requires exactly K+1 spatial inputs to
have fired **before** the first top output edge. It excludes any simultaneous
input to avoid hiding a one-bin-early output. The first expected output is
frame 1 bin K, and the final expected count is two for N=K+2.

The original 16-case baseline report is retained unchanged. The new case is
appended to the default matrix (17 runs per K including seeded variants).
