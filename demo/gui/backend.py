"""Single-owner hardware worker and nonblocking acquisition state machines."""

from collections import deque
from dataclasses import dataclass
from datetime import datetime
import math
import threading
import time

from transport import SpiLink

PRBS, MOD, NOISE, DEMOD, BER, POWER, CAPTURE = 0, 0x20, 0x38, 0x54, 0x70, 0xBC, 0xE0
RAM_INDEX, RAM_WINDOW, WINDOW_WORDS = 0x104, 0x108, 62
TARGET, POWER_SAMPLES = 1_000_000, 1024
DIVIDERS = (*range(1, 11), 16, 32, 64, 128, 256, 512, 1024)
POINT_RATES = (0, 100, 250, 500, 1000, 2500, 5000)
PN_WIDTHS = (8, 15, 23, 31)


class MeasurementError(Exception):
    """Hardware reported a measurement/configuration failure, not an I/O fault."""


@dataclass(frozen=True)
class ModemConfig:
    modulation: int = 1
    divider: int = 8
    ebn0: float = 4.32
    pn: int = 3
    clock: int = 60_000_000
    amplitude: int = 2048

    def __post_init__(self):
        if self.modulation not in (0, 1) or self.pn not in range(4):
            raise ValueError("Invalid modulation or PN selection")
        if self.divider not in DIVIDERS or self.clock <= 0:
            raise ValueError("Invalid divider or FPGA clock")
        if not math.isfinite(self.ebn0) or not -5 <= self.ebn0 <= 20:
            raise ValueError("Eb/N0 must be between -5.0 and 20.0 dB")

    @property
    def gain(self):
        return int(math.floor(self.amplitude / math.sqrt(2 * 10 ** (self.ebn0 / 10)) + 0.5))

    @property
    def nominal_ebn0(self):
        return 10 * math.log10(self.amplitude ** 2 / (2 * self.gain ** 2))

    @property
    def theoretical_ber(self):
        return 0.5 * math.erfc(self.amplitude / (math.sqrt(2) * self.gain))

    @property
    def bit_rate(self):
        return self.clock / self.divider

    def timeout(self, bits):
        return max(2.0, 4 * bits / self.bit_rate)


class HardwareWorker(threading.Thread):
    """All SPI accesses, including opening/closing, happen in this thread.

    Commands are coalesced by name, and published snapshots replace the old
    snapshot. Neither slow rendering nor repeated controls can build a backlog.
    """

    def __init__(self):
        super().__init__(name="fpga-spi", daemon=True)
        self.lock = threading.Lock()
        self.wake = threading.Event()
        self.pending = {}
        self.latest = None
        self.link = None
        self.connected = False
        self.quitting = False
        self.error = ""
        self.timestamp = "Not read"
        self.timestamp_raw = ""
        self.timestamp_valid = False
        self.events = deque(maxlen=12)
        self.reg_active = False
        self.reg = dict(writes=0, reads=0, errors=0, bit_errors=0, elapsed=0, accesses=0, ber=None)
        self.reg_started = 0.0
        self.rng = 0x12345678
        self.state = "Idle"
        self.modem_active = False
        self.cfg = ModemConfig()
        self.started = self.progress = self.next_ber = 0.0
        self.status = 0
        self.setup = deque()
        self.deadline = 0.0
        self.previous_count = 0
        self.bits = self.errors = self.sessions = self.missed = 0
        self.tx_base = None
        self.tx_bits = 0
        self.tx_valid = False
        self.reporting_time = None
        self.tx_reporting_started = False
        self.last_metrics = (0, 0, 0)
        self.modem_result = {}
        self.power = dict(valid=False, pending=False, error="", samples=0,
                          signal=None, noise=None, snr=None, ebn0=None, completed=None)
        self.power_deadline = self.next_power = 0.0
        self.capture_rate = 1000
        self.capture_source = 2
        self.capture_state = "Idle"
        self.capture_error = ""
        self.capture_scale = 1.0
        self.capture_depth = 0
        self.capture_next = self.capture_deadline = 0.0
        self.capture_length = self.capture_offset = self.capture_count = 0
        self.capture_points = []
        self.points = deque(maxlen=5000)
        self.iq_budget_start = self.iq_budget_used = 0.0
        self.next_publish = 0.0

    def submit(self, name, value=None):
        allowed = {"connect", "disconnect", "timestamp", "reg_start", "reg_stop",
                   "modem_start", "modem_stop", "capture", "shutdown"}
        if name not in allowed:
            raise ValueError("Unknown hardware command")
        with self.lock:
            if name in ("reg_start", "modem_start"):
                self.pending.pop(name.replace("start", "stop"), None)
            if name in ("reg_stop", "modem_stop"):
                self.pending.pop(name.replace("stop", "start"), None)
            self.pending[name] = value
        self.wake.set()

    def snapshot(self):
        with self.lock:
            result, self.latest = self.latest, None
        return result

    def log(self, message):
        self.events.append(f"{datetime.now():%H:%M:%S} {message}")

    def run(self):
        try:
            while not self.quitting:
                try:
                    self.handle_commands()
                    if self.link and not self.quitting:
                        self.tick_modem()
                        if self.modem_active:
                            self.tick_power()
                            self.tick_capture()
                        if self.reg_active:
                            self.tick_register()
                    if time.monotonic() >= self.next_publish:
                        self.publish()
                        self.next_publish = time.monotonic() + 0.2
                except MeasurementError as exc:
                    self.log(str(exc))
                    self.error = str(exc)
                    try:
                        self.stop_modem()
                    except Exception as stop_error:
                        self.fault(stop_error)
                except Exception as exc:
                    self.fault(exc)
                self.wake.wait(0.001)
                self.wake.clear()
        finally:
            self.disconnect()
            self.publish(read_hardware=False)

    def handle_commands(self):
        with self.lock:
            commands, self.pending = self.pending, {}
        if "shutdown" in commands:
            self.quitting = True
            return
        if "disconnect" in commands:
            self.disconnect()
            return
        if "modem_stop" in commands:
            self.stop_modem()
        if "reg_stop" in commands:
            self.update_register_metrics(time.monotonic())
            self.reg_active = False
        if "connect" in commands:
            if self.link:
                return
            path, speed = commands["connect"]
            self.link = SpiLink(path, speed)
            self.connected = True
            self.error = ""
            self.log(f"Opened {path}, mode 0, requested SPI clock {speed} Hz")
            self.read_timestamp()
            depth = self.link.read_modem(CAPTURE + 24)
            if not 1 <= depth <= 1_048_576:
                raise OSError("Invalid capture RAM depth; check SPI and FPGA image")
            self.capture_depth = depth
        if not self.link:
            return
        if "timestamp" in commands:
            self.read_timestamp()
        if "capture" in commands:
            rate, source = commands["capture"]
            if rate not in POINT_RATES or source not in (0, 1, 2):
                raise ValueError("Invalid capture setting")
            self.link.write_modem(CAPTURE, 2)
            self.capture_rate, self.capture_source = rate, source
            self.capture_state = "Idle"
            self.capture_error = ""
            self.capture_next = 0
            self.capture_scale = 1.0
            self.points.clear()
        if "reg_start" in commands and not self.reg_active:
            self.reg = dict(writes=0, reads=0, errors=0, bit_errors=0, elapsed=0,
                            accesses=0, ber=None)
            self.reg_started = time.monotonic()
            self.reg_active = True
            self.rng = 0x12345678
        if "modem_start" in commands and not self.modem_active:
            self.start_modem(commands["modem_start"])

    def read_timestamp(self):
        date, clock = self.link.read(0), self.link.read(1)
        self.timestamp_raw = f"DATE 0x{date:08X} / TIME 0x{clock:08X}"
        try:
            text = f"{date:08X}"
            hour = f"{clock:08X}"
            if not text.isdecimal() or not hour.isdecimal() or hour[:2] != "00" or hour[6:] != "00":
                raise ValueError
            parsed = datetime(int(text[4:]), int(text[2:4]), int(text[:2]),
                              int(hour[2:4]), int(hour[4:6]))
            self.timestamp = f"{parsed:%d/%m/%Y %H:%M} (bitstream timestamp)"
            self.timestamp_valid = True
        except ValueError:
            self.timestamp = "Invalid timestamp: check wiring, SPI clock and FPGA image"
            self.timestamp_valid = False

    def tick_register(self):
        end = time.monotonic() + 0.001
        for _ in range(2):
            value = self.rng
            value ^= (value << 13) & 0xFFFFFFFF
            value ^= value >> 17
            value ^= (value << 5) & 0xFFFFFFFF
            self.rng = value & 0xFFFFFFFF
            self.link.write(2, self.rng)
            self.reg["writes"] += 1
            actual = self.link.read(2)
            self.reg["reads"] += 1
            if actual != self.rng:
                self.reg["errors"] += 1
                self.reg["bit_errors"] += bin(actual ^ self.rng).count("1")
            if time.monotonic() >= end:
                break

    def start_modem(self, cfg):
        if not isinstance(cfg, ModemConfig):
            raise ValueError("Invalid modem configuration")
        self.cfg = cfg
        self.error = ""
        self.modem_result = {}
        self.bits = self.errors = self.sessions = self.missed = self.previous_count = 0
        self.tx_bits = 0
        self.tx_base = None
        self.tx_valid = False
        self.reporting_time = None
        self.tx_reporting_started = False
        self.last_metrics = (0, 0, 0)
        self.power = dict(valid=False, pending=False, error="", samples=0,
                          signal=None, noise=None, snr=None, ebn0=None, completed=None)
        self.capture_error = ""
        self.capture_state = "Idle"
        self.capture_scale = 1.0
        self.points.clear()
        self.capture_points.clear()
        self.started = self.progress = time.monotonic()
        for address, value in ((PRBS, 0), (BER, 2), (CAPTURE, 2), (POWER, 2),
                               (NOISE, 0), (DEMOD, 1), (MOD, 1)):
            self.link.write_modem(address, value)
        self.state = "Draining"
        self.deadline = time.monotonic() + 0.001
        self.modem_active = True
        self.log(f"Starting {'QPSK' if cfg.modulation else 'BPSK'}, PN{PN_WIDTHS[cfg.pn]}, divider {cfg.divider}")

    def tick_modem(self):
        if not self.modem_active:
            return
        now = time.monotonic()
        if self.state == "Draining":
            if now < self.deadline:
                return
            self.link.write_modem(MOD, 4)
            self.link.write_modem(DEMOD, 5)
            self.state, self.deadline = "Flushing", now + 2
            return
        if self.state == "Flushing":
            if not (self.link.read_modem(MOD + 4) & 6 or self.link.read_modem(DEMOD + 4) & 6):
                self.state, self.deadline = "Settling", now + 0.001
            elif now > self.deadline:
                raise MeasurementError("Chain drain timeout")
            return
        if self.state == "Settling":
            if now < self.deadline:
                return
            c = self.cfg
            self.setup = deque(((DEMOD, 0), (NOISE, 2), (NOISE + 8, c.gain),
                                (PRBS + 8, c.pn), (PRBS + 12, (1 << PN_WIDTHS[c.pn]) - 1),
                                (PRBS, 2), (PRBS + 16, c.divider),
                                (MOD + 8, c.modulation), (MOD + 12, c.amplitude),
                                (DEMOD + 8, c.modulation), (BER, 4), (BER + 8, c.pn),
                                (BER + 12, c.modulation), (BER + 16, 0), (BER + 20, 64),
                                (BER + 24, TARGET), (BER + 28, 0), (BER + 68, 65536),
                                (POWER + 8, POWER_SAMPLES)))
            self.state = "Configuring"
            return
        if self.state == "Configuring":
            if self.setup:
                self.link.write_modem(*self.setup.popleft())
            else:
                self.state, self.deadline = "AWGN prefill", now + 2
            return
        if self.state == "AWGN prefill":
            flags = self.link.read_modem(NOISE + 4)
            if flags & 3 != 2:
                raise MeasurementError("Real AWGN is unavailable")
            if flags & 12 == 12:
                for address, value in ((DEMOD, 1), (MOD, 1), (BER, 1), (PRBS, 1)):
                    self.link.write_modem(address, value)
                self.state = "Synchronizing"
                self.progress = time.monotonic()
            elif now > self.deadline:
                raise MeasurementError("AWGN prefill timeout")
            return
        if now < self.next_ber:
            return
        self.next_ber = now + 0.002
        self.status = self.link.read_modem(BER + 4)
        if self.status & 0x60:
            raise MeasurementError(f"BER configuration/synchronization error: 0x{self.status:08X}")
        if not self.status & 1:
            raise MeasurementError("BER stopped unexpectedly")
        if self.state == "Synchronizing":
            if self.status & 4:
                self.state, self.progress = "Clean baseline", now
            elif now - self.progress > self.cfg.timeout(65536):
                raise MeasurementError("Synchronization timeout")
            return
        if not self.status & 4:
            raise MeasurementError("BER synchronization lost")
        result = self.read_ber_result()
        if result:
            count, bits, errors = result
            delta = (count - self.previous_count) & 0xFFFFFFFF
            self.previous_count = count
            self.progress = time.monotonic()
            if self.state == "Clean baseline":
                if errors:
                    raise MeasurementError("The clean baseline contains bit errors")
                self.link.write_modem(NOISE, 1)
                self.previous_count = self.link.read_modem(BER + 64)
                self.tx_base = self.link.read64(PRBS + 20)
                self.state = "Transition"
                self.log("AWGN enabled; discarding the transition session")
            elif self.state == "Transition":
                self.state = "Running"
                self.next_power = self.capture_next = 0
            else:
                self.add_result(delta, bits, errors)
        if now - self.progress > self.cfg.timeout(TARGET):
            raise MeasurementError("No complete BER session within the divider-adjusted timeout")

    def read_ber_result(self):
        count = self.link.read_modem(BER + 64)
        if count == self.previous_count:
            return None
        for _ in range(16):
            first = self.link.read_modem(BER + 64)
            bits = self.link.read64(BER + 48)
            errors = self.link.read64(BER + 56)
            last = self.link.read_modem(BER + 64)
            if first == last:
                if bits != TARGET or errors > bits:
                    raise MeasurementError("Invalid published BER result")
                return last, bits, errors
        raise OSError("Unable to read a coherent BER result set")

    def add_result(self, delta, bits, errors):
        if not delta:
            return
        self.missed += delta - 1
        self.bits += bits
        self.errors += errors
        self.sessions += 1
        if delta > 1:
            self.capture_scale = max(0.1, self.capture_scale / 2)
            self.log(f"Missed {delta - 1} BER sessions; reducing IQ read load")

    def tick_power(self):
        if self.state != "Running" or self.power["error"]:
            return
        now = time.monotonic()
        if self.power["pending"]:
            flags = self.link.read_modem(POWER + 4)
            if flags & 4:
                self.power_failure("Power configuration error")
            elif flags & 2 and not flags & 1:
                first = self.link.read_modem(POWER + 32)
                samples = self.link.read_modem(POWER + 12)
                signal = self.link.read64(POWER + 16)
                noise = self.link.read64(POWER + 24)
                last = self.link.read_modem(POWER + 32)
                if first != last or samples != POWER_SAMPLES:
                    self.power_failure("Inconsistent power measurement")
                    return
                snr = 10 * math.log10(signal / noise) if signal and noise else None
                self.power.update(valid=True, pending=False, samples=samples,
                                  signal=signal / samples, noise=noise / samples, snr=snr,
                                  ebn0=snr - 10 * math.log10(1 + self.cfg.modulation) if snr is not None else None,
                                  completed=now)
            elif now > self.power_deadline:
                self.power_failure("Power acquisition timeout")
        if not self.power["pending"] and not self.power["error"] and now >= self.next_power:
            self.link.write_modem(POWER, 1)
            self.power["pending"] = True
            self.power_deadline = now + self.cfg.timeout(POWER_SAMPLES * (1 + self.cfg.modulation))
            self.next_power = now + 0.2

    def power_failure(self, message):
        self.link.write_modem(POWER, 2)
        self.power.update(pending=False, error=message)
        self.log(message + "; BER continues")

    def tick_capture(self):
        if self.state != "Running" or not self.capture_rate or self.capture_error:
            return
        now = time.monotonic()
        if now - self.iq_budget_start >= 0.2:
            self.iq_budget_start, self.iq_budget_used = now, 0
        if self.iq_budget_used >= 0.04:
            return
        begin = time.monotonic()
        try:
            self.capture_step(now)
        finally:
            self.iq_budget_used += time.monotonic() - begin

    def capture_step(self, now):
        if self.capture_state == "Idle":
            if now < self.capture_next:
                return
            self.capture_length = min(self.capture_depth, max(1, int(self.capture_rate * self.capture_scale / 5)))
            for address, value in ((CAPTURE + 8, self.capture_source),
                                   (CAPTURE + 12, self.capture_length), (CAPTURE, 1)):
                self.link.write_modem(address, value)
            self.capture_state = "Acquiring"
            self.capture_next = now + 0.2
            self.capture_deadline = now + self.cfg.timeout(self.capture_length * (1 + self.cfg.modulation))
        elif self.capture_state == "Acquiring":
            flags = self.link.read_modem(CAPTURE + 4)
            if flags & 0x18:
                self.capture_failure(f"Capture hardware error: 0x{flags:08X}")
            elif flags & 2 and not flags & 1:
                count = self.link.read_modem(CAPTURE + 16)
                if count != self.capture_length:
                    self.capture_failure("Unexpected capture sample count")
                    return
                self.capture_count = self.link.read_modem(CAPTURE + 20)
                self.capture_offset = 0
                self.capture_points = []
                self.capture_state = "Reading"
            elif now > self.capture_deadline:
                self.capture_failure("IQ capture timeout")
        elif self.capture_state == "Reading":
            end = time.monotonic() + 0.001
            for _ in range(16):
                if self.capture_offset % WINDOW_WORDS == 0:
                    self.link.write_modem(RAM_INDEX, self.capture_offset)
                word = self.link.read_modem(RAM_WINDOW + 4 * (self.capture_offset % WINDOW_WORDS))
                i, q = word & 0xFFFF, word >> 16
                self.capture_points.append((i - 65536 if i & 0x8000 else i,
                                            q - 65536 if q & 0x8000 else q))
                self.capture_offset += 1
                if self.capture_offset == self.capture_length:
                    if self.link.read_modem(CAPTURE + 20) != self.capture_count:
                        self.capture_failure("Capture changed during RAM read")
                        return
                    stamp = time.monotonic()
                    self.points.extend((stamp, i, q) for i, q in self.capture_points)
                    self.capture_points = []
                    self.capture_state = "Idle"
                    break
                if time.monotonic() >= end:
                    break

    def capture_failure(self, message):
        self.link.write_modem(CAPTURE, 2)
        self.capture_state = "Error"
        self.capture_error = message
        self.capture_points = []
        self.log(message + "; BER continues")

    def stop_modem(self):
        if not self.link or not self.modem_active:
            return
        was_running = self.state == "Running"
        # Disable production first. Published LAST results remain stable after STOP.
        self.link.write_modem(PRBS, 0)
        self.link.write_modem(BER, 2)
        if was_running:
            result = self.read_ber_result()
            if result:
                count, bits, errors = result
                self.add_result((count - self.previous_count) & 0xFFFFFFFF, bits, errors)
                self.previous_count = count
        if self.tx_base is not None:
            self.tx_bits = (self.link.read64(PRBS + 20) - self.tx_base) & 0xFFFFFFFFFFFFFFFF
            self.tx_valid = True
        for address, value in ((CAPTURE, 2), (POWER, 2), (NOISE, 0), (MOD, 0), (DEMOD, 0)):
            self.link.write_modem(address, value)
        self.power["pending"] = False
        self.modem_active = False
        self.state = "Stopped"
        self.capture_state = "Idle"
        self.status = self.link.read_modem(BER + 4)
        self.update_modem_metrics(time.monotonic())
        self.log("Modem stopped; partial BER session excluded")

    def safe_shutdown(self):
        errors = []
        if self.link:
            # Attempt every stop even when an earlier ioctl fails.
            for address, value in ((PRBS, 0), (BER, 2), (CAPTURE, 2), (POWER, 2),
                                   (NOISE, 0), (MOD, 0), (DEMOD, 0)):
                try:
                    self.link.write_modem(address, value)
                except Exception as exc:
                    errors.append(str(exc))
        return errors

    def disconnect(self):
        if self.reg_active:
            self.update_register_metrics(time.monotonic())
        if self.link:
            errors = self.safe_shutdown()
            if errors:
                self.error = "Shutdown not confirmed: " + errors[0]
            try:
                self.link.close()
            except Exception as exc:
                self.error = str(exc)
        self.link = None
        self.connected = self.reg_active = self.modem_active = False
        self.power["pending"] = False
        self.state = "Disconnected"
        self.capture_state = "Idle"

    def fault(self, exc):
        self.error = f"SPI/worker error: {exc}"
        self.log(self.error)
        self.disconnect()
        self.next_publish = 0
        self.publish(read_hardware=False)

    def update_register_metrics(self, now):
        if not self.reg_started:
            return
        self.reg["elapsed"] = now - self.reg_started
        self.reg["accesses"] = (self.reg["writes"] + self.reg["reads"]) / max(1e-9, self.reg["elapsed"])
        self.reg["ber"] = self.reg["bit_errors"] / (32 * self.reg["reads"]) if self.reg["reads"] else None

    def update_modem_metrics(self, now):
        if not self.started:
            return
        dt = now - self.reporting_time if self.reporting_time is not None else 0
        tx, bits, errors = self.last_metrics
        self.modem_result = dict(
            elapsed=now - self.started, tx_bits=self.tx_bits if self.tx_valid else None,
            bits=self.bits, errors=self.errors, sessions=self.sessions, missed=self.missed,
            tx_rate=(self.tx_bits - tx) / dt / 1e6
            if dt > 0 and self.tx_valid and self.tx_reporting_started else None,
            analyzed_rate=(self.bits - bits) / dt / 1e6 if dt > 0 else None,
            interval_ber=(self.errors - errors) / (self.bits - bits) if self.bits > bits else None,
            ber=self.errors / self.bits if self.bits else None,
            theoretical=self.cfg.theoretical_ber, requested=self.cfg.ebn0,
            nominal=self.cfg.nominal_ebn0, gain=self.cfg.gain,
            nominal_rate=self.cfg.bit_rate / 1e6, status=self.status)
        self.reporting_time = now
        self.tx_reporting_started = self.tx_valid
        self.last_metrics = (self.tx_bits, self.bits, self.errors)

    def publish(self, read_hardware=True):
        now = time.monotonic()
        if self.reg_active:
            self.update_register_metrics(now)
        if self.modem_active:
            if read_hardware and self.link and self.tx_base is not None:
                self.tx_bits = (self.link.read64(PRBS + 20) - self.tx_base) & 0xFFFFFFFFFFFFFFFF
                self.tx_valid = True
            self.update_modem_metrics(now)
        while self.points and self.points[0][0] < now - 1:
            self.points.popleft()
        power = dict(self.power)
        power["age"] = now - power["completed"] if power["completed"] is not None else None
        data = dict(connected=self.connected, error=self.error, timestamp=self.timestamp,
                    timestamp_raw=self.timestamp_raw, timestamp_valid=self.timestamp_valid,
                    reg_active=self.reg_active, register=dict(self.reg), modem_active=self.modem_active,
                    state=self.state, modem=dict(self.modem_result), power=power,
                    points=[(i, q) for _, i, q in self.points], capture_rate=self.capture_rate,
                    actual_points=len(self.points), capture_state=self.capture_state,
                    capture_error=self.capture_error, capture_scale=self.capture_scale,
                    depth=self.capture_depth, events=list(self.events))
        with self.lock:
            self.latest = data
