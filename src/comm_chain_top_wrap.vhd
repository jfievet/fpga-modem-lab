-- One external AXI-Lite input, 128 contiguous 32-bit words.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.axi_lite_interconnect_pkg.all;
use work.comm_chain_map_pkg.all;

entity comm_chain_top_wrap is
    generic (
        G_CLK_FREQ_HZ : positive := 100000000;
        G_IQ_CAPTURE_DEPTH : positive := 4096;
        G_AWGN_FIFO_DEPTH : positive := 1024
    );
    port (
        clk, rst : in std_logic;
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
architecture rtl of comm_chain_top_wrap is
    signal upstream_awaddr, downstream_awaddr : axi_32b_bus_type;
    signal upstream_awvalid, downstream_awvalid : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal upstream_awready, downstream_awready : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal upstream_wdata, downstream_wdata : axi_32b_bus_type;
    signal upstream_wstrb, downstream_wstrb : axi_4b_bus_type;
    signal upstream_wvalid, downstream_wvalid : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal upstream_wready, downstream_wready : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal upstream_bresp, downstream_bresp : axi_2b_bus_type;
    signal upstream_bvalid, downstream_bvalid : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal upstream_bready, downstream_bready : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal upstream_araddr, downstream_araddr : axi_32b_bus_type;
    signal upstream_arvalid, downstream_arvalid : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal upstream_arready, downstream_arready : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal upstream_rdata, downstream_rdata : axi_32b_bus_type;
    signal upstream_rresp, downstream_rresp : axi_2b_bus_type;
    signal upstream_rvalid, downstream_rvalid : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal upstream_rready, downstream_rready : std_logic_vector(nb_axi_lite_array-1 downto 0);
    signal local_awaddr, local_araddr : axi_32b_bus_type;
begin
    -- rtl_common serial mode forwards global addresses; translate here.
    addresses : for k in 0 to 6 generate
        local_awaddr(k) <= std_logic_vector(unsigned(downstream_awaddr(k))-unsigned(C_ADDR_START(k)));
        local_araddr(k) <= std_logic_vector(unsigned(downstream_araddr(k))-unsigned(C_ADDR_START(k)));
    end generate;
    upstream_awaddr(0) <= s_axi_awaddr;
    upstream_awvalid(0) <= s_axi_awvalid;
    s_axi_awready <= upstream_awready(0);
    upstream_wdata(0) <= s_axi_wdata;
    upstream_wstrb(0) <= s_axi_wstrb;
    upstream_wvalid(0) <= s_axi_wvalid;
    s_axi_wready <= upstream_wready(0);
    s_axi_bresp <= upstream_bresp(0);
    s_axi_bvalid <= upstream_bvalid(0);
    upstream_bready(0) <= s_axi_bready;
    upstream_araddr(0) <= s_axi_araddr;
    upstream_arvalid(0) <= s_axi_arvalid;
    s_axi_arready <= upstream_arready(0);
    s_axi_rdata <= upstream_rdata(0);
    s_axi_rresp <= upstream_rresp(0);
    s_axi_rvalid <= upstream_rvalid(0);
    upstream_rready(0) <= s_axi_rready;
    unused_upstream : for k in 1 to nb_axi_lite_array-1 generate
        upstream_awaddr(k) <= (others => '0');
        upstream_awvalid(k) <= '0';
        upstream_wdata(k) <= (others => '0');
        upstream_wstrb(k) <= (others => '0');
        upstream_wvalid(k) <= '0';
        upstream_bready(k) <= '0';
        upstream_araddr(k) <= (others => '0');
        upstream_arvalid(k) <= '0';
        upstream_rready(k) <= '0';
    end generate;
    unused_downstream : for k in 7 to nb_axi_lite_array-1 generate
        downstream_awready(k) <= '0';
        downstream_wready(k) <= '0';
        downstream_bresp(k) <= (others => '0');
        downstream_bvalid(k) <= '0';
        downstream_arready(k) <= '0';
        downstream_rdata(k) <= (others => '0');
        downstream_rresp(k) <= (others => '0');
        downstream_rvalid(k) <= '0';
    end generate;
    interconnect : entity work.axi_lite_interconnect
        generic map (
            USE_ASYNC_RESET => FALSE, USE_SYNC_RESET => TRUE,
            ASYNC_RESET_ACTIVE => '1', SYNC_RESET_ACTIVE => '1',
            USE_SERIAL_INTERCONNECT => TRUE,
            nb_slave_ports => 1, nb_master_ports => 7,
            addr_start => C_ADDR_START, addr_end => C_ADDR_END,
            addr_offset => C_ADDR_START
        )
        port map (
            clock => clk, async_reset => '0', sync_reset => rst,
            s_axi_awaddr => upstream_awaddr,
            s_axi_awvalid => upstream_awvalid,
            s_axi_awready => upstream_awready,
            s_axi_wdata => upstream_wdata,
            s_axi_wstrb => upstream_wstrb,
            s_axi_wvalid => upstream_wvalid,
            s_axi_wready => upstream_wready,
            s_axi_bresp => upstream_bresp,
            s_axi_bvalid => upstream_bvalid,
            s_axi_bready => upstream_bready,
            s_axi_araddr => upstream_araddr,
            s_axi_arvalid => upstream_arvalid,
            s_axi_arready => upstream_arready,
            s_axi_rdata => upstream_rdata,
            s_axi_rresp => upstream_rresp,
            s_axi_rvalid => upstream_rvalid,
            s_axi_rready => upstream_rready,
            m_axi_awaddr => downstream_awaddr,
            m_axi_awvalid => downstream_awvalid,
            m_axi_awready => downstream_awready,
            m_axi_wdata => downstream_wdata,
            m_axi_wstrb => downstream_wstrb,
            m_axi_wvalid => downstream_wvalid,
            m_axi_wready => downstream_wready,
            m_axi_bresp => downstream_bresp,
            m_axi_bvalid => downstream_bvalid,
            m_axi_bready => downstream_bready,
            m_axi_araddr => downstream_araddr,
            m_axi_arvalid => downstream_arvalid,
            m_axi_arready => downstream_arready,
            m_axi_rdata => downstream_rdata,
            m_axi_rresp => downstream_rresp,
            m_axi_rvalid => downstream_rvalid,
            m_axi_rready => downstream_rready
        );
    chain : entity work.comm_chain_top
        generic map (G_CLK_FREQ_HZ => G_CLK_FREQ_HZ, G_IQ_CAPTURE_DEPTH => G_IQ_CAPTURE_DEPTH,
                     G_AWGN_FIFO_DEPTH => G_AWGN_FIFO_DEPTH)
        port map (
            clk => clk, rst => rst,
            s00_axi_awaddr => local_awaddr(0),
            s00_axi_awprot => "000",
            s00_axi_awvalid => downstream_awvalid(0),
            s00_axi_awready => downstream_awready(0),
            s00_axi_wdata => downstream_wdata(0),
            s00_axi_wstrb => downstream_wstrb(0),
            s00_axi_wvalid => downstream_wvalid(0),
            s00_axi_wready => downstream_wready(0),
            s00_axi_bresp => downstream_bresp(0),
            s00_axi_bvalid => downstream_bvalid(0),
            s00_axi_bready => downstream_bready(0),
            s00_axi_araddr => local_araddr(0),
            s00_axi_arprot => "000",
            s00_axi_arvalid => downstream_arvalid(0),
            s00_axi_arready => downstream_arready(0),
            s00_axi_rdata => downstream_rdata(0),
            s00_axi_rresp => downstream_rresp(0),
            s00_axi_rvalid => downstream_rvalid(0),
            s00_axi_rready => downstream_rready(0),
            s01_axi_awaddr => local_awaddr(1),
            s01_axi_awprot => "000",
            s01_axi_awvalid => downstream_awvalid(1),
            s01_axi_awready => downstream_awready(1),
            s01_axi_wdata => downstream_wdata(1),
            s01_axi_wstrb => downstream_wstrb(1),
            s01_axi_wvalid => downstream_wvalid(1),
            s01_axi_wready => downstream_wready(1),
            s01_axi_bresp => downstream_bresp(1),
            s01_axi_bvalid => downstream_bvalid(1),
            s01_axi_bready => downstream_bready(1),
            s01_axi_araddr => local_araddr(1),
            s01_axi_arprot => "000",
            s01_axi_arvalid => downstream_arvalid(1),
            s01_axi_arready => downstream_arready(1),
            s01_axi_rdata => downstream_rdata(1),
            s01_axi_rresp => downstream_rresp(1),
            s01_axi_rvalid => downstream_rvalid(1),
            s01_axi_rready => downstream_rready(1),
            s02_axi_awaddr => local_awaddr(2),
            s02_axi_awprot => "000",
            s02_axi_awvalid => downstream_awvalid(2),
            s02_axi_awready => downstream_awready(2),
            s02_axi_wdata => downstream_wdata(2),
            s02_axi_wstrb => downstream_wstrb(2),
            s02_axi_wvalid => downstream_wvalid(2),
            s02_axi_wready => downstream_wready(2),
            s02_axi_bresp => downstream_bresp(2),
            s02_axi_bvalid => downstream_bvalid(2),
            s02_axi_bready => downstream_bready(2),
            s02_axi_araddr => local_araddr(2),
            s02_axi_arprot => "000",
            s02_axi_arvalid => downstream_arvalid(2),
            s02_axi_arready => downstream_arready(2),
            s02_axi_rdata => downstream_rdata(2),
            s02_axi_rresp => downstream_rresp(2),
            s02_axi_rvalid => downstream_rvalid(2),
            s02_axi_rready => downstream_rready(2),
            s03_axi_awaddr => local_awaddr(3),
            s03_axi_awprot => "000",
            s03_axi_awvalid => downstream_awvalid(3),
            s03_axi_awready => downstream_awready(3),
            s03_axi_wdata => downstream_wdata(3),
            s03_axi_wstrb => downstream_wstrb(3),
            s03_axi_wvalid => downstream_wvalid(3),
            s03_axi_wready => downstream_wready(3),
            s03_axi_bresp => downstream_bresp(3),
            s03_axi_bvalid => downstream_bvalid(3),
            s03_axi_bready => downstream_bready(3),
            s03_axi_araddr => local_araddr(3),
            s03_axi_arprot => "000",
            s03_axi_arvalid => downstream_arvalid(3),
            s03_axi_arready => downstream_arready(3),
            s03_axi_rdata => downstream_rdata(3),
            s03_axi_rresp => downstream_rresp(3),
            s03_axi_rvalid => downstream_rvalid(3),
            s03_axi_rready => downstream_rready(3),
            s04_axi_awaddr => local_awaddr(4),
            s04_axi_awprot => "000",
            s04_axi_awvalid => downstream_awvalid(4),
            s04_axi_awready => downstream_awready(4),
            s04_axi_wdata => downstream_wdata(4),
            s04_axi_wstrb => downstream_wstrb(4),
            s04_axi_wvalid => downstream_wvalid(4),
            s04_axi_wready => downstream_wready(4),
            s04_axi_bresp => downstream_bresp(4),
            s04_axi_bvalid => downstream_bvalid(4),
            s04_axi_bready => downstream_bready(4),
            s04_axi_araddr => local_araddr(4),
            s04_axi_arprot => "000",
            s04_axi_arvalid => downstream_arvalid(4),
            s04_axi_arready => downstream_arready(4),
            s04_axi_rdata => downstream_rdata(4),
            s04_axi_rresp => downstream_rresp(4),
            s04_axi_rvalid => downstream_rvalid(4),
            s04_axi_rready => downstream_rready(4),
            s05_axi_awaddr => local_awaddr(5),
            s05_axi_awprot => "000",
            s05_axi_awvalid => downstream_awvalid(5),
            s05_axi_awready => downstream_awready(5),
            s05_axi_wdata => downstream_wdata(5),
            s05_axi_wstrb => downstream_wstrb(5),
            s05_axi_wvalid => downstream_wvalid(5),
            s05_axi_wready => downstream_wready(5),
            s05_axi_bresp => downstream_bresp(5),
            s05_axi_bvalid => downstream_bvalid(5),
            s05_axi_bready => downstream_bready(5),
            s05_axi_araddr => local_araddr(5),
            s05_axi_arprot => "000",
            s05_axi_arvalid => downstream_arvalid(5),
            s05_axi_arready => downstream_arready(5),
            s05_axi_rdata => downstream_rdata(5),
            s05_axi_rresp => downstream_rresp(5),
            s05_axi_rvalid => downstream_rvalid(5),
            s05_axi_rready => downstream_rready(5),
            s06_axi_awaddr => local_awaddr(6),
            s06_axi_awprot => "000",
            s06_axi_awvalid => downstream_awvalid(6),
            s06_axi_awready => downstream_awready(6),
            s06_axi_wdata => downstream_wdata(6),
            s06_axi_wstrb => downstream_wstrb(6),
            s06_axi_wvalid => downstream_wvalid(6),
            s06_axi_wready => downstream_wready(6),
            s06_axi_bresp => downstream_bresp(6),
            s06_axi_bvalid => downstream_bvalid(6),
            s06_axi_bready => downstream_bready(6),
            s06_axi_araddr => local_araddr(6),
            s06_axi_arprot => "000",
            s06_axi_arvalid => downstream_arvalid(6),
            s06_axi_arready => downstream_arready(6),
            s06_axi_rdata => downstream_rdata(6),
            s06_axi_rresp => downstream_rresp(6),
            s06_axi_rvalid => downstream_rvalid(6),
            s06_axi_rready => downstream_rready(6)
        );
end architecture;
