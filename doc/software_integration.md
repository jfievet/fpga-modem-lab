# Software integration

## Interfaces and generated register maps

The core retains seven independent local address spaces. The version 1.2 wrapper
connects them to one AXI-Lite input using the compact map below and translates
addresses before the Corsair banks. Register offsets in the generated HTML maps
are local; add the listed IP base to obtain wrapper addresses.
Use 32-bit aligned accesses and the byte lanes selected by WSTRB. Reserved bits
read zero. Command bits read zero and pulse on writing one. Undefined or
unaligned addresses return SLVERR at each generated bank; RO-register writes
are ignored. Capture RAM writes return SLVERR at the bank. The unchanged
rtl_common front scheduler currently masks downstream errors on the wrapper
interface: upstream RRESP/BRESP remain OKAY. This is a documented integration
limitation; the valid-access workflow does not validate error propagation.

| Interface | Peripheral | Register map |
|---|---|---|
| S00_AXI | PRBS | [prbs_generator](prbs_generator_regs.html) |
| S01_AXI | Modulator | [modulator](modulator_regs.html) |
| S02_AXI | AWGN generator / bypass | [awgn_generator](awgn_generator_regs.html) |
| S03_AXI | Demodulator | [demodulator](demodulator_regs.html) |
| S04_AXI | BER | [ber_tester](ber_tester_regs.html) |
| S05_AXI | One-shot power | [power_meter](power_meter_regs.html) |
| S06_AXI | IQ capture and RAM | [iq_capture](iq_capture_regs.html) |

## Compact wrapper address map

The single input occupies exactly 128 aligned 32-bit words. Offsets below are
relative to the wrapper's system base. RTL constants are in `comm_chain_map_pkg`.

| Word indices | Byte range (inclusive) | Destination | Local address subtraction |
|---|---|---|---|
| 0..7 | 0x000..0x01F | PRBS | 0x000 |
| 8..13 | 0x020..0x037 | Modulator | 0x020 |
| 14..20 | 0x038..0x053 | Noise | 0x038 |
| 21..27 | 0x054..0x06F | Demodulator | 0x054 |
| 28..46 | 0x070..0x0BB | BER | 0x070 |
| 47..55 | 0x0BC..0x0DF | Power | 0x0BC |
| 56..65 | 0x0E0..0x107 | IQ registers | 0x0E0 |
| 66..127 | 0x108..0x1FF | IQ RAM window | 0x0E0 |

The final aligned word is 0x1FC. There are 66 control/status words (65 existing
plus RAM_READ_INDEX) and 62 read-only RAM-window words, without gaps. The RAM
read-index is global 0x104. RAM_BASE_ADDRESS at global 0x100 returns local
window base 0x28, which becomes global 0x108 after adding the capture IP base.
The depth generic is independent of the aperture width; default depth stays
4096 samples. Access to an entire capture requires several window chunks.

Mixed CONTROL registers contain persistent ENABLE plus command pulses; PRBS
also has persistent ERROR_ENABLE in bit 3. To keep
an enabled block running when issuing a command, include ENABLE=1 in the write
or otherwise preserve its intended value. A write to the low byte also updates
the enable bit. For example, PRBS RESTART while enabled is CONTROL=0x3, while
RESTART while disabled is 0x2. CLEAR_COUNTER while enabled is PRBS CONTROL=0x5.
These examples leave injection disabled. To keep it enabled, preserve bit 3: use
0xB for RESTART while transmitting or 0xD for CLEAR_COUNTER while transmitting.

Read live 64-bit counters HIGH, LOW, HIGH and retry if HIGH differs. Calculate
`(HIGH << 32) | LOW` after success. This assumes no reset/counter-clear during
the read; serialize control writers. Read results from power/capture only when
completed, without another actor starting or clearing the same peripheral.

## Starting BPSK or QPSK without noise

1. Assert the synchronous reset over a clock edge. Release it; all AXI banks
   are accessible, transmission is disabled and NOISE_ENABLE=0 provides zeros.
   The Box-Muller generator automatically fills its raw FIFO to full in parallel.
2. Leave PRBS CONTROL.ENABLE zero. Configure PN_SELECT (0..3), SEED and
   BIT_PERIOD. Issue RESTART=1 with ENABLE=0 to apply the PN and seed. Check
   INVALID_SEED if the active seed bits might be zero. Bit 31 is ignored.
3. Configure both modulator and demodulator MODULATION to zero for BPSK or one
   for QPSK. Configure modulator AMPLITUDE (default 8192). Use nonzero amplitude
   for a zero-error sign-decision BER example. Zero amplitude is permitted but
   conveys no sign information. QPSK has the configured amplitude on each axis;
   no automatic normalization is performed.
4. Configure BER MODULATION consistently while it is idle. If establishing a
   new framing origin, issue BER CLEAR_ALL=0x4 while no bits are entering it.
5. Keep NOISE_ENABLE zero for the clean baseline. Gain is active when enabled;
   SEED_I/Q are readable/writable reserved storage and do not load the fixed seed.
6. Enable the demodulator, then modulator, then PRBS, each with CONTROL=1.

Nominal rate is Fclk/max(1,BIT_PERIOD); actual rate may be lower because the
simple chain buffers backpressure. In QPSK the first input bit selects I and
the second selects Q. Each axis maps zero to positive and one to negative;
the demodulator maps a zero-valued axis to bit zero.

## Periodic PRBS error injection (version 1.3)

CONTROL bit 3, ERROR_ENABLE, is RW and resets to zero. Write PRBS CONTROL=0x9
to transmit with deterministic one-in-1000 bit inversion; write 0x1 to return
to error-free transmission. This leaves ENABLE set and does not restart the
PRBS or BER. Injection is independent of the real AWGN channel and its noise-bypass setting.

Only accepted transfers advance the 0..999 injection phase. The first error
is the 1000th accepted output bit, then every 1000th thereafter. The LFSR is
never corrupted. A mode write waits for any advertised stalled bit to retire,
so readback of the requested mode can precede its actual application. Reset,
applied RESTART and applied mode changes reset phase; a source pause preserves
it, and CLEAR_COUNTER affects only BIT_COUNT. Preserve bit 3 in mixed CONTROL
writes when injection should stay enabled.

For a live BER check, acquire synchronization with injection off, set the
session length to 1000 and leave the BER tester running throughout OFF/ON/OFF.
After each toggle in the current closed top-level, allow 64 clocks for buffered
data to drain, read MEASUREMENT_COUNT, then wait for and log the next completed
session as transitional. Check subsequent complete sessions: zero errors with
injection off and exactly one error (BER=1/1000=0.001) with injection on. No
reference restart or automatic reacquisition is needed. The 64-clock interval
must be reconsidered if extra buffering/stalls are introduced.

The regression names are `test_001_bpsk_no_noise_workflow` and
`test_002_bpsk_error_injection_workflow`. Test 002 checks three stable sessions in
each phase, logs both transitional sessions and then runs the common power and
capture workflow with injection off. Run both with the default launcher or
select one with, for example:

```text
python sim/run_comm_chain_top_tb.py -v '*test_002*'
```

## AWGN, FIFO prefill and QPSK Eb/N0 (version 1.4)

The external Box-Muller core is unchanged. It produces signed 24-bit scalar
Gaussian samples with 18 fractional bits, using fixed seed 0x123456789ABCDEF1.
The wrapper automatically requests even batches of 65536 samples. It starts at
reset release, including while noise is bypassed. The RAM FIFO contains
G_AWGN_FIFO_DEPTH scalar locations (default 1024), plus its read register; the
formatter has separate partial-I/output storage. RAM cells are not reset.

STATUS at S02 local 0x04/global 0x03C uses these bits:

| Bit | Meaning |
|---|---|
| 0 | PLACEHOLDER_ACTIVE: always zero |
| 1 | NOISE_IMPLEMENTED: always one |
| 2 | FIFO_FULL: all raw RAM slots occupied |
| 3 | FIFO_PRIMED: initial full observed, sticky until reset/applied RESTART |
| 4 | FIFO_EMPTY: no raw sample in RAM or its read register |

Before the first noise output, the adapter requires a full FIFO. While bypassed,
raw reads stop, so software can poll FULL and PRIMED together before enabling
noise. After startup, read/refill continues even after depletion, with no second
full threshold. When enabled with no samples available, the adapter stalls
instead of substituting zeros. It consumes one scalar for I, then one for Q,
maintaining ordering through backpressure and partial pairs.

NOISE_GAIN (local 0x08/global 0x040) is unsigned Q1.15 relative to full scale
32768: register code G gives approximately sigma=G ADC units on each axis.
The FIFO stores unscaled samples. On reading each pair, the adapter latches
one gain for both axes, multiplies into 41 signed bits, rounds to nearest with
ties away from zero, shifts by 18 fractional bits and saturates to signed 16 bits.
SAMPLE_COUNT still counts complex output handshakes into the adder, including
bypass zeros and prefetched pairs, not raw RNG/FIFO writes. The power meter
observes only signal/noise pairs associated with accepted adder outputs.

CONTROL=0x1 enables noise; 0x0 bypasses to zero while preserving FIFO contents.
An already advertised beat always retires unchanged before its replacement.
RESTART (bit 1) waits for that beat to retire, resets the core/FIFO/I-first
framing and automatically refills. Use 0x3 to restart with noise enabled. A
stalled output can defer RESTART until downstream resumes; shared reset is the
unconditional reset. RESTART preserves SAMPLE_COUNT, and CLEAR_COUNTER (bit 2)
affects that count only. SEED_I/Q remain stored/reserved and do not affect the
fixed generic seed in this integration.

For uncoded Gray QPSK, one complex sample per symbol:

- Signal power Ps=2*A^2; noise power Pn=2*sigma^2.
- SNR=Ps/Pn and Eb/N0=SNR/2, or Eb/N0_dB=SNR_dB-3.0103.
- BER=Q(sqrt(2*Eb/N0)); gains and dB calculations belong in software/testbench,
  with no logarithms or division in the synthesizable datapath.

These conventions match the [QPSK BER expressions](https://www.mathworks.com/help/comm/ug/analytical-expressions-used-in-berawgn-function-and-bit-error-rate-analysis-app.html)
and [SNR conversion](https://www.mathworks.com/help/comm/ref/convertsnr.html).

Testcase `test_003_qpsk_awgn_ber_power` targets BER 0.01 (the clarified 10^-2),
not 0.1. A=2048 and gain code 880 yield expected Ps=8388608 and Pn=1548800,
SNR=7.336946 dB, Eb/N0=4.326646 dB and theoretical BER about 0.009975377.
It first checks a clean 10000-bit QPSK session, enables AWGN without restarting
BER, drains buffered bypass data and discards one transition session. It then
checks three 10000-bit BER sessions, each alongside 5000-symbol power acquisition.
Per-session BER limits are 0.005..0.015; aggregate limits over 30000 bits are
0.007..0.013. Noise power must be within 10 percent of expectation, signal power
exact, and measured SNR/EbN0 within 0.5 dB. All settings, transitions and numeric
cross-checks are logged using VUnit info. A separate depth-four fixture inside
003 checks exact scalar order, startup full, stalled output, simultaneous refill
and recovery from empty below full, without relying on Gaussian statistics.

## Continuous BER

1. While idle, configure PN_SELECT, MODULATION, IQ_AMBIGUITY, SYNC_LENGTH,
   TARGET_BITS_L/H and SYNC_TIMEOUT. SYNC_LENGTH and TARGET_BITS must be nonzero.
   BPSK accepts ambiguity 0 (normal) or 1 (inverted). For QPSK use the eight
   transformations in the generated map; inversion is bit XOR one.
2. Read MEASUREMENT_COUNT, then write START=0x1. START while BUSY is ignored.
   All measurement configuration is latched at this command. Later writes do
   not affect any automatic session until another accepted START.
3. Poll status for configuration or timeout errors and monitor MEASUREMENT_COUNT.
   Acquisition reconstructs N LFSR bits and then verifies SYNC_LENGTH additional
   corrected bits. Timeout counts raw received bits, including acquisition
   pipeline latency. Timeout zero disables the limit.
4. For results, read MEASUREMENT_COUNT, LAST_BITS_L/H and LAST_ERRORS_L/H, then
   MEASUREMENT_COUNT again. Retry the full result read if the counter changed.
   Compute BER as LAST_ERRORS/LAST_BITS in software.
5. Compute completion deltas modulo 2^32. Only the newest completed result is
   retained. A delta greater than one means sessions were missed; do not treat
   them as observed results. Choose TARGET_BITS so a session lasts longer than
   worst-case polling plus full readout time, with margin. Accumulate only
   distinct successfully read results.
6. Write STOP=0x2 to stop. It discards the incomplete session, marks ABORTED
   when active and preserves the last completed result and completion count.
   DONE is sticky, not a notification for every new result; use the counter.

CLEAR_ALL=0x4 has priority over STOP and START and preserves configuration while
clearing reference acquisition, current/last results, count and status. It also
resets the I-first pairing origin. It can stop the block at any time, but after
using it on a live QPSK stream, quiesce/flush and reframe before a subsequent
acquisition. STOP/START preserve the tracked I/Q origin on a continuous stream.
CLEAR_STATUS=0x8 clears sticky flags without stopping a measurement. There is no
automatic resynchronization during measurement. Sessions can split a QPSK pair
at an odd target without resetting or dropping its remaining bit.

## One-shot power

1. Write nonzero SAMPLE_LENGTH at 0x08 (default 1024).
2. Write START=0x1 at CONTROL. A valid idle START clears sums/count and latches N.
   START during BUSY is ignored. A zero N sets CONFIG_ERROR and preserves any
   previous completed result.
3. Poll STATUS, checking CONFIG_ERROR before DONE. BUSY includes the final
   arithmetic drain; SAMPLE_COUNT counts accumulated pairs, not just launched
   products. There is no automatic restart.
4. On DONE, read SAMPLE_COUNT, SIGNAL_SUM_L/H and NOISE_SUM_L/H. Results remain
   stable until another valid START or CLEAR. MEASUREMENT_COUNT increments once
   per completed acquisition, modulo 2^32.
5. Compute average signal/noise powers by dividing sums by SAMPLE_COUNT.
   SNR is SIGNAL_SUM/NOISE_SUM and SNR_dB is 10*log10(SNR). With NOISE_SUM=0,
   report the zero-noise condition instead of dividing by zero. Both sums zero
   do not define a useful SNR.

CLEAR=0x2 cancels an active measurement and resets results, counts and statuses,
including the completion counter. CLEAR_STATUS=0x4 only clears DONE/CONFIG_ERROR.
The observer measures the unsaturated signal and noise inputs associated with
accepted adder outputs, not the saturated combined signal. No snapshot command
or sliding-window register exists in this version.

## IQ capture and RAM readback

1. Configure SOURCE_SELECT: 0 is accepted modulator output; 1 is the noise paired
   with an accepted adder output; 2 is accepted noisy output. Three is invalid.
2. Read RAM_DEPTH and write CAPTURE_LENGTH in the range 1..RAM_DEPTH. Its reset
   value follows the depth generic, including depths smaller than 4096.
3. Write TRIGGER=0x1. It latches the source/length and invalidates the previous
   capture. An active-capture trigger is ignored; invalid configuration reports
   CONFIG_ERROR without replacing the prior completed capture.
4. Poll STATUS, checking CONFIG_ERROR/ABORTED before DONE. Read CAPTURED_COUNT.
5. Set RAM_READ_INDEX (global 0x104, local 0x24) to zero. Read up to 62 samples
   from global `0x108 + 4*n` (local `0x28 + 4*n`), n=0..61. Increase the index
   by the number read and repeat until CAPTURED_COUNT samples are retrieved.
   Read only valid words in the final partial window. Low 16 bits are signed I
   and high 16 bits signed Q.
6. For random access, set the index to any captured sample number and read the
   first window word at 0x108. It does not auto-increment and respects WSTRB.
   Each AR handshake latches its own index, so later writes cannot retarget an
   in-flight read. A 33-bit index-plus-offset sum prevents wrap at 2^32.

For 4096 samples, set index=4034 and read the complete last window through
global 0x1FC, or set index=4095 and read only global 0x108. Both reach sample
4095. The old direct RAM base 0x10000 is no longer mapped. No AXI-Stream master
or READOUT command is present.

RAM reads before a completed capture, during capture, beyond the completed
count or on unaligned addresses return SLVERR at the bank, subject to the wrapper
error-reporting limitation described above. Reads already issued to RAM can
finish if a trigger arrives afterward. ABORT=0x2 interrupts capture without
incrementing CAPTURE_COUNT; the partial count remains visible but its RAM data
is not exposed as a completed result. CLEAR_STATUS=0x4 clears sticky flags and
preserves completed RAM validity. CLEAR_CAPTURE_COUNT=0x8 resets only that
counter and wins over an increment on the same edge. WRITE_POINTER is the next
index and can equal RAM_DEPTH when full. RAM content is not reset or initialized.

## Reconfiguration and integration order

Stop BER, power and capture operations first. Disable PRBS and keep the receiver
and modulator enabled long enough to drain advertised and buffered complete
symbols; an incomplete QPSK group may remain. Disable modulator/demodulator,
then issue their FLUSH commands. FLUSH waits for an already advertised stalled
beat, so drain the chain before disabling downstream acceptance. Change PN,
seed, amplitude and modulation while quiet, apply PRBS RESTART, and issue BER
CLEAR_ALL before the next I-first bit. Reenable downstream before upstream.
The adder has no software flush; changing configuration requires the complete
signal path to have drained. A shared reset is the unconditional way to discard
all buffered chain data and restore defaults.

For the current closed top-level, a conservative drain interval is 64 source
clock cycles after the PRBS-disable write has completed, with modulator and
demodulator continuously enabled and no concurrent FLUSH or reset. Convert
this interval using the actual system clock, rounding up. This interval must
be reconsidered if additional buffering or downstream stalls are introduced.

The VUnit launcher at `sim/run_comm_chain_top_tb.py` supplies the source inventory
and dependency ordering. It adds unchanged rtl_common sources
`axi_lite_interconnect_pkg`, `axi_interconnect_single` (required at analysis even
though its branch is inactive) and `axi_lite_interconnect`, then project RTL and
the testbench. It also adds the seven unchanged Box-Muller package/datapath
files in the VHDL-2008 awgn_lib library. Use `python sim/run_comm_chain_top_tb.py -v` from the root, or an
absolute launcher path from another working directory. Generated output defaults
to `sim/vunit_out/`; `-o`/`--output-path` can override it. VUnit discovers the
simulator (Questa in this environment). See the validation report for results.
