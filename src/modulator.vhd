-- Manually developed RTL; register bank is generated separately by Corsair.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.comm_pkg.all;
entity modulator is
    port (
        clk, rst : in std_logic;
        s_axis_tdata : in std_logic_vector(7 downto 0);
        s_axis_tvalid : in std_logic;
        s_axis_tready : out std_logic;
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
architecture rtl of modulator is
    signal c_control_enable : std_logic;
    signal c_control_clear_counter : std_logic;
    signal c_control_flush : std_logic;
    signal c_status_running : std_logic;
    signal c_status_partial_symbol : std_logic;
    signal c_status_backpressure : std_logic;
    signal c_modulation_value : std_logic;
    signal c_amplitude_value : std_logic_vector(14 downto 0);
    signal c_symbol_count_l_value : std_logic_vector(31 downto 0);
    signal c_symbol_count_h_value : std_logic_vector(31 downto 0);

    signal output_data : word_t;
    signal first_component, component_value : std_logic_vector(15 downto 0);
    signal output_valid, partial_symbol, input_ready, flush_pending : std_logic;
    signal symbol_count : unsigned(63 downto 0);

begin
    regs : entity work.modulator_regs
        port map (
            clk => clk,
            rst => rst,
            csr_control_enable_out => c_control_enable,
            csr_control_clear_counter_out => c_control_clear_counter,
            csr_control_flush_out => c_control_flush,
            csr_status_running_rvalid => '1',
            csr_status_running_ren => open,
            csr_status_running_in => c_status_running,
            csr_status_partial_symbol_rvalid => '1',
            csr_status_partial_symbol_ren => open,
            csr_status_partial_symbol_in => c_status_partial_symbol,
            csr_status_backpressure_rvalid => '1',
            csr_status_backpressure_ren => open,
            csr_status_backpressure_in => c_status_backpressure,
            csr_modulation_value_out => c_modulation_value,
            csr_amplitude_value_out => c_amplitude_value,
            csr_symbol_count_l_value_rvalid => '1',
            csr_symbol_count_l_value_ren => open,
            csr_symbol_count_l_value_in => c_symbol_count_l_value,
            csr_symbol_count_h_value_rvalid => '1',
            csr_symbol_count_h_value_ren => open,
            csr_symbol_count_h_value_in => c_symbol_count_h_value,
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
    c_status_partial_symbol <= partial_symbol;
    c_status_backpressure <= output_valid and not m_axis_tready;
    c_symbol_count_l_value <= std_logic_vector(symbol_count(31 downto 0));
    c_symbol_count_h_value <= std_logic_vector(symbol_count(63 downto 32));

    -- Grouping and sign mapping remain separate for future constellations.
    component_value <= std_logic_vector(-signed('0' & c_amplitude_value)) when s_axis_tdata(0) = '1'
        else '0' & c_amplitude_value;
    input_ready <= c_control_enable and not c_control_flush and not flush_pending and not rst and
        (not output_valid or m_axis_tready);
    s_axis_tready <= input_ready;
    m_axis_tdata <= output_data;
    m_axis_tvalid <= output_valid and not rst;
    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                output_data <= (others => '0'); first_component <= (others => '0');
                output_valid <= '0'; partial_symbol <= '0'; flush_pending <= '0'; symbol_count <= (others => '0');
            else
                if output_valid = '1' and m_axis_tready = '1' then
                    output_valid <= '0'; symbol_count <= symbol_count+1;
                end if;
                if s_axis_tvalid = '1' and input_ready = '1' then
                    if c_modulation_value = '0' then
                        output_data <= x"0000" & component_value; output_valid <= '1';
                    elsif partial_symbol = '0' then
                        first_component <= component_value; partial_symbol <= '1';
                    else
                        output_data <= component_value & first_component;
                        output_valid <= '1'; partial_symbol <= '0';
                    end if;
                end if;
                -- A command never retracts an already advertised stalled beat.
                if c_control_flush = '1' then partial_symbol <= '0'; flush_pending <= '1'; end if;
                if (c_control_flush = '1' or flush_pending = '1') and
                    (output_valid = '0' or m_axis_tready = '1') then
                    output_valid <= '0'; partial_symbol <= '0'; flush_pending <= '0';
                end if;
                if c_control_clear_counter = '1' then symbol_count <= (others => '0'); end if;
            end if;
        end if;
    end process;

end architecture;
