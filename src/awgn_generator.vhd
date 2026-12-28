-- Manually developed RTL; register bank is generated separately by Corsair.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.comm_pkg.all;
library awgn_lib;
entity awgn_generator is
    generic (G_AWGN_FIFO_DEPTH : positive := 1024);
    port (
        clk, rst : in std_logic;
        m_axis_tdata : out word_t;
        m_axis_tvalid : out std_logic;
        m_axis_tready : in std_logic;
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
architecture rtl of awgn_generator is
    signal c_control_noise_enable : std_logic;
    signal c_control_restart : std_logic;
    signal c_control_clear_counter : std_logic;
    signal c_status_placeholder_active : std_logic;
    signal c_status_noise_implemented : std_logic;
    signal c_status_fifo_full, c_status_fifo_primed, c_status_fifo_empty : std_logic;
    signal c_noise_gain_value : std_logic_vector(15 downto 0);
    signal c_seed_i_value : std_logic_vector(31 downto 0);
    signal c_seed_q_value : std_logic_vector(31 downto 0);
    signal c_sample_count_l_value : std_logic_vector(31 downto 0);
    signal c_sample_count_h_value : std_logic_vector(31 downto 0);

    signal sample_count : unsigned(63 downto 0);
    signal reduced_raw_data : std_logic_vector(15 downto 0);
    signal raw_data : std_logic_vector(23 downto 0);
    signal raw_valid, raw_ready, complex_valid : std_logic;
    signal restart_pending, restart_fire, engine_reset, engine_reset_n : std_logic;


begin
    regs : entity work.awgn_generator_regs
        port map (
            clk => clk,
            rst => rst,
            csr_control_noise_enable_out => c_control_noise_enable,
            csr_control_restart_out => c_control_restart,
            csr_control_clear_counter_out => c_control_clear_counter,
            csr_status_placeholder_active_rvalid => '1',
            csr_status_placeholder_active_ren => open,
            csr_status_placeholder_active_in => c_status_placeholder_active,
            csr_status_noise_implemented_rvalid => '1',
            csr_status_noise_implemented_ren => open,
            csr_status_noise_implemented_in => c_status_noise_implemented,
            csr_status_fifo_full_rvalid => '1', csr_status_fifo_full_ren => open,
            csr_status_fifo_full_in => c_status_fifo_full,
            csr_status_fifo_primed_rvalid => '1', csr_status_fifo_primed_ren => open,
            csr_status_fifo_primed_in => c_status_fifo_primed,
            csr_status_fifo_empty_rvalid => '1', csr_status_fifo_empty_ren => open,
            csr_status_fifo_empty_in => c_status_fifo_empty,
            csr_noise_gain_value_out => c_noise_gain_value,
            csr_seed_i_value_out => c_seed_i_value,
            csr_seed_q_value_out => c_seed_q_value,
            csr_sample_count_l_value_rvalid => '1',
            csr_sample_count_l_value_ren => open,
            csr_sample_count_l_value_in => c_sample_count_l_value,
            csr_sample_count_h_value_rvalid => '1',
            csr_sample_count_h_value_ren => open,
            csr_sample_count_h_value_in => c_sample_count_h_value,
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
    c_status_placeholder_active <= '0';
    c_status_noise_implemented <= '1';
    c_sample_count_l_value <= std_logic_vector(sample_count(31 downto 0));
    c_sample_count_h_value <= std_logic_vector(sample_count(63 downto 32));

    restart_fire <= (restart_pending or c_control_restart) and
        (not complex_valid or m_axis_tready) and not rst;
    engine_reset <= rst or restart_fire;
    engine_reset_n <= not engine_reset;
    -- The unmodified core accepts scalar-count commands. Even batches preserve
    -- Box-Muller pair order; a full FIFO naturally stalls its entire pipeline.
    noise : entity awgn_lib.bm_axis_rtl
    -- Medium size
--    generic map (
--            -- Uniform random number generator.
--            BM_U1_BITS => 32,
--            BM_U2_BITS => 16,
--            BM_PRNG_BITS => 64,
--            BM_PRNG_SEED => x"123456789ABCDEF1",
--            -- Logarithm.
--            BM_LOG_XY_BITS => 24,
--            BM_LOG_X_BITS => 24,
--            BM_LOG_Y_BITS => 24,
--            BM_LOG_X_FRAC_BITS => 20,
--            BM_LOG_Y_FRAC_BITS => 20,
--            BM_LOG_Z_BITS => 24,
--            BM_LOG_Z_FRAC_BITS => 20,
--            BM_LOG_ITERATIONS => 20,
--            BM_LOG_CONST_BITS => 24,
--            BM_LOG_CONST_FRAC_BITS => 22,
--            BM_LOG_OUTPUT_BITS => 24,
--            BM_LOG_OUTPUT_FRAC_BITS => 16,
--            -- Square root.
--            BM_SQRT_INPUT_BITS => 24,
--            BM_SQRT_INPUT_FRAC_BITS => 16,
--            BM_SQRT_OUTPUT_BITS => 18,
--            BM_SQRT_OUTPUT_FRAC_BITS => 14,
--            BM_SQRT_REMAINDER_BITS => 20,
--            -- Trigonometric functions.
--            BM_TRIG_XY_BITS => 16,
--            BM_TRIG_X_BITS => 16,
--            BM_TRIG_Y_BITS => 16,
--            BM_TRIG_X_FRAC_BITS => 13,
--            BM_TRIG_Y_FRAC_BITS => 13,
--            BM_TRIG_Z_BITS => 16,
--            BM_TRIG_Z_FRAC_BITS => 14,
--            BM_TRIG_ITERATIONS => 16,
--            BM_TRIG_CONST_BITS => 16,
--            BM_TRIG_CONST_FRAC_BITS => 15,
--            -- Output configuration.
--            BM_OUTPUT_BITS => 16,
--            BM_OUTPUT_FRAC_BITS => 10,
--            BM_ROUNDING_MODE => 0,
--            BM_OVERFLOW_MODE => 0
--        )

        -- Tradeoff size
        generic map (
            -- Uniform random number generator.
            BM_U1_BITS => 32,
            BM_U2_BITS => 16,
            BM_PRNG_BITS => 64,
            BM_PRNG_SEED => x"123456789ABCDEF1",
            -- Logarithm.
            BM_LOG_XY_BITS => 18,
            BM_LOG_X_BITS => 18,
            BM_LOG_Y_BITS => 18,
            BM_LOG_X_FRAC_BITS => 14,
            BM_LOG_Y_FRAC_BITS => 14,
            BM_LOG_Z_BITS => 18,
            BM_LOG_Z_FRAC_BITS => 14,
            BM_LOG_ITERATIONS => 16,
            BM_LOG_CONST_BITS => 18,
            BM_LOG_CONST_FRAC_BITS => 16,
            BM_LOG_OUTPUT_BITS => 18,
            BM_LOG_OUTPUT_FRAC_BITS => 11,
            -- Square root.
            BM_SQRT_INPUT_BITS => 18,
            BM_SQRT_INPUT_FRAC_BITS => 11,
            BM_SQRT_OUTPUT_BITS => 16,
            BM_SQRT_OUTPUT_FRAC_BITS => 12,
            BM_SQRT_REMAINDER_BITS => 18,
            -- Trigonometric functions.
            BM_TRIG_XY_BITS => 16,
            BM_TRIG_X_BITS => 16,
            BM_TRIG_Y_BITS => 16,
            BM_TRIG_X_FRAC_BITS => 13,
            BM_TRIG_Y_FRAC_BITS => 13,
            BM_TRIG_Z_BITS => 16,
            BM_TRIG_Z_FRAC_BITS => 14,
            BM_TRIG_ITERATIONS => 16,
            BM_TRIG_CONST_BITS => 16,
            BM_TRIG_CONST_FRAC_BITS => 15,
            -- Output configuration.
            BM_OUTPUT_BITS => 16,
            BM_OUTPUT_FRAC_BITS => 10,
            BM_ROUNDING_MODE => 0,
            BM_OVERFLOW_MODE => 0
        )

        port map (
            aclk => clk, aresetn => engine_reset_n,
            s_axis_tdata => x"00010000", s_axis_tvalid => engine_reset_n,
            s_axis_tready => open, m_axis_tdata => reduced_raw_data,
            m_axis_tvalid => raw_valid, m_axis_tready => raw_ready
        );
    -- Convert signed 16-bit samples with 10 fractional bits to the FIFO's
    -- 24-bit format with 18 fractional bits, preserving NOISE_GAIN scaling.
    -- This exact conversion adds no latency.
    raw_data <= std_logic_vector(shift_left(resize(signed(reduced_raw_data), 24), 8));

    buffer_iq : entity work.awgn_iq_buffer
        generic map (G_DEPTH => G_AWGN_FIFO_DEPTH)
        port map (
            clk => clk, rst => engine_reset, noise_enable => c_control_noise_enable,
            noise_gain => c_noise_gain_value,
            s_axis_tdata => raw_data, s_axis_tvalid => raw_valid, s_axis_tready => raw_ready,
            m_axis_tdata => m_axis_tdata, m_axis_tvalid => complex_valid,
            m_axis_tready => m_axis_tready,
            fifo_full => c_status_fifo_full, fifo_empty => c_status_fifo_empty,
            fifo_primed => c_status_fifo_primed
        );
    m_axis_tvalid <= complex_valid and not rst;
    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                sample_count <= (others => '0'); restart_pending <= '0';
            else
                if c_control_restart = '1' then restart_pending <= '1'; end if;
                if restart_fire = '1' then restart_pending <= '0'; end if;
                if c_control_clear_counter = '1' then sample_count <= (others => '0');
                elsif complex_valid = '1' and m_axis_tready = '1' then sample_count <= sample_count+1;
                end if;
            end if;
        end if;
    end process;
    -- SEED_I/Q remain stored/reserved. The external generic seed is fixed and
    -- reproducible; RESTART resets that generator, FIFO and I-first framing.
end architecture;
