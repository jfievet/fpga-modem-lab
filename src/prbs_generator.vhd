-- Manually developed RTL; register bank is generated separately by Corsair.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.comm_pkg.all;
entity prbs_generator is
    port (
        clk, rst : in std_logic;
        m_axis_tdata : out std_logic_vector(7 downto 0);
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
architecture rtl of prbs_generator is
    signal c_control_enable : std_logic;
    signal c_control_restart : std_logic;
    signal c_control_clear_counter : std_logic;
    signal c_control_error_enable : std_logic;
    signal c_status_running : std_logic;
    signal c_status_invalid_seed : std_logic;
    signal c_status_backpressure : std_logic;
    signal c_pn_select_value : std_logic_vector(1 downto 0);
    signal c_seed_value : std_logic_vector(31 downto 0);
    signal c_bit_period_value : std_logic_vector(31 downto 0);
    signal c_bit_count_l_value : std_logic_vector(31 downto 0);
    signal c_bit_count_h_value : std_logic_vector(31 downto 0);
    signal c_lfsr_state_value : std_logic_vector(31 downto 0);

    signal lfsr : state_t;
    signal active_pn : std_logic_vector(1 downto 0);
    signal valid_bit, invalid_seed, restart_pending : std_logic;
    signal delay_count : unsigned(31 downto 0);
    signal bit_count : unsigned(63 downto 0);
    signal error_active, injected_error : std_logic;
    signal error_phase : unsigned(9 downto 0);

begin
    regs : entity work.prbs_generator_regs
        port map (
            clk => clk,
            rst => rst,
            csr_control_enable_out => c_control_enable,
            csr_control_restart_out => c_control_restart,
            csr_control_clear_counter_out => c_control_clear_counter,
            csr_control_error_enable_out => c_control_error_enable,
            csr_status_running_rvalid => '1',
            csr_status_running_ren => open,
            csr_status_running_in => c_status_running,
            csr_status_invalid_seed_rvalid => '1',
            csr_status_invalid_seed_ren => open,
            csr_status_invalid_seed_in => c_status_invalid_seed,
            csr_status_backpressure_rvalid => '1',
            csr_status_backpressure_ren => open,
            csr_status_backpressure_in => c_status_backpressure,
            csr_pn_select_value_out => c_pn_select_value,
            csr_seed_value_out => c_seed_value,
            csr_bit_period_value_out => c_bit_period_value,
            csr_bit_count_l_value_rvalid => '1',
            csr_bit_count_l_value_ren => open,
            csr_bit_count_l_value_in => c_bit_count_l_value,
            csr_bit_count_h_value_rvalid => '1',
            csr_bit_count_h_value_ren => open,
            csr_bit_count_h_value_in => c_bit_count_h_value,
            csr_lfsr_state_value_rvalid => '1',
            csr_lfsr_state_value_ren => open,
            csr_lfsr_state_value_in => c_lfsr_state_value,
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
    c_status_running <= c_control_enable;
    c_status_invalid_seed <= invalid_seed;
    c_status_backpressure <= valid_bit and not m_axis_tready;
    c_bit_count_l_value <= std_logic_vector(bit_count(31 downto 0));
    c_bit_count_h_value <= std_logic_vector(bit_count(63 downto 32));
    c_lfsr_state_value <= '0' & lfsr;

    -- Count accepted bits, not clock cycles. Only the transmitted bit is
    -- inverted; the underlying reference sequence is never corrupted.
    injected_error <= '1' when error_active = '1' and error_phase = to_unsigned(999,10) else '0';
    m_axis_tdata <= "0000000" & (pn_bit(lfsr, active_pn) xor injected_error);
    m_axis_tvalid <= valid_bit and not rst;
    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                lfsr <= (others => '1'); active_pn <= "11";
                valid_bit <= '0'; invalid_seed <= '0'; restart_pending <= '0';
                delay_count <= (others => '0'); bit_count <= (others => '0');
                error_active <= '0'; error_phase <= (others => '0');
            else
                if c_control_restart = '1' then restart_pending <= '1'; end if;
                if valid_bit = '1' and m_axis_tready = '1' then
                    lfsr <= pn_next(lfsr,active_pn); bit_count <= bit_count + 1;
                    if error_active = '1' then
                        if error_phase = to_unsigned(999,10) then error_phase <= (others => '0');
                        else error_phase <= error_phase+1; end if;
                    end if;
                    if unsigned(c_bit_period_value) <= 1 then
                        delay_count <= (others => '0'); valid_bit <= c_control_enable;
                    else
                        delay_count <= unsigned(c_bit_period_value)-1; valid_bit <= '0';
                    end if;
                elsif valid_bit = '0' then
                    if delay_count <= 1 then
                        delay_count <= (others => '0'); valid_bit <= c_control_enable;
                    else delay_count <= delay_count-1; end if;
                end if;
                -- A mode write cannot change an advertised stalled beat.
                -- Apply the newest request when idle or after retiring a beat;
                -- the next enabled epoch starts with 999 clean accepted bits.
                if (valid_bit = '0' or m_axis_tready = '1') and
                    c_control_error_enable /= error_active then
                    error_active <= c_control_error_enable;
                    error_phase <= (others => '0');
                end if;
                -- Restart waits until an already advertised bit is accepted.
                if (restart_pending = '1' or c_control_restart = '1') and
                    (valid_bit = '0' or m_axis_tready = '1') then
                    active_pn <= c_pn_select_value;
                    lfsr <= pn_seed(c_seed_value,c_pn_select_value);
                    invalid_seed <= seed_invalid(c_seed_value,c_pn_select_value);
                    restart_pending <= '0'; delay_count <= (others => '0'); valid_bit <= '0';
                    error_active <= c_control_error_enable; error_phase <= (others => '0');
                end if;
                if c_control_clear_counter = '1' then bit_count <= (others => '0'); end if;
            end if;
        end if;
    end process;

end architecture;
