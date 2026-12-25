-- Manually developed RTL; register bank is generated separately by Corsair.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.comm_pkg.all;
entity demodulator is
    port (
        clk, rst : in std_logic;
        s_axis_tdata : in word_t;
        s_axis_tvalid : in std_logic;
        s_axis_tready : out std_logic;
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
architecture rtl of demodulator is
    signal c_control_enable : std_logic;
    signal c_control_clear_counters : std_logic;
    signal c_control_flush : std_logic;
    signal c_status_running : std_logic;
    signal c_status_backpressure : std_logic;
    signal c_status_pending_bits : std_logic;
    signal c_modulation_value : std_logic;
    signal c_symbol_count_l_value : std_logic_vector(31 downto 0);
    signal c_symbol_count_h_value : std_logic_vector(31 downto 0);
    signal c_bit_count_l_value : std_logic_vector(31 downto 0);
    signal c_bit_count_h_value : std_logic_vector(31 downto 0);

    signal input_ready, output_valid, flush_pending : std_logic;
    signal pending_bits : integer range 0 to 2;
    signal bits : std_logic_vector(1 downto 0);
    signal symbol_count, bit_count : unsigned(63 downto 0);

begin
    regs : entity work.demodulator_regs
        port map (
            clk => clk,
            rst => rst,
            csr_control_enable_out => c_control_enable,
            csr_control_clear_counters_out => c_control_clear_counters,
            csr_control_flush_out => c_control_flush,
            csr_status_running_rvalid => '1',
            csr_status_running_ren => open,
            csr_status_running_in => c_status_running,
            csr_status_backpressure_rvalid => '1',
            csr_status_backpressure_ren => open,
            csr_status_backpressure_in => c_status_backpressure,
            csr_status_pending_bits_rvalid => '1',
            csr_status_pending_bits_ren => open,
            csr_status_pending_bits_in => c_status_pending_bits,
            csr_modulation_value_out => c_modulation_value,
            csr_symbol_count_l_value_rvalid => '1',
            csr_symbol_count_l_value_ren => open,
            csr_symbol_count_l_value_in => c_symbol_count_l_value,
            csr_symbol_count_h_value_rvalid => '1',
            csr_symbol_count_h_value_ren => open,
            csr_symbol_count_h_value_in => c_symbol_count_h_value,
            csr_bit_count_l_value_rvalid => '1',
            csr_bit_count_l_value_ren => open,
            csr_bit_count_l_value_in => c_bit_count_l_value,
            csr_bit_count_h_value_rvalid => '1',
            csr_bit_count_h_value_ren => open,
            csr_bit_count_h_value_in => c_bit_count_h_value,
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
    c_status_backpressure <= output_valid and not m_axis_tready;
    c_status_pending_bits <= output_valid;
    c_symbol_count_l_value <= std_logic_vector(symbol_count(31 downto 0));
    c_symbol_count_h_value <= std_logic_vector(symbol_count(63 downto 32));
    c_bit_count_l_value <= std_logic_vector(bit_count(31 downto 0));
    c_bit_count_h_value <= std_logic_vector(bit_count(63 downto 32));

    input_ready <= '1' when pending_bits = 0 and c_control_enable = '1' and
        c_control_flush = '0' and flush_pending = '0' and rst = '0' else '0';
    output_valid <= '1' when pending_bits /= 0 and rst = '0' else '0';
    s_axis_tready <= input_ready;
    m_axis_tvalid <= output_valid;
    m_axis_tdata <= "0000000" & bits(0);
    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                pending_bits <= 0; bits <= "00"; flush_pending <= '0';
                symbol_count <= (others => '0'); bit_count <= (others => '0');
            else
                if s_axis_tvalid = '1' and input_ready = '1' then
                    bits <= s_axis_tdata(31) & s_axis_tdata(15);
                    if c_modulation_value = '1' then pending_bits <= 2;
                    else pending_bits <= 1; end if;
                    symbol_count <= symbol_count+1;
                end if;
                if output_valid = '1' and m_axis_tready = '1' then
                    bits <= '0' & bits(1); pending_bits <= pending_bits-1;
                    bit_count <= bit_count+1;
                end if;
                if c_control_flush = '1' then flush_pending <= '1'; end if;
                if (c_control_flush = '1' or flush_pending = '1') and
                    (output_valid = '0' or m_axis_tready = '1') then
                    pending_bits <= 0; flush_pending <= '0';
                end if;
                if c_control_clear_counters = '1' then
                    symbol_count <= (others => '0'); bit_count <= (others => '0');
                end if;
            end if;
        end if;
    end process;

end architecture;
