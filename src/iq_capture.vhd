-- Manually developed RTL; register bank is generated separately by Corsair.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.comm_pkg.all;
entity iq_capture is
    generic (G_IQ_CAPTURE_DEPTH : positive := 4096);
    port (
        clk, rst : in std_logic;
        s_axis_tdata : in word_t;
        s_axis_tvalid : in std_logic;
        s_axis_tready : out std_logic;
        source_select : out std_logic_vector(1 downto 0);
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
architecture rtl of iq_capture is
    signal c_control_trigger : std_logic;
    signal c_control_abort : std_logic;
    signal c_control_clear_status : std_logic;
    signal c_control_clear_capture_count : std_logic;
    signal c_status_busy : std_logic;
    signal c_status_done : std_logic;
    signal c_status_ram_full : std_logic;
    signal c_status_config_error : std_logic;
    signal c_status_aborted : std_logic;
    signal c_source_select_value : std_logic_vector(1 downto 0);
    signal c_capture_length_value : std_logic_vector(31 downto 0);
    signal c_captured_count_value : std_logic_vector(31 downto 0);
    signal c_capture_count_value : std_logic_vector(31 downto 0);
    signal c_ram_depth_value : std_logic_vector(31 downto 0);
    signal c_write_pointer_value : std_logic_vector(31 downto 0);
    signal c_ram_base_address_value : std_logic_vector(31 downto 0);
    signal c_ram_read_index_value : std_logic_vector(31 downto 0);

    signal busy, done, config_error, aborted, capture_valid, ram_full : std_logic;
    signal active_source : std_logic_vector(1 downto 0);
    signal target, captured_count, capture_count : unsigned(31 downto 0);
    signal ram_addr, ram_data, ram_raw : word_t;
    signal ram_ren, ram_rvalid, read_pending, ram_available : std_logic;
    signal memory_enable, memory_write : std_logic;
    signal memory_address : natural range 0 to G_IQ_CAPTURE_DEPTH-1;

begin
    regs : entity work.iq_capture_regs generic map (G_CAPTURE_DEPTH => G_IQ_CAPTURE_DEPTH)
        port map (
            clk => clk,
            rst => rst,
            csr_control_trigger_out => c_control_trigger,
            csr_control_abort_out => c_control_abort,
            csr_control_clear_status_out => c_control_clear_status,
            csr_control_clear_capture_count_out => c_control_clear_capture_count,
            csr_status_busy_rvalid => '1',
            csr_status_busy_ren => open,
            csr_status_busy_in => c_status_busy,
            csr_status_done_rvalid => '1',
            csr_status_done_ren => open,
            csr_status_done_in => c_status_done,
            csr_status_ram_full_rvalid => '1',
            csr_status_ram_full_ren => open,
            csr_status_ram_full_in => c_status_ram_full,
            csr_status_config_error_rvalid => '1',
            csr_status_config_error_ren => open,
            csr_status_config_error_in => c_status_config_error,
            csr_status_aborted_rvalid => '1',
            csr_status_aborted_ren => open,
            csr_status_aborted_in => c_status_aborted,
            csr_source_select_value_out => c_source_select_value,
            csr_capture_length_value_out => c_capture_length_value,
            csr_captured_count_value_rvalid => '1',
            csr_captured_count_value_ren => open,
            csr_captured_count_value_in => c_captured_count_value,
            csr_capture_count_value_rvalid => '1',
            csr_capture_count_value_ren => open,
            csr_capture_count_value_in => c_capture_count_value,
            csr_ram_depth_value_rvalid => '1',
            csr_ram_depth_value_ren => open,
            csr_ram_depth_value_in => c_ram_depth_value,
            csr_write_pointer_value_rvalid => '1',
            csr_write_pointer_value_ren => open,
            csr_write_pointer_value_in => c_write_pointer_value,
            csr_ram_base_address_value_rvalid => '1',
            csr_ram_base_address_value_ren => open,
            csr_ram_base_address_value_in => c_ram_base_address_value,
            csr_ram_read_index_value_out => c_ram_read_index_value,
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
            axil_rready => s_axi_rready,
            ram_addr => ram_addr,
            ram_ren => ram_ren,
            ram_data => ram_data,
            ram_rvalid => ram_rvalid,
            ram_available => ram_available,
            ram_count => c_captured_count_value
        );
    c_status_busy <= busy;
    c_status_done <= done;
    c_status_ram_full <= ram_full;
    c_status_config_error <= config_error;
    c_status_aborted <= aborted;
    c_captured_count_value <= std_logic_vector(captured_count);
    c_capture_count_value <= std_logic_vector(capture_count);
    c_ram_depth_value <= std_logic_vector(to_unsigned(G_IQ_CAPTURE_DEPTH,32));
    c_write_pointer_value <= std_logic_vector(captured_count);
    c_ram_base_address_value <= x"00000028";

    s_axis_tready <= '1';
    source_select <= active_source;
    ram_available <= capture_valid and not busy;
    ram_full <= '1' when captured_count = to_unsigned(G_IQ_CAPTURE_DEPTH,32) else '0';
    memory_write <= busy and s_axis_tvalid and not c_control_abort and not rst;
    memory_enable <= (memory_write or ram_ren) and not rst;
    -- Bounds guard also covers the delta cycle where the last increment has
    -- reached DEPTH but the derived write-enable has not yet deasserted.
    memory_address <= to_integer(captured_count) when memory_write = '1' and
        captured_count < to_unsigned(G_IQ_CAPTURE_DEPTH,32) else
        to_integer(unsigned(ram_addr)) when ram_ren = '1' and
        unsigned(ram_addr) < to_unsigned(G_IQ_CAPTURE_DEPTH,32) else 0;
    memory : entity work.iq_capture_ram
        generic map (G_DEPTH => G_IQ_CAPTURE_DEPTH)
        port map (clk => clk, en => memory_enable, we => memory_write,
            addr => memory_address, di => s_axis_tdata, dout => ram_raw);
    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                busy <= '0'; done <= '0'; config_error <= '0'; aborted <= '0';
                capture_valid <= '0'; active_source <= "10";
                target <= (others => '0'); captured_count <= (others => '0'); capture_count <= (others => '0');
                read_pending <= '0'; ram_rvalid <= '0'; ram_data <= (others => '0');
            else
                read_pending <= ram_ren; ram_rvalid <= read_pending;
                if read_pending = '1' then ram_data <= ram_raw; end if;
                if c_control_clear_status = '1' then done <= '0'; config_error <= '0'; aborted <= '0'; end if;
                if busy = '1' then
                    if c_control_abort = '1' then
                        busy <= '0'; aborted <= '1'; capture_valid <= '0';
                    elsif memory_write = '1' then
                        captured_count <= captured_count+1;
                        if captured_count = target-1 then
                            busy <= '0'; done <= '1'; capture_valid <= '1'; capture_count <= capture_count+1;
                        end if;
                    end if;
                elsif c_control_trigger = '1' and c_control_abort = '0' then
                    if unsigned(c_capture_length_value) = 0 or
                        unsigned(c_capture_length_value) > to_unsigned(G_IQ_CAPTURE_DEPTH,32) or
                        unsigned(c_source_select_value) > 2 then config_error <= '1';
                    else
                        target <= unsigned(c_capture_length_value); active_source <= c_source_select_value;
                        busy <= '1'; done <= '0'; aborted <= '0'; config_error <= '0'; capture_valid <= '0';
                        captured_count <= (others => '0');
                    end if;
                end if;
                if c_control_clear_capture_count = '1' then capture_count <= (others => '0'); end if;
            end if;
        end if;
    end process;

end architecture;
