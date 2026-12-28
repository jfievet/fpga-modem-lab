"""Desktop SPI control panel. Run with: python3 demo/gui/app.py."""

import locale
import math
import sys
import time

from PySide6 import QtCore, QtGui, QtWidgets
import pyqtgraph as pg

from backend import DIVIDERS, POINT_RATES, PN_WIDTHS, HardwareWorker, ModemConfig


def number(value, decimals=0, scientific=False):
    if value is None:
        return "Unavailable"
    return f"{value:.{decimals}e}" if scientific else f"{value:.{decimals}f}"


def metrics_box(title, names):
    box = QtWidgets.QGroupBox(title)
    layout = QtWidgets.QFormLayout(box)
    layout.setVerticalSpacing(7)
    fields = {}
    for key, text in names:
        label = QtWidgets.QLabel("Unavailable")
        label.setTextInteractionFlags(QtCore.Qt.TextInteractionFlag.TextSelectableByMouse)
        label.setMinimumWidth(100)
        fields[key] = label
        layout.addRow(text, label)
    return box, fields


class MainWindow(QtWidgets.QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("FPGA Modem Lab | SPI Control")
        self.resize(1320, 960)
        self.worker = HardwareWorker()
        self.closing = False
        self.close_started = 0
        self.last_connected = False
        self.build_ui()
        self.worker.start()
        self.timer = QtCore.QTimer(self)
        self.timer.timeout.connect(self.refresh)
        self.timer.start(200)

    def build_ui(self):
        scroll = QtWidgets.QScrollArea()
        scroll.setWidgetResizable(True)
        root = QtWidgets.QWidget()
        self.root_layout = QtWidgets.QVBoxLayout(root)
        self.root_layout.setContentsMargins(18, 14, 18, 14)
        self.root_layout.setSpacing(12)
        scroll.setWidget(root)
        self.setCentralWidget(scroll)
        heading = QtWidgets.QLabel("FPGA MODEM LAB")
        heading.setObjectName("heading")
        self.root_layout.addWidget(heading)
        self.build_connection()
        self.build_register_test()

        main = QtWidgets.QHBoxLayout()
        main.setSpacing(14)
        self.root_layout.addLayout(main)
        self.build_modem_controls(main)
        results = QtWidgets.QVBoxLayout()
        main.addLayout(results, 1)

        self.state_label = QtWidgets.QLabel("Idle")
        self.state_label.setObjectName("state")
        results.addWidget(self.state_label)
        stats = QtWidgets.QHBoxLayout()
        results.addLayout(stats)
        box, self.ber_fields = metrics_box("BER / data path — refreshed every 0.2 s", (
            ("elapsed", "Elapsed (s)"), ("tx_bits", "Transmitted bits"),
            ("bits", "Analyzed bits"), ("errors", "Total bit errors"),
            ("tx_rate", "Measured TX rate (Mbit/s)"),
            ("analyzed_rate", "Analyzed rate (Mbit/s)"),
            ("interval_ber", "Interval BER"), ("ber", "Cumulative BER"),
            ("theoretical", "Theoretical BER"), ("sessions", "Collected sessions"),
            ("missed", "Missed sessions"), ("status", "BER STATUS")))
        stats.addWidget(box, 1)
        box, self.power_fields = metrics_box("Power / operating point", (
            ("signal", "Signal power (digital units²)"),
            ("noise", "Noise power (digital units²)"),
            ("samples", "Samples per acquisition"), ("age", "Result age (s)"),
            ("snr", "Measured SNR (dB)"), ("ebn0", "Measured Eb/N0 (dB)"),
            ("requested", "Requested Eb/N0 (dB)"),
            ("nominal", "Quantized nominal Eb/N0 (dB)"),
            ("gain", "AWGN gain code"), ("nominal_rate", "Nominal bit rate (Mbit/s)")))
        stats.addWidget(box, 1)
        self.measurement_note = QtWidgets.QLabel("Only collected complete sessions contribute to BER totals.")
        self.measurement_note.setWordWrap(True)
        results.addWidget(self.measurement_note)
        self.power_note = QtWidgets.QLabel("Power measurement not started.")
        self.power_note.setWordWrap(True)
        results.addWidget(self.power_note)

        constellation = QtWidgets.QGroupBox("Constellation | I/Q capture RAM")
        cl = QtWidgets.QVBoxLayout(constellation)
        controls = QtWidgets.QHBoxLayout()
        cl.addLayout(controls)
        controls.addWidget(QtWidgets.QLabel("Source"))
        self.source = QtWidgets.QComboBox()
        self.source.addItems(["Modulator", "Noise", "Noisy signal"])
        self.source.setCurrentIndex(2)
        controls.addWidget(self.source)
        controls.addWidget(QtWidgets.QLabel("Point limit / second"))
        self.point_rate = QtWidgets.QComboBox()
        for rate in POINT_RATES:
            self.point_rate.addItem("Off" if not rate else str(rate), rate)
        self.point_rate.setCurrentIndex(POINT_RATES.index(1000))
        controls.addWidget(self.point_rate)
        controls.addStretch()
        self.source.currentIndexChanged.connect(self.capture_changed)
        self.point_rate.currentIndexChanged.connect(self.capture_changed)
        self.capture_label = QtWidgets.QLabel("Capture idle")
        self.capture_label.setWordWrap(True)
        cl.addWidget(self.capture_label)
        self.plot = pg.PlotWidget()
        self.plot.setMinimumSize(500, 300)
        self.plot.setLabel("bottom", "I", units="digital units")
        self.plot.setLabel("left", "Q", units="digital units")
        self.plot.setAspectLocked(True)
        self.plot.showGrid(x=True, y=True, alpha=0.15)
        self.plot.setXRange(-5500, 5500, padding=0)
        self.plot.setYRange(-5500, 5500, padding=0)
        self.scatter = pg.ScatterPlotItem(pen=None, brush=pg.mkBrush(64, 205, 200, 145), size=4)
        self.plot.addItem(self.scatter)
        self.plot.addItem(pg.InfiniteLine(pos=0, angle=0, pen=pg.mkPen("#475569")))
        self.plot.addItem(pg.InfiniteLine(pos=0, angle=90, pen=pg.mkPen("#475569")))
        cl.addWidget(self.plot, 1)
        note = QtWidgets.QLabel("Last second of delivered points. Each block contains consecutive symbols; "
                               "captures are not uniform time decimation. Drag/zoom to inspect; right-click for plot options.")
        note.setWordWrap(True)
        cl.addWidget(note)
        results.addWidget(constellation, 1)

        self.error_label = QtWidgets.QLabel("")
        self.error_label.setObjectName("error")
        self.error_label.setWordWrap(True)
        self.root_layout.addWidget(self.error_label)
        self.events = QtWidgets.QPlainTextEdit()
        self.events.setReadOnly(True)
        self.events.setMaximumHeight(90)
        self.events.document().setMaximumBlockCount(12)
        self.root_layout.addWidget(self.events)
        self.statusBar().showMessage("Disconnected. Open the SPI device to begin.")
        self.apply_enabled(False, False, False)

    def build_connection(self):
        box = QtWidgets.QGroupBox("Connection / bitstream timestamp")
        layout = QtWidgets.QGridLayout(box)
        self.path = QtWidgets.QLineEdit("/dev/spidev0.0")
        self.path.setMaximumWidth(185)
        self.spi_clock = QtWidgets.QDoubleSpinBox()
        self.spi_clock.setRange(0.01, 30)
        self.spi_clock.setDecimals(2)
        self.spi_clock.setValue(10)
        self.spi_clock.setSuffix(" MHz SPI")
        self.fpga_clock = QtWidgets.QDoubleSpinBox()
        self.fpga_clock.setRange(1, 1000)
        self.fpga_clock.setDecimals(3)
        self.fpga_clock.setValue(60)
        self.fpga_clock.setSuffix(" MHz FPGA")
        self.fpga_clock.setToolTip("Actual FPGA clock, not the Raspberry Pi SPI core clock. Current DE0 PLL: 60 MHz.")
        self.connect_button = QtWidgets.QPushButton("Connect")
        self.disconnect_button = QtWidgets.QPushButton("Disconnect")
        self.timestamp_button = QtWidgets.QPushButton("Read timestamp")
        self.connect_button.clicked.connect(self.connect_spi)
        self.disconnect_button.clicked.connect(lambda: self.worker.submit("disconnect"))
        self.timestamp_button.clicked.connect(lambda: self.worker.submit("timestamp"))
        for index, widget in enumerate((self.path, self.spi_clock, self.fpga_clock,
                                        self.connect_button, self.disconnect_button, self.timestamp_button)):
            layout.addWidget(widget, 0, index)
        self.timestamp_label = QtWidgets.QLabel("Not read")
        self.timestamp_label.setTextInteractionFlags(QtCore.Qt.TextInteractionFlag.TextSelectableByMouse)
        layout.addWidget(self.timestamp_label, 1, 0, 1, 6)
        self.root_layout.addWidget(box)

    def build_register_test(self):
        box = QtWidgets.QGroupBox("Register 2 write/read loop")
        row = QtWidgets.QHBoxLayout(box)
        self.reg_start = QtWidgets.QPushButton("Start")
        self.reg_stop = QtWidgets.QPushButton("Stop")
        self.reg_start.clicked.connect(lambda: self.worker.submit("reg_start"))
        self.reg_stop.clicked.connect(lambda: self.worker.submit("reg_stop"))
        row.addWidget(self.reg_start)
        row.addWidget(self.reg_stop)
        self.reg_label = QtWidgets.QLabel("Not started")
        self.reg_label.setWordWrap(True)
        row.addWidget(self.reg_label, 1)
        self.root_layout.addWidget(box)

    def build_modem_controls(self, main):
        box = QtWidgets.QGroupBox("Modem configuration")
        box.setMaximumWidth(285)
        layout = QtWidgets.QVBoxLayout(box)
        form = QtWidgets.QFormLayout()
        layout.addLayout(form)
        self.modulation = QtWidgets.QComboBox()
        self.modulation.addItem("0 — BPSK", 0)
        self.modulation.addItem("1 — QPSK", 1)
        self.modulation.setCurrentIndex(1)
        form.addRow("Modulation", self.modulation)
        self.divider = QtWidgets.QComboBox()
        self.update_rates()
        self.fpga_clock.valueChanged.connect(self.update_rates)
        form.addRow("Bit rate", self.divider)
        text = QtWidgets.QLabel("Nominal bit rate = FPGA clock / divider. Backpressure may reduce throughput. "
                               "QPSK symbol rate is half the bit rate.")
        text.setWordWrap(True)
        layout.addWidget(text)
        form2 = QtWidgets.QFormLayout()
        layout.addLayout(form2)
        self.ebn0 = QtWidgets.QLineEdit("4.32")
        self.ebn0.setToolTip("-5.0 to 20.0 dB. Use a decimal point; commas are rejected.")
        form2.addRow("Eb/N0 (dB)", self.ebn0)
        self.pn = QtWidgets.QComboBox()
        for index, width in enumerate(PN_WIDTHS):
            self.pn.addItem(f"PN{width}", index)
        self.pn.setCurrentIndex(3)
        form2.addRow("PN sequence", self.pn)
        row = QtWidgets.QHBoxLayout()
        self.modem_start = QtWidgets.QPushButton("Start modem")
        self.modem_start.setObjectName("primary")
        self.modem_stop = QtWidgets.QPushButton("Stop")
        row.addWidget(self.modem_start)
        row.addWidget(self.modem_stop)
        layout.addLayout(row)
        self.modem_start.clicked.connect(self.start_modem)
        self.modem_stop.clicked.connect(lambda: self.worker.submit("modem_stop"))
        help_text = QtWidgets.QLabel(
            "Amplitude: 2048 per active component.\n\n"
            "Start acquires synchronization without noise, then enables AWGN. "
            "Periodic error injection is disabled.\n\n"
            "BER sessions: 1000000 bits.\nPower: 1024 I/Q pairs, up to 5 measurements/s.\n\n"
            "Suggested first run:\nQPSK / divider 8 / PN31 / 4.32 dB.\n"
            "Expected BER: approximately 0.01.\n\n"
            "Stop cancels IQ/power acquisition and preserves the completed BER totals. "
            "The register loop has its own Stop button.")
        help_text.setWordWrap(True)
        layout.addWidget(help_text)
        layout.addStretch()
        main.addWidget(box)

    def update_rates(self, *_):
        selected = self.divider.currentData() if self.divider.count() else 8
        self.divider.clear()
        for divider in DIVIDERS:
            rate = self.fpga_clock.value() / divider
            self.divider.addItem(f"{rate:.3f} Mbit/s  (÷{divider})", divider)
        self.divider.setCurrentIndex(DIVIDERS.index(selected))

    def connect_spi(self):
        self.worker.submit("connect", (self.path.text().strip(), int(self.spi_clock.value() * 1e6)))
        self.worker.submit("capture", (self.point_rate.currentData(), self.source.currentIndex()))
        self.connect_button.setEnabled(False)

    def capture_changed(self, *_):
        self.worker.submit("capture", (self.point_rate.currentData(), self.source.currentIndex()))
        self.scatter.setData(x=[], y=[])

    def start_modem(self):
        try:
            text = self.ebn0.text().strip()
            if "," in text:
                raise ValueError("Use a decimal point, for example 4.32.")
            value = float(text)
            if not math.isfinite(value):
                raise ValueError("Eb/N0 must be a finite number.")
            cfg = ModemConfig(modulation=self.modulation.currentData(), divider=self.divider.currentData(),
                              ebn0=value, pn=self.pn.currentData(), clock=int(self.fpga_clock.value() * 1e6))
        except ValueError as exc:
            QtWidgets.QMessageBox.warning(self, "Invalid configuration", str(exc))
            return
        self.worker.submit("modem_start", cfg)
        self.modem_start.setEnabled(False)
        self.state_label.setText("Start requested…")

    def apply_enabled(self, connected, modem_active, reg_active):
        self.connect_button.setEnabled(not connected)
        self.disconnect_button.setEnabled(connected)
        self.timestamp_button.setEnabled(connected)
        for field in (self.path, self.spi_clock, self.fpga_clock):
            field.setEnabled(not connected)
        self.reg_start.setEnabled(connected and not reg_active)
        self.reg_stop.setEnabled(connected and reg_active)
        self.modem_start.setEnabled(connected and not modem_active)
        self.modem_stop.setEnabled(connected and modem_active)
        for field in (self.modulation, self.divider, self.ebn0, self.pn):
            field.setEnabled(connected and not modem_active)
        self.source.setEnabled(connected)
        self.point_rate.setEnabled(connected)

    def refresh(self):
        if self.closing:
            if not self.worker.is_alive():
                self.timer.stop()
                self.close()
                return
            if time.monotonic() - self.close_started > 3:
                self.statusBar().showMessage("Waiting for the SPI worker to finish shutdown. The window remains responsive.")
        data = self.worker.snapshot()
        if data is None:
            return
        connected = data["connected"]
        if not self.closing:
            self.apply_enabled(connected, data["modem_active"], data["reg_active"])
        self.timestamp_label.setText(data["timestamp"] + "  |  " + data["timestamp_raw"])
        self.timestamp_label.setStyleSheet("color: #77dfb6" if data["timestamp_valid"] and connected else "color: #fbbf24")
        self.state_label.setText(data["state"])
        self.error_label.setText(data["error"])
        r = data["register"]
        self.reg_label.setText(
            f"{'Running' if data['reg_active'] else 'Stopped'} | Writes {r['writes']} | Reads {r['reads']} | "
            f"Register errors {r['errors']} | Bit errors {r['bit_errors']} | "
            f"BER {number(r['ber'], 3, True)} | {r['accesses']:.0f} accesses/s | {r['elapsed']:.1f} s")
        m = data["modem"]
        for key, label in self.ber_fields.items():
            value = m.get(key)
            if key == "status":
                label.setText(f"0x{value:08X}" if value is not None else "Unavailable")
            else:
                label.setText(number(value, 6 if "ber" in key or key == "theoretical" else
                                     3 if key.endswith("rate") or key == "elapsed" else 0,
                                     "ber" in key or key == "theoretical"))
        power = data["power"]
        for key, label in self.power_fields.items():
            value = power.get(key) if key in ("signal", "noise", "samples", "age", "snr", "ebn0") else m.get(key)
            label.setText(number(value, 0 if key in ("samples", "gain") else 3))
        missed = m.get("missed", 0)
        self.measurement_note.setText(
            "INCOMPLETE TOTALS: sessions were missed. BER covers collected complete sessions only. IQ load has been reduced."
            if missed else "BER totals include collected complete sessions only; the transition and partial sessions are excluded.")
        self.measurement_note.setStyleSheet("color: #fbbf24" if missed else "")
        if power["error"]:
            self.power_note.setText("Power error: " + power["error"] + ". Last valid result retained; BER continues.")
        elif power["valid"]:
            stale = power["age"] is not None and power["age"] > 0.5
            self.power_note.setText(("Previous result; waiting for acquisition. " if stale else "") +
                                   ("Power acquisition in progress." if power["pending"] else "Power acquisition complete."))
        else:
            self.power_note.setText("Power acquisition pending." if power["pending"] else "Power not available yet.")
        points = data["points"]
        self.scatter.setData(x=[point[0] for point in points], y=[point[1] for point in points])
        capture_text = (f"{data['capture_state']} | Requested ceiling: {data['capture_rate']} points/s | "
                        f"Delivered in last second: {data['actual_points']} | RAM depth: {data['depth']}")
        if data["capture_scale"] < 1:
            capture_text += " | IQ throttled to protect BER"
        if data["capture_error"]:
            capture_text += " | " + data["capture_error"]
        self.capture_label.setText(capture_text)
        text = "\n".join(data["events"])
        if self.events.toPlainText() != text:
            self.events.setPlainText(text)
            self.events.moveCursor(QtGui.QTextCursor.MoveOperation.End)
        if not self.closing:
            self.statusBar().showMessage(
                "Connected — SPI mode 0. Timestamp is a bitstream constant; use the register test to verify round trips."
                if connected else "Disconnected. " + data["error"])
        self.last_connected = connected

    def closeEvent(self, event):
        if not self.worker.is_alive():
            event.accept()
            return
        event.ignore()
        if not self.closing:
            self.closing = True
            self.close_started = time.monotonic()
            self.centralWidget().setEnabled(False)
            self.statusBar().showMessage("Stopping FPGA activities and closing SPI…")
            self.worker.submit("shutdown")


def main():
    locale.setlocale(locale.LC_NUMERIC, "C")
    QtCore.QLocale.setDefault(QtCore.QLocale.c())
    app = QtWidgets.QApplication(sys.argv)
    app.setStyle("Fusion")
    app.setStyleSheet("""
        QWidget { background: #111827; color: #e2e8f0; font-size: 12px; }
        QLabel#heading { font-size: 22px; font-weight: 700; color: #5eead4; }
        QLabel#state { font-size: 16px; font-weight: 600; }
        QLabel#error { color: #fb7185; }
        QGroupBox { border: 1px solid #334155; border-radius: 7px; margin-top: 12px; padding: 12px 8px 8px; }
        QGroupBox::title { subcontrol-origin: margin; left: 10px; padding: 0 5px; color: #a5b4fc; }
        QPushButton { background: #263449; border: 1px solid #475569; border-radius: 5px; padding: 7px 12px; }
        QPushButton:hover { background: #33475e; }
        QPushButton#primary { background: #0f766e; }
        QPushButton:disabled { color: #64748b; background: #182130; border-color: #263449; }
        QLineEdit, QComboBox, QDoubleSpinBox { background: #1e293b; border: 1px solid #475569; border-radius: 4px; padding: 5px; }
        QComboBox QAbstractItemView { background: #1e293b; selection-background-color: #0f766e; }
        QPlainTextEdit { background: #0b1220; border: 1px solid #334155; font-family: monospace; }
        QStatusBar { color: #94a3b8; }
    """)
    pg.setConfigOptions(antialias=False, background="#0b1220", foreground="#cbd5e1")
    window = MainWindow()
    window.show()
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
