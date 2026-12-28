"""SPI register protocol for the DE0 modem integration (Linux only)."""

import fcntl
import os
import time


class SpiLink:
    """One six-byte, CS-delimited SPI transaction per register access.

    Instantiate and use this object only in the hardware worker. The advisory
    lock prevents a second GUI instance from opening the same device.
    """

    def __init__(self, path="/dev/spidev0.0", speed=10_000_000):
        import spidev

        self.device = spidev.SpiDev()
        self.lock_fd = None
        self.last_end = 0
        try:
            self.lock_fd = os.open(path, os.O_RDWR)
            fcntl.flock(self.lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            self.device.open_path(path)
            self.device.mode = 0
            self.device.max_speed_hz = speed
            self.device.bits_per_word = 8
            self.device.lsbfirst = False
        except Exception:
            self.close()
            raise

    def close(self):
        try:
            self.device.close()
        finally:
            if self.lock_fd is not None:
                os.close(self.lock_fd)
                self.lock_fd = None

    def transfer(self, index, read, value=0):
        if not 0 <= index <= 255 or not 0 <= value <= 0xFFFFFFFF:
            raise ValueError("SPI register index or value is out of range")
        while time.monotonic_ns() - self.last_end < 400:
            pass
        frame = [index, 0x80 if read else 0, *value.to_bytes(4, "big")]
        try:
            reply = self.device.xfer2(frame)
        finally:
            self.last_end = time.monotonic_ns()
        if len(reply) != 6:
            raise OSError("Incomplete SPI response")
        return int.from_bytes(bytes(reply[2:]), "big")

    def read(self, index):
        return self.transfer(index, True)

    def write(self, index, value):
        self.transfer(index, False, value)

    @staticmethod
    def modem_index(address):
        if address % 4 or not 0 <= address < 0x200:
            raise ValueError("Invalid local modem byte address")
        return (0x0C + address) // 4

    def read_modem(self, address):
        return self.read(self.modem_index(address))

    def write_modem(self, address, value):
        self.write(self.modem_index(address), value)

    def read64(self, address):
        for _ in range(16):
            high_a = self.read_modem(address + 4)
            low = self.read_modem(address)
            high_b = self.read_modem(address + 4)
            if high_a == high_b:
                return (high_a << 32) | low
        raise OSError("Unable to read a coherent 64-bit counter")
