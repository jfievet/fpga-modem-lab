# Architecture and decisions

## Datapath and control

`comm_chain_top` instantiates all eight functional blocks. `comm_chain_top_wrap`
adds the unchanged rtl_common interconnect in serial mode and a contiguous
128-word global map defined in `comm_chain_map_pkg`. The core retains all seven
local control interfaces. Every control bank
directly terminates its AXI4-Lite interface; there is no shared `axi_lite_slave`,
global address decoder or control interconnect inside the core. The wrapper
subtracts each IP base from forwarded AWADDR and ARADDR; serial mode itself does
not translate addresses. It uses synchronous active-high reset, with asynchronous
reset disabled, one active upstream port and seven downstream ports. Unused array
entries are tied inactive. PROT attributes are not interpreted by rtl_common and
are tied to zero at the banks.

```mermaid
flowchart LR
    PRBS --> MOD[Modulator] --> ADD[IQ adder] --> DEMOD[Demodulator] --> BER
    RNG[External Box-Muller scalar RNG] --> FIFO[Raw scalar RAM FIFO]
    FIFO --> PACK[I/Q scaling and pairing] --> ADD
    ADD -. paired signal and noise transfers .-> POWER[One-shot power]
    MOD -. accepted samples .-> MUX[Capture selector]
    ADD -. consumed noise and accepted output .-> MUX
    MUX --> RAM[IQ capture RAM]
    CPU[External processor] <-->|128-word AXI-Lite wrapper| RAM
```

Binary streams are eight bits, with only bit zero used. IQ streams pack signed
16-bit I in bits 15:0 and signed 16-bit Q in bits 31:16. No TLAST, TKEEP, TID
or TDEST is used. Observation taps present only completed transfers; they cannot
change the main stream's ready signals. The capture input ready and BER input
ready are permanently one.

The modulator stores at most one incomplete QPSK component and one output
symbol. The adder has independent one-entry signal/noise input registers and
one output register carrying both original sample tags. These tags are observed
on output handshake, so power and consumed-noise capture refer to actual paired
samples. Noise prefetching cannot inflate measured noise power. The demodulator
stores up to two output bits, emitting I before Q. These simple buffers favor
clarity over maximum chain throughput; nominal PRBS rate can be reduced by
backpressure. The power and BER observers themselves accept one input per clock.

## PRBS conventions and BER acquisition

`comm_pkg` is shared by transmitter and BER. The active LFSR occupies low bits
of a 31-bit state. The remaining high bits are zero. Bit 31 of the software seed
is ignored. The active seed bits must be nonzero; otherwise all active bits are
set to one and the transmitter flags INVALID_SEED. Reset selects PN31/all ones.

| Selection | N | Output | Feedback into bit 0 |
|---|---|---|---|
| 0, PN8 | 8 | state(7) | state(7) xor state(5) xor state(4) xor state(3) |
| 1, PN15 | 15 | state(14) | state(14) xor state(13) |
| 2, PN23 | 23 | state(22) | state(22) xor state(17) |
| 3, PN31 | 31 | state(30) | state(30) xor state(27) |

On an accepted output bit, shift toward increasing indices: old bit k becomes
new bit k+1, the active MSB is discarded and feedback becomes bit zero. Never
advance for an unaccepted bit. RESTART applies PN_SELECT and SEED; BIT_PERIOD
sets the acceptance interval without stalls, with zero treated as one. A pending
restart waits for an advertised stalled bit to be accepted.

Version 1.3 adds PRBS CONTROL.ERROR_ENABLE (bit 3, reset zero), without adding
register words. A 10-bit phase counter advances on accepted output bits while
injection is active, wraps at 999 and selects inversion of the 1000th transmitted
bit. Only the output is XORed; LFSR feedback and advancement stay unchanged.
The requested mode is applied when no output beat is advertised or the current
beat retires, and phase resets on each mode transition or applied RESTART.
Thus changing configuration cannot change a stalled TDATA. Source pauses freeze
phase apart from any already advertised beat draining; CLEAR_COUNTER does not
reset phase. No division, noise arithmetic or extra memory is involved.

For acquisition, collect N corrected received bits b0 through b(N-1). They are
the original seed state in MSB-first order: state(N-1)=b0, state(0)=b(N-1).
Advance this candidate N times to obtain the state predicting the next input.
The RTL expresses these advances as a bounded combinational chain of signals,
without variables. Reject zero candidates. Verify SYNC_LENGTH successive bits;
on mismatch use the latest sliding N-bit history as a new candidate. This short
bit history is for PRBS acquisition, not power measurement. Once verified,
advance the reference independently; received errors never modify it.

The QPSK ambiguity stage stores a complete pair and serializes the transformed
pair at one corrected bit per clock. Pair arrivals occur at most every second
clock. Receiving the next complete pair can coincide with draining the previous
pair's last bit. Neither pairing nor this queue is reset between automatic BER
sessions, so an odd TARGET_BITS can split a pair without loss or phase change.
Raw I/Q parity is also tracked while idle. START/STOP preserve parity;
CLEAR_ALL establishes a new I-first origin. Software must quiesce the chain
before using CLEAR_ALL to reframe after a flush.

## Power and capture memories

Power acquisition is one-shot. START latches nonzero SAMPLE_LENGTH, then
accepts exactly N observed pairs. Four registered signed squares feed unsigned
32-bit instantaneous powers and 64-bit accumulators. A launch counter bounds
input acceptance separately from the accumulated-sample counter, so the final
products drain before DONE. Both final sums publish together, remain stable and
are replaced only by another valid START or CLEAR. Maximum per-sample power is
2^31, including both components equal to -32768. With N <= 2^32-1, the sum is
less than 2^63. No sliding history, power RAM, hardware division or snapshot is
required.

Capture uses one synchronous single-port, write-first RAM of 32-bit words. Its
pattern is adapted from `external/spi_register_bridge/rtl_common/src/rams_sp_wf.vhd`
(Unlicense). Fixed byte-wide initialization and the fixed-depth package were
removed. RAM cells and its raw output are not reset; the controller resets the
read response, pointers and validity. A synchronous read updates the raw RAM
output on one edge, then a controller stage captures it and presents read-valid
on the next. The generated AXI bank waits for this acknowledgement and holds
the response until accepted.

The generated S06 bank includes RAM address decoding as an input-template
extension. RAM reads require a completed capture and an index below its actual
count. Writes and invalid reads return SLVERR. New RAM reads are rejected during
capture; a RAM read issued before a trigger may finish. This prevents concurrent
read/write collisions without a second RAM port. The window is local
0x28..0x11C (global 0x108..0x1FC). A new RW RAM_READ_INDEX at local 0x24/global
0x104 selects the first sample; word n maps to index+n. Each AR handshake latches
its index, and a 33-bit effective-index sum rejects overflow. All 128 wrapper
words are used: 65 existing registers, one index and 62 RAM read slots. Default
physical depth remains 4096; it is independent of the byte-address aperture.
Software advances the index for each chunk. The previous direct RAM base
0x10000 is removed. The address selector guards both write and read indices
against DEPTH, including the delta cycle after the terminal write increments
the capture count to DEPTH before the derived write-enable deasserts.

## Generation, reuse and limits

`python yaml/generate_registers.py` imports the checked-out Corsair, reads each
YAML through its native model and uses its native VHDL field generator.
`ProjectVhdl` supplies a versioned AXI transport macro input from
`yaml/axil2lb_vhdl.j2`, rather than editing generated output. It captures AW and
W independently, blocks further writes until B is consumed, preserves R/B
responses and returns SLVERR for undefined or unaligned addresses. The native
field generator retains WSTRB processing and WOSC command behavior. RO fields
use Corsair's direct hardware read mode with acknowledgement tied high; this
avoids an extra stale status snapshot after a command. RO writes are ignored.
AWPROT and ARPROT are accepted but not interpreted.

The driver also supplies the capture-length reset from the capture-depth
generic. Other native bank width generics must remain at their generated
32-bit/4-strobe defaults. Native Corsair emits no VHDL register package for this
target; none is fabricated. HTML is generated from the same parsed register
model, including field descriptions, access and reset values. The recorded
checkout is `v1.0.4-7-gb6477b2`; no package installation or external edits occur.

Reviewed reuse candidates in `rtl_common`:

| Candidate | Decision |
|---|---|
| `rams_sp_wf` | Reuse its inference pattern in the adapted capture RAM |
| `axi_lite_slave`, `axi_slave_reg_bank` | Excluded by the direct-Corsair decision; also need protocol/strobe changes |
| `axil_axis_single_word_bridge` | Not instantiated; its independent AW/W pattern informed the template review |
| `fifo_sync` | Not used: asynchronous reset, local variable and unnecessary storage for the selected buffers |
| `axi_ram` | Not used: unsuitable AXI control and vendor branches for this capture interface |
| `utilities_pkg` | Not used: real-valued math does not serve this datapath |

The existing rtl_common scheduler leaves upstream B/R response codes at OKAY
even for downstream errors. This limitation is documented, and rtl_common is
unchanged as requested. The integration test uses valid accesses and does not
claim wrapper error propagation or concurrent upstream read/write coverage.

Version 1.4 integrates `bm_axis_rtl` and its six dependencies unchanged in
awgn_lib (VHDL-2008). Project adapters and the shared datapath stay VHDL-1993.
Reset is inverted for the external synchronous active-low port. Constant even
count commands request batches of 65536 scalar samples from fixed generic seed
0x123456789ABCDEF1. SEED_I/Q remain reserved storage, as approved by the user.

`awgn_scalar_fifo` is a synchronous simple-dual-port inferred RAM, default
1024 x 24 bits, with a registered read slot. Pointer/occupancy/output-valid
control is reset; RAM cells and its read-data register are not. Writes at full
and reads at empty are excluded, so simultaneous read/write cannot address the
same RAM location. Accepted RAM writes/reads independently update occupancy,
including full-boundary behavior. One read slot outside RAM and the formatter's
partial-I/complex-output registers account for prefetched data.

`awgn_iq_buffer` observes the first RAM FULL and latches PRIMED before allowing
any read. Raw generation runs even while bypassed; raw reads stop in bypass.
After initial priming there is no refill watermark: newly generated words can
resume an empty enabled stream immediately. Input backpressure freezes the
external pipeline at a full FIFO, and an enabled empty adapter stalls rather
than inventing zeros. The scalar sequence is consumed as I,Q,I,Q with partial
pair state and a held output register preserving ordering under stalls.

The FIFO contains unscaled Q5.18 samples. An unsigned Q1.15 gain relative to
ADC full-scale 32768 has code G and nominal per-axis RMS G ADC units. A signed
24 x 17-bit product gives 41 bits; sign-aware rounding to nearest, ties away
from zero, precedes the 18-bit fractional shift and signed-16 saturation.
Gain is captured with I and reused for Q. This avoids stale FIFO-wide gain
settings and mixed gains within a symbol. Disabled output is zero; an already
advertised beat always retires unchanged before a mode change takes effect.
RESTART defers until safe retirement, then resets the external core, FIFO and
I-first/prefill state and restarts generation. The complex-transfer counter is
independent and only CLEAR_COUNTER resets it.

G_AWGN_FIFO_DEPTH propagates through the wrapper, chain and noise module;
it must be a power of two >=2. The power-of-two check uses elaboration-time
constant arithmetic, not hardware division. New FIFO status flags occupy
existing STATUS bits 2..4; all 128 mapped words remain allocated exactly as
before. PLACEHOLDER_ACTIVE is zero and NOISE_IMPLEMENTED is one. Physical
Block RAM/DSP inference and resource usage require later synthesis; only the
portable synchronous memory structure is established here.

All project RTL uses a common clock and synchronous active-high reset; the
unchanged external generator receives its synchronous inverted reset. Configuration
and counters have explicit reset behavior. Advertised output beats drain when
disabled. FLUSH blocks new input, discards unadvertised data and waits for an
advertised stalled beat to be accepted, preserving AXI stability. This explicitly
resolves the original tension between discarding pending data and holding TVALID.

`G_CLK_FREQ_HZ` defaults to 100 MHz and documents the system clock for software;
it does not generate a clock. `G_IQ_CAPTURE_DEPTH` defaults to 4096. No pulse
shaping, synchronization loops, board integration or
host GUI is implemented. Timing, resources, inferred RAM/DSP mapping and
hardware behavior remain unverified by synthesis or hardware tests. The version
1.4 regression retains BPSK workflows 001/002 and adds directed FIFO/adapter
checks and QPSK/AWGN workflow 003. Its target BER is 0.01, with three simultaneous
power-derived SNR/EbN0 checks. See the validation report for exact executed
coverage. This is not exhaustive modulation, seed, gain or AXI-interleaving
validation.
