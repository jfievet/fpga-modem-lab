library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.axi_lite_interconnect_pkg.all;

package top_integration_pkg is
    -- Global byte addresses; the SPI protocol supplies word indices.
    constant C_DATE_ADDR : std_logic_vector(31 downto 0) := x"00000000";
    constant C_TIME_ADDR : std_logic_vector(31 downto 0) := x"00000004";
    constant C_TEST_ADDR : std_logic_vector(31 downto 0) := x"00000008";
    constant C_MODEM_BASE_ADDR : std_logic_vector(31 downto 0) := x"0000000C";
    constant C_MODEM_END_ADDR : std_logic_vector(31 downto 0) := x"0000020B";

    -- Port 0: local registers. Port 1: complete modem register map.
    constant C_TOP_ADDR_START : axi_32b_bus_type := (
        0 => C_DATE_ADDR, 1 => C_MODEM_BASE_ADDR, others => (others => '0'));
    constant C_TOP_ADDR_END : axi_32b_bus_type := (
        0 => x"0000000B", 1 => C_MODEM_END_ADDR, others => (others => '0'));
    constant C_TOP_ADDR_OFFSET : axi_32b_bus_type := C_TOP_ADDR_START;
end package top_integration_pkg;
