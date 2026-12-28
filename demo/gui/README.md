# FPGA Modem Lab — SPI desktop control

Python desktop application for Raspberry Pi OS **64-bit**, Python **3.10+**, with
a local desktop or remote desktop session. It targets `demo/board/de0` and leaves
the C utility and FPGA RTL unchanged. All measurements come from SPI registers;
there is no simulated data mode.

## Installation and launch

The following commands are provided for the operator; they have not been run as
part of this delivery. Use the same Python environment for installation and launch.

Enable SPI with `sudo raspi-config` (Interface Options → SPI), then reboot if
requested. The device should be `/dev/spidev0.0`. Ensure your desktop user belongs
to the `spi` group; after `sudo usermod -aG spi "$USER"`, log out and back in.
Run the GUI as the desktop user, not with `sudo`.

From the repository root:

```bash
sudo apt update
sudo apt install python3-venv python3-dev build-essential libxcb-cursor0
python3 -m venv .venv-gui
.venv-gui/bin/python -m pip install -r demo/gui/requirements.txt
.venv-gui/bin/python demo/gui/app.py
```

If the OS Python is older than 3.10, use a newer Raspberry Pi OS 64-bit release.
Qt wheel availability depends on the OS/Python combination. The application uses
PySide6, PyQtGraph, NumPy and spidev. It does not install or configure them itself.

Do not run the C MMIO utility, another SPI client or a second GUI against the same
controller at the same time. The GUI uses an advisory lock, but programs that do
not cooperate with that lock can still interfere. MMIO and the kernel SPI driver
must not control the hardware concurrently.

## Connection

Defaults: `/dev/spidev0.0`, SPI0/CE0, mode 0, 8-bit bytes, MSB first, requested
10 MHz SCLK. Connect common ground and the same GPIO8/9/10/11 signals used by the C
utility. Every register operation uses one six-byte CS-delimited SPI frame and a
minimum 400 ns interval between frames. Registers are word indexed; the modem's
local byte address maps to SPI index `(0x0C + address) / 4`.

The FPGA clock field defaults to **60 MHz**, matching the current DE0 PLL
(`50 MHz × 6 / 5`). It is used for nominal rates and acquisition deadlines. Change
it before connecting if your loaded bitstream uses another clock. It does not
program the PLL. Likewise, the SPI clock setting is a request to the Linux driver;
the actual SCLK can be rounded by the controller.

`Read timestamp` reads DATE/TIME at indices 0/1 and displays both the raw words and
the decoded bitstream timestamp. This is not a running clock. Invalid BCD/date
values are flagged. The SPI protocol has no acknowledgement or device ID: a valid
timestamp alone does not establish full link correctness. Use the register loop
for write/read verification. Capture RAM depth is read from the FPGA on connection.

## Controls and statistics

The small register panel repeatedly writes and verifies only index 2, using its
own Start/Stop controls. It can run alongside the modem, but it shares SPI bandwidth.

The modem panel selects BPSK/QPSK, a clock divider, Eb/N0 and PN8/15/23/31. Dividers
1–10 and 16/32/64/128/256/512/1024 are offered. Nominal bit rate is FPGA clock divided
by the divider. Backpressure can reduce it. QPSK symbol rate is half the bit rate;
BPSK symbol rate equals the bit rate. Settings lock during a modem session.
Use a decimal point for Eb/N0, from **-5.0 to 20.0 dB**; commas are rejected.

Start drains and flushes the old data path, applies the selected PN and an all-ones
seed of the appropriate width, acquires synchronization without noise, checks a
clean BER session, enables AWGN and discards the transition session. Periodic bit
error injection is disabled. Amplitude is 2048 on each active component. AWGN gain
is rounded from `2048 / sqrt(2 * 10**(EbN0_dB/10))`. The displayed theoretical BER is
`0.5 * erfc(2048 / (sqrt(2) * quantized_gain))` for both BPSK and Gray QPSK.

BER sessions contain **1000000 bits**. The worker polls independently of the
**200 ms** GUI refresh. Completed bit/error results are guarded by the hardware
session counter, and 64-bit values use high/low/high reads. Only collected sessions
are accumulated. A counter jump records missed sessions; the missing error counts
are never extrapolated. IQ load is reduced after a missed session. Bit rates based
on completed sessions naturally jump when fewer or more whole sessions fall in a
200 ms interval. TX rate instead uses the PRBS hardware counter. TX totals begin
when noise is enabled; analyzed totals exclude the transition and any partial session.

Power acquisition observes **1024 I/Q pairs**, at up to five acquisitions/s, with
no overlapping acquisitions. Slower streams take longer; the UI retains the last
result and shows its age and pending state. Powers are `sum(I² + Q²) / sample_count`
in squared digital units, not watts. Measured SNR is `10*log10(signal/noise)`.
Measured Eb/N0 equals SNR for BPSK and SNR minus `10*log10(2)` for QPSK, using total
I/Q noise power. No ratio is reported for zero/invalid powers. Power-only errors
disable power acquisition while allowing BER to continue. Their previous valid
results remain explicitly marked as old results.

Suggested first run: **QPSK, divider 8, PN31, Eb/N0 4.32 dB**. Nominal gain is 880,
BER is approximately 0.01, signal power is 8388608 and nominal mean noise power is
1548800. Power readings fluctuate because each acquisition is finite.

## Constellation

Sources: modulator output, consumed noise, or noisy signal (default). Point-rate
ceilings: Off, 100, 250, 500, **1000** (default), 2500 or 5000 points/s. Captures start
at most five times/s, with approximately one fifth of the selected ceiling in each
block, bounded by the hardware RAM depth. The actual delivered point count over
the last second is shown. Throughput is a ceiling, not a guarantee.

The RTL stores up to 4096 samples by default. Software waits for DONE, then reads
the RAM through the 62-word aperture at local modem address `0x108`, changing
`RAM_READ_INDEX` at `0x104` between windows. I occupies bits 15:0 and Q bits 31:16,
both signed 16-bit. No new capture starts before the current block has been read.
An incomplete/aborted capture is not plotted. Source or rate changes cancel the
current block and clear the plot; selecting Off aborts capture. The chart keeps
only the last second of delivered points, with at most 5000 points.

These are blocks of consecutive symbols, not uniformly decimated samples spread
over the second. Capture is a passive RTL tap and does not backpressure the modem.
Only SPI readout competes with the other software tasks. The plot has equal I/Q
axis scales and supports drag/zoom and the standard PyQtGraph context menu.

## Responsiveness and shutdown

One background thread owns SPI. The GUI only posts coalesced commands and reads
the latest snapshot every 200 ms. Commands do not queue without bound, and stale
render updates are replaced rather than replayed. Each worker pass handles stops
before BER, then power/capture, then a short register-test slice. RAM reads are
split into groups of at most 16 samples and about 1 ms; IQ work has a 40 ms budget
per 200 ms. Idle/prefill/capture waits are state machines, not blocking GUI waits.

Modem Stop cancels capture/power, disables PRBS/BER/AWGN and preserves completed
BER totals. The register loop is independent. Disconnect or window close stops
all hardware activities and closes SPI. Every shutdown write is attempted even
if a previous one fails. A transport error suspends all work and requires reconnect.
Capture/power-only errors leave BER running. Their controls can be restarted by
changing capture settings or starting a new modem session, respectively.

Linux `spidev` ioctls are blocking and have no per-call userspace timeout here.
They never run on the GUI thread. If the kernel call stalls, the window stays
responsive, but Stop/close must wait for that call to return; the UI says so instead
of killing a thread that still owns hardware. The application cannot guarantee
hardware shutdown after a process kill, power loss or a kernel fault.

## Operator verification checklist

No installation, compilation, automated tests, GUI launch, simulation or hardware
validation was performed for this delivery. On the Raspberry Pi, check:

- Connection, valid timestamp, incorrect SPI path/permissions and reconnect.
- Register Start/Stop, counters and errors, alone and during a modem session.
- BPSK/QPSK, each PN, selected divider, decimal-point input and invalid input.
- Clean synchronization, noise enable, BER/power values and the 0.2 s UI refresh.
- Constellation at 1000 points/s (200 samples/capture, crossing multiple RAM windows),
  all sources, source changes, Off and rates up to 5000 points/s.
- Capture throughput limits, missed-session indication, reduced IQ load and ability
  to move/resize the window while acquisitions run.
- Stop during setup/capture, repeated sessions, disconnect and window shutdown.
