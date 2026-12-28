/* Adapted from external/spi_register_bridge/script/spi_fpga_mmio.c.
 * Target: demo/board/de0, Raspberry Pi 4 / BCM2711, Linux.
 * Build: gcc -O3 -Wall -Wextra -std=c11 fpga_modem_lab_test.c -o fpga_modem_lab_test -lm
 * Run: sudo ./fpga_modem_lab_test
 * Check the actual Pi core clock separately: vcgencmd measure_clock core
 * SPI_CORE_HZ must match that clock. Override macros with compiler -D options.
 * GPIO8=CE0, GPIO9=MISO, GPIO10=MOSI, GPIO11=SCLK; common GND.
 * SPI indices 0/1/2 map to AXI byte addresses 0x00/0x04/0x08.
 * Test 2 uses only index 2. Tests 3/4 access the modem at indices >= 3.
 * Modem SPI index = (0x0C + local byte address) / 4.
 */

#define _FILE_OFFSET_BITS 64
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <inttypes.h>
#include <signal.h>
#include <time.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#include <errno.h>
#include <math.h>
#include <ctype.h>
#include <string.h>
#include <locale.h>

/* Raspberry Pi 4 / BCM2711 only. SPI0, CE0, mode 0, MSB first. */
#define GPIO_BASE 0xFE200000UL
#define SPI_BASE 0xFE204000UL
#define MAP_LEN 4096
#ifndef SPI_CORE_HZ
#define SPI_CORE_HZ 500000000UL
#endif
#ifndef SPI_HZ
#define SPI_HZ 10000000UL
#endif
#if SPI_CORE_HZ == 0 || SPI_HZ == 0
#error "SPI_CORE_HZ and SPI_HZ must be positive"
#endif
/* Current DE0 PLL: 50 MHz * 6 / 5. Override if the bitstream clock changes. */
#ifndef FPGA_CLOCK_HZ
#define FPGA_CLOCK_HZ 60000000UL
#endif
#if FPGA_CLOCK_HZ == 0
#error "FPGA_CLOCK_HZ must be positive"
#endif
#define DATE_REG 0u
#define TIME_REG 1u
#define TEST_REG 2u
#define CMD_WRITE 0u
#define CMD_READ 0x80u
#define GAP_NS 400ULL
#define TA (1u << 7)
#define DONE (1u << 16)
#define RXD (1u << 17)
#define TXD (1u << 18)
#define CLEAR (3u << 4)
static volatile uint32_t *gpio, *spi;
static uint32_t saved_fsel, saved_fsel1, saved_clk, saved_cs;
static volatile sig_atomic_t stop;
static volatile sig_atomic_t terminate;
static uint64_t last_end;

static void on_sig(int sig) {
    if (sig == SIGTERM)
        terminate = 1;
    stop = 1;
}

static uint64_t ns(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000ULL + t.tv_nsec;
}

static inline void barrier(void) {
    __sync_synchronize();
}

static void cleanup(void) {
    if (spi && spi != MAP_FAILED) {
        spi[0] = 0;
        spi[2] = saved_clk;
        spi[0] = saved_cs & 0x4fu;
        barrier();
        munmap((void *)spi, MAP_LEN);
    }
    if (gpio && gpio != MAP_FAILED) {
        gpio[0] = (gpio[0] & ~(7u << 24 | 7u << 27)) | (saved_fsel & (7u << 24 | 7u << 27));
        gpio[1] = (gpio[1] & ~63u) | (saved_fsel1 & 63u);
        barrier();
        munmap((void *)gpio, MAP_LEN);
    }
}

static int init(void) {
    uint64_t divider = (((uint64_t)SPI_CORE_HZ + SPI_HZ - 1) / SPI_HZ + 1) & ~UINT64_C(1);
    if (divider < 2)
        divider = 2;
    if (divider > 65536) {
        fputs("SPI clock divider exceeds BCM2711 range\n", stderr);
        return -1;
    }
    int fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (fd < 0) {
        perror("/dev/mem");
        return -1;
    }
    gpio = mmap(NULL, MAP_LEN, PROT_READ | PROT_WRITE, MAP_SHARED, fd, GPIO_BASE);
    spi = mmap(NULL, MAP_LEN, PROT_READ | PROT_WRITE, MAP_SHARED, fd, SPI_BASE);
    close(fd);
    if (gpio == MAP_FAILED || spi == MAP_FAILED) {
        perror("mmap");
        if (gpio != MAP_FAILED)
            munmap((void *)gpio, MAP_LEN);
        if (spi != MAP_FAILED)
            munmap((void *)spi, MAP_LEN);
        return -1;
    }
    saved_fsel = gpio[0];
    saved_fsel1 = gpio[1];
    saved_clk = spi[2];
    saved_cs = spi[0];
    /* GPIO8,9,10,11 ALT0; hardware CE0. */
    gpio[0] = (saved_fsel & ~(7u << 24 | 7u << 27)) | (4u << 24 | 4u << 27);
    gpio[1] = (saved_fsel1 & ~63u) | (4u | 4u << 3);
    spi[0] = CLEAR;
    spi[2] = (uint32_t)(divider & 0xffffu); /* Zero encodes 65536. */
    spi[0] = 0;
    barrier();
    printf("SPI0 CE0 mode 0 | core assumed: %lu Hz | SPI calculated: %.0f Hz\n",
           (unsigned long)SPI_CORE_HZ, (double)SPI_CORE_HZ / divider);
    return 0;
}

static int transfer(unsigned addr, unsigned cmd, uint32_t data, uint32_t *out, bool debug) {
    uint8_t tx[6] = {addr, cmd, data >> 24, data >> 16, data >> 8, data}, rx[6];
    unsigned w = 0, r = 0;
    while (ns() - last_end < GAP_NS) {
    }
    spi[0] = CLEAR;
    barrier();
    spi[0] = TA;
    uint64_t deadline = ns() + 100000000ULL;
    while (r < 6) {
        while (w < 6 && (spi[0] & TXD))
            spi[1] = tx[w++];
        while (r < 6 && (spi[0] & RXD))
            rx[r++] = (uint8_t)spi[1];
        if (ns() > deadline)
            goto timeout;
    }
    while (!(spi[0] & DONE))
        if (ns() > deadline)
            goto timeout;
    spi[0] = 0;
    barrier();
    last_end = ns();
    *out = ((uint32_t)rx[2] << 24) | ((uint32_t)rx[3] << 16) | ((uint32_t)rx[4] << 8) | rx[5];
    if (debug) {
        printf("TX:");
        for (unsigned i = 0; i < 6; i++)
            printf(" %02X", tx[i]);
        printf("\nRX:");
        for (unsigned i = 0; i < 6; i++)
            printf(" %02X", rx[i]);
        puts("");
    }
    return 0;
timeout:
    spi[0] = CLEAR;
    spi[0] = 0;
    barrier();
    last_end = ns();
    fprintf(stderr, "SPI timeout at register %u\n", addr);
    return -1;
}


static uint32_t rng = 0x12345678;

static uint32_t random32(void) {
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    return rng;
}

struct stats {
    uint64_t w, r, errors, bits, cycles;
};

static void report(struct stats s, uint64_t start, bool failed) {
    double t = (ns() - start) / 1e9;
    if (t <= 0)
        t = 1e-9;
    uint64_t n = s.w + s.r;
    printf("\nCycles: %" PRIu64 " | Writes: %" PRIu64 " | Reads: %" PRIu64 "\n", s.cycles, s.w,
           s.r);
    printf("Transactions: %" PRIu64 " | MOSI bytes: %" PRIu64 " | MISO bytes: %" PRIu64
           " | Total wire bytes: %" PRIu64 "\n",
           n, n * 6, n * 6, n * 12);
    printf("Payload bytes: %" PRIu64 " | Verified bits: %" PRIu64 " | Register errors: %" PRIu64
           " | Bit errors: %" PRIu64 "\n",
           n * 4, s.r * 32, s.errors, s.bits);
    if (s.r)
        printf("Apparent BER: %.3e\n", (double)s.bits / (32.0 * s.r));
    printf("Elapsed: %.3f s | Accesses/s: %.0f | Payload: %.3f Mbit/s | MOSI: %.3f Mbit/s\n", t,
           n / t, n * 32.0 / t / 1e6, n * 48.0 / t / 1e6);
    printf("RESULT: %s\n", failed ? "ABORTED: SPI transport failure" :
           s.errors ? "FAIL" : s.r ? "NO ERRORS DETECTED" : "NO READS");
    fflush(stdout);
}

/* Timestamp words contain decimal digits encoded as hexadecimal nibbles:
 * DDMMYYYY and 00HHMM00. The last byte is fixed zero, not live seconds.
 */
static void read_timestamp(void) {
    uint32_t date, time;
    puts("Bitstream timestamp (constants, not a real-time clock).");
    if (stop || transfer(DATE_REG, CMD_READ, 0, &date, true))
        return;
    printf("DATE [SPI 0 / AXI 0x00]: 0x%08" PRIX32 " -> %02" PRIX32
           "/%02" PRIX32 "/%04" PRIX32 "\n",
           date, date >> 24, (date >> 16) & 0xffu, date & 0xffffu);
    if (stop || transfer(TIME_REG, CMD_READ, 0, &time, true))
        return;
    printf("TIME [SPI 1 / AXI 0x04]: 0x%08" PRIX32 " -> %02" PRIX32
           ":%02" PRIX32 "\n", time, (time >> 16) & 0xffu, (time >> 8) & 0xffu);
}

static void test_register(void) {
    struct stats s = {0};
    uint64_t start = ns(), last_report = start;
    bool failed = false;
    rng = 0x12345678;
    puts("Continuous SPI register 2 / AXI 0x08 test. Ctrl+C to return to the menu.");
    while (!stop) {
        uint32_t expected = random32(), value;
        if (transfer(TEST_REG, CMD_WRITE, expected, &value, false)) {
            failed = true;
            break;
        }
        s.w++;
        if (stop)
            break;
        if (transfer(TEST_REG, CMD_READ, 0, &value, false)) {
            failed = true;
            break;
        }
        s.r++;
        if (value != expected) {
            s.errors++;
            s.bits += (unsigned)__builtin_popcount(value ^ expected);
            if (s.errors <= 20)
                printf("ERROR reg %u expected %08" PRIX32 " got %08" PRIX32 "\n",
                       TEST_REG, expected, value);
        }
        s.cycles++;
        uint64_t now = ns();
        if (now - last_report >= 1000000000ULL) {
            report(s, start, false);
            last_report = now;
        }
    }
    report(s, start, failed);
    if (!terminate)
        stop = 0;
}


/* Local modem byte addresses, from comm_chain_map_pkg/top_integration_pkg.
 * Test 3 follows test_002_bpsk_error_injection_workflow, with periodic power measurements, without IQ capture.
 */
#define MODEM_BASE 0x00cu
#define PRBS_BASE  0x000u
#define MOD_BASE   0x020u
#define NOISE_BASE 0x038u
#define DEMOD_BASE 0x054u
#define BER_BASE   0x070u
#define POWER_BASE 0x0bcu
#define POWER_SAMPLES 1024u
#define BER_TARGET 1000000u
#define BER_WATCHDOG_NS UINT64_C(2000000000)

static int modem_read(unsigned address, uint32_t *value) {
    return transfer((MODEM_BASE + address) / 4, CMD_READ, 0, value, false);
}

static int modem_write(unsigned address, uint32_t value) {
    uint32_t unused;
    return transfer((MODEM_BASE + address) / 4, CMD_WRITE, value, &unused, false);
}

static int modem_read64(unsigned address, uint64_t *value) {
    for (unsigned attempt = 0; attempt < 16; attempt++) {
        uint32_t high_a, low, high_b;
        if (modem_read(address + 4, &high_a) || modem_read(address, &low) ||
            modem_read(address + 4, &high_b))
            return -1;
        if (high_a == high_b) {
            *value = ((uint64_t)high_a << 32) | low;
            return 0;
        }
    }
    fputs("BER: inconsistent 64-bit read\n", stderr);
    return -1;
}

struct ber_config {
    bool qpsk, awgn;
    uint32_t amplitude, gain, divider;
    double requested_ebn0, nominal_ebn0, expected_ber;
};

/* Drain the old modulation before changing grouping or BER I/Q framing. */
static int prepare_chain(void) {
    if (modem_write(PRBS_BASE, 0) || modem_write(BER_BASE, 2) ||
        modem_write(NOISE_BASE, 0) || modem_write(DEMOD_BASE, 1) ||
        modem_write(MOD_BASE, 1))
        return -1;
    const struct timespec delay = {0, 1000000};
    nanosleep(&delay, NULL);
    if (stop)
        return 0;
    if (modem_write(MOD_BASE, 4) || modem_write(DEMOD_BASE, 5))
        return -1;
    uint64_t deadline = ns() + BER_WATCHDOG_NS;
    while (!stop) {
        uint32_t mod_status, demod_status;
        if (modem_read(MOD_BASE + 4, &mod_status) ||
            modem_read(DEMOD_BASE + 4, &demod_status))
            return -1;
        if (!(mod_status & 6u) && !(demod_status & 6u)) {
            nanosleep(&delay, NULL);
            return modem_write(DEMOD_BASE, 0);
        }
        if (ns() >= deadline) {
            fputs("Chain drain timeout\n", stderr);
            return -1;
        }
        nanosleep(&delay, NULL);
    }
    return 0;
}

static int wait_awgn_ready(void) {
    uint64_t deadline = ns() + BER_WATCHDOG_NS;
    const struct timespec delay = {0, 1000000};
    while (!stop) {
        uint32_t flags;
        if (modem_read(NOISE_BASE + 4, &flags))
            return -1;
        if ((flags & 3u) != 2u) {
            fputs("Real AWGN unavailable or placeholder active\n", stderr);
            return -1;
        }
        if ((flags & 12u) == 12u)
            return 0;
        if (ns() >= deadline) {
            fputs("AWGN prefill timeout (two seconds)\n", stderr);
            return -1;
        }
        nanosleep(&delay, NULL);
    }
    return 0;
}

/* Four nominal durations, with a two-second minimum. Use floating point
 * before multiplication to avoid overflow for the full 32-bit divider range.
 */
static uint64_t measurement_timeout(const struct ber_config *cfg, uint64_t bits) {
    double duration = 4.0e9 * bits * cfg->divider / (double)FPGA_CLOCK_HZ;
    return duration > BER_WATCHDOG_NS ? (uint64_t)ceil(duration) : BER_WATCHDOG_NS;
}

static bool read_config_line(const char *prompt, char *line, size_t size) {
    while (!stop) {
        fputs(prompt, stdout);
        fflush(stdout);
        if (!fgets(line, (int)size, stdin)) {
            if (feof(stdin))
                terminate = 1;
            return false;
        }
        if (!strchr(line, '\n') && !feof(stdin)) {
            int c;
            while (!stop && (c = getchar()) != '\n' && c != EOF) {
            }
            puts("Input too long. Please try again.");
            continue;
        }
        return !stop;
    }
    return false;
}

static bool read_integer(const char *prompt, uint32_t minimum, uint32_t maximum,
                         uint32_t default_value, uint32_t *value) {
    char line[128];
    while (read_config_line(prompt, line, sizeof line)) {
        char *begin = line;
        while (isspace((unsigned char)*begin))
            begin++;
        if (!*begin) {
            *value = default_value;
            return true;
        }
        char *end;
        errno = 0;
        unsigned long long parsed = strtoull(begin, &end, 10);
        bool digits = end != begin && *begin != '-' && *begin != '+';
        while (isspace((unsigned char)*end))
            end++;
        if (digits && !errno && !*end && parsed >= minimum && parsed <= maximum) {
            *value = (uint32_t)parsed;
            return true;
        }
        printf("Enter an integer from %" PRIu32 " to %" PRIu32 ".\n", minimum, maximum);
    }
    return false;
}

static bool read_awgn_config(struct ber_config *cfg) {
    uint32_t modulation;
    if (!read_integer("Modulation: 0 = BPSK, 1 = QPSK [default 1]: ",
                      0, 1, 1, &modulation))
        return false;
    cfg->qpsk = modulation == 1;
    cfg->awgn = true;
    cfg->amplitude = 2048;
    printf("FPGA clock assumed: %lu Hz.\n", (unsigned long)FPGA_CLOCK_HZ);
    puts("The divider sets clock cycles per bit, not a rate in Mbit/s.");
    puts("Nominal bit rate = FPGA clock / divider; actual throughput may be lower because of backpressure.");
    puts("QPSK symbol rate is half the bit rate; BPSK symbol rate equals the bit rate.");
    puts("Divider | Nominal Mbit/s");
    for (unsigned d = 1; d <= 10; d++)
        printf("%7u | %.3f\n", d, (double)FPGA_CLOCK_HZ / d / 1e6);
    if (!read_integer("Clock divider [1..4294967295, default 8]: ",
                      1, UINT32_MAX, 8, &cfg->divider))
        return false;
    char line[128];
    while (read_config_line("Eb/N0 in dB [-5.0..20.0, default 4.32; use a decimal point]: ",
                            line, sizeof line)) {
        char *begin = line;
        while (isspace((unsigned char)*begin))
            begin++;
        char *end = begin;
        errno = 0;
        double requested = *begin ? strtod(begin, &end) : 4.32;
        bool number = !*begin || end != begin;
        while (isspace((unsigned char)*end))
            end++;
        if (errno == ERANGE || !number || *end || strchr(line, ',') ||
            !isfinite(requested) || requested < -5.0 || requested > 20.0) {
            puts("Invalid value. Enter a number from -5.0 to 20.0 using a decimal point.");
            continue;
        }
        cfg->gain = (uint32_t)lround(cfg->amplitude / sqrt(2.0 * pow(10.0, requested / 10.0)));
        cfg->requested_ebn0 = requested;
        double ratio = (double)cfg->amplitude * cfg->amplitude /
                       (2.0 * cfg->gain * cfg->gain);
        cfg->nominal_ebn0 = 10.0 * log10(ratio);
        cfg->expected_ber = 0.5 * erfc(sqrt(ratio));
        printf("%s | Divider: %" PRIu32 " | Nominal bit rate: %.3f Mbit/s\n",
               cfg->qpsk ? "QPSK" : "BPSK", cfg->divider,
               (double)FPGA_CLOCK_HZ / cfg->divider / 1e6);
        printf("Requested Eb/N0: %.3f dB | AWGN gain: %" PRIu32
               " | Quantized nominal Eb/N0: %.3f dB | Theoretical BER: %.6e\n",
               requested, cfg->gain, cfg->nominal_ebn0, cfg->expected_ber);
        return !stop;
    }
    return false;
}

struct power_stats {
    uint64_t signal_sum, noise_sum, started, timeout;
    uint32_t samples;
    bool pending, valid;
    const char *error;
};

static int start_power(struct power_stats *p) {
    if (p->pending || p->error)
        return 0;
    if (modem_write(POWER_BASE, 1))
        return -1;
    p->started = ns();
    p->pending = true;
    return 0;
}

/* Nonblocking acquisition: the main loop keeps collecting every BER session.
 * No new START is issued until the completed sums have been read.
 */
static int collect_power(struct power_stats *p) {
    if (!p->pending)
        return 0;
    uint32_t status;
    if (modem_read(POWER_BASE + 4, &status))
        return -1;
    if (status & 4u) {
        p->error = "invalid configuration";
    } else if (!(status & 1u) && (status & 2u)) {
        uint32_t first, last, samples;
        uint64_t signal_sum, noise_sum;
        if (modem_read(POWER_BASE + 32, &first) ||
            modem_read(POWER_BASE + 12, &samples) ||
            modem_read64(POWER_BASE + 16, &signal_sum) ||
            modem_read64(POWER_BASE + 24, &noise_sum) ||
            modem_read(POWER_BASE + 32, &last))
            return -1;
        if (first != last || samples != POWER_SAMPLES) {
            p->error = "inconsistent result or incorrect sample count";
        } else {
            p->signal_sum = signal_sum;
            p->noise_sum = noise_sum;
            p->samples = samples;
            p->valid = true;
            p->pending = false;
            return 0;
        }
    } else if (ns() - p->started >= p->timeout) {
        p->error = "acquisition timeout for the selected divider";
    }
    if (p->error) {
        p->pending = false;
        /* Disable power measurements for this run; keep BER running. */
        if (modem_write(POWER_BASE, 2))
            return -1;
    }
    return 0;
}

static void report_power(const struct power_stats *p) {
    if (p->valid)
        printf("Signal power: %.3f | Noise power: %.3f | Samples: %" PRIu32
               " | Squared digital units%s\n",
               (double)p->signal_sum / p->samples,
               (double)p->noise_sum / p->samples, p->samples,
               p->error ? " (last valid measurement)" : "");
    else
        puts("Signal / noise power: unavailable");
    if (p->error)
        printf("POWER ERROR: %s | Power measurements disabled; BER continues\n",
               p->error);
}

struct ber_stats {
    uint64_t bits, errors, sessions, missed;
    uint32_t previous;
    bool discard_transition;
};

/* LAST results are atomic as a set only while MEASUREMENT_COUNT is stable.
 * Never multiply the latest error count by the number of skipped sessions.
 */
static int collect_ber(struct ber_stats *s) {
    uint32_t first, last;
    uint64_t bits, errors;
    if (modem_read(BER_BASE + 64, &first))
        return -1;
    if (first == s->previous)
        return 0;
    for (unsigned attempt = 0; attempt < 16; attempt++) {
        if (modem_read(BER_BASE + 64, &first) ||
            modem_read64(BER_BASE + 48, &bits) ||
            modem_read64(BER_BASE + 56, &errors) ||
            modem_read(BER_BASE + 64, &last))
            return -1;
        if (first != last)
            continue;
        uint32_t delta = last - s->previous; /* Hardware counter wraps modulo 2^32. */
        if (!delta)
            return 0;
        if (bits != BER_TARGET || errors > bits) {
            fputs("BER: invalid hardware result\n", stderr);
            return -1;
        }
        s->previous = last;
        if (s->discard_transition) {
            /* Discard the first observed publication after enabling injection;
             * it may include bits transmitted before the mode switch.
             */
            s->discard_transition = false;
            return 1;
        }
        s->missed += delta - 1;
        s->bits += bits;
        s->errors += errors;
        s->sessions++;
        return 1;
    }
    fputs("BER: unable to read a coherent result\n", stderr);
    return -1;
}

static void report_ber(const struct ber_stats *s, const struct power_stats *power,
                       const struct ber_config *cfg, uint32_t status,
                       uint64_t start, uint64_t *last_report,
                       uint64_t tx_bits, bool tx_valid,
                       uint64_t *old_tx, uint64_t *old_bits, uint64_t *old_errors) {
    uint64_t now = ns();
    double interval = (now - *last_report) / 1e9;
    if (interval <= 0)
        interval = 1e-9;
    uint64_t bits = s->bits - *old_bits, errors = s->errors - *old_errors;
    printf("\n[%s] %.3f s | STATUS=0x%08" PRIX32 " | %s\n",
           cfg->awgn ? (cfg->qpsk ? "QPSK AWGN" : "BPSK AWGN") : "BER 1e-3", (now - start) / 1e9, status,
           status & 4u ? "synchronized" : status & 2u ? "synchronization" : "stopped");
    printf("Modulation: %s | Divider: %" PRIu32 " | Nominal bit rate: %.3f Mbit/s\n",
           cfg->qpsk ? "QPSK" : "BPSK", cfg->divider,
           (double)FPGA_CLOCK_HZ / cfg->divider / 1e6);
    if (tx_valid)
        printf("Transmitted bits: %" PRIu64 " | Interval TX rate: %.3f Mbit/s\n",
               tx_bits, (tx_bits - *old_tx) / interval / 1e6);
    else
        puts("Transmitted bits / TX rate: unavailable");
    printf("Analyzed bits: %" PRIu64 " | Total errors: %" PRIu64
           " | Collected sessions: %" PRIu64 "\n", s->bits, s->errors, s->sessions);
    printf("Interval analyzed rate: %.3f Mbit/s | Missed sessions: %" PRIu64
           " | Analyzed totals: %s\n", bits / interval / 1e6, s->missed,
           s->missed ? "INCOMPLETE (collected sessions only)" : "collected complete sessions");
    if (bits)
        printf("Interval BER: %.6e | ", (double)errors / bits);
    else
        printf("Interval BER: unavailable | ");
    if (s->bits)
        printf("Cumulative BER: %.6e | Expected%s: %.6e\n",
               (double)s->errors / s->bits, cfg->awgn ? " theoretical" : "", cfg->expected_ber);
    else
        printf("Cumulative BER: unavailable | Expected%s: %.6e\n",
               cfg->awgn ? " theoretical" : "", cfg->expected_ber);
    report_power(power);
    if (cfg->awgn) {
        printf("Requested Eb/N0: %.3f dB | Quantized nominal: %.3f dB | AWGN gain: %" PRIu32 "\n",
               cfg->requested_ebn0, cfg->nominal_ebn0, cfg->gain);
        if (power->valid && !power->error && power->signal_sum && power->noise_sum) {
            double snr = 10.0 * log10((double)power->signal_sum / power->noise_sum);
            printf("Measured SNR: %.3f dB | Measured Eb/N0: %.3f dB\n", snr, snr - (cfg->qpsk ? 10.0 * log10(2.0) : 0.0));
        } else {
            puts("Measured SNR / Eb/N0: unavailable");
        }
    }
    fflush(stdout);
    *last_report = now;
    if (tx_valid)
        *old_tx = tx_bits;
    *old_bits = s->bits;
    *old_errors = s->errors;
}

static void test_ber(const struct ber_config *cfg) {
    struct ber_stats s = {0};
    struct power_stats power = {0};
    power.timeout = measurement_timeout(cfg, (uint64_t)POWER_SAMPLES * (cfg->qpsk ? 2u : 1u));
    const uint64_t acquisition_timeout = measurement_timeout(cfg, BER_TARGET + 65536u);
    const uint64_t session_timeout = measurement_timeout(cfg, BER_TARGET);
    uint64_t start = ns(), last_report = start, progress = start;
    uint64_t tx_base = 0, tx_bits = 0, old_tx = 0, old_bits = 0, old_errors = 0;
    uint32_t status = 0;
    bool monitoring = false, tx_valid = false;
    uint32_t baseline_count = 0;
    const char *failure = NULL;
    const struct { unsigned address; uint32_t value; } setup[] = {
        {PRBS_BASE, 0}, {BER_BASE, 2},
        {POWER_BASE, 2}, {POWER_BASE + 8, POWER_SAMPLES},
        {MOD_BASE, 0}, {DEMOD_BASE, 0}, {NOISE_BASE, 0},
        {PRBS_BASE + 8, 3}, {PRBS_BASE + 12, 0x7fffffffu},
        {PRBS_BASE, 2}, {PRBS_BASE + 16, cfg->divider},
        {MOD_BASE + 8, cfg->qpsk ? 1u : 0u}, {MOD_BASE + 12, cfg->amplitude},
        {DEMOD_BASE + 8, cfg->qpsk ? 1u : 0u}, {BER_BASE, 4},
        {BER_BASE + 8, 3}, {BER_BASE + 12, cfg->qpsk ? 1u : 0u}, {BER_BASE + 16, 0},
        {BER_BASE + 20, 64}, {BER_BASE + 24, BER_TARGET},
        {BER_BASE + 28, 0}, {BER_BASE + 68, 65536},
        {DEMOD_BASE, 1}, {MOD_BASE, 1}, {BER_BASE, 1}, {PRBS_BASE, 1}
    };
    puts(cfg->awgn ? "Test 4: PN31 with AWGN; periodic error injection disabled." :
                      "Test 3: PN31 / BPSK without AWGN; one error injected every 1000 bits.");
    if (prepare_chain()) {
        failure = "chain preparation error or drain timeout";
        goto finish;
    }
    if (cfg->awgn && !stop) {
        if (modem_write(NOISE_BASE, 2) || modem_write(NOISE_BASE + 8, cfg->gain)) {
            failure = "SPI error while configuring AWGN";
            goto finish;
        }
        if (wait_awgn_ready()) {
            failure = "AWGN unavailable or prefill timeout";
            goto finish;
        }
    }
    puts("Clean acquisition followed by continuous measurement. Ctrl+C to return to the menu.");
    for (unsigned i = 0; i < sizeof setup / sizeof setup[0]; i++) {
        if (stop)
            goto finish;
        if (modem_write(setup[i].address, setup[i].value)) {
            failure = "SPI transport error during setup";
            goto finish;
        }
    }
    if (modem_read(BER_BASE + 64, &baseline_count)) {
        failure = "SPI error reading the initial counter";
        goto finish;
    }
    progress = ns();
    while (!stop) {
        if (modem_read(BER_BASE + 4, &status)) {
            failure = "SPI transport error";
            break;
        }
        if (status & 0x60u) {
            failure = status & 0x40u ? "invalid BER configuration" : "BER synchronization timeout";
            break;
        }
        if (!(status & 1u)) {
            failure = "BER measurement stopped unexpectedly";
            break;
        }
        bool baseline_ready = !cfg->awgn;
        if (!monitoring && cfg->awgn && (status & 4u)) {
            /* Observe one complete clean session before enabling noise. */
            struct ber_stats baseline = {0};
            baseline.previous = baseline_count;
            int result = collect_ber(&baseline);
            if (result < 0) {
                failure = "SPI error during the clean baseline measurement";
                break;
            }
            if (result > 0) {
                if (baseline.errors) {
                    failure = "the clean baseline session contains errors";
                    break;
                }
                baseline_ready = true;
            }
        }
        if (!monitoring && (status & 4u) && baseline_ready) {
            if ((cfg->awgn ? modem_write(NOISE_BASE, 1) : modem_write(PRBS_BASE, 9)) ||
                modem_read(BER_BASE + 64, &s.previous) ||
                modem_read64(PRBS_BASE + 20, &tx_base)) {
                failure = "SPI error enabling noise or error injection";
                break;
            }
            monitoring = true;
            s.discard_transition = true;
            progress = ns();
            puts(cfg->awgn ? "AWGN enabled. Discarding the transition session." :
                             "Error injection enabled: expected BER 1e-3. Discarding the transition session.");
            if (!cfg->awgn && start_power(&power)) {
                failure = "SPI error starting the power measurement";
                break;
            }
        }
        if (monitoring) {
            if (!(status & 4u)) {
                failure = "BER synchronization lost";
                break;
            }
            int result = collect_ber(&s);
            if (result < 0) {
                failure = "BER result read error";
                break;
            }
            if (result > 0) {
                progress = ns();
                if (cfg->awgn && !power.started && !s.discard_transition && start_power(&power)) {
                    failure = "SPI error starting the power measurement";
                    break;
                }
            }
        }
        if (collect_power(&power)) {
            failure = "SPI error during the power measurement";
            break;
        }
        uint64_t now = ns();
        if (now - progress >= (monitoring ? session_timeout : acquisition_timeout)) {
            failure = monitoring ? "no new BER session within the divider-adjusted timeout" :
                                   "clean acquisition timed out for the selected divider";
            break;
        }
        if (now - last_report >= UINT64_C(1000000000)) {
            if (monitoring) {
                uint64_t tx;
                if (modem_read64(PRBS_BASE + 20, &tx)) {
                    tx_valid = false;
                    failure = "transmitted counter read error";
                    break;
                }
                tx_bits = tx - tx_base;
                tx_valid = true;
            }
            report_ber(&s, &power, cfg, status, start, &last_report, tx_bits, tx_valid,
                       &old_tx, &old_bits, &old_errors);
            if (monitoring && (!cfg->awgn || !s.discard_transition) && !stop && start_power(&power)) {
                failure = "SPI error starting the power measurement";
                break;
            }
        }
        const struct timespec pause = {0, 1000000};
        nanosleep(&pause, NULL);
    }
finish:;
    /* Stop the source first; let already advertised pipeline beats drain.
     * Each cleanup access is attempted even after an earlier transport failure.
     */
    bool cleanup_failed = modem_write(PRBS_BASE, 0) != 0;
    struct timespec drain = {0, 1000000};
    while (nanosleep(&drain, &drain) && errno == EINTR) {
    }
    if (modem_write(BER_BASE, 2))
        cleanup_failed = true;
    /* Preserve the latest completed power result in software before CLEAR. */
    if (collect_power(&power))
        cleanup_failed = true;
    if (modem_write(POWER_BASE, 2))
        cleanup_failed = true;
    power.pending = false;
    if (monitoring) {
        if (collect_ber(&s) < 0)
            cleanup_failed = true;
        uint64_t tx;
        if (modem_read64(PRBS_BASE + 20, &tx)) {
            tx_valid = false;
            cleanup_failed = true;
        } else {
            tx_bits = tx - tx_base;
            tx_valid = true;
        }
    }
    if (modem_write(NOISE_BASE, 0))
        cleanup_failed = true;
    if (modem_write(MOD_BASE, 0))
        cleanup_failed = true;
    if (modem_write(DEMOD_BASE, 0))
        cleanup_failed = true;
    if (modem_read(BER_BASE + 4, &status))
        cleanup_failed = true;
    puts("\n===== FINAL BER SUMMARY =====");
    report_ber(&s, &power, cfg, status, start, &last_report, tx_bits, tx_valid,
               &old_tx, &old_bits, &old_errors);
    if (failure)
        printf("ABORTED: %s\n", failure);
    else
        puts("Test stopped. The partial session is excluded from analyzed totals.");
    if (cleanup_failed)
        puts("ERROR: final read or block shutdown not confirmed by the SPI transport.");
    if (!terminate)
        stop = 0;
}

int main(void) {
    setlocale(LC_NUMERIC, "C");
    char line[64];
    struct sigaction sa = {0};
    sa.sa_handler = on_sig;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGINT, &sa, NULL) || sigaction(SIGTERM, &sa, NULL)) {
        perror("sigaction");
        return 1;
    }
    if (init())
        return 1;
    while (!stop && !terminate) {
        puts("\n===== FPGA DE0 SPI MMIO =====\n"
             "0 - Exit\n"
             "1 - Read bitstream date and time\n"
             "2 - Continuous register 2 write/read test\n"
             "3 - Continuous BPSK BER 1e-3 test\n"
             "4 - BPSK/QPSK AWGN test with selectable divider and Eb/N0");
        printf("Choice: ");
        fflush(stdout);
        if (!fgets(line, sizeof line, stdin) || stop)
            break;
        switch (line[0]) {
        case '0':
            goto end;
        case '1':
            read_timestamp();
            break;
        case '2':
            test_register();
            break;
        case '3': {
            const struct ber_config cfg = {.amplitude = 8192, .divider = 8, .expected_ber = 1e-3};
            test_ber(&cfg);
            break;
        }
        case '4': {
            struct ber_config cfg = {0};
            if (read_awgn_config(&cfg))
                test_ber(&cfg);
            else if (!terminate) {
                clearerr(stdin);
                stop = 0;
            }
            break;
        }
        default:
            puts("Invalid choice");
        }
    }
end:
    cleanup();
    return 0;
}
