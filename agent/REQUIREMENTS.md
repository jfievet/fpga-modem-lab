###################################################################
## Version 1.4
###################################################################


# FPGA Communication Laboratory --- Requirements

This document defines the implementation scope including the version 1.2 wrapper/workflow version 1.3 periodic PRBS error injection/numbered tests, and version 1.4 real AWGN with RAM FIFO and QPSK validation. Version 1.1 established the user-approved implementation choices: direct Corsair AXI4-Lite banks, one-shot power acquisition, and AXI4-Stream capture input with AXI4-Lite RAM readback. BER measurements remain continuous. RULES.md defines development constraints.

## Objective

Implement a complete digital communication chain in VHDL, capable of generating a pseudo-random bitstream, modulating it using BPSK or QPSK, adding Gaussian noise through the reused external Box-Muller generator, demodulating the received signal, and measuring the Bit Error Rate (BER).

The entire design shall be configurable and observable from an external processor through multiple independent AXI4-Lite interfaces.

Architectural simplicity, code readability, and maintainability shall take priority over performance and FPGA resource optimization.

## Overall Architecture

Create a top-level entity named:

`comm_chain_top`

It shall instantiate the following modules:

  Module                       Control interface
  ---------------------------- -------------------
  PRBS Generator               S00_AXI
  BPSK/QPSK Modulator          S01_AXI
  AWGN Generator               S02_AXI
  BPSK/QPSK Demodulator        S03_AXI
  BER Tester                   S04_AXI
  Power Meter                  S05_AXI
  IQ Capture RAM               S06_AXI

Also implement a dedicated complex I/Q adder between the modulator and the demodulator.

The I/Q adder does not require its own AXI4-Lite interface.

The main data path shall be:

PRBS Generator → Modulator → IQ Adder → Demodulator → BER Tester.

The AWGN generator shall provide an I/Q noise stream to the I/Q adder.

The Power Meter shall observe the signal and noise samples actually consumed by the I/Q adder.

The IQ Capture RAM shall allow complex samples to be captured at different locations within the communication chain.

All modules shall be instantiated and interconnected within `comm_chain_top`. Use indexed external AXI port names s00_axi_* through s06_axi_*. IQ capture has an internal AXI4-Stream slave input connected to the selected passive chain tap. There is no external M00_AXIS readout.

## AXI4-Lite Interfaces

The top-level entity shall expose seven independent AXI4-Lite slave interfaces.

Each interface shall have its own independent channels:

-   AW: Write Address.
-   W: Write Data.
-   B: Write Response.
-   AR: Read Address.
-   R: Read Data.

Interface characteristics:

-   Data width: 32 bits.
-   Address width: 32 bits.
-   Byte addressing.
-   WSTRB support.
-   Independent read and write transactions.
-   One outstanding transaction per direction is sufficient.
-   Full compliance with the AXI4-Lite protocol, including cases where AW and W arrive during different clock cycles.
-   Responses shall remain valid until accepted by the master.

Each interface shall have its own independent local address space starting at:

`0x00000000`

There shall be no global address decoding within `comm_chain_top`.

The AXI4-Lite interconnect is external to comm_chain_top. Version 1.2 adds comm_chain_top_wrap, which instantiates the unchanged rtl_common axi_lite_interconnect in serial mode and supplies global-to-local address translation.

The external interconnect shall be responsible for translating global system addresses into local peripheral addresses, including any required base address subtraction.

Each submodule shall therefore be accessible independently, starting from local address zero.

## Register Generation Using Corsair

Use Corsair Register Map Generator to generate the AXI4-Lite register banks.

Use the checked-out Corsair submodule at `external/corsair` (initial revision `v1.0.4-7-gb6477b2`). No project generation procedure existed when inspected. The authorized command is:

`python yaml/generate_registers.py`

Load Corsair directly from that checkout without installing Corsair through pip. Use its native register-map model and VHDL generator with `interface=axil`. Each generated bank directly terminates its IP's AXI4-Lite interface; do not insert `axi_lite_slave`, another common AXI bridge, or a handwritten register bank.

Version generation-input adaptations in `yaml/` for the native AXI template's handshake, error response and capture RAM read routing requirements. Never edit generated output or the external Corsair checkout by hand. The native Corsair field logic remains responsible for configuration, byte strobes and command pulses. Generate HTML from the same Corsair model. Report missing Python dependencies explicitly.

Create an independent register description for each of the seven configurable modules.

For each module, generate:

-   The register description source file.
-   The VHDL register bank RTL.
-   Any associated VHDL packages.
-   An HTML file documenting the register map.

There shall be seven independent HTML register documentation files.

Each HTML file shall document:

-   Local register addresses.
-   Register names.
-   Bit fields.
-   Access types.
-   Reset values.
-   Functional descriptions.

All configuration registers shall support both write and readback operations.

Status and measurement registers shall be read-only.

Commands such as START, STOP, CLEAR, and TRIGGER shall be implemented as single-clock-cycle pulses triggered by writing a logic 1 to the corresponding command bit.

Command bits shall read back as zero.

If the available Corsair version does not directly support this behavior, implement the required logic around the generated register bank.

Do not replace Corsair with manually implemented register banks.

If Corsair or its execution procedure is unavailable, explicitly report the blocking issue.

Register and HTML generation are authorized. Version 1.2 additionally authorizes RTL/testbench compilation and VUnit simulation/debugging. Synthesis and FPGA implementation remain outside scope.

## AXI4-Stream Interfaces

Use simple AXI4-Stream interfaces containing:

-   TDATA.
-   TVALID.
-   TREADY.

Do not use TLAST, TKEEP, TID, or TDEST, since the communication data stream is continuous.

### 6.1 Binary Streams

For binary streams:

-   TDATA width: 8 bits.
-   Bit 0 contains the useful binary data.
-   Bits 7 downto 1 shall be set to zero.

### 6.2 Complex I/Q Streams

For complex I/Q streams:

-   TDATA width: 32 bits.
-   Bits 15 downto 0: signed 16-bit I component.
-   Bits 31 downto 16: signed 16-bit Q component.
-   Use two's complement representation.

### 6.3 Handshake Behavior

A transaction occurs only when TVALID and TREADY are both asserted.

When TVALID is asserted and TREADY is deasserted:

-   TVALID shall remain asserted.
-   TDATA shall remain stable.
-   Data shall not be lost.
-   Generator states shall not advance prematurely.

All functional modules shall correctly support AXI4-Stream backpressure.

The Power Meter and IQ Capture RAM are passive observation modules and shall never block the main communication chain.

They shall observe completed AXI4-Stream transactions without introducing backpressure.

## PRBS Generator --- S00_AXI

### 7.1 Functional Requirements

Implement a pseudo-random binary sequence generator based on an LFSR.

The following sequences shall be selectable:

-   PN8.
-   PN15.
-   PN23.
-   PN31.

Use the following primitive polynomials:

  Sequence   Polynomial
  ---------- -----------------------
  PN8        x⁸ + x⁶ + x⁵ + x⁴ + 1
  PN15       x¹⁵ + x¹⁴ + 1
  PN23       x²³ + x¹⁸ + 1
  PN31       x³¹ + x²⁸ + 1

Create a common VHDL package defining the PRBS generation conventions so that the PRBS Generator and BER Tester use exactly the same implementation conventions.

Explicitly document:

-   LFSR shift direction.
-   Output bit.
-   Feedback taps.
-   Initialization convention.
-   Bit transmission order.

Use a configurable 32-bit seed.

The all-zero LFSR state shall be prohibited.

If an invalid seed is configured, use a valid default seed and assert an error status flag.

### 7.2 Bit Rate Configuration

The binary bit rate shall be configurable through AXI4-Lite.

Use an integer clock divider.

The nominal bit rate shall be:

Rb = Fclk / BIT_PERIOD

BIT_PERIOD represents the number of clock cycles between two consecutive bits.

A BIT_PERIOD value of zero shall be interpreted as 1.

When backpressure occurs, the effective bit rate may be lower than the configured nominal bit rate.

The LFSR shall advance only when a bit is accepted by the downstream module.

Provide a 64-bit counter containing the total number of transmitted bits.

### 7.3 Register Map

  Address   Register      Access   Reset
  --------- ------------- -------- ------------
  0x00      CONTROL       RW/CMD   0
  0x04      STATUS        RO       0
  0x08      PN_SELECT     RW       3
  0x0C      SEED          RW       0x7FFFFFFF
  0x10      BIT_PERIOD    RW       100
  0x14      BIT_COUNT_L   RO       0
  0x18      BIT_COUNT_H   RO       0
  0x1C      LFSR_STATE    RO       PN31 seed

CONTROL:

-   Bit 0: ENABLE.
-   Bit 1: RESTART, LFSR reinitialization command.
-   Bit 2: CLEAR_COUNTER.
-   Bit 3: ERROR_ENABLE, persistent RW, reset zero.

STATUS:

-   Bit 0: RUNNING.
-   Bit 1: INVALID_SEED.
-   Bit 2: BACKPRESSURE.

PN_SELECT:

-   0: PN8.
-   1: PN15.
-   2: PN23.
-   3: PN31.

All other bits are reserved.

### Periodic error injection (version 1.3)

ERROR_ENABLE at CONTROL bit 3 enables deterministic inversion of every 1000th accepted output bit. Count only TVALID/TREADY handshakes; do not advance the injection phase during backpressure or idle cycles. Invert only TDATA bit 0, not the LFSR state. Bits 7:1 remain zero. The first injected error follows 999 clean accepted bits.

A mode change is applied only when there is no advertised bit or the advertised bit is accepted on that edge. An already advertised stalled bit retains its previous data and injection decision. Reset, an applied RESTART, and each applied error-mode transition reset the injection phase. Merely pausing source ENABLE preserves the phase; an already advertised beat may drain. CLEAR_COUNTER resets BIT_COUNT only, not the injection phase.

CONTROL=0x9 enables transmission and injection; 0x1 disables injection while leaving transmission enabled. Preserve ERROR_ENABLE on mixed CONTROL writes if the mode should remain on (RESTART while enabled: 0xB; CLEAR_COUNTER while enabled: 0xD). The requested mode is readable immediately through Corsair; its application may wait for a stalled advertised beat to retire. No new register word or global address is allocated.

## BPSK/QPSK Modulator --- S01_AXI

### 8.1 Functional Requirements

Implement a complex baseband digital modulator.

Do not implement:

-   FIR filters.
-   Root Raised Cosine filters.
-   Pulse shaping filters.
-   Interpolation.
-   Oversampling.
-   Numerically Controlled Oscillators.
-   Real carrier generation.
-   RF conversion.

One complex sample shall represent one symbol.

The modulator shall support both BPSK and QPSK. Keep bit grouping and constellation mapping separable so future 16-QAM, 64-QAM and higher orders can use a constellation RAM/ROM. Do not implement higher-order modulation or a programmable constellation memory in this initial version.

### 8.2 BPSK Modulation

For a configurable amplitude A, use the following mapping:

  Bit      I   Q
  ----- ---- ---
  0       +A   0
  1       -A   0

One accepted input bit shall produce one complex output symbol.

### 8.3 QPSK Modulation

Group two consecutive input bits to form one complex symbol.

The first received bit corresponds to the I component.

The second received bit corresponds to the Q component.

  Bits      I    Q
  ------ ---- ----
  00       +A   +A
  01       +A   -A
  11       -A   -A
  10       -A   +A

Use Gray mapping.

Amplitude A represents the amplitude of each individual component, not the total complex symbol amplitude.

Do not implement automatic power normalization between BPSK and QPSK.

Software may configure different amplitudes to achieve a specific signal power or energy per bit.

### 8.4 Register Map

  Address   Register         Access   Reset
  --------- ---------------- -------- -------
  0x00      CONTROL          RW/CMD   0
  0x04      STATUS           RO       0
  0x08      MODULATION       RW       0
  0x0C      AMPLITUDE        RW       8192
  0x10      SYMBOL_COUNT_L   RO       0
  0x14      SYMBOL_COUNT_H   RO       0

CONTROL:

-   Bit 0: ENABLE.
-   Bit 1: CLEAR_COUNTER.
-   Bit 2: FLUSH.

STATUS:

-   Bit 0: RUNNING.
-   Bit 1: PARTIAL_SYMBOL.
-   Bit 2: BACKPRESSURE.

MODULATION:

-   0: BPSK.
-   1: QPSK.

AMPLITUDE:

-   Bits 14 downto 0: positive amplitude ranging from 0 to 32767.

Modulation changes shall be performed while the module is disabled.

The FLUSH command shall discard any incomplete QPSK symbol and pending data. An already advertised output beat shall remain stable until accepted; defer its removal when stalled. Block new input until the flush completes. Apply the same rule to demodulator FLUSH, discarding unadvertised remaining bits after the advertised bit is accepted.

## AWGN Generator --- S02_AXI (version 1.4)

Integrate the unchanged external `bm_axis_rtl` generator and its required packages/datapath blocks in a separate VHDL-2008 library. Keep project RTL VHDL-1993. Translate the common synchronous active-high reset to the generator's synchronous active-low reset. Use its default signed 24-bit scalar output with 18 fractional bits and fixed reproducible seed 0x123456789ABCDEF1. Automatically issue even batches of 65536 scalar samples.

### FIFO and I/Q conversion

Place a portable synchronous RAM FIFO after the generator. Propagate G_AWGN_FIFO_DEPTH through the wrapper, chain and noise module, default 1024 scalar RAM slots, requiring a power of two >=2. Do not reset RAM cells or its raw read-data register. Reset control pointers, occupancy, read validity and formatter state instead. A registered read slot and formatter registers are additional to the RAM capacity. Block writes when full, reads when empty, and update occupancy from accepted RAM transfers, including simultaneous reads/writes. Prevent ambiguous same-address RAM collisions.

Start filling automatically after reset release even while NOISE_ENABLE=0. Block scalar reads until the first full condition is observed; latch FIFO_PRIMED until reset/RESTART. Thereafter refill continuously, including after depletion, without waiting to become full again. A full FIFO backpressures the unchanged generator; an enabled empty FIFO stalls the noise stream rather than fabricating zeros.

Consume consecutive scalar samples as I, Q, I, Q, ...; pack signed I into bits 15:0 and Q into bits 31:16. Preserve partial pairs and advertised beats under backpressure. When noise is disabled, output zero-valued complex samples without draining the FIFO. Enable changes apply between advertised transfers.

Store unscaled samples in the FIFO. NOISE_GAIN remains unsigned Q1.15 relative to full scale 32768, so integer register code G yields approximately G ADC-unit standard deviation per component. Multiply signed 24-bit Q5.18 samples by a signed-extended 17-bit positive gain code, using a 41-bit product. Round to nearest (ties away from zero), shift by 18 fractional bits and saturate to signed 16 bits. Latch gain for each I/Q pair. No hardware division is permitted.

RESTART waits for any advertised stalled beat to retire, then synchronously resets the generator, FIFO, startup threshold and I-first framing. Regeneration/refill starts automatically. RESTART does not clear SAMPLE_COUNT; CLEAR_COUNTER resets that count only. SAMPLE_COUNT counts complex AXI transfers into the adder, including bypass zeros and any prefetched pair, not raw samples generated.

### Register map

| Address | Register | Access | Reset |
|---|---|---|---|
| 0x00 | CONTROL | RW/CMD | 0 |
| 0x04 | STATUS | RO | 0x12 |
| 0x08 | NOISE_GAIN | RW | 0 |
| 0x0C | SEED_I | RW | 1 |
| 0x10 | SEED_Q | RW | 2 |
| 0x14 | SAMPLE_COUNT_L | RO | 0 |
| 0x18 | SAMPLE_COUNT_H | RO | 0 |

CONTROL: NOISE_ENABLE bit 0, RESTART bit 1, CLEAR_COUNTER bit 2. STATUS: PLACEHOLDER_ACTIVE bit 0 always zero, NOISE_IMPLEMENTED bit 1 always one, FIFO_FULL bit 2, FIFO_PRIMED bit 3, FIFO_EMPTY bit 4. FIFO_EMPTY includes the scalar read register. FIFO_FULL refers to occupied RAM slots. Dynamic flags may change before software's first read.

SEED_I and SEED_Q remain stored/readable but reserved and inactive, as approved for this initial integration. The fixed external generic seed is restored on RESTART; no runtime seed loading or external edits are included. No new register words or address changes are introduced.

## IQ Adder

Create an independent module named:

`iq_adder`

This module shall provide:

-   One AXI4-Stream slave interface for the useful signal.
-   One AXI4-Stream slave interface for the noise.
-   One AXI4-Stream master interface for the noisy signal.

Perform the following operations:

Iout = Isignal + Inoise

Qout = Qsignal + Qnoise

Additions shall be performed using 17-bit signed arithmetic.

Apply saturation to the signed 16-bit output range:

-   Maximum value: +32767.
-   Minimum value: -32768.

Arithmetic wrap-around shall not be allowed.

The module shall consume exactly one signal sample and one noise sample for each output sample.

Provide internal registers to accommodate differences in the availability of the two input streams.

Provide the Power Meter with the two samples actually associated with each generated noisy output sample.

Do not independently measure noise samples that have not been consumed by the communication chain.

## BPSK/QPSK Demodulator --- S03_AXI

### 11.1 Functional Requirements

Implement a hard-decision demodulator.

The demodulator shall receive complex I/Q samples through AXI4-Stream.

Do not implement:

-   Matched filters.
-   Symbol synchronization.
-   Carrier synchronization.
-   Clock recovery.
-   Costas loops.
-   Automatic Gain Control.
-   Automatic phase correction.

Assume that each complex sample corresponds to a correctly synchronized symbol.

### 11.2 BPSK Demodulation

-   If I is positive or zero, output bit 0.
-   If I is negative, output bit 1.

### 11.3 QPSK Demodulation

-   The first bit shall be determined by the sign of I.
-   The second bit shall be determined by the sign of Q.

Both bits shall be transmitted sequentially through the output AXI4-Stream interface.

The demodulator shall not accept a new symbol unless it can store or transmit the remaining bits from the previous symbol.

### 11.4 Register Map

  Address   Register         Access   Reset
  --------- ---------------- -------- -------
  0x00      CONTROL          RW/CMD   0
  0x04      STATUS           RO       0
  0x08      MODULATION       RW       0
  0x0C      SYMBOL_COUNT_L   RO       0
  0x10      SYMBOL_COUNT_H   RO       0
  0x14      BIT_COUNT_L      RO       0
  0x18      BIT_COUNT_H      RO       0

CONTROL:

-   Bit 0: ENABLE.
-   Bit 1: CLEAR_COUNTERS.
-   Bit 2: FLUSH.

STATUS:

-   Bit 0: RUNNING.
-   Bit 1: BACKPRESSURE.
-   Bit 2: PENDING_BITS.

MODULATION:

-   0: BPSK.
-   1: QPSK.

## BER Tester --- S04_AXI

### 12.1 General Functional Requirements

Implement a Bit Error Rate measurement module.

The module shall contain its own reference PRBS generator.

It shall support the same sequences as the transmitting PRBS Generator:

-   PN8.
-   PN15.
-   PN23.
-   PN31.

Reuse the common PRBS package.

The BER Tester shall be capable of synchronizing to the received PRBS sequence without requiring a direct connection to the transmitting PRBS Generator.

Use a simple acquisition method based on reconstructing the LFSR state from received bits, followed by verification over a configurable number of consecutive bits.

Precisely document the LFSR state reconstruction procedure according to the selected PRBS conventions.

Once synchronization has been acquired, the reference LFSR shall operate independently of the received bits.

A received bit error shall not modify the reference LFSR state.

### 12.2 Manual I/Q Ambiguity Selection

The BER Tester shall support manual selection of phase ambiguities and I/Q permutations.

Do not implement an automatic search for the best ambiguity configuration.

For QPSK, support the following eight configurations:

  Value   Transformation
  ------- ----------------
  0       I, Q
  1       -I, Q
  2       I, -Q
  3       -I, -Q
  4       Q, I
  5       -Q, I
  6       Q, -I
  7       -Q, -I

The correction may be applied directly to the demodulated bits.

A sign inversion corresponds to an inversion of the associated bit.

An I/Q permutation corresponds to swapping the two bits of a QPSK symbol.

The BER Tester shall store both bits of a QPSK symbol before applying the selected transformation. It shall sustain one input bit per clock without backpressure, including when swapping I/Q or crossing measurement boundaries. Preserve symbol pairing and reference phase across sessions, including odd TARGET_BITS.

The first bit always corresponds to I, and the second bit always corresponds to Q.

For BPSK, only inversion of the I bit shall be used.

Other transformations are not applicable.

### 12.3 Measurement Sequence

Software shall configure:

-   PRBS type.
-   Modulation type.
-   I/Q ambiguity.
-   Number of bits required for synchronization.
-   Number of bits to measure, on 64 bits.

Software shall then issue a START command.

The module shall:

1.  Reset the current measurement counters.
2.  Acquire PRBS synchronization.
3.  Verify synchronization.
4.  Start the measurement.
5.  Count received bits.
6.  Count erroneous bits.
7.  Stop the measurement exactly when the configured number of bits has been reached.
8.  Copy the results into dedicated registers containing the last completed measurement.
9.  Increment the completed measurement counter.
10. Assert the DONE status.
11. Immediately begin the next measurement without losing incoming bits or resetting the synchronized reference LFSR.

The module shall automatically restart measurements until STOP or CLEAR_ALL is issued. Consecutive sessions shall have no counting dead time. START acquires synchronization once; STOP disables measurement and discards the incomplete session. The input TREADY shall be permanently asserted, including during acquisition, disabled operation and session boundaries.

Registers containing the last completed measurement shall remain stable throughout the next measurement.

A measurement interrupted by a STOP command shall not overwrite the results of the last completed measurement.

An interrupted measurement shall not increment the completed measurement counter.

During an active measurement, do not perform automatic resynchronization, as this could hide bit errors.

Provide a configurable synchronization acquisition timeout expressed as a number of received bits.

A timeout value of zero shall disable the timeout mechanism.

A target measurement length of zero or SYNC_LENGTH of zero shall generate a configuration error and shall not start a measurement. BPSK accepts ambiguity values 0 and 1 only. START while busy is ignored. Command priority is CLEAR_ALL, then STOP, then START. STOP takes priority over a completion on the same edge.

QPSK input parity is tracked while idle; START and STOP preserve it. CLEAR_ALL resets the pairing origin. After a flush or reconfiguration, issue CLEAR_ALL while the chain is quiescent so that the next demodulated bit is I. START during an existing stream discards an incomplete starting pair and acquires from a complete subsequent pair. SYNC_TIMEOUT and SYNC_BIT_COUNT count raw received bits during acquisition, including QPSK pipeline latency; successful verification takes priority over timeout on the same edge.

The module shall continue consuming the incoming data stream when no measurement is active, in order to avoid blocking the communication chain.

### 12.4 BER Calculation

Do not implement hardware division.

Software shall calculate:

BER = LAST_ERROR_COUNT / LAST_BIT_COUNT

All bit and error counters shall be 64 bits wide.

The completed measurement counter shall be 32 bits wide.

Software shall be able to monitor the difference between two consecutive readings of this counter to detect newly completed measurements.

The counter may operate modulo 2³².

Only the latest completed measurement shall be stored.

### 12.5 Register Map

  Address   Register            Access   Reset
  --------- ------------------- -------- ---------
  0x00      CONTROL             CMD      0
  0x04      STATUS              RO       0
  0x08      PN_SELECT           RW       3
  0x0C      MODULATION          RW       0
  0x10      IQ_AMBIGUITY        RW       0
  0x14      SYNC_LENGTH         RW       64
  0x18      TARGET_BITS_L       RW       1000000
  0x1C      TARGET_BITS_H       RW       0
  0x20      CURRENT_BITS_L      RO       0
  0x24      CURRENT_BITS_H      RO       0
  0x28      CURRENT_ERRORS_L    RO       0
  0x2C      CURRENT_ERRORS_H    RO       0
  0x30      LAST_BITS_L         RO       0
  0x34      LAST_BITS_H         RO       0
  0x38      LAST_ERRORS_L       RO       0
  0x3C      LAST_ERRORS_H       RO       0
  0x40      MEASUREMENT_COUNT   RO       0
  0x44      SYNC_TIMEOUT        RW       65536
  0x48      SYNC_BIT_COUNT      RO       0

CONTROL:

-   Bit 0: START.
-   Bit 1: STOP.
-   Bit 2: CLEAR_ALL.
-   Bit 3: CLEAR_STATUS.

STATUS:

-   Bit 0: BUSY.
-   Bit 1: SYNCHRONIZING.
-   Bit 2: SYNCHRONIZED.
-   Bit 3: MEASURING.
-   Bit 4: DONE.
-   Bit 5: SYNC_TIMEOUT_ERROR.
-   Bit 6: CONFIG_ERROR.
-   Bit 7: ABORTED.

Configuration parameters shall be latched when START is issued and retained across automatic sessions until STOP or CLEAR_ALL. Software writes shall not affect active sessions.

CLEAR_ALL shall be accepted in any state, stop measurement, reset synchronization, current and last results, measurement count and status. Configuration registers are preserved. CLEAR_ALL has priority over START and STOP.

## Power Meter --- S05_AXI

### Functional behavior

Perform one-shot acquisition of N complex sample pairs on START. Observe the signal/noise pairs associated with completed I/Q adder output transactions. Never backpressure the chain.

Latch SAMPLE_LENGTH on START; valid N is 1 through 0xFFFFFFFF, reset 1024. A zero length reports CONFIG_ERROR, does not start and preserves previous completed results. START during BUSY is ignored. Software writes do not affect an active acquisition.

For exactly N observed pairs, accumulate I_signal^2 + Q_signal^2 and I_noise^2 + Q_noise^2 into separate unsigned 64-bit accumulators. Each instantaneous unsigned power fits 32 bits, including I=Q=-32768 (power 2^31). No division, sliding window, circular memory, window pointers or power-depth generic shall be implemented.

Accept a pair every clock while acquiring; account for arithmetic pipeline latency when stopping. SAMPLE_COUNT counts accumulated pairs. BUSY remains asserted while the last products drain. At completion atomically publish SIGNAL_SUM and NOISE_SUM, increment MEASUREMENT_COUNT modulo 2^32, deassert BUSY and assert sticky DONE. Results are zero during acquisition and stable after DONE until the next accepted START or CLEAR. There is no automatic restart.

CLEAR has highest priority, cancels any in-flight acquisition and resets counters, results and statuses while preserving configuration. CLEAR_STATUS clears DONE and CONFIG_ERROR without modifying results or an active acquisition. Software may calculate average powers by dividing completed sums by SAMPLE_COUNT, and SNR from the ratio of sums; zero noise power requires software handling.

### Register map

| Address | Register | Access | Reset |
|---|---|---|---|
| 0x00 | CONTROL | CMD | 0 |
| 0x04 | STATUS | RO | 0 |
| 0x08 | SAMPLE_LENGTH | RW | 1024 |
| 0x0C | SAMPLE_COUNT | RO | 0 |
| 0x10 | SIGNAL_SUM_L | RO | 0 |
| 0x14 | SIGNAL_SUM_H | RO | 0 |
| 0x18 | NOISE_SUM_L | RO | 0 |
| 0x1C | NOISE_SUM_H | RO | 0 |
| 0x20 | MEASUREMENT_COUNT | RO | 0 |

CONTROL bits: START=0, CLEAR=1, CLEAR_STATUS=2. STATUS bits: BUSY=0, DONE=1, CONFIG_ERROR=2. All other bits are reserved.

## IQ Capture RAM --- S06_AXI

### 14.1 Objective

Create a module allowing complex I/Q samples from the communication chain to be captured and read back by an external processor.

The module shall have its own independent AXI4-Lite slave interface and a 32-bit AXI4-Stream slave for writing captured samples. An upstream selector presents only completed transactions at the chosen chain tap. Its TREADY is permanently high; outside capture the incoming observations are discarded. RAM readback uses AXI4-Lite only; no AXI4-Stream master is provided.

Use a memory architecture suitable for Block RAM inference.

The memory depth shall be configurable through a VHDL generic:

`G_IQ_CAPTURE_DEPTH = 4096`

Each memory location shall contain one 32-bit complex sample:

-   Bits 15 downto 0: I component.
-   Bits 31 downto 16: Q component.

### 14.2 Capture Source Selection

Provide a multiplexer allowing software to select the source of the captured samples.

  Value   Source
  ------- --------------------------------------
  0       I/Q signal at the modulator output
  1       I/Q noise consumed by the adder
  2       Noisy I/Q signal at the adder output

The default source shall be the noisy I/Q signal.

The module shall observe completed AXI4-Stream transactions.

It shall never block the main communication chain.

### 14.3 Capture Sequence

Software shall configure:

-   Capture source.
-   Number of samples to capture.

Software shall then issue a TRIGGER command.

The module shall:

1.  Reset its write pointer.
2.  Reset its captured sample counter.
3.  Assert the BUSY status.
4.  Wait for the next valid sample.
5.  Store consecutive samples into RAM.
6.  Automatically stop the capture when the configured number of samples has been reached.
7.  Assert the DONE status.
8.  Increment the completed capture counter.
9.  Preserve the captured data until the next capture.

Do not implement circular capture or pre-trigger functionality in this initial version.

The number of samples to capture shall range from 1 to G_IQ_CAPTURE_DEPTH.

Invalid configurations shall be reported and shall not initiate a capture.

A trigger received during an active capture shall be ignored.

An ABORT command shall interrupt the capture without incrementing the completed capture counter.

### RAM Readback

Provide a 62-word indexed read-only RAM window in the local AXI4-Lite space at 0x28 through 0x11C. RAM_READ_INDEX at local 0x24 is a 32-bit RW register, reset zero, selecting the first captured sample exposed by the window. Word n at local 0x28 + 4*n reads sample RAM_READ_INDEX+n for n=0..61. There is no automatic increment. Software advances the index for the next chunk or selects any sample directly.

Latch RAM_READ_INDEX separately at each AR handshake. Form the effective index on 33 bits so index-plus-offset cannot wrap to an apparently valid sample. The physical RAM depth remains configurable (default 4096) independently of the 62-word aperture; it is bounded by the positive integer index type and target FPGA resources, not the AXI window size.

RAM reads require a completed capture and an effective index below CAPTURED_COUNT; all other window reads return SLVERR at the generated bank. RAM writes return SLVERR. CLEAR_STATUS preserves completed RAM validity; reset or a new accepted TRIGGER invalidates it. ABORT preserves the partial count but does not expose partial contents as a completed capture. Reads issued to the RAM before capture starts may complete; new window reads during capture are rejected. Account for synchronous RAM read latency and hold AXI responses until accepted.

The Corsair-generated S06 bank includes this local read routing as a generation-input extension. Do not add a separate AXI-L slave. RAM_BASE_ADDRESS returns local window base 0x28. WRITE_POINTER is the next sequential index and can equal RAM_DEPTH after a full capture. No AXI4-Stream master/readout is present.

### 14.5 Register Map

  Address           Register           Access   Reset
  ----------------- ------------------ -------- ---------------
  0x00              CONTROL            CMD      0
  0x04              STATUS             RO       0
  0x08              SOURCE_SELECT      RW       2
  0x0C              CAPTURE_LENGTH     RW       4096\*
  0x10              CAPTURED_COUNT     RO       0
  0x14              CAPTURE_COUNT      RO       0
  0x18              RAM_DEPTH          RO       Generic
  0x1C              WRITE_POINTER      RO       0
  0x20              RAM_BASE_ADDRESS   RO       0x00000028
  0x24              RAM_READ_INDEX     RW       0
  0x28..0x11C       IQ_SAMPLE_WINDOW   RO       No valid capture

\*The reset value shall be compatible with the memory depth defined by the generic.

CONTROL:

-   Bit 0: TRIGGER.
-   Bit 1: ABORT.
-   Bit 2: CLEAR_STATUS.
-   Bit 3: CLEAR_CAPTURE_COUNT.

STATUS:

-   Bit 0: BUSY.
-   Bit 1: DONE.
-   Bit 2: RAM_FULL.
-   Bit 3: CONFIG_ERROR.
-   Bit 4: ABORTED.

Configuration parameters shall be latched when the TRIGGER command is issued.

## Register Access Consistency

For all modules:

-   All reserved bits shall read back as zero.
-   Writes to read-only registers shall be ignored or rejected in a documented manner.
-   Accesses to unimplemented addresses shall return an AXI4-Lite error response.
-   Commands shall respect AXI4-Lite byte strobes WSTRB.
-   Configuration values shall be readable.
-   Status registers shall reflect the actual state of the corresponding module.

For 64-bit counters exposed through two 32-bit registers, implement a coherent readback convention.

Prefer latching the upper 32 bits when the lower 32 bits are read.

If this functionality is difficult to integrate with Corsair, document a software HIGH-LOW-HIGH readback procedure, repeating the operation whenever the two HIGH values differ.

For the last completed BER measurement results, software shall additionally verify that MEASUREMENT_COUNT has not changed while reading the complete set of measurement registers.

For the Power Meter, wait for DONE and read the completed stable results before issuing another START or CLEAR.

## Top-Level Generics

Provide at least the following top-level generics:

-   G_CLK_FREQ_HZ: 100000000.
-   G_IQ_CAPTURE_DEPTH: 4096.
-   G_AWGN_FIFO_DEPTH: 1024 scalar samples (power of two >=2).

Keep I/Q interfaces fixed at 16 bits per component for this initial version.

Keep power accumulators and bit counters at 64 bits.

Avoid making the entire design unnecessarily generic.

## Reset Behavior

After reset:

-   The PRBS Generator shall be disabled.
-   The modulator shall be disabled.
-   The demodulator shall be disabled.
-   Noise generation shall be disabled.
-   AWGN shall provide bypass zeros and automatically generate raw Gaussian samples until its FIFO is full.
-   The BER Tester shall be idle.
-   The Power Meter shall be idle with no valid result.
-   The IQ Capture RAM shall be idle.
-   All counters shall be reset to zero.
-   All state machines shall be in their initial states.
-   No previous RAM content shall be considered valid.
-   AXI4-Lite interfaces shall remain accessible once reset is released.

## Software Integration Documentation

Create documentation describing the following configuration and operating sequences.

### 19.1 Starting BPSK Communication Without Noise

1.  Disable the PRBS Generator.
2.  Configure the PRBS type and seed.
3.  Configure the bit rate.
4.  Configure the modulator for BPSK.
5.  Configure the signal amplitude.
6.  Configure the demodulator for BPSK.
7.  Disable noise generation.
8.  Enable the demodulator.
9.  Enable the modulator.
10. Enable the PRBS Generator.

### 19.2 BER Measurement

1.  Configure the PRBS type.
2.  Configure the modulation type.
3.  Configure the I/Q ambiguity.
4.  Configure the number of bits to measure.
5.  Read MEASUREMENT_COUNT.
6.  Issue the START command.
7.  Monitor MEASUREMENT_COUNT and STATUS continuously. Use the modulo-2\^32 delta to detect completed or missed measurements. Read the counter before and after the complete last-result register set and retry if it changes. Configure TARGET_BITS so that the session duration exceeds the worst-case polling plus readout latency with margin. If delta exceeds one, report missed sessions; only the newest result is retained.
8.  Read the results of the last completed measurement.
9.  Calculate the BER in software. Accumulate only successfully retrieved, distinct measurements; do not silently treat missed sessions as observed. Issue STOP to terminate continuous measurement.

### 19.3 Power Measurement

1. Configure SAMPLE_LENGTH to a nonzero number of pairs.
2. Issue START; results and SAMPLE_COUNT are cleared.
3. Poll STATUS until DONE or CONFIG_ERROR.
4. Read SAMPLE_COUNT, SIGNAL_SUM and NOISE_SUM while no other software starts or clears this IP.
5. Calculate average powers and SNR in software. With NOISE_ENABLE=0, noise sum is zero.
6. Issue another START for a new independent measurement, or CLEAR to discard results.

### 19.4 IQ Capture

1.  Select the capture source.
2.  Configure the number of samples to capture.
3.  Issue the TRIGGER command.
4.  Wait for DONE.
5.  Read CAPTURED_COUNT.
6.  Set RAM_READ_INDEX to zero, read up to 62 window words starting at local 0x28, then advance RAM_READ_INDEX by the number read. Repeat until CAPTURED_COUNT words have been retrieved.

Also document the procedure for changing the modulation type and PRBS configuration, including disabling and flushing the relevant modules beforehand.

## Expected Deliverables

At the end of the task, provide:

-   All functional VHDL RTL source files.
-   The complete top-level entity.
-   The seven independent Corsair register descriptions.
-   The seven generated AXI4-Lite register banks.
-   The seven independent HTML register documentation files.
-   Register generation scripts.
-   Architecture documentation.
-   Software integration documentation.
-   A README file.
-   A summary of architectural decisions.
-   A summary of the manual static code review.
-   A list of any identified limitations, incompatibilities, or blocking issues.

Do not introduce additional features that are not explicitly requested.

The objective is to obtain a simple, complete, modular, readable, maintainable, and easily extensible initial implementation of the digital communication chain.

Prioritize correctness and simplicity over unnecessary architectural complexity.

Adapt to the existing repository structure and coding conventions whenever possible, provided they do not conflict with these requirements.

## Integration inputs and approved reuse

- Corsair: `external/corsair`; command: `python yaml/generate_registers.py`; no pip installation of Corsair.
- AWGN source: `external/awgn_generator/src/bm_axis_rtl.vhd`, integrated unchanged in version 1.4 through reset/stream adaptation and a RAM FIFO.
- Reuse compatible modules or patterns from `external/spi_register_bridge/rtl_common`. The capture RAM is adapted from its synchronous write-first RAM pattern, without fixed initialization, with project-specific width and depth. Do not use its AXI-L register slaves in place of Corsair. Keep external submodules unchanged and record provenance of local adaptations.
- Board, transport and Python GUI implementation are outside this RTL scope.
- No compilation or functional validation is requested.


###################################################################
## Version 1.2
###################################################################

Create a wrapper in the comm_chain_top_wrap.vhd file located in src folder
The wrapper shall include the axi_lite_interconnect from the rtl_common/src folder with USE_SERIAL_INTERCONNECT set as TRUE
Instantiate the wrapper in the testbench run_comm_chain_top_tb (vunit based), modify it, to perform a test case with what is in:
  19.1 Starting BPSK Communication Without Noise
  upto 19.4
The launch script of the tb is in sim folder called run_comm_chain_top_tb.py
For each step in the tb, use vunit info 
Iterate and debug the testbench until it works, modify the rtl code also if needed (rtl common should not be modified, ask if you need)
Make fit the interconnect within 128 registers

### Version 1.2 compact wrapper map

The wrapper exposes one 32-bit scalar AXI4-Lite input. All 128 words from global 0x000 through 0x1FC are allocated: 65 existing register words, one RAM_READ_INDEX word, and 62 read-only IQ RAM window words. There are no gaps or duplicate aliases in this window. Addresses are byte addresses.

| IP | Global range | Words | Local register addressing |
|---|---|---|---|
| PRBS | 0x000..0x01F | 0..7 | subtract 0x000 |
| Modulator | 0x020..0x037 | 8..13 | subtract 0x020 |
| AWGN generator | 0x038..0x053 | 14..20 | subtract 0x038 |
| Demodulator | 0x054..0x06F | 21..27 | subtract 0x054 |
| BER | 0x070..0x0BB | 28..46 | subtract 0x070 |
| Power | 0x0BC..0x0DF | 47..55 | subtract 0x0BC |
| IQ registers including index | 0x0E0..0x107 | 56..65 | subtract 0x0E0 |
| IQ RAM window | 0x108..0x1FF | 66..127 | subtract 0x0E0 |

RAM_READ_INDEX is at global 0x104. RAM_BASE_ADDRESS at global 0x100 returns local 0x28; adding the capture base gives global 0x108. This replaces the earlier broad direct RAM aperture and the proposed 128 KiB-per-IP map. Keep comm_chain_top's seven independent local interfaces; the wrapper performs translation because rtl_common serial mode forwards global addresses unchanged. Configure USE_SERIAL_INTERCONNECT=TRUE, synchronous active-high reset and one upstream/seven downstream enabled ports. Do not modify rtl_common without user approval.

The existing rtl_common scheduler does not propagate downstream RRESP/BRESP; this is a documented limitation of the wrapper's error reporting, not a reason to silently alter the external dependency. The requested end-to-end simulation uses valid accesses and must not claim error-path coverage.

Use a VUnit AXI-Lite master and info at every operating step. Exercise two zero-error BPSK BER sessions, one-shot power on 64 and one samples, all three capture sources, indexed windows including overlap checks, and access to sample 4095. Use bounded polling and a watchdog. Fix project RTL/generation inputs as necessary and report actual simulator results. Keep rtl_common unchanged unless the user approves a specific necessary modification.


###################################################################
## Version 1.3
###################################################################
Create in the prbs generator a mode where it is possible to add one error out of 1000 to validate the ber tester
In the testcase name add a number of the testcase like 001 002 003 etc...
For the moment we have only testcase 001
The testcase 002 shall be the same as 001 but with the error mode disabled, then enabled, make several measures, check the ber, then back to disabled, for all do info in the console

### Version 1.3 numbered VUnit regression

Rename the existing test to `test_001_bpsk_no_noise_workflow`, preserving its two 4096-bit zero-error sessions, power checks and all IQ capture checks. Add `test_002_bpsk_error_injection_workflow`, sharing the same reset/configuration, power and capture workflow.

In testcase 002, start BER once with TARGET_BITS=1000 and initially disable injection. Check three completed sessions with zero errors; enable injection live with PRBS CONTROL=0x9 and check three full sessions with exactly one error each (BER=0.001); disable injection live with CONTROL=0x1 and check three more zero-error sessions. Do not restart the PRBS or BER reference between phases. Check that the BER tester remains synchronized and measuring, then STOP once and verify last-result preservation. Leave injection disabled for the remaining common power and capture steps.

After each mode change, allow 64 source clocks for the current closed chain to drain, read the completion counter, and discard the next completed session as a transition session. Log its actual result, but do not assert a steady-state error count on it. Use coherent full-result reads guarded by MEASUREMENT_COUNT, reject missed sessions, and bound polling/watchdog waits. Use VUnit info for every configuration, switch, discarded session and checked result, including bit count, error count and calculated software BER. Testcase 001 and 002 must both pass through the existing launcher. Keep the 128-word map, VHDL-1993 project RTL and unchanged rtl_common dependency.


###################################################################
## Version 1.4
###################################################################
Add the noise generator from the external/awgn_generator/src folder
Add a fifo after the noise generator, the fifo as to fill to full when the reset is released (a ram block fifo)
The fifo has to feed a sample for I and a sample for Q, alternaing IQIQIQIQIQIQ etc...
Create a testcase 003, which set a level of EbN0 and SNR to see around 10e-2 errors of BER, cross check with the power measured from the power module
Do several measures
Modulation has to be QPSK
It shall be possible to activate iplementation of the noise generator with a GENERIC parameter from top


### Version 1.4 QPSK operating point and regression

The user clarified target BER as 0.01 (10^-2) and approved unchanged external code with a fixed seed; AXI seed registers stay reserved. Add test_003_qpsk_awgn_ber_power, preserving tests 001/002 except their noise-implementation status checks. Use VUnit info for every step and measurement. The launcher includes the external AWGN dependencies in awgn_lib (2008); project and rtl_common remain 1993. The global watchdog is 20 ms, with bounded local polling. No synthesis/implementation is requested.

First exercise a depth-four adapter fixture with known raw samples, checking full startup, alternating I/Q order, backpressure stability, concurrent refill and recovery from empty without full rearming. Then run QPSK with PN31, amplitude A=2048, BIT_PERIOD=8, PRBS ERROR_ENABLE=0 and initially NOISE_ENABLE=0. Wait for FIFO_FULL/PRIMED and verify a synchronized clean 10000-bit BER session before enabling AWGN. Leave the BER reference running; drain prior zero-noise data and discard one transition session.

Set NOISE_GAIN=880, nominal sigma=880 per component. For uncoded Gray QPSK at one complex sample per symbol, signal power is 2*A^2, noise power is 2*sigma^2, SNR=signal/noise, Eb/N0=SNR/2 and BER=Q(sqrt(2*Eb/N0)). Ideal BER 0.01 requires Eb/N0 approximately 4.323193 dB and SNR 7.333493 dB. Quantized gain 880 gives Eb/N0 4.326646 dB, SNR 7.336946 dB and theoretical BER approximately 0.009975377.

Check three consecutive 10000-bit noisy BER sessions, each concurrently with a 5000-symbol power acquisition. Require per-session BER 0.005..0.015 and aggregate BER over 30000 bits 0.007..0.013, coherent guarded result reads, no missed sessions and no reacquisition. Require signal power exactly 8388608 ADC-units squared, average noise power within 10 percent of 1548800, and power-derived SNR and Eb/N0 within 0.5 dB of the quantized target. Log measured powers, BER, SNR and Eb/N0 for each trial. Stop BER/transmission and return noise to bypass afterward.



###################################################################
## Version 1.5
###################################################################

Fix IQ Capture RAM Inference
Modification
In src/iq_capture_ram.vhd, replace the existing process with an explicit synchronous RAM read, independent of the write condition:

When en is asserted, always register ram(addr) into a read data register.

When both en and we are asserted, write di into the RAM and separately register the bypass data.

Register the bypass selection to preserve the write-first behavior: after a write operation, dout presents the newly written data.

Preserve the output value when en = '0', the existing latency, the interface ports, the memory depth, and the absence of reset on the memory cells.

###################################################################
## Version 1.6
###################################################################

Instantiate a smaller version of the awgn generator with the following generic in the awgn_generator.vhd file instantiating bm_axis_rtl

--    -- Optimized parameters
--    generic (
--        -- Uniform random number generator
--        BM_U1_BITS               : integer := 32;
--        BM_U2_BITS               : integer := 16;
--        BM_PRNG_BITS             : integer := 64;
--        BM_PRNG_SEED             : std_logic_vector(63 downto 0) := x"123456789ABCDEF1";
--
--        -- Logarithm
--        BM_LOG_XY_BITS           : integer := 24;
--        BM_LOG_X_BITS            : integer := 24;
--        BM_LOG_Y_BITS            : integer := 24;
--        BM_LOG_X_FRAC_BITS       : integer := 20;
--        BM_LOG_Y_FRAC_BITS       : integer := 20;
--        BM_LOG_Z_BITS            : integer := 24;
--        BM_LOG_Z_FRAC_BITS       : integer := 20;
--        BM_LOG_ITERATIONS        : integer := 20;
--        BM_LOG_CONST_BITS        : integer := 24;
--        BM_LOG_CONST_FRAC_BITS   : integer := 22;
--        BM_LOG_OUTPUT_BITS       : integer := 24;
--        BM_LOG_OUTPUT_FRAC_BITS  : integer := 16;
--
--        -- Square root
--        BM_SQRT_INPUT_BITS       : integer := 24;
--        BM_SQRT_INPUT_FRAC_BITS  : integer := 16;
--        BM_SQRT_OUTPUT_BITS      : integer := 18;
--        BM_SQRT_OUTPUT_FRAC_BITS : integer := 14;
--        BM_SQRT_REMAINDER_BITS   : integer := 20;
--
--        -- Trigonometric functions
--        BM_TRIG_XY_BITS          : integer := 16;
--        BM_TRIG_X_BITS           : integer := 16;
--        BM_TRIG_Y_BITS           : integer := 16;
--        BM_TRIG_X_FRAC_BITS      : integer := 13;
--        BM_TRIG_Y_FRAC_BITS      : integer := 13;
--        BM_TRIG_Z_BITS           : integer := 16;
--        BM_TRIG_Z_FRAC_BITS      : integer := 14;
--        BM_TRIG_ITERATIONS       : integer := 16;
--        BM_TRIG_CONST_BITS       : integer := 16;
--        BM_TRIG_CONST_FRAC_BITS  : integer := 15;
--
--        -- Output configuration
--        BM_OUTPUT_BITS           : integer := 16;
--        BM_OUTPUT_FRAC_BITS      : integer := 10;
--        BM_ROUNDING_MODE         : integer := 0;
--        BM_OVERFLOW_MODE         : integer := 0
--    );