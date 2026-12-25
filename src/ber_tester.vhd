-- Manually developed RTL; register bank is generated separately by Corsair.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.comm_pkg.all;
entity ber_tester is
    port (
        clk, rst : in std_logic;
        s_axis_tdata : in std_logic_vector(7 downto 0);
        s_axis_tvalid : in std_logic;
        s_axis_tready : out std_logic;
        s_axi_awaddr : in std_logic_vector(31 downto 0);
        s_axi_awprot : in std_logic_vector(2 downto 0);
        s_axi_awvalid : in std_logic;
        s_axi_awready : out std_logic;
        s_axi_wdata : in std_logic_vector(31 downto 0);
        s_axi_wstrb : in std_logic_vector(3 downto 0);
        s_axi_wvalid : in std_logic;
        s_axi_wready : out std_logic;
        s_axi_bresp : out std_logic_vector(1 downto 0);
        s_axi_bvalid : out std_logic;
        s_axi_bready : in std_logic;
        s_axi_araddr : in std_logic_vector(31 downto 0);
        s_axi_arprot : in std_logic_vector(2 downto 0);
        s_axi_arvalid : in std_logic;
        s_axi_arready : out std_logic;
        s_axi_rdata : out std_logic_vector(31 downto 0);
        s_axi_rresp : out std_logic_vector(1 downto 0);
        s_axi_rvalid : out std_logic;
        s_axi_rready : in std_logic
    );
end entity;
architecture rtl of ber_tester is
    signal c_control_start : std_logic;
    signal c_control_stop : std_logic;
    signal c_control_clear_all : std_logic;
    signal c_control_clear_status : std_logic;
    signal c_status_busy : std_logic;
    signal c_status_synchronizing : std_logic;
    signal c_status_synchronized : std_logic;
    signal c_status_measuring : std_logic;
    signal c_status_done : std_logic;
    signal c_status_sync_timeout_error : std_logic;
    signal c_status_config_error : std_logic;
    signal c_status_aborted : std_logic;
    signal c_pn_select_value : std_logic_vector(1 downto 0);
    signal c_modulation_value : std_logic;
    signal c_iq_ambiguity_value : std_logic_vector(2 downto 0);
    signal c_sync_length_value : std_logic_vector(31 downto 0);
    signal c_target_bits_l_value : std_logic_vector(31 downto 0);
    signal c_target_bits_h_value : std_logic_vector(31 downto 0);
    signal c_current_bits_l_value : std_logic_vector(31 downto 0);
    signal c_current_bits_h_value : std_logic_vector(31 downto 0);
    signal c_current_errors_l_value : std_logic_vector(31 downto 0);
    signal c_current_errors_h_value : std_logic_vector(31 downto 0);
    signal c_last_bits_l_value : std_logic_vector(31 downto 0);
    signal c_last_bits_h_value : std_logic_vector(31 downto 0);
    signal c_last_errors_l_value : std_logic_vector(31 downto 0);
    signal c_last_errors_h_value : std_logic_vector(31 downto 0);
    signal c_measurement_count_value : std_logic_vector(31 downto 0);
    signal c_sync_timeout_value : std_logic_vector(31 downto 0);
    signal c_sync_bit_count_value : std_logic_vector(31 downto 0);

    type run_state_t is (idle, collect_state, verify_state, measure_state);
    signal run_state : run_state_t;
    signal busy, synchronizing, synchronized : std_logic;
    signal done, timeout_error, config_error, aborted : std_logic;
    signal active_pn : std_logic_vector(1 downto 0);
    signal active_mode, effective_mode : std_logic;
    signal active_ambiguity : std_logic_vector(2 downto 0);
    signal active_target : unsigned(63 downto 0);
    signal active_sync_length, active_timeout : unsigned(31 downto 0);
    signal reference_state, history, candidate, reconstructed : state_t;
    signal reconstruction_steps : state_array_t(0 to 31);
    signal filled : natural range 0 to 30;
    signal verified_count, sync_bit_count, measurement_count : unsigned(31 downto 0);
    signal current_bits, current_errors, last_bits, last_errors : unsigned(63 downto 0);
    signal raw_phase, first_raw_bit, pair_eligible : std_logic;
    signal pair_bits : std_logic_vector(1 downto 0);
    signal pending_count : natural range 0 to 2;
    signal corrected_bit, corrected_valid, synchronization_success : std_logic;

begin
    regs : entity work.ber_tester_regs
        port map (
            clk => clk,
            rst => rst,
            csr_control_start_out => c_control_start,
            csr_control_stop_out => c_control_stop,
            csr_control_clear_all_out => c_control_clear_all,
            csr_control_clear_status_out => c_control_clear_status,
            csr_status_busy_rvalid => '1',
            csr_status_busy_ren => open,
            csr_status_busy_in => c_status_busy,
            csr_status_synchronizing_rvalid => '1',
            csr_status_synchronizing_ren => open,
            csr_status_synchronizing_in => c_status_synchronizing,
            csr_status_synchronized_rvalid => '1',
            csr_status_synchronized_ren => open,
            csr_status_synchronized_in => c_status_synchronized,
            csr_status_measuring_rvalid => '1',
            csr_status_measuring_ren => open,
            csr_status_measuring_in => c_status_measuring,
            csr_status_done_rvalid => '1',
            csr_status_done_ren => open,
            csr_status_done_in => c_status_done,
            csr_status_sync_timeout_error_rvalid => '1',
            csr_status_sync_timeout_error_ren => open,
            csr_status_sync_timeout_error_in => c_status_sync_timeout_error,
            csr_status_config_error_rvalid => '1',
            csr_status_config_error_ren => open,
            csr_status_config_error_in => c_status_config_error,
            csr_status_aborted_rvalid => '1',
            csr_status_aborted_ren => open,
            csr_status_aborted_in => c_status_aborted,
            csr_pn_select_value_out => c_pn_select_value,
            csr_modulation_value_out => c_modulation_value,
            csr_iq_ambiguity_value_out => c_iq_ambiguity_value,
            csr_sync_length_value_out => c_sync_length_value,
            csr_target_bits_l_value_out => c_target_bits_l_value,
            csr_target_bits_h_value_out => c_target_bits_h_value,
            csr_current_bits_l_value_rvalid => '1',
            csr_current_bits_l_value_ren => open,
            csr_current_bits_l_value_in => c_current_bits_l_value,
            csr_current_bits_h_value_rvalid => '1',
            csr_current_bits_h_value_ren => open,
            csr_current_bits_h_value_in => c_current_bits_h_value,
            csr_current_errors_l_value_rvalid => '1',
            csr_current_errors_l_value_ren => open,
            csr_current_errors_l_value_in => c_current_errors_l_value,
            csr_current_errors_h_value_rvalid => '1',
            csr_current_errors_h_value_ren => open,
            csr_current_errors_h_value_in => c_current_errors_h_value,
            csr_last_bits_l_value_rvalid => '1',
            csr_last_bits_l_value_ren => open,
            csr_last_bits_l_value_in => c_last_bits_l_value,
            csr_last_bits_h_value_rvalid => '1',
            csr_last_bits_h_value_ren => open,
            csr_last_bits_h_value_in => c_last_bits_h_value,
            csr_last_errors_l_value_rvalid => '1',
            csr_last_errors_l_value_ren => open,
            csr_last_errors_l_value_in => c_last_errors_l_value,
            csr_last_errors_h_value_rvalid => '1',
            csr_last_errors_h_value_ren => open,
            csr_last_errors_h_value_in => c_last_errors_h_value,
            csr_measurement_count_value_rvalid => '1',
            csr_measurement_count_value_ren => open,
            csr_measurement_count_value_in => c_measurement_count_value,
            csr_sync_timeout_value_out => c_sync_timeout_value,
            csr_sync_bit_count_value_rvalid => '1',
            csr_sync_bit_count_value_ren => open,
            csr_sync_bit_count_value_in => c_sync_bit_count_value,
            axil_awaddr => s_axi_awaddr,
            axil_awprot => s_axi_awprot,
            axil_awvalid => s_axi_awvalid,
            axil_awready => s_axi_awready,
            axil_wdata => s_axi_wdata,
            axil_wstrb => s_axi_wstrb,
            axil_wvalid => s_axi_wvalid,
            axil_wready => s_axi_wready,
            axil_bresp => s_axi_bresp,
            axil_bvalid => s_axi_bvalid,
            axil_bready => s_axi_bready,
            axil_araddr => s_axi_araddr,
            axil_arprot => s_axi_arprot,
            axil_arvalid => s_axi_arvalid,
            axil_arready => s_axi_arready,
            axil_rdata => s_axi_rdata,
            axil_rresp => s_axi_rresp,
            axil_rvalid => s_axi_rvalid,
            axil_rready => s_axi_rready
        );
    c_status_busy <= busy;
    c_status_synchronizing <= synchronizing;
    c_status_synchronized <= synchronized;
    c_status_measuring <= synchronized;
    c_status_done <= done;
    c_status_sync_timeout_error <= timeout_error;
    c_status_config_error <= config_error;
    c_status_aborted <= aborted;
    c_current_bits_l_value <= std_logic_vector(current_bits(31 downto 0));
    c_current_bits_h_value <= std_logic_vector(current_bits(63 downto 32));
    c_current_errors_l_value <= std_logic_vector(current_errors(31 downto 0));
    c_current_errors_h_value <= std_logic_vector(current_errors(63 downto 32));
    c_last_bits_l_value <= std_logic_vector(last_bits(31 downto 0));
    c_last_bits_h_value <= std_logic_vector(last_bits(63 downto 32));
    c_last_errors_l_value <= std_logic_vector(last_errors(31 downto 0));
    c_last_errors_h_value <= std_logic_vector(last_errors(63 downto 32));
    c_measurement_count_value <= std_logic_vector(measurement_count);
    c_sync_bit_count_value <= std_logic_vector(sync_bit_count);

    s_axis_tready <= '1';
    busy <= '0' when run_state = idle else '1';
    synchronizing <= '1' when run_state = collect_state or run_state = verify_state else '0';
    synchronized <= '1' when run_state = measure_state else '0';
    effective_mode <= c_modulation_value when run_state = idle else active_mode;
    corrected_bit <= (s_axis_tdata(0) xor active_ambiguity(0)) when active_mode = '0' else pair_bits(0);
    corrected_valid <= s_axis_tvalid when active_mode = '0' and busy = '1' else
        '1' when pending_count /= 0 and busy = '1' else '0';
    candidate <= history(29 downto 0) & corrected_bit;
    -- N received output bits form the original LFSR state, MSB first.
    -- Advance that reconstructed state N times to predict the NEXT bit.
    reconstruction_steps(0) <= pn_seed('0' & candidate,active_pn);
    reconstruct : for k in 0 to 30 generate
        reconstruction_steps(k+1) <= pn_next(reconstruction_steps(k),active_pn);
    end generate;
    with active_pn select reconstructed <=
        reconstruction_steps(8) when "00", reconstruction_steps(15) when "01",
        reconstruction_steps(23) when "10", reconstruction_steps(31) when others;
    synchronization_success <= '1' when run_state = verify_state and corrected_valid = '1' and
        corrected_bit = pn_bit(reference_state,active_pn) and verified_count = active_sync_length-1 else '0';

    -- Raw parity follows every received QPSK bit, including while idle.
    -- A two-bit serializer drains one bit per clock. Complete pairs arrive at
    -- most every other clock, including when a previous pair's last bit drains.
    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                raw_phase <= '0'; first_raw_bit <= '0'; pair_eligible <= '0';
                pair_bits <= "00"; pending_count <= 0;
            else
                if pending_count /= 0 then
                    pair_bits <= '0' & pair_bits(1); pending_count <= pending_count-1;
                end if;
                if effective_mode = '0' then raw_phase <= '0'; pair_eligible <= '0';
                elsif s_axis_tvalid = '1' then
                    if raw_phase = '0' then
                        first_raw_bit <= s_axis_tdata(0); raw_phase <= '1'; pair_eligible <= busy;
                    else
                        raw_phase <= '0'; pair_eligible <= '0';
                        if pair_eligible = '1' and busy = '1' then
                            pending_count <= 2;
                            case active_ambiguity is
                            when "000" => pair_bits <= s_axis_tdata(0) & first_raw_bit;
                            when "001" => pair_bits <= s_axis_tdata(0) & (not first_raw_bit);
                            when "010" => pair_bits <= (not s_axis_tdata(0)) & first_raw_bit;
                            when "011" => pair_bits <= (not s_axis_tdata(0)) & (not first_raw_bit);
                            when "100" => pair_bits <= first_raw_bit & s_axis_tdata(0);
                            when "101" => pair_bits <= first_raw_bit & (not s_axis_tdata(0));
                            when "110" => pair_bits <= (not first_raw_bit) & s_axis_tdata(0);
                            when others => pair_bits <= (not first_raw_bit) & (not s_axis_tdata(0));
                            end case;
                        end if;
                    end if;
                end if;
                if busy = '0' or c_control_clear_all = '1' or c_control_stop = '1' then
                    pending_count <= 0; pair_eligible <= '0';
                end if;
                -- Software uses CLEAR_ALL on a quiescent, flushed chain when
                -- establishing a new I/Q framing origin. STOP/START preserve it.
                if c_control_clear_all = '1' then raw_phase <= '0'; end if;
            end if;
        end if;
    end process;

    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                run_state <= idle; active_pn <= "11"; active_mode <= '0'; active_ambiguity <= "000";
                active_target <= (others => '0'); active_sync_length <= (others => '0'); active_timeout <= (others => '0');
                reference_state <= (others => '1'); history <= (others => '0'); filled <= 0;
                verified_count <= (others => '0'); sync_bit_count <= (others => '0');
                current_bits <= (others => '0'); current_errors <= (others => '0');
                last_bits <= (others => '0'); last_errors <= (others => '0'); measurement_count <= (others => '0');
                done <= '0'; timeout_error <= '0'; config_error <= '0'; aborted <= '0';
            else
                if c_control_clear_status = '1' then
                    done <= '0'; timeout_error <= '0'; config_error <= '0'; aborted <= '0';
                end if;
                if synchronizing = '1' and s_axis_tvalid = '1' then
                    if sync_bit_count /= x"FFFFFFFF" then sync_bit_count <= sync_bit_count+1; end if;
                end if;
                if corrected_valid = '1' then
                    history <= candidate;
                    case run_state is
                    when collect_state =>
                        if filled = pn_size(active_pn)-1 then
                            if seed_invalid('0' & candidate,active_pn) = '0' then
                                reference_state <= reconstructed; verified_count <= (others => '0');
                                run_state <= verify_state;
                            end if;
                        else filled <= filled+1;
                        end if;
                    when verify_state =>
                        if corrected_bit = pn_bit(reference_state,active_pn) then
                            reference_state <= pn_next(reference_state,active_pn);
                            if synchronization_success = '1' then
                                run_state <= measure_state;
                            else verified_count <= verified_count+1; end if;
                        else
                            -- Slide to the current N-bit history and verify anew.
                            verified_count <= (others => '0');
                            if seed_invalid('0' & candidate,active_pn) = '0' then reference_state <= reconstructed;
                            else run_state <= collect_state; end if;
                        end if;
                    when measure_state =>
                        reference_state <= pn_next(reference_state,active_pn);
                        if current_bits = active_target-1 then
                            last_bits <= active_target;
                            if corrected_bit /= pn_bit(reference_state,active_pn) then last_errors <= current_errors+1;
                            else last_errors <= current_errors; end if;
                            measurement_count <= measurement_count+1; done <= '1';
                            current_bits <= (others => '0'); current_errors <= (others => '0');
                        else
                            current_bits <= current_bits+1;
                            if corrected_bit /= pn_bit(reference_state,active_pn) then current_errors <= current_errors+1; end if;
                        end if;
                    when idle => null;
                    end case;
                end if;
                -- Timeout is in raw received bits. Successful verification on
                -- this edge takes precedence over reaching the timeout limit.
                if synchronizing = '1' and s_axis_tvalid = '1' and active_timeout /= 0 and
                    sync_bit_count >= active_timeout-1 and synchronization_success = '0' then
                    run_state <= idle; timeout_error <= '1';
                end if;
                if c_control_start = '1' and run_state = idle then
                    done <= '0'; timeout_error <= '0'; config_error <= '0'; aborted <= '0';
                    current_bits <= (others => '0'); current_errors <= (others => '0');
                    sync_bit_count <= (others => '0'); verified_count <= (others => '0');
                    history <= (others => '0'); filled <= 0;
                    if (unsigned(c_target_bits_h_value) = 0 and unsigned(c_target_bits_l_value) = 0) or
                        unsigned(c_sync_length_value) = 0 or
                        (c_modulation_value = '0' and unsigned(c_iq_ambiguity_value) > 1) then
                        config_error <= '1';
                    else
                        active_pn <= c_pn_select_value; active_mode <= c_modulation_value;
                        active_ambiguity <= c_iq_ambiguity_value;
                        active_target <= unsigned(c_target_bits_h_value) & unsigned(c_target_bits_l_value);
                        active_sync_length <= unsigned(c_sync_length_value);
                        active_timeout <= unsigned(c_sync_timeout_value); run_state <= collect_state;
                    end if;
                end if;
                if c_control_stop = '1' then
                    if busy = '1' then aborted <= '1'; end if;
                    run_state <= idle; current_bits <= (others => '0'); current_errors <= (others => '0');
                    -- STOP on a terminal edge must not publish that session.
                    if run_state = measure_state then
                        last_bits <= last_bits; last_errors <= last_errors;
                        measurement_count <= measurement_count;
                        if c_control_clear_status = '0' then done <= done;
                        else done <= '0'; end if;
                    end if;
                end if;
                if c_control_clear_all = '1' then
                    run_state <= idle; reference_state <= (others => '1'); history <= (others => '0'); filled <= 0;
                    verified_count <= (others => '0'); sync_bit_count <= (others => '0');
                    current_bits <= (others => '0'); current_errors <= (others => '0');
                    last_bits <= (others => '0'); last_errors <= (others => '0'); measurement_count <= (others => '0');
                    done <= '0'; timeout_error <= '0'; config_error <= '0'; aborted <= '0';
                end if;
            end if;
        end if;
    end process;

end architecture;
