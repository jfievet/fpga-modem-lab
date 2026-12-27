library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.spi_bank_pkg.all;
use work.top_integration_pkg.all;
use work.timestamp_pkg.all;
use work.axi_lite_interconnect_pkg.all;

entity top_integration is
    generic (
        use_async_reset    : boolean   := TRUE;
        use_sync_reset     : boolean   := TRUE;
        async_reset_active : std_logic := '1';
        sync_reset_active  : std_logic := '1';
        G_CLK_FREQ_HZ      : positive := 125000000
    );
    port (
        clock              : in std_logic;
        async_reset        : in std_logic;
        sync_reset         : in std_logic;

        -- SPI mode 0 slave interface; SCLK is supplied externally.
        spi_clk            : in std_logic;
        spi_cs_n           : in std_logic;
        spi_mosi           : in std_logic;
        spi_miso           : out std_logic
    );
end entity top_integration;

architecture rtl of top_integration is
    signal bank_write_reg : register_array_t(0 to 2);
    signal bank_read_reg  : register_array_t(0 to 2);
    signal m_axi_awaddr : std_logic_vector(31 downto 0);
    signal m_axi_awprot : std_logic_vector(2 downto 0);
    signal m_axi_awvalid : std_logic;
    signal m_axi_awready : std_logic;
    signal m_axi_wdata : std_logic_vector(31 downto 0);
    signal m_axi_wstrb : std_logic_vector(3 downto 0);
    signal m_axi_wvalid : std_logic;
    signal m_axi_wready : std_logic;
    signal m_axi_bresp : std_logic_vector(1 downto 0);
    signal m_axi_bvalid : std_logic;
    signal m_axi_bready : std_logic;
    signal m_axi_araddr : std_logic_vector(31 downto 0);
    signal m_axi_arprot : std_logic_vector(2 downto 0);
    signal m_axi_arvalid : std_logic;
    signal m_axi_arready : std_logic;
    signal m_axi_rdata : std_logic_vector(31 downto 0);
    signal m_axi_rresp : std_logic_vector(1 downto 0);
    signal m_axi_rvalid : std_logic;
    signal m_axi_rready : std_logic;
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
    signal axi_register_read, axi_register_write : work.axi_lite_slave_pkg.register_array_type;
    signal rst : std_logic;
    signal rst_n : std_logic := '0';
begin
    rst <= not rst_n;

    -- Normalize the existing configurable resets for the active-low bridge.
    process(clock, async_reset)
    begin
        if use_async_reset and async_reset = async_reset_active then
            rst_n <= '0';
        elsif rising_edge(clock) then
            if use_sync_reset and sync_reset = sync_reset_active then rst_n <= '0';
            else rst_n <= '1'; end if;
        end if;
    end process;

    bridge_inst : entity work.spi_bank_bridge
        generic map (G_REGISTER_COUNT => 3, G_AXI_LITE_MODE => true)
        port map (
            clk          => clock,
            rst_n        => rst_n,
            spi_clk      => spi_clk,
            spi_cs_n     => spi_cs_n,
            spi_mosi     => spi_mosi,
            spi_miso     => spi_miso,
            m_axi_awaddr => m_axi_awaddr,
            m_axi_awprot => m_axi_awprot,
            m_axi_awvalid => m_axi_awvalid,
            m_axi_awready => m_axi_awready,
            m_axi_wdata => m_axi_wdata,
            m_axi_wstrb => m_axi_wstrb,
            m_axi_wvalid => m_axi_wvalid,
            m_axi_wready => m_axi_wready,
            m_axi_bresp => m_axi_bresp,
            m_axi_bvalid => m_axi_bvalid,
            m_axi_bready => m_axi_bready,
            m_axi_araddr => m_axi_araddr,
            m_axi_arprot => m_axi_arprot,
            m_axi_arvalid => m_axi_arvalid,
            m_axi_arready => m_axi_arready,
            m_axi_rdata => m_axi_rdata,
            m_axi_rresp => m_axi_rresp,
            m_axi_rvalid => m_axi_rvalid,
            m_axi_rready => m_axi_rready,
            regs_i       => bank_read_reg,
            regs_o       => open,
            regs_wr_en_o => open
        );

    --------------------------------------------------------------------------------------------
    -- Interconnect
    -- One master from the spi_bank_bridge
    -- Slaves: Axi lite slave and FPGA Model lab
    --------------------------------------------------------------------------------------------

    upstream_awaddr(0) <= m_axi_awaddr;
    upstream_awvalid(0) <= m_axi_awvalid;
    m_axi_awready <= upstream_awready(0);
    upstream_wdata(0) <= m_axi_wdata;
    upstream_wstrb(0) <= m_axi_wstrb;
    upstream_wvalid(0) <= m_axi_wvalid;
    m_axi_wready <= upstream_wready(0);
    m_axi_bresp <= upstream_bresp(0);
    m_axi_bvalid <= upstream_bvalid(0);
    upstream_bready(0) <= m_axi_bready;
    upstream_araddr(0) <= m_axi_araddr;
    upstream_arvalid(0) <= m_axi_arvalid;
    m_axi_arready <= upstream_arready(0);
    m_axi_rdata <= upstream_rdata(0);
    m_axi_rresp <= upstream_rresp(0);
    m_axi_rvalid <= upstream_rvalid(0);
    upstream_rready(0) <= m_axi_rready;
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
    unused_downstream : for k in 2 to nb_axi_lite_array-1 generate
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
            USE_ASYNC_RESET => TRUE, USE_SYNC_RESET => FALSE,
            ASYNC_RESET_ACTIVE => '0', SYNC_RESET_ACTIVE => '1',
            USE_SERIAL_INTERCONNECT => TRUE,
            nb_slave_ports => 1, nb_master_ports => 2,
            addr_start => C_TOP_ADDR_START, addr_end => C_TOP_ADDR_END,
            addr_offset => C_TOP_ADDR_OFFSET
        )
        port map (
            clock => clock, async_reset => rst_n, sync_reset => '0',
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

    --------------------------------------------------------------------------------------------
    -- Axi lite slave
    -- Registers 0x00, 0x04, 0x08
    -- Containing, date, time, testregister for write and read
    --------------------------------------------------------------------------------------------

    register_map_gen : for i in 0 to 2 generate
        axi_register_read(i) <= bank_read_reg(i);
        bank_write_reg(i) <= axi_register_write(i);
    end generate;
    unused_read_gen : for i in 3 to work.axi_lite_slave_pkg.register_array-1 generate
        axi_register_read(i) <= (others => '0');
    end generate;

    bank_inst : entity work.axi_lite_slave
        generic map (
            USE_ASYNC_RESET => true, USE_SYNC_RESET => false,
            ASYNC_RESET_ACTIVE => '0', SYNC_RESET_ACTIVE => '1',
            nb_registers => 3
        )
        port map (
            clock => clock, async_reset => rst_n, sync_reset => '0',
            s_axi_awaddr => downstream_awaddr(0),
            s_axi_awvalid => downstream_awvalid(0),
            s_axi_awready => downstream_awready(0),
            s_axi_wdata => downstream_wdata(0),
            s_axi_wstrb => downstream_wstrb(0),
            s_axi_wvalid => downstream_wvalid(0),
            s_axi_wready => downstream_wready(0),
            s_axi_bresp => downstream_bresp(0),
            s_axi_bvalid => downstream_bvalid(0),
            s_axi_bready => downstream_bready(0),
            s_axi_araddr => downstream_araddr(0),
            s_axi_arvalid => downstream_arvalid(0),
            s_axi_arready => downstream_arready(0),
            s_axi_rdata => downstream_rdata(0),
            s_axi_rresp => downstream_rresp(0),
            s_axi_rvalid => downstream_rvalid(0),
            s_axi_rready => downstream_rready(0),
            register_read => axi_register_read,
            register_write => axi_register_write,
            register_write_en => open
        );

    -- Read-only timestamp constants. Writes to these addresses do not
    -- affect the values returned over SPI.
    bank_read_reg(0) <= C_DATE_REGISTER_HEX;
    bank_read_reg(1) <= C_TIME_REGISTER_HEX;

    -- The test register retains writes and clears on reset.
    bank_read_reg(2) <= bank_write_reg(2);

    --------------------------------------------------------------------------------------------
    -- FPGA Model lab
    -- Registers from 0x00C to 0x20B (128 words)
    -- Containing the top of the fpga modem lab (including its interconnect)
    --------------------------------------------------------------------------------------------

    modem_inst : entity work.comm_chain_top_wrap
        generic map (G_CLK_FREQ_HZ => G_CLK_FREQ_HZ)
        port map (
            clk => clock,
            rst => rst,
            s_axi_awaddr => downstream_awaddr(1),
            s_axi_awprot => m_axi_awprot,
            s_axi_awvalid => downstream_awvalid(1),
            s_axi_awready => downstream_awready(1),
            s_axi_wdata => downstream_wdata(1),
            s_axi_wstrb => downstream_wstrb(1),
            s_axi_wvalid => downstream_wvalid(1),
            s_axi_wready => downstream_wready(1),
            s_axi_bresp => downstream_bresp(1),
            s_axi_bvalid => downstream_bvalid(1),
            s_axi_bready => downstream_bready(1),
            s_axi_araddr => downstream_araddr(1),
            s_axi_arprot => m_axi_arprot,
            s_axi_arvalid => downstream_arvalid(1),
            s_axi_arready => downstream_arready(1),
            s_axi_rdata => downstream_rdata(1),
            s_axi_rresp => downstream_rresp(1),
            s_axi_rvalid => downstream_rvalid(1),
            s_axi_rready => downstream_rready(1)
        );

end architecture rtl;
