library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.comm_pkg.all;

entity comm_chain_top is
    generic (
        G_CLK_FREQ_HZ : positive := 100000000;
        G_IQ_CAPTURE_DEPTH : positive := 4096;
        G_AWGN_FIFO_DEPTH : positive := 1024
    );
    port (
        clk, rst : in std_logic;
        s00_axi_awaddr : in std_logic_vector(31 downto 0);
        s00_axi_awprot : in std_logic_vector(2 downto 0);
        s00_axi_awvalid : in std_logic;
        s00_axi_awready : out std_logic;
        s00_axi_wdata : in std_logic_vector(31 downto 0);
        s00_axi_wstrb : in std_logic_vector(3 downto 0);
        s00_axi_wvalid : in std_logic;
        s00_axi_wready : out std_logic;
        s00_axi_bresp : out std_logic_vector(1 downto 0);
        s00_axi_bvalid : out std_logic;
        s00_axi_bready : in std_logic;
        s00_axi_araddr : in std_logic_vector(31 downto 0);
        s00_axi_arprot : in std_logic_vector(2 downto 0);
        s00_axi_arvalid : in std_logic;
        s00_axi_arready : out std_logic;
        s00_axi_rdata : out std_logic_vector(31 downto 0);
        s00_axi_rresp : out std_logic_vector(1 downto 0);
        s00_axi_rvalid : out std_logic;
        s00_axi_rready : in std_logic;
        s01_axi_awaddr : in std_logic_vector(31 downto 0);
        s01_axi_awprot : in std_logic_vector(2 downto 0);
        s01_axi_awvalid : in std_logic;
        s01_axi_awready : out std_logic;
        s01_axi_wdata : in std_logic_vector(31 downto 0);
        s01_axi_wstrb : in std_logic_vector(3 downto 0);
        s01_axi_wvalid : in std_logic;
        s01_axi_wready : out std_logic;
        s01_axi_bresp : out std_logic_vector(1 downto 0);
        s01_axi_bvalid : out std_logic;
        s01_axi_bready : in std_logic;
        s01_axi_araddr : in std_logic_vector(31 downto 0);
        s01_axi_arprot : in std_logic_vector(2 downto 0);
        s01_axi_arvalid : in std_logic;
        s01_axi_arready : out std_logic;
        s01_axi_rdata : out std_logic_vector(31 downto 0);
        s01_axi_rresp : out std_logic_vector(1 downto 0);
        s01_axi_rvalid : out std_logic;
        s01_axi_rready : in std_logic;
        s02_axi_awaddr : in std_logic_vector(31 downto 0);
        s02_axi_awprot : in std_logic_vector(2 downto 0);
        s02_axi_awvalid : in std_logic;
        s02_axi_awready : out std_logic;
        s02_axi_wdata : in std_logic_vector(31 downto 0);
        s02_axi_wstrb : in std_logic_vector(3 downto 0);
        s02_axi_wvalid : in std_logic;
        s02_axi_wready : out std_logic;
        s02_axi_bresp : out std_logic_vector(1 downto 0);
        s02_axi_bvalid : out std_logic;
        s02_axi_bready : in std_logic;
        s02_axi_araddr : in std_logic_vector(31 downto 0);
        s02_axi_arprot : in std_logic_vector(2 downto 0);
        s02_axi_arvalid : in std_logic;
        s02_axi_arready : out std_logic;
        s02_axi_rdata : out std_logic_vector(31 downto 0);
        s02_axi_rresp : out std_logic_vector(1 downto 0);
        s02_axi_rvalid : out std_logic;
        s02_axi_rready : in std_logic;
        s03_axi_awaddr : in std_logic_vector(31 downto 0);
        s03_axi_awprot : in std_logic_vector(2 downto 0);
        s03_axi_awvalid : in std_logic;
        s03_axi_awready : out std_logic;
        s03_axi_wdata : in std_logic_vector(31 downto 0);
        s03_axi_wstrb : in std_logic_vector(3 downto 0);
        s03_axi_wvalid : in std_logic;
        s03_axi_wready : out std_logic;
        s03_axi_bresp : out std_logic_vector(1 downto 0);
        s03_axi_bvalid : out std_logic;
        s03_axi_bready : in std_logic;
        s03_axi_araddr : in std_logic_vector(31 downto 0);
        s03_axi_arprot : in std_logic_vector(2 downto 0);
        s03_axi_arvalid : in std_logic;
        s03_axi_arready : out std_logic;
        s03_axi_rdata : out std_logic_vector(31 downto 0);
        s03_axi_rresp : out std_logic_vector(1 downto 0);
        s03_axi_rvalid : out std_logic;
        s03_axi_rready : in std_logic;
        s04_axi_awaddr : in std_logic_vector(31 downto 0);
        s04_axi_awprot : in std_logic_vector(2 downto 0);
        s04_axi_awvalid : in std_logic;
        s04_axi_awready : out std_logic;
        s04_axi_wdata : in std_logic_vector(31 downto 0);
        s04_axi_wstrb : in std_logic_vector(3 downto 0);
        s04_axi_wvalid : in std_logic;
        s04_axi_wready : out std_logic;
        s04_axi_bresp : out std_logic_vector(1 downto 0);
        s04_axi_bvalid : out std_logic;
        s04_axi_bready : in std_logic;
        s04_axi_araddr : in std_logic_vector(31 downto 0);
        s04_axi_arprot : in std_logic_vector(2 downto 0);
        s04_axi_arvalid : in std_logic;
        s04_axi_arready : out std_logic;
        s04_axi_rdata : out std_logic_vector(31 downto 0);
        s04_axi_rresp : out std_logic_vector(1 downto 0);
        s04_axi_rvalid : out std_logic;
        s04_axi_rready : in std_logic;
        s05_axi_awaddr : in std_logic_vector(31 downto 0);
        s05_axi_awprot : in std_logic_vector(2 downto 0);
        s05_axi_awvalid : in std_logic;
        s05_axi_awready : out std_logic;
        s05_axi_wdata : in std_logic_vector(31 downto 0);
        s05_axi_wstrb : in std_logic_vector(3 downto 0);
        s05_axi_wvalid : in std_logic;
        s05_axi_wready : out std_logic;
        s05_axi_bresp : out std_logic_vector(1 downto 0);
        s05_axi_bvalid : out std_logic;
        s05_axi_bready : in std_logic;
        s05_axi_araddr : in std_logic_vector(31 downto 0);
        s05_axi_arprot : in std_logic_vector(2 downto 0);
        s05_axi_arvalid : in std_logic;
        s05_axi_arready : out std_logic;
        s05_axi_rdata : out std_logic_vector(31 downto 0);
        s05_axi_rresp : out std_logic_vector(1 downto 0);
        s05_axi_rvalid : out std_logic;
        s05_axi_rready : in std_logic;
        s06_axi_awaddr : in std_logic_vector(31 downto 0);
        s06_axi_awprot : in std_logic_vector(2 downto 0);
        s06_axi_awvalid : in std_logic;
        s06_axi_awready : out std_logic;
        s06_axi_wdata : in std_logic_vector(31 downto 0);
        s06_axi_wstrb : in std_logic_vector(3 downto 0);
        s06_axi_wvalid : in std_logic;
        s06_axi_wready : out std_logic;
        s06_axi_bresp : out std_logic_vector(1 downto 0);
        s06_axi_bvalid : out std_logic;
        s06_axi_bready : in std_logic;
        s06_axi_araddr : in std_logic_vector(31 downto 0);
        s06_axi_arprot : in std_logic_vector(2 downto 0);
        s06_axi_arvalid : in std_logic;
        s06_axi_arready : out std_logic;
        s06_axi_rdata : out std_logic_vector(31 downto 0);
        s06_axi_rresp : out std_logic_vector(1 downto 0);
        s06_axi_rvalid : out std_logic;
        s06_axi_rready : in std_logic
    );
end entity;
architecture rtl of comm_chain_top is
    signal tx_bits, rx_bits : std_logic_vector(7 downto 0);
    signal tx_valid, tx_ready, rx_valid, rx_ready : std_logic;
    signal mod_data, noise_data, noisy_data : word_t;
    signal mod_valid, mod_ready, noise_valid, noise_ready, noisy_valid, noisy_ready : std_logic;
    signal observed_signal, observed_noise : word_t;
    signal observed_valid : std_logic;
    signal capture_source : std_logic_vector(1 downto 0);
    signal capture_data : word_t;
    signal capture_valid : std_logic;
begin
    -- Passive taps expose only completed transfers. The capture ready is unused.
    with capture_source select capture_data <=
        mod_data when "00", observed_noise when "01", noisy_data when others;
    capture_valid <= (mod_valid and mod_ready) when capture_source = "00" else observed_valid;
    ip_0 : entity work.prbs_generator
        port map (
            clk => clk,
            rst => rst,
            s_axi_awaddr => s00_axi_awaddr,
            s_axi_awprot => s00_axi_awprot,
            s_axi_awvalid => s00_axi_awvalid,
            s_axi_awready => s00_axi_awready,
            s_axi_wdata => s00_axi_wdata,
            s_axi_wstrb => s00_axi_wstrb,
            s_axi_wvalid => s00_axi_wvalid,
            s_axi_wready => s00_axi_wready,
            s_axi_bresp => s00_axi_bresp,
            s_axi_bvalid => s00_axi_bvalid,
            s_axi_bready => s00_axi_bready,
            s_axi_araddr => s00_axi_araddr,
            s_axi_arprot => s00_axi_arprot,
            s_axi_arvalid => s00_axi_arvalid,
            s_axi_arready => s00_axi_arready,
            s_axi_rdata => s00_axi_rdata,
            s_axi_rresp => s00_axi_rresp,
            s_axi_rvalid => s00_axi_rvalid,
            s_axi_rready => s00_axi_rready,
            m_axis_tdata => tx_bits,
            m_axis_tvalid => tx_valid,
            m_axis_tready => tx_ready
        );
    ip_1 : entity work.modulator
        port map (
            clk => clk,
            rst => rst,
            s_axi_awaddr => s01_axi_awaddr,
            s_axi_awprot => s01_axi_awprot,
            s_axi_awvalid => s01_axi_awvalid,
            s_axi_awready => s01_axi_awready,
            s_axi_wdata => s01_axi_wdata,
            s_axi_wstrb => s01_axi_wstrb,
            s_axi_wvalid => s01_axi_wvalid,
            s_axi_wready => s01_axi_wready,
            s_axi_bresp => s01_axi_bresp,
            s_axi_bvalid => s01_axi_bvalid,
            s_axi_bready => s01_axi_bready,
            s_axi_araddr => s01_axi_araddr,
            s_axi_arprot => s01_axi_arprot,
            s_axi_arvalid => s01_axi_arvalid,
            s_axi_arready => s01_axi_arready,
            s_axi_rdata => s01_axi_rdata,
            s_axi_rresp => s01_axi_rresp,
            s_axi_rvalid => s01_axi_rvalid,
            s_axi_rready => s01_axi_rready,
            s_axis_tdata => tx_bits,
            s_axis_tvalid => tx_valid,
            s_axis_tready => tx_ready,
            m_axis_tdata => mod_data,
            m_axis_tvalid => mod_valid,
            m_axis_tready => mod_ready
        );
    ip_2 : entity work.awgn_generator
        generic map (G_AWGN_FIFO_DEPTH => G_AWGN_FIFO_DEPTH)
        port map (
            clk => clk,
            rst => rst,
            s_axi_awaddr => s02_axi_awaddr,
            s_axi_awprot => s02_axi_awprot,
            s_axi_awvalid => s02_axi_awvalid,
            s_axi_awready => s02_axi_awready,
            s_axi_wdata => s02_axi_wdata,
            s_axi_wstrb => s02_axi_wstrb,
            s_axi_wvalid => s02_axi_wvalid,
            s_axi_wready => s02_axi_wready,
            s_axi_bresp => s02_axi_bresp,
            s_axi_bvalid => s02_axi_bvalid,
            s_axi_bready => s02_axi_bready,
            s_axi_araddr => s02_axi_araddr,
            s_axi_arprot => s02_axi_arprot,
            s_axi_arvalid => s02_axi_arvalid,
            s_axi_arready => s02_axi_arready,
            s_axi_rdata => s02_axi_rdata,
            s_axi_rresp => s02_axi_rresp,
            s_axi_rvalid => s02_axi_rvalid,
            s_axi_rready => s02_axi_rready,
            m_axis_tdata => noise_data,
            m_axis_tvalid => noise_valid,
            m_axis_tready => noise_ready
        );
    ip_3 : entity work.demodulator
        port map (
            clk => clk,
            rst => rst,
            s_axi_awaddr => s03_axi_awaddr,
            s_axi_awprot => s03_axi_awprot,
            s_axi_awvalid => s03_axi_awvalid,
            s_axi_awready => s03_axi_awready,
            s_axi_wdata => s03_axi_wdata,
            s_axi_wstrb => s03_axi_wstrb,
            s_axi_wvalid => s03_axi_wvalid,
            s_axi_wready => s03_axi_wready,
            s_axi_bresp => s03_axi_bresp,
            s_axi_bvalid => s03_axi_bvalid,
            s_axi_bready => s03_axi_bready,
            s_axi_araddr => s03_axi_araddr,
            s_axi_arprot => s03_axi_arprot,
            s_axi_arvalid => s03_axi_arvalid,
            s_axi_arready => s03_axi_arready,
            s_axi_rdata => s03_axi_rdata,
            s_axi_rresp => s03_axi_rresp,
            s_axi_rvalid => s03_axi_rvalid,
            s_axi_rready => s03_axi_rready,
            s_axis_tdata => noisy_data,
            s_axis_tvalid => noisy_valid,
            s_axis_tready => noisy_ready,
            m_axis_tdata => rx_bits,
            m_axis_tvalid => rx_valid,
            m_axis_tready => rx_ready
        );
    ip_4 : entity work.ber_tester
        port map (
            clk => clk,
            rst => rst,
            s_axi_awaddr => s04_axi_awaddr,
            s_axi_awprot => s04_axi_awprot,
            s_axi_awvalid => s04_axi_awvalid,
            s_axi_awready => s04_axi_awready,
            s_axi_wdata => s04_axi_wdata,
            s_axi_wstrb => s04_axi_wstrb,
            s_axi_wvalid => s04_axi_wvalid,
            s_axi_wready => s04_axi_wready,
            s_axi_bresp => s04_axi_bresp,
            s_axi_bvalid => s04_axi_bvalid,
            s_axi_bready => s04_axi_bready,
            s_axi_araddr => s04_axi_araddr,
            s_axi_arprot => s04_axi_arprot,
            s_axi_arvalid => s04_axi_arvalid,
            s_axi_arready => s04_axi_arready,
            s_axi_rdata => s04_axi_rdata,
            s_axi_rresp => s04_axi_rresp,
            s_axi_rvalid => s04_axi_rvalid,
            s_axi_rready => s04_axi_rready,
            s_axis_tdata => rx_bits,
            s_axis_tvalid => rx_valid,
            s_axis_tready => rx_ready
        );
    ip_5 : entity work.power_meter
        port map (
            clk => clk,
            rst => rst,
            s_axi_awaddr => s05_axi_awaddr,
            s_axi_awprot => s05_axi_awprot,
            s_axi_awvalid => s05_axi_awvalid,
            s_axi_awready => s05_axi_awready,
            s_axi_wdata => s05_axi_wdata,
            s_axi_wstrb => s05_axi_wstrb,
            s_axi_wvalid => s05_axi_wvalid,
            s_axi_wready => s05_axi_wready,
            s_axi_bresp => s05_axi_bresp,
            s_axi_bvalid => s05_axi_bvalid,
            s_axi_bready => s05_axi_bready,
            s_axi_araddr => s05_axi_araddr,
            s_axi_arprot => s05_axi_arprot,
            s_axi_arvalid => s05_axi_arvalid,
            s_axi_arready => s05_axi_arready,
            s_axi_rdata => s05_axi_rdata,
            s_axi_rresp => s05_axi_rresp,
            s_axi_rvalid => s05_axi_rvalid,
            s_axi_rready => s05_axi_rready,
            signal_data => observed_signal,
            noise_data => observed_noise,
            sample_valid => observed_valid
        );
    ip_6 : entity work.iq_capture
        generic map (G_IQ_CAPTURE_DEPTH => G_IQ_CAPTURE_DEPTH)
        port map (
            clk => clk,
            rst => rst,
            s_axi_awaddr => s06_axi_awaddr,
            s_axi_awprot => s06_axi_awprot,
            s_axi_awvalid => s06_axi_awvalid,
            s_axi_awready => s06_axi_awready,
            s_axi_wdata => s06_axi_wdata,
            s_axi_wstrb => s06_axi_wstrb,
            s_axi_wvalid => s06_axi_wvalid,
            s_axi_wready => s06_axi_wready,
            s_axi_bresp => s06_axi_bresp,
            s_axi_bvalid => s06_axi_bvalid,
            s_axi_bready => s06_axi_bready,
            s_axi_araddr => s06_axi_araddr,
            s_axi_arprot => s06_axi_arprot,
            s_axi_arvalid => s06_axi_arvalid,
            s_axi_arready => s06_axi_arready,
            s_axi_rdata => s06_axi_rdata,
            s_axi_rresp => s06_axi_rresp,
            s_axi_rvalid => s06_axi_rvalid,
            s_axi_rready => s06_axi_rready,
            s_axis_tdata => capture_data,
            s_axis_tvalid => capture_valid,
            s_axis_tready => open,
            source_select => capture_source
        );
    adder : entity work.iq_adder
        port map (
            clk => clk, rst => rst,
            signal_tdata => mod_data, signal_tvalid => mod_valid, signal_tready => mod_ready,
            noise_tdata => noise_data, noise_tvalid => noise_valid, noise_tready => noise_ready,
            m_axis_tdata => noisy_data, m_axis_tvalid => noisy_valid, m_axis_tready => noisy_ready,
            observed_signal => observed_signal, observed_noise => observed_noise,
            observed_valid => observed_valid
        );
end architecture;
