library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.axi_lite_interconnect_pkg.all;

package comm_chain_map_pkg is
    constant C_PRBS_BASE : natural := 16#000#;
    constant C_MOD_BASE : natural := 16#020#;
    constant C_NOISE_BASE : natural := 16#038#;
    constant C_DEMOD_BASE : natural := 16#054#;
    constant C_BER_BASE : natural := 16#070#;
    constant C_POWER_BASE : natural := 16#0BC#;
    constant C_CAPTURE_BASE : natural := 16#0E0#;
    constant C_RAM_INDEX : natural := 16#104#;
    constant C_RAM_WINDOW : natural := 16#108#;
    constant C_RAM_WINDOW_WORDS : positive := 62;
    constant C_AXI_WORDS : positive := 128;
    constant C_ADDR_START : axi_32b_bus_type := (
        0 => std_logic_vector(to_unsigned(C_PRBS_BASE,32)),
        1 => std_logic_vector(to_unsigned(C_MOD_BASE,32)),
        2 => std_logic_vector(to_unsigned(C_NOISE_BASE,32)),
        3 => std_logic_vector(to_unsigned(C_DEMOD_BASE,32)),
        4 => std_logic_vector(to_unsigned(C_BER_BASE,32)),
        5 => std_logic_vector(to_unsigned(C_POWER_BASE,32)),
        6 => std_logic_vector(to_unsigned(C_CAPTURE_BASE,32)),
        others => (others => '0'));
    constant C_ADDR_END : axi_32b_bus_type := (
        0 => x"0000001F", 1 => x"00000037", 2 => x"00000053",
        3 => x"0000006F", 4 => x"000000BB", 5 => x"000000DF",
        6 => x"000001FF", others => (others => '0'));
end package;
