-- Adapted from external/spi_register_bridge/rtl_common/src/rams_sp_wf.vhd.
-- Explicit synchronous single-port read with a registered write-first bypass.
-- Changes: 32-bit words, unconstrained depth, no initialization; read validity
-- and output reset belong to the capture controller, not to the memory cells.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity iq_capture_ram is
    generic (G_DEPTH : positive := 4096);
    port (
        clk, en, we : in std_logic;
        addr : in natural range 0 to G_DEPTH-1;
        di : in std_logic_vector(31 downto 0);
        dout : out std_logic_vector(31 downto 0)
    );
end entity;

architecture rtl of iq_capture_ram is
    type ram_t is array (0 to G_DEPTH-1) of std_logic_vector(31 downto 0);
    signal ram : ram_t;
    signal read_data : std_logic_vector(31 downto 0);
    signal bypass_data : std_logic_vector(31 downto 0);
    signal bypass_select : std_logic;
begin
    dout <= bypass_data when bypass_select = '1' else read_data;

    process(clk) begin
        if rising_edge(clk) then
            if en = '1' then
                -- Keep the RAM read independent of the write condition.
                read_data <= ram(addr);
                bypass_select <= we;
                if we = '1' then
                    ram(addr) <= di;
                    bypass_data <= di;
                end if;
            end if;
        end if;
    end process;
end architecture;
