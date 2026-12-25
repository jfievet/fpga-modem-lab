# Source review and VUnit validation

Version 1.1 used manual static review only. The version 1.2 user request
explicitly authorized compilation, VUnit simulation and project RTL debugging.
Versions 1.3/1.4 add periodic PRBS bit errors and the real external AWGN core,
a prefilled RAM FIFO/IQ adapter and QPSK BER/power validation through the same
compact 128-word wrapper. No
synthesis, FPGA implementation or hardware execution has been performed.

## Executed validation

Command: `python sim/run_comm_chain_top_tb.py -v`

- Python 3.10, VUnit 5.0.0-dev, Questa Intel Starter FPGA Edition 2021.2.
- Project RTL and unchanged rtl_common compile as VHDL-1993; the unchanged
  external AWGN library and VUnit testbench compile as VHDL-2008. The launcher
  defaults to `sim/vunit_out/`.
- Tests: `test_001_bpsk_no_noise_workflow`,
  `test_002_bpsk_error_injection_workflow`, `test_003_qpsk_awgn_ber_power`, all in
  `lib.run_comm_chain_top_tb`.
- Final combined regression: **PASS, 3 of 3 tests**, with no failing VUnit
  assertions. Tests 001/002 run with real AWGN present and bypassed; 003 tests
  the active noisy QPSK channel.
- Observed wall time: 001=40.4 s, 002=51.6 s, 003=336.1 s, total 428.1 s in
  this environment. A preceding standalone 003 run also passed.
- Simulated durations: 001=1.101125 ms, 002=1.325965 ms, 003=4.024235 ms.
- Test 001 retains the version 1.2 checks; 002 repeats power and capture after
  OFF/ON/OFF PRBS bit injection. Test 003 first checks a known-data FIFO fixture,
  then QPSK at a 1-percent BER operating point with three power cross-checks.
- VUnit info messages identify every configuration/command phase and result check.

| Requirement | Executed checks |
|---|---|
| 19.1 | Reset defaults and metadata, PN31/all-ones seed, divider eight, BPSK amplitude 8192, zero noise, downstream-before-upstream enabling, configuration readback and transmitter progress |
| 19.2 / test 001 | PRBS acquisition, two consecutive 4096-bit sessions with zero errors, no missed sessions, coherent multiword results guarded by completion count, STOP result/count preservation |
| Version 1.3 / test 002 | One BER START, three 1000-bit sessions with injection off (0 errors each), three on (1 error each, BER=0.001), three off again (0 errors each); synchronized/measuring status maintained, no missed measurements |
| Mode transitions | Live PRBS CONTROL writes 0x9 then 0x1 with readback, 64 clocks drainage then one logged/discarded transition session per switch; observed transition errors were 0 then 1 |
| 19.3 | Exact 64-pair acquisition: signal sum 0x0000000100000000 and noise sum zero; one-pair restart: signal sum 67108864; completion count two |
| 19.4 | 130 samples from each of three sources, all read across 62/62/6-word windows; one-sample-shift overlap comparisons and final-sample random reads preserve exact saved word order |
| RAM depth | Full 4096-sample capture, DONE/RAM_FULL and completed count; final 62-word window reaches global word 127 and RAM sample 4095; random index 4095 matches that sample |
| FIFO fixture / test 003 | Depth four fills fully before first output; scalars 1..10 become (1,2), (3,4), ...; eight stalled clocks preserve data/valid; refill while consuming preserves order; depletion then two-word refill resumes without becoming full again |
| QPSK / test 003 | PN31/QPSK, A=2048, gain=880, fixed external seed; 10000-bit clean baseline has zero errors; one transition session discarded; three noisy sessions retain synchronization and produce BER near 0.01 |
| Power / test 003 | Three acquisitions of 5000 symbol pairs; exact signal sum 41943040000, nonzero noise sums within 10 percent of configured expectation; derived SNR/EbN0 within 0.5 dB |

### Observed QPSK measurements

Target after gain quantization: sigma=880, SNR=7.336946 dB,
Eb/N0=4.326646 dB, theoretical BER approximately 0.009975377.

| Trial | Bits | Errors | BER | Signal power | Noise power (approx.) | SNR dB | Eb/N0 dB |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | 10000 | 109 | 0.0109 | 8388608 | 1559384 | 7.307368 | 4.297068 |
| 2 | 10000 | 110 | 0.0110 | 8388608 | 1553649 | 7.323369 | 4.313069 |
| 3 | 10000 | 102 | 0.0102 | 8388608 | 1579934 | 7.250510 | 4.240210 |

Aggregate BER: **321/30000 = 0.0107**. The clean baseline had zero errors;
the discarded AWGN transition session had 88 errors. Statistical limits are
fixed in the test (per session 0.005..0.015; aggregate 0.007..0.013), not tuned
to the measured results. Power windows overlap the corresponding BER sessions
but are not atomically aligned to their first symbol; both use the same fixed
stationary operating point and actual consumed sample pairs.

Simulator output, VUnit result files and waveforms are under
`sim/vunit_out/test_output/` and are intentionally excluded from Git. Initial
numeric_std metavalue warnings occur during time-zero/first-reset-edge settling;
assertions run after reset. VUnit dependency compilation can also emit its own
warnings. The workflow does not claim exhaustive protocol or modulation coverage.

## Review observations

| Area | Source-level assessment |
|---|---|
| Language | Project RTL and rtl_common compiled in 1993 mode; unchanged external AWGN and VUnit verification code compile in 2008 mode; explicit sensitivity lists and numeric_std in project RTL |
| Manual RTL state | Signals/constants only, no variables or declaration initializers; clocked storage has synchronous active-high reset |
| RAM | Capture uses synchronous single-port RAM; noise FIFO uses synchronous simple-dual-port RAM with no allowed address collision; neither resets RAM cells/raw read-data registers; pointers/counts/validity reset |
| Drivers/latches | Each state signal is owned by one clocked process; combinational assignments cover their alternatives; no unintended latch or multiple-driver structure identified by inspection |
| Arithmetic | Signed 16-to-17-bit extensions before addition, saturation at -32768/+32767; 32-bit unsigned powers and 64-bit sums/counters; signed 41-bit Gaussian gain product, sign-aware rounding, 18-bit shift and signed-16 saturation |
| AXI-L | Each generated bank owns its bus; separate AW/W holds, one response per direction, stored RDATA/RRESP/BRESP, WSTRB retained in native field logic |
| Registers | RO writes ignored, command/reserved readback zero, unknown/unaligned addresses SLVERR; direct RO hardware read ports avoid stale pre-command status sampling |
| Streams | Held output storage, generator/reference advance on their appropriate accepted bits; no ready/valid combinational cycle identified; passive observers do not drive main ready |
| Commands | CLEAR priorities documented; enable removal drains advertised data; RESTART/FLUSH retain advertised stalled beats; command writes are one-cycle WOSC outputs |
| PRBS | Shared functions, active-width seed masking and nonzero fallback; N-bit history reconstructed and advanced N times before verification |
| Modulation | BPSK sign mapping, QPSK I-first grouping, sign decisions at zero and manual eight-way ambiguity pair transform inspected |
| BER | Reference advances independently after acquisition; no automatic measurement resync; odd targets and target one preserve queued QPSK bits/reference phase; STOP suppresses same-edge publication |
| Power | Separate launch/commit counts limit exactly N inputs and drain last products; I=Q=-32768 gives unsigned 2^31, maximum N keeps sum below 2^63; no history RAM |
| Capture | Valid source/length latch on trigger, bounded sequential pointer, trigger ignored while busy, abort without completion increment, completed-count address bound, 33-bit index sum, AR-latched window index and guarded physical RAM address |
| RAM response | Read issue, synchronous RAM output and registered controller acknowledgement precede RVALID; capture starts cannot overwrite an already sampled read |
| Coherent readback | Live 64-bit counters use documented HIGH-LOW-HIGH; BER result sets additionally guard MEASUREMENT_COUNT; power results stable after completion |
| Reset/defaults | Transmitter/modulator/demodulator off, BER/power/capture idle, zero-noise stream available, counters zero and capture validity false |
| Generation | Seven YAML/configuration pairs feed native Corsair banks; seven HTML maps derive from the same parsed objects; no output hand edits or external submodule edits |

Representative corner scenarios were considered by inspecting the assignments
and their priority: separated AW/W, held responses, zero byte strobes, PRBS
period zero/one, invalid active seed, stalled FLUSH, partial QPSK symbols, all
ambiguity values, odd BER targets, STOP on a terminal bit, timeout versus final
verification, power N=1 and maximum N, reset with products in flight, capture
depth one/full depth, partial abort and reads at RAM boundaries. The executable coverage above is narrower than this review checklist.

## Corrections and explicit decisions

- Updated requirements/rules to version 1.1 for one-shot power, input-only
  capture streaming and direct Corsair AXI banks without a separate slave.
- Adapted the Corsair AXI template input for independently captured AW/W,
  response retention and SLVERR decoding. Generated banks remain the direct
  peripheral interfaces; no handwritten register bank is present.
- Used native Corsair RO hardware read mode instead of another sampled status
  register, so a command immediately followed by polling does not intentionally
  expose a previous DONE snapshot.
- Defined zero SYNC_LENGTH as configuration error and gave successful
  verification priority over timeout on the same edge.
- Resolved the original FLUSH/AXI stability tension by deferring removal of
  an advertised stalled beat. Reconfiguration instructions require draining.
- Defined CLEAR_ALL as an I-first framing reset and documented when software
  must quiesce QPSK traffic; START/STOP and automatic sessions preserve pairing.
- Retained completed power results on an invalid zero-length START. Invalid
  capture triggers likewise preserve the prior completed capture.

## Debugging and version 1.2 changes

- Added the wrapper with unchanged rtl_common serial interconnect and base
  subtraction, plus `comm_chain_map_pkg` for shared byte-address constants.
- Packed 65 existing register words plus one new RAM_READ_INDEX word and 62
  read-window words into 0x000..0x1FF. The capture bank remains generated by
  Corsair; its YAML/template inputs were changed and regenerated, without
  editing generated files. Capture RAM_BASE_ADDRESS now returns local 0x28.
- Added per-read index latching and a 33-bit effective-index sum in the generation
  template, preserving access to the default 4096 physical capture samples.
- Fixed the full-depth capture failure found by simulation: after the last write,
  captured_count became DEPTH one delta before derived memory_write deasserted.
  An unguarded natural-range RAM address then received DEPTH. Explicit read/write
  address bounds guards now select zero for that transient, and the full-depth
  regression passes.
- Made PRBS concatenation return bounds explicit using constrained type
  conversions with std_logic_vector qualifications; compiler bounds warnings
  disappeared without changing the bit-generation convention.
- Completed the VUnit launcher using the installed v5 API, removed a testbench
  UTF-8 BOM rejected by Questa, and added bounded polling, a watchdog, coherent
  result reads and VUnit info for each operating step.

## Version 1.3 changes and review

- Added persistent PRBS CONTROL.ERROR_ENABLE at bit 3, reset zero, through the
  Corsair source description and regenerated bank/HTML. No register addresses,
  wrapper ports, RAM-window allocation or rtl_common files change.
- A 10-bit 0..999 phase counter advances only on accepted output bits while
  injection is active; a combinational XOR flips the bit at phase 999. The
  actual LFSR transition is independent of this XOR, preserving the reference
  sequence. BIT_PERIOD=8 in the end-to-end test distinguishes a bit-based cadence
  from a clock-based cadence.
- Mode changes apply only with no advertised output or on its handshake, so
  an advertised stalled beat cannot change. Reset/applied RESTART/mode transitions
  reset phase; source pause preserves it and CLEAR_COUNTER affects BIT_COUNT only.
- Refactored shared test initialization, coherent BER result reads, power and
  capture checks instead of copying the complete workflow. Test 002 starts BER
  once, keeps synchronization through nine checked stable sessions plus two
  logged transition sessions, then verifies STOP preservation and common checks.
- Console output records phase, measurement counter, actual bits, actual errors
  and calculated BER. Full 64-bit counts are asserted before using their bounded
  low 31 bits for console integer/real conversion, eliminating Questa's logging
  truncation warnings. Error count is also checked not to exceed bit count.
- Retained bounded polling, full-result counter guards and the 5 ms watchdog.

## Version 1.4 integration and review

- Reused the external Box-Muller core and six dependencies unchanged in awgn_lib;
  its scalar output remains signed 24-bit with 18 fractional bits. Active-low
  synchronous reset is adapted from the common reset. Even 65536-sample commands
  run automatically; raw samples are generated even while noise is bypassed.
- Added a default 1024-word scalar RAM FIFO with initial fill-to-full, a sticky
  primed flag, correct accepted-transfer occupancy, registered reads, no cell
  reset and no simultaneous same-address read/write. Power-of-two depth checking
  is elaboration-time constant arithmetic, not hardware division.
- Added an adapter that alternates raw reads I/Q, holds partial I and captures
  one gain per pair, then retains complex output while stalled. FIFO contents
  are unscaled, so gain changes do not leave a backlog of old scaled samples.
- NOISE_ENABLE=0 provides zeros without draining raw samples. Enabled underflow
  stalls. RESTART defers until advertised-beat retirement, then resets RNG/FIFO/
  formatter and repeats prefill. The complex sample counter remains independent.
- Added FIFO status bits without new register words; PLACEHOLDER_ACTIVE is zero,
  NOISE_IMPLEMENTED one. Updated old test metadata checks to mask these bits
  instead of assuming constant placeholder status. The 128-word map is unchanged.
- SEED_I/Q remain stored/reserved by explicit user choice. RESTART restores the
  fixed generic seed 0x123456789ABCDEF1. No external sources were changed.
- The directed fixture verifies order independently from Gaussian statistics;
  the end-to-end test acquires a clean reference before enabling noise, rejects
  missed sessions, maintains synchronization and uses coherent multiword reads.
- Real-gain scaling, mean power, SNR/EbN0 convention and statistical BER limits
  agree with the specified uncoded, one-complex-sample-per-QPSK-symbol model.

## Limitations and remaining work

Corsair generation uses the checked-out `v1.0.4-7-gb6477b2` without installing
Corsair through pip. The seven native field banks and their HTML maps are
regenerated from the versioned inputs. External submodules, including rtl_common,
are unchanged.

The existing rtl_common front scheduler does not forward downstream RRESP/BRESP:
its upstream response codes remain OKAY. Its scheduling logic also needs separate
verification for arbitrary split upstream writes and simultaneous reads/writes.
This test serializes complete bus operations and uses valid accesses. It does
not establish wrapper error propagation, every AXI stall/interleaving, reset in
flight, invalid-index response delivery, or concurrent index-write/read behavior.
Any required rtl_common modification must first be approved by the user.

The tested noisy operating point is PN31/QPSK, ambiguity zero, amplitude 2048,
gain code 880 and the fixed external seed. Other ambiguity settings, PN types,
gains, generic depths and seeds are not exhaustively exercised. High gain can
clip the signed-16 noise and change its statistics; sigma approximately equals
the gain code only where saturation is negligible. Restart under a live stalled
output, mid-pair gain changes and full 65536-sample batch rollover are reviewed
at source level but not directly covered by these scenarios.

Maximum frequency, resource use and physical RAM/DSP inference remain unverified
without synthesis. The RAM architecture is compatible with portable Block RAM
inference, but no synthesis/resource claim is made. The reconstruction chain
and arithmetic may need target-specific timing changes. This test is not a
proof of PRBS periods or the external generator's complete distribution across
all configurations. Automatic ambiguity search, filters, carrier/timing loops,
board integration, transport software and GUI remain outside scope. Only the
latest BER session is retained, and zero noise requires avoiding division by
zero for SNR.

The injector's stalled-beat mode switching, exact first-error/reset boundary,
and phase retention during pause/CLEAR_COUNTER were inspected in the RTL but
are not directly stressed by the two BPSK workflows. The periodic-injection BER coverage is PN31/BPSK at eight nominal clocks per
bit. AWGN/QPSK is tested separately with periodic injection disabled.
