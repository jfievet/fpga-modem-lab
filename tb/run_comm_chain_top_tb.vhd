library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.comm_chain_map_pkg.all;
library vunit_lib;
context vunit_lib.vunit_context;
context vunit_lib.com_context;
use vunit_lib.bus_master_pkg.all;
use vunit_lib.axi_lite_master_pkg.all;

entity run_comm_chain_top_tb is
    generic (runner_cfg : string);
end entity;
architecture tb of run_comm_chain_top_tb is
    constant CLK_PERIOD : time := 10 ns;
    constant HANDLE : bus_master_t := new_bus(data_length => 32, address_length => 32);
    signal clk : std_logic := '0';
    signal rst : std_logic := '1';
    signal awaddr, wdata, araddr, rdata : std_logic_vector(31 downto 0);
    signal wstrb : std_logic_vector(3 downto 0);
    signal bresp, rresp : std_logic_vector(1 downto 0);
    signal awvalid, awready, wvalid, wready, bvalid, bready : std_logic;
    signal arvalid, arready, rvalid, rready : std_logic;
    signal fixture_reset : std_logic := '1';
    signal fixture_in_data : std_logic_vector(23 downto 0) := (others => '0');
    signal fixture_in_valid : std_logic := '0';
    signal fixture_in_ready, fixture_out_valid, fixture_full, fixture_empty, fixture_primed : std_logic;
    signal fixture_out_ready : std_logic := '0';
    signal fixture_monitor : boolean := false;
    signal fixture_out_data : std_logic_vector(31 downto 0);
    signal fixture_pairs : natural := 0;
begin
    clk <= not clk after CLK_PERIOD/2;
    dut : entity work.comm_chain_top_wrap
        port map (
            clk => clk, rst => rst,
            s_axi_awaddr => awaddr, s_axi_awprot => "000",
            s_axi_awvalid => awvalid, s_axi_awready => awready,
            s_axi_wdata => wdata, s_axi_wstrb => wstrb,
            s_axi_wvalid => wvalid, s_axi_wready => wready,
            s_axi_bresp => bresp, s_axi_bvalid => bvalid, s_axi_bready => bready,
            s_axi_araddr => araddr, s_axi_arprot => "000",
            s_axi_arvalid => arvalid, s_axi_arready => arready,
            s_axi_rdata => rdata, s_axi_rresp => rresp,
            s_axi_rvalid => rvalid, s_axi_rready => rready
        );
    master : entity vunit_lib.axi_lite_master
        generic map (bus_handle => HANDLE)
        port map (
            aclk => clk, awaddr => awaddr, awvalid => awvalid, awready => awready,
            wdata => wdata, wstrb => wstrb, wvalid => wvalid, wready => wready,
            bresp => bresp, bvalid => bvalid, bready => bready,
            araddr => araddr, arvalid => arvalid, arready => arready,
            rdata => rdata, rresp => rresp, rvalid => rvalid, rready => rready
        );
    -- A deterministic raw-sample fixture verifies ordering independently of
    -- the Gaussian distribution, for which swapping I/Q is statistically hidden.
    adapter_fixture : entity work.awgn_iq_buffer
        generic map (G_DEPTH => 4)
        port map (
            clk => clk, rst => fixture_reset, noise_enable => '1', noise_gain => x"0001",
            s_axis_tdata => fixture_in_data, s_axis_tvalid => fixture_in_valid,
            s_axis_tready => fixture_in_ready, m_axis_tdata => fixture_out_data,
            m_axis_tvalid => fixture_out_valid, m_axis_tready => fixture_out_ready,
            fifo_full => fixture_full, fifo_empty => fixture_empty, fifo_primed => fixture_primed
        );
    fixture_scoreboard : process(clk) begin
        if rising_edge(clk) then
            if fixture_reset = '1' then fixture_pairs <= 0;
            elsif fixture_monitor and fixture_out_valid = '1' and fixture_out_ready = '1' then
                check_equal(signed(fixture_out_data(15 downto 0)),to_signed(2*fixture_pairs+1,16),"FIFO scalar order: odd sample is I");
                check_equal(signed(fixture_out_data(31 downto 16)),to_signed(2*fixture_pairs+2,16),"FIFO scalar order: even sample is Q");
                fixture_pairs <= fixture_pairs+1;
            end if;
        end if;
    end process;
    test_runner : process
        type samples_t is array (0 to 129) of std_logic_vector(31 downto 0);
        variable captured_samples : samples_t;
        variable last_sample : std_logic_vector(31 downto 0);
        variable data, count_before, saved_count : std_logic_vector(31 downto 0);
        variable last_bits, last_errors, signal_sum, noise_sum : unsigned(63 downto 0);
        variable window_index, words_in_window : natural;
        procedure wr(address : natural; value : std_logic_vector(31 downto 0); message_text : string) is
        begin
            info(message_text & " [0x" & to_hstring(to_unsigned(address,32)) & "]");
            write_bus(net,HANDLE,address,value);
            wait_until_idle(net,HANDLE);
        end procedure;
        procedure expect(address : natural; value : std_logic_vector(31 downto 0); message_text : string) is
            variable actual : std_logic_vector(31 downto 0);
        begin
            info(message_text);
            read_bus(net,HANDLE,address,actual);
            check_equal(actual,value,message_text);
        end procedure;
        procedure read64(address : natural; variable result : out unsigned(63 downto 0)) is
            variable high_a, low_value, high_b : std_logic_vector(31 downto 0);
        begin
            for attempt in 1 to 16 loop
                read_bus(net,HANDLE,address+4,high_a);
                read_bus(net,HANDLE,address,low_value);
                read_bus(net,HANDLE,address+4,high_b);
                if high_a = high_b then
                    result := unsigned(high_a) & unsigned(low_value);
                    return;
                end if;
            end loop;
            check(false,"Coherent 64-bit read failed");
        end procedure;
        procedure wait_done(base : natural; done_bit, error_bit : natural; phase : string) is
            variable flags : std_logic_vector(31 downto 0);
            variable limit : time;
        begin
            info(phase & ": poll completion");
            limit := now + 1 ms;
            loop
                read_bus(net,HANDLE,base+4,flags);
                check_equal(flags(error_bit),'0',phase & ": no configuration error");
                exit when flags(done_bit) = '1';
                if now >= limit then
                    check(false,phase & ": completion timeout, STATUS=" & to_hstring(flags));
                    exit;
                end if;
            end loop;
        end procedure;
        -- One published result, guarded as a complete set. Negative expected
        -- errors means a logged transition result that must not be evaluated
        -- against a steady-state BER. All full steady-state sessions are checked.
        procedure next_ber_result(variable previous : inout std_logic_vector(31 downto 0);
            target : positive; expected_errors : integer; phase : string) is
            variable flags, first_count, latest_count : std_logic_vector(31 downto 0);
            variable bits, errors : unsigned(63 downto 0);
            variable limit : time;
            variable coherent : boolean;
        begin
            info(phase & ": wait for next completed session");
            limit := now + 1 ms;
            loop
                read_bus(net,HANDLE,C_BER_BASE+4,flags);
                check_equal(flags(6 downto 5),std_logic_vector'("00"),phase & ": no config/timeout error");
                read_bus(net,HANDLE,C_BER_BASE+64,latest_count);
                exit when unsigned(latest_count) /= unsigned(previous);
                if now >= limit then
                    check(false,phase & ": timeout, STATUS=" & to_hstring(flags));
                    exit;
                end if;
            end loop;
            coherent := false;
            for attempt in 1 to 16 loop
                read_bus(net,HANDLE,C_BER_BASE+64,first_count);
                read64(C_BER_BASE+48,bits);
                read64(C_BER_BASE+56,errors);
                read_bus(net,HANDLE,C_BER_BASE+64,latest_count);
                if first_count = latest_count then coherent := true; exit; end if;
            end loop;
            check(coherent,phase & ": coherent result set");
            check_equal(unsigned(latest_count)-unsigned(previous),to_unsigned(1,32),phase & ": no missed measurement");
            check_equal(bits,to_unsigned(target,64),phase & ": exact target length");
            check(errors <= bits,phase & ": error count cannot exceed bit count");
            if expected_errors >= 0 then
                check_equal(errors,to_unsigned(expected_errors,64),phase & ": exact error count");
            end if;
            read_bus(net,HANDLE,C_BER_BASE+4,flags);
            check_equal(flags(3 downto 0),std_logic_vector'("1101"),phase & ": measuring, synchronized, no reacquisition");
            info(phase & ": count=" & integer'image(to_integer(unsigned(latest_count))) &
                -- Full 64-bit counts are checked above. These short sessions
                -- fit positive integer range; slice explicitly for console math.
                ", bits=" & integer'image(to_integer(bits(30 downto 0))) &
                ", errors=" & integer'image(to_integer(errors(30 downto 0))) &
                ", BER=" & real'image(real(to_integer(errors(30 downto 0)))/real(target)));
            last_bits := bits; last_errors := errors;
            previous := latest_count;
        end procedure;
        procedure run_workflow(error_test : boolean) is
            variable target_bits, baseline_sessions : positive;
        begin
            if error_test then
                target_bits := 1000; baseline_sessions := 3;
                info("Testcase 002: common BPSK workflow plus live periodic error injection");
            else
                target_bits := 4096; baseline_sessions := 2;
                info("Testcase 001: BPSK without injected errors");
            end if;
            info("Reset the wrapper and communication chain");
            rst <= '1';
            wait for 10*CLK_PERIOD;
            wait until falling_edge(clk);
            rst <= '0';
            wait until rising_edge(clk);
            expect(C_PRBS_BASE, x"00000000", "PRBS disabled after reset");
            info("Real AWGN implementation is present; bypass retains zero-noise behavior");
            read_bus(net,HANDLE,C_NOISE_BASE+4,data);
            check_equal(data(1 downto 0),std_logic_vector'("10"),"Real noise implemented, placeholder inactive");
            expect(C_CAPTURE_BASE+24, x"00001000", "Capture depth remains 4096 despite the compact aperture");
            expect(C_CAPTURE_BASE+32, x"00000028", "Capture local RAM window base");
            expect(C_RAM_INDEX, x"00000000", "RAM index reset at global word 65");

            info("19.1: Starting BPSK Communication Without Noise");
            wr(C_PRBS_BASE,x"00000000","19.1.1 Disable PRBS");
            wr(C_PRBS_BASE+8,x"00000003","19.1.2 Select PN31");
            wr(C_PRBS_BASE+12,x"7FFFFFFF","19.1.2 Configure nonzero seed");
            wr(C_PRBS_BASE,x"00000002","19.1.2 Apply seed with RESTART while disabled");
            wr(C_PRBS_BASE+16,x"00000008","19.1.3 Configure eight clocks per bit");
            wr(C_MOD_BASE+8,x"00000000","19.1.4 Select BPSK modulation");
            wr(C_MOD_BASE+12,x"00002000","19.1.5 Configure amplitude 8192");
            wr(C_DEMOD_BASE+8,x"00000000","19.1.6 Select BPSK demodulation");
            wr(C_NOISE_BASE,x"00000000","19.1.7 Disable noise");
            wr(C_DEMOD_BASE,x"00000001","19.1.8 Enable demodulator");
            wr(C_MOD_BASE,x"00000001","19.1.9 Enable modulator");
            wr(C_PRBS_BASE,x"00000001","19.1.10 Enable PRBS");
            expect(C_PRBS_BASE+8,x"00000003","Read back PN31");
            expect(C_PRBS_BASE+12,x"7FFFFFFF","Read back seed");
            expect(C_PRBS_BASE+16,x"00000008","Read back divider");
            expect(C_MOD_BASE+12,x"00002000","Read back modulation amplitude");
            read_bus(net,HANDLE,C_PRBS_BASE+20,data);
            check(unsigned(data) > 0,"Transmitter bit counter progresses");

            info("19.2: Continuous BER measurement");
            wr(C_BER_BASE+8,x"00000003","19.2.1 Configure BER PN31");
            wr(C_BER_BASE+12,x"00000000","19.2.2 Configure BPSK reference");
            wr(C_BER_BASE+16,x"00000000","19.2.3 Configure normal I ambiguity");
            wr(C_BER_BASE+20,x"00000040","19.2 Configure 64 verification bits");
            wr(C_BER_BASE+24,std_logic_vector(to_unsigned(target_bits,32)),"19.2.4 Configure " & integer'image(target_bits) & " target bits, low word");
            wr(C_BER_BASE+28,x"00000000","19.2.4 Configure target high word");
            wr(C_BER_BASE+68,x"00010000","19.2 Configure acquisition timeout");
            info("19.2.5 Read completion counter before START");
            read_bus(net,HANDLE,C_BER_BASE+64,count_before);
            wr(C_BER_BASE,x"00000001","19.2.6 START continuous BER");
            info("19.2.7 Injection disabled: check consecutive zero-error measurements");
            for session in 1 to baseline_sessions loop
                next_ber_result(count_before,target_bits,0,"Injection OFF, measurement " & integer'image(session));
            end loop;
            if error_test then
                wr(C_PRBS_BASE,x"00000009","002 Enable ERROR_ENABLE live without restarting PRBS or BER");
                expect(C_PRBS_BASE,x"00000009","002 Read back transmitter ENABLE and ERROR_ENABLE");
                info("002 Allow 64 clocks for pre-switch data to drain");
                wait for 64*CLK_PERIOD;
                read_bus(net,HANDLE,C_BER_BASE+64,count_before);
                next_ber_result(count_before,target_bits,-1,"Injection ON transition: discard straddling measurement");
                for session in 1 to 3 loop
                    next_ber_result(count_before,target_bits,1,"Injection ON, measurement " & integer'image(session));
                end loop;
                wr(C_PRBS_BASE,x"00000001","002 Disable ERROR_ENABLE live, keep PRBS and BER running");
                expect(C_PRBS_BASE,x"00000001","002 Read back ERROR_ENABLE disabled with transmitter still enabled");
                info("002 Allow 64 clocks for injected data to drain");
                wait for 64*CLK_PERIOD;
                read_bus(net,HANDLE,C_BER_BASE+64,count_before);
                next_ber_result(count_before,target_bits,-1,"Injection OFF transition: discard straddling measurement");
                for session in 1 to 3 loop
                    next_ber_result(count_before,target_bits,0,"Injection OFF again, measurement " & integer'image(session));
                end loop;
                info("002 Confirmed BER recovery to zero without reacquisition");
            end if;
            wr(C_BER_BASE,x"00000002","19.2 STOP and preserve the last completed result");
            saved_count := count_before;
            wait for 64*CLK_PERIOD;
            expect(C_BER_BASE+64,saved_count,"BER completion counter stable after STOP");
            read64(C_BER_BASE+48,last_bits);
            check_equal(last_bits,to_unsigned(target_bits,64),"STOP preserves last bit count");
            expect(C_BER_BASE+4,x"00000090","STOP reports DONE and ABORTED, not BUSY");

            info("19.3: One-shot power measurement");
            wr(C_POWER_BASE+8,x"00000040","19.3.1 Configure 64 sample pairs");
            wr(C_POWER_BASE,x"00000001","19.3.2 START power acquisition");
            wait_done(C_POWER_BASE,1,2,"19.3.3 Power");
            expect(C_POWER_BASE+12,x"00000040","19.3.4 Read exact accumulated sample count");
            info("19.3.4 Read stable 64-bit signal/noise sums");
            read64(C_POWER_BASE+16,signal_sum);
            read64(C_POWER_BASE+24,noise_sum);
            check_equal(signal_sum,unsigned'(x"0000000100000000"),"64 * 8192^2 crosses the 32-bit boundary");
            check_equal(noise_sum,to_unsigned(0,64),"Consumed noise power is zero");
            info("19.3.5 Average signal power = 67108864; noise is zero, no SNR division performed");
            wr(C_POWER_BASE+8,x"00000001","19.3.6 Configure one sample for the next measurement");
            wr(C_POWER_BASE,x"00000001","19.3.6 Restart one-shot acquisition");
            wait_done(C_POWER_BASE,1,2,"One-sample power");
            expect(C_POWER_BASE+12,x"00000001","One-sample pipeline terminates exactly");
            read64(C_POWER_BASE+16,signal_sum);
            check_equal(signal_sum,to_unsigned(67108864,64),"One-sample power is independent of prior acquisition");
            expect(C_POWER_BASE+32,x"00000002","Two completed power measurements");

            info("19.4: IQ capture, all three sources, multiple indexed windows");
            for source in 0 to 2 loop
                wr(C_CAPTURE_BASE+8,std_logic_vector(to_unsigned(source,32)),"19.4.1 Select capture source " & integer'image(source));
                wr(C_CAPTURE_BASE+12,x"00000082","19.4.2 Capture 130 samples (two full windows plus six words)");
                wr(C_CAPTURE_BASE,x"00000001","19.4.3 TRIGGER capture");
                wait_done(C_CAPTURE_BASE,1,3,"19.4.4 Capture");
                expect(C_CAPTURE_BASE+16,x"00000082","19.4.5 Exact captured count");
                expect(C_CAPTURE_BASE+20,std_logic_vector(to_unsigned(source+1,32)),"Completed capture count");
                window_index := 0;
                while window_index < 130 loop
                    wr(C_RAM_INDEX,std_logic_vector(to_unsigned(window_index,32)),"19.4.6 Set RAM read index " & integer'image(window_index));
                    words_in_window := C_RAM_WINDOW_WORDS;
                    if 130-window_index < words_in_window then words_in_window := 130-window_index; end if;
                    info("19.4.6 Read and check " & integer'image(words_in_window) & " IQ words");
                    for word_index in 0 to words_in_window-1 loop
                        read_bus(net,HANDLE,C_RAM_WINDOW+4*word_index,data);
                        captured_samples(window_index+word_index) := data;
                        check_equal(data(31 downto 16),std_logic_vector'(x"0000"),"BPSK/noise Q = 0");
                        if source = 1 then
                            check_equal(data,std_logic_vector'(x"00000000"),"Paired consumed noise is zero");
                        else
                            check(data(15 downto 0) = x"2000" or data(15 downto 0) = x"E000", "Captured I belongs to the BPSK constellation");
                        end if;
                    end loop;
                    window_index := window_index+words_in_window;
                end loop;
                wr(C_RAM_INDEX,x"00000001","19.4.6 Shift the window by one sample to verify index translation");
                info("19.4.6 Compare overlapping window words with the saved capture");
                for word_index in 0 to C_RAM_WINDOW_WORDS-1 loop
                    read_bus(net,HANDLE,C_RAM_WINDOW+4*word_index,data);
                    check_equal(data,captured_samples(word_index+1),"RAM window overlap preserves exact sample order");
                end loop;
                wr(C_RAM_INDEX,x"00000081","19.4.6 Select the last sample of the short capture");
                read_bus(net,HANDLE,C_RAM_WINDOW,data);
                check_equal(data,captured_samples(129),"Random indexed read matches the last captured sample");
            end loop;
            info("19.4: Full-depth capture proves 4096 samples remain accessible through 128 AXI words");
            wr(C_CAPTURE_BASE+12,x"00001000","19.4.2 Configure the full capture RAM depth");
            wr(C_CAPTURE_BASE,x"00000001","19.4.3 TRIGGER full-depth noisy-signal capture");
            wait_done(C_CAPTURE_BASE,1,3,"19.4.4 Full-depth capture");
            expect(C_CAPTURE_BASE+4,x"00000006","Full-depth capture reports DONE and RAM_FULL");
            expect(C_CAPTURE_BASE+16,x"00001000","All 4096 samples captured");
            expect(C_CAPTURE_BASE+20,x"00000004","Four completed captures");
            wr(C_RAM_INDEX,std_logic_vector(to_unsigned(4096-C_RAM_WINDOW_WORDS,32)),"19.4.6 Read the final full RAM window");
            info("19.4.6 Verify final window up to AXI word 127 and RAM sample 4095");
            for word_index in 0 to C_RAM_WINDOW_WORDS-1 loop
                read_bus(net,HANDLE,C_RAM_WINDOW+4*word_index,data);
                check_equal(data(31 downto 16),std_logic_vector'(x"0000"),"Full-depth BPSK Q is zero");
                check(data(15 downto 0) = x"2000" or data(15 downto 0) = x"E000", "Full-depth BPSK I constellation");
            end loop;
            last_sample := data;
            wr(C_RAM_INDEX,x"00000FFF","19.4.6 Select sample 4095 directly");
            read_bus(net,HANDLE,C_RAM_WINDOW,data);
            check_equal(data,last_sample,"Last RAM sample is reachable through either window position");
            wr(C_PRBS_BASE,x"00000000","Stop transmitter after successful workflow");
            if error_test then info("PASS 002: error mode OFF -> ON -> OFF, BER 0 -> 0.001 -> 0, power and IQ capture");
            else info("PASS 001: requirements 19.1 through 19.4 via the 128-word AXI map"); end if;
        end procedure;
        function u64_to_real(value : unsigned(63 downto 0)) return real is
            variable result : real := 0.0;
        begin
            for k in 63 downto 0 loop
                result := 2.0*result;
                if value(k) = '1' then result := result+1.0; end if;
            end loop;
            return result;
        end function;
        procedure feed_fixture(value : positive) is
        begin
            fixture_in_data <= std_logic_vector(shift_left(to_signed(value,24),18));
            fixture_in_valid <= '1';
            wait until rising_edge(clk) and fixture_in_ready = '1';
            fixture_in_valid <= '0';
        end procedure;
        procedure check_adapter is
            variable held : std_logic_vector(31 downto 0);
        begin
            info("003 FIFO: reset, fill all four RAM slots before the first I/Q output");
            fixture_reset <= '1';
            wait for 4*CLK_PERIOD;
            wait until falling_edge(clk);
            fixture_reset <= '0';
            for k in 1 to 4 loop
                check_equal(fixture_out_valid,'0',"No output before initial full prefill");
                feed_fixture(k);
            end loop;
            wait until falling_edge(clk);
            check_equal(fixture_full,'1',"All scalar RAM locations filled");
            check_equal(fixture_out_valid,'0',"Output still blocked on initial full edge");
            info("003 FIFO: wait for first pair and hold it under backpressure");
            wait until rising_edge(clk) and fixture_out_valid = '1';
            check_equal(fixture_primed,'1',"Full prefill latched");
            held := fixture_out_data;
            check_equal(held,std_logic_vector'(x"00020001"),"First scalar I=1, second scalar Q=2");
            feed_fixture(5); feed_fixture(6);
            for k in 1 to 8 loop
                wait until rising_edge(clk);
                check_equal(fixture_out_valid,'1',"Stalled pair stays valid");
                check_equal(fixture_out_data,held,"Stalled pair stays stable");
            end loop;
            info("003 FIFO: release backpressure and refill while consuming");
            fixture_monitor <= true; fixture_out_ready <= '1';
            feed_fixture(7); feed_fixture(8);
            wait until fixture_pairs = 4 for 10 us;
            check_equal(fixture_pairs,4,"Four I/Q pairs delivered exactly once");
            wait for 4*CLK_PERIOD;
            check_equal(fixture_empty,'1',"FIFO and read register drained");
            check_equal(fixture_out_valid,'0',"Enabled empty FIFO stalls instead of fabricating zeros");
            info("003 FIFO: refill below full after depletion; initial-full gating does not rearm");
            feed_fixture(9); feed_fixture(10);
            wait until fixture_pairs = 5 for 10 us;
            check_equal(fixture_pairs,5,"Refilled pair delivered without a second full prefill");
            fixture_out_ready <= '0'; fixture_monitor <= false; fixture_reset <= '1';
        end procedure;
        procedure run_qpsk_awgn is
            constant AMPLITUDE : positive := 2048;
            constant GAIN : positive := 880;
            constant TARGET : positive := 10000;
            constant POWER_SAMPLES : positive := TARGET/2;
            constant EXPECTED_SIGNAL : real := 8388608.0;
            constant EXPECTED_NOISE : real := 1548800.0;
            constant EXPECTED_SNR_DB : real := 10.0*log(EXPECTED_SIGNAL/EXPECTED_NOISE)/log(10.0);
            constant EXPECTED_EBN0_DB : real := EXPECTED_SNR_DB-10.0*log(2.0)/log(10.0);
            variable flags : std_logic_vector(31 downto 0);
            variable snr_db, ebn0_db, signal_power, noise_power, measured_ber : real;
            variable total_errors : natural := 0;
            variable limit : time;
        begin
            info("Testcase 003: QPSK AWGN target BER=0.01, ideal Eb/N0=4.323193 dB, SNR=7.333493 dB");
            check_adapter;
            info("003 Reset complete chain; noise generation prefills automatically in bypass");
            rst <= '1'; wait for 10*CLK_PERIOD;
            wait until falling_edge(clk); rst <= '0'; wait until rising_edge(clk);
            wr(C_PRBS_BASE,x"00000000","003 Disable PRBS and periodic error injection");
            wr(C_PRBS_BASE+8,x"00000003","003 Select PN31");
            wr(C_PRBS_BASE+12,x"7FFFFFFF","003 Set PRBS seed");
            wr(C_PRBS_BASE,x"00000002","003 RESTART PRBS while quiet");
            wr(C_PRBS_BASE+16,x"00000008","003 Set eight clocks per bit");
            wr(C_MOD_BASE+8,x"00000001","003 Select QPSK modulation");
            wr(C_MOD_BASE+12,std_logic_vector(to_unsigned(AMPLITUDE,32)),"003 Set per-axis amplitude 2048");
            wr(C_DEMOD_BASE+8,x"00000001","003 Select QPSK demodulation");
            wr(C_NOISE_BASE,x"00000000","003 Keep noise bypassed while acquiring synchronization");
            wr(C_NOISE_BASE+8,std_logic_vector(to_unsigned(GAIN,32)),"003 Set noise gain 880, sigma about 880 per axis");
            expect(C_NOISE_BASE+8,x"00000370","003 Read back quantized noise gain");
            info("003 Quantized operating point: Eb/N0=" & real'image(EXPECTED_EBN0_DB) &
                " dB, SNR=" & real'image(EXPECTED_SNR_DB) & " dB; theoretical BER=0.009975377");
            info("003 Wait for real generator to fill FIFO to FULL and latch PRIMED");
            limit := now+1 ms;
            loop
                read_bus(net,HANDLE,C_NOISE_BASE+4,flags);
                check_equal(flags(1 downto 0),std_logic_vector'("10"),"Real AWGN implemented");
                exit when flags(3 downto 2) = "11";
                if now >= limit then check(false,"AWGN FIFO failed to prefill"); exit; end if;
            end loop;
            wr(C_BER_BASE,x"00000004","003 CLEAR_ALL BER while input is quiet to establish I-first framing");
            wr(C_BER_BASE+8,x"00000003","003 BER PN31");
            wr(C_BER_BASE+12,x"00000001","003 BER QPSK");
            wr(C_BER_BASE+16,x"00000000","003 BER normal I/Q ambiguity");
            wr(C_BER_BASE+20,x"00000040","003 Verify 64 bits for synchronization");
            wr(C_BER_BASE+24,std_logic_vector(to_unsigned(TARGET,32)),"003 Set 10000 bits per BER session");
            wr(C_BER_BASE+28,x"00000000","003 Clear target high word");
            wr(C_BER_BASE+68,x"00010000","003 Set acquisition timeout");
            wr(C_DEMOD_BASE,x"00000001","003 Enable downstream demodulator");
            wr(C_MOD_BASE,x"00000001","003 Enable modulator");
            read_bus(net,HANDLE,C_BER_BASE+64,count_before);
            wr(C_BER_BASE,x"00000001","003 START continuous BER before enabling PRBS");
            wr(C_PRBS_BASE,x"00000001","003 Enable clean PRBS transmission");
            next_ber_result(count_before,TARGET,0,"003 Clean QPSK baseline");
            wr(C_NOISE_BASE,x"00000001","003 Enable AWGN without restarting BER");
            info("003 Drain prior zero-noise samples and discard transition session");
            wait for 64*CLK_PERIOD;
            read_bus(net,HANDLE,C_BER_BASE+64,count_before);
            next_ber_result(count_before,TARGET,-1,"003 AWGN transition (discarded)");
            for trial in 1 to 3 loop
                wr(C_POWER_BASE+8,std_logic_vector(to_unsigned(POWER_SAMPLES,32)),"003 Configure 5000 QPSK pairs for power trial " & integer'image(trial));
                wr(C_POWER_BASE,x"00000001","003 START power measurement alongside BER");
                next_ber_result(count_before,TARGET,-1,"003 Noisy QPSK trial " & integer'image(trial));
                measured_ber := u64_to_real(last_errors)/real(TARGET);
                check(measured_ber >= 0.005 and measured_ber <= 0.015,"003 BER within fixed statistical interval 0.005..0.015");
                total_errors := total_errors+to_integer(last_errors(30 downto 0));
                wait_done(C_POWER_BASE,1,2,"003 Corresponding power measurement");
                expect(C_POWER_BASE+12,std_logic_vector(to_unsigned(POWER_SAMPLES,32)),"003 Exact measured symbol-pair count");
                read64(C_POWER_BASE+16,signal_sum); read64(C_POWER_BASE+24,noise_sum);
                check_equal(signal_sum,unsigned'(x"00000009C4000000"),"003 Exact 5000-pair QPSK signal sum");
                signal_power := u64_to_real(signal_sum)/real(POWER_SAMPLES);
                noise_power := u64_to_real(noise_sum)/real(POWER_SAMPLES);
                check_equal(signal_power,EXPECTED_SIGNAL,"003 Exact QPSK signal power");
                check(noise_power > 0.0,"003 Consumed noise power is nonzero");
                check(abs(noise_power/EXPECTED_NOISE-1.0) <= 0.10,"003 Noise power within 10 percent of configured variance");
                snr_db := 10.0*log(signal_power/noise_power)/log(10.0);
                ebn0_db := snr_db-10.0*log(2.0)/log(10.0);
                check(abs(snr_db-EXPECTED_SNR_DB) <= 0.5,"003 Power-derived SNR within 0.5 dB");
                check(abs(ebn0_db-EXPECTED_EBN0_DB) <= 0.5,"003 Power-derived Eb/N0 within 0.5 dB");
                info("003 Power cross-check trial " & integer'image(trial) & ": BER=" & real'image(measured_ber) &
                    ", signal=" & real'image(signal_power) & ", noise=" & real'image(noise_power) &
                    ", SNR=" & real'image(snr_db) & " dB, Eb/N0=" & real'image(ebn0_db) & " dB");
                expect(C_POWER_BASE+32,std_logic_vector(to_unsigned(trial,32)),"003 Completed power measurements");
            end loop;
            measured_ber := real(total_errors)/real(3*TARGET);
            check(measured_ber >= 0.007 and measured_ber <= 0.013,"003 Aggregate BER within 0.007..0.013");
            info("003 Aggregate BER=" & real'image(measured_ber) & ", errors=" & integer'image(total_errors) & ", bits=30000");
            wr(C_BER_BASE,x"00000002","003 STOP BER after three noisy measurements");
            wr(C_PRBS_BASE,x"00000000","003 Stop transmitter");
            wr(C_NOISE_BASE,x"00000000","003 Return AWGN output to bypass");
            info("PASS 003: prefilled RAM FIFO, ordered I/Q, QPSK BER near 1 percent and measured SNR/EbN0");
        end procedure;
    begin
        test_runner_setup(runner,runner_cfg);
        if run("test_001_bpsk_no_noise_workflow") then
            run_workflow(false);
        elsif run("test_002_bpsk_error_injection_workflow") then
            run_workflow(true);
        elsif run("test_003_qpsk_awgn_ber_power") then
            run_qpsk_awgn;
        end if;
        test_runner_cleanup(runner);
        wait;
    end process;
    test_runner_watchdog(runner,20 ms);
end architecture;
