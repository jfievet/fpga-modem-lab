# fpga-modem-lab

Portable VHDL-1993 communication laboratory: PRBS, BPSK/QPSK modulation,
real Box-Muller AWGN channel with zero-noise bypass, hard demodulation, continuous BER sessions,
one-shot power measurement and IQ capture RAM.

The integration top is `comm_chain_top_wrap`: one clock, synchronous active-high
reset and one 32-bit AXI4-Lite input covering exactly 128 words (512 bytes).
It contains the unchanged rtl_common serial interconnect and `comm_chain_top`,
whose seven independent Corsair AXI4-Lite banks retain local addressing. Capture RAM receives
an internal AXI4-Stream input and is read through S06_AXI. There is no stream
readout master. The noise engine reuses the unchanged external Box-Muller core. Its raw RAM
FIFO automatically fills after reset, and successive reads become I/Q samples.
Noise is bypassed by default; enabling it uses the configured RMS gain.

Generate the registers and their HTML documentation from the repository root:

```text
python yaml/generate_registers.py
```

This command imports Corsair directly from `external/corsair`; Corsair is not
installed through pip. Initialize the Git submodules when obtaining the project.
Python 3.9 or later and the Corsair dependencies PyYAML, Jinja2 and wavedrom must
be available. Missing dependencies stop generation with an explicit error.
No HDL compiler, simulator or synthesis tool is invoked.

- [Architecture and decisions](doc/architecture.md)
- [Software integration and register index](doc/software_integration.md)
- [Source review, validation and limitations](doc/static_review.md)
- [Requirements, version 1.4](agent/REQUIREMENTS.md)
- [Development rules, version 1.4](agent/RULES.md)

All project VHDL is directly in `src/`. The seven register descriptions and
generation inputs are in `yaml/`; generated register maps are in `doc/`.
Files named `*_regs.vhd` and `*_regs.html` are generated and must not be edited
by hand. Functional RTL and the common package are maintained directly.

The compact map has 65 existing register words, one RAM_READ_INDEX word at
`0x104`, and a 62-word IQ RAM window at `0x108..0x1FC`. All 4096 capture samples
remain accessible by changing the index; there is no 128 KiB address gap.
See the [complete address map](doc/software_integration.md#compact-wrapper-address-map).

Run all three numbered VUnit workflows (BPSK baseline, periodic bit errors, QPSK AWGN):

```text
python sim/run_comm_chain_top_tb.py -v
```

The launcher defaults to `sim/vunit_out/`, locates sources independently of the
working directory, compiles project RTL and rtl_common as VHDL-1993, and uses
a separate VHDL-2008 library for the unchanged AWGN core and VHDL-2008 for
the VUnit testbench. VUnit and a supported simulator must be
available; this environment uses VUnit 5.0.0-dev and Questa Intel Starter 2021.2.
Testcase 001 preserves the original zero-error workflow. Testcase 002 checks
three measurements each with injection OFF, ON and OFF again: BER is respectively
0, 0.001 and 0, without restarting the synchronized BER reference. Both run the
same power and indexed capture checks, and log each step/result with VUnit info.
Testcase 003 checks FIFO prefill/order/backpressure, QPSK BER near 0.01 and three
simultaneous power/SNR/EbN0 cross-checks. It uses amplitude 2048 and NOISE_GAIN=880
(about 7.337 dB SNR and 4.327 dB Eb/N0). Select it alone with:

```text
python sim/run_comm_chain_top_tb.py -v '*test_003*'
```

`G_AWGN_FIFO_DEPTH` defaults to 1024 raw 24-bit scalar RAM words (power of two,
at least two), plus read/formatter registers. The adapter waits for first full
prefill, then refills continuously. Noise gain is latched per pair after the FIFO;
SEED_I/Q remain stored/reserved, and RESTART restores the fixed generic seed.
The 128-word map is unchanged; new FIFO flags use existing STATUS bits. RAM is
written/read synchronously without resetting cells, for portable BRAM inference;
physical resource mapping has not been synthesized.

PRBS CONTROL bit 3 is persistent ERROR_ENABLE, default off. Write `0x9` to enable
transmission plus one inversion per 1000 accepted bits, or `0x1` to keep sending
without injection. LFSR state is not corrupted, and stalled beats stay stable.
No register addresses change. See the validation report for results.
No synthesis or FPGA implementation has been run. External submodules are unchanged.
The existing rtl_common scheduler does not forward error responses; the workflow
uses valid accesses and does not validate wrapper error propagation.
