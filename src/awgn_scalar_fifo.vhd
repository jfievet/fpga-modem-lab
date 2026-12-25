-- Portable synchronous simple-dual-port RAM FIFO. No memory-cell reset.
-- RAM read pattern follows the project's adapted rtl_common RAM inference style.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity awgn_scalar_fifo is
    generic (G_DEPTH : positive := 1024);
    port (
        clk, rst, allow_read : in std_logic;
        s_axis_tdata : in std_logic_vector(23 downto 0);
        s_axis_tvalid : in std_logic;
        s_axis_tready : out std_logic;
        m_axis_tdata : out std_logic_vector(23 downto 0);
        m_axis_tvalid : out std_logic;
        m_axis_tready : in std_logic;
        full, empty : out std_logic
    );
end entity;

architecture rtl of awgn_scalar_fifo is
    function power_of_two(n : positive) return boolean is
    begin
        if n = 1 then return true;
        elsif n mod 2 /= 0 then return false;
        else return power_of_two(n/2); end if;
    end function;
    type ram_t is array (0 to G_DEPTH-1) of std_logic_vector(23 downto 0);
    signal ram : ram_t;
    signal write_pointer, read_pointer : natural range 0 to G_DEPTH-1;
    signal used : natural range 0 to G_DEPTH;
    signal write_fire, read_fire, output_valid : std_logic;
    signal output_data : std_logic_vector(23 downto 0);
begin
    assert G_DEPTH >= 2 and power_of_two(G_DEPTH)
        report "AWGN FIFO depth must be a power of two >= 2" severity failure;
    s_axis_tready <= '1' when used < G_DEPTH and rst = '0' else '0';
    write_fire <= '1' when s_axis_tvalid = '1' and used < G_DEPTH and rst = '0' else '0';
    read_fire <= '1' when used > 0 and allow_read = '1' and rst = '0' and
        (output_valid = '0' or m_axis_tready = '1') else '0';
    full <= '1' when used = G_DEPTH else '0';
    empty <= '1' when used = 0 and output_valid = '0' else '0';
    m_axis_tdata <= output_data;
    m_axis_tvalid <= output_valid;

    -- Writes at full and reads at empty are excluded. Simultaneous RAM read
    -- and write addresses therefore cannot collide. The read register is one
    -- additional scalar slot outside the G_DEPTH RAM locations.
    memory : process(clk) begin
        if rising_edge(clk) then
            if write_fire = '1' then ram(write_pointer) <= s_axis_tdata; end if;
            if read_fire = '1' then output_data <= ram(read_pointer); end if;
        end if;
    end process;
    control : process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                write_pointer <= 0; read_pointer <= 0; used <= 0; output_valid <= '0';
            else
                if write_fire = '1' then
                    if write_pointer = G_DEPTH-1 then write_pointer <= 0;
                    else write_pointer <= write_pointer+1; end if;
                end if;
                if read_fire = '1' then
                    if read_pointer = G_DEPTH-1 then read_pointer <= 0;
                    else read_pointer <= read_pointer+1; end if;
                    output_valid <= '1';
                elsif output_valid = '1' and m_axis_tready = '1' then output_valid <= '0';
                end if;
                if write_fire = '1' and read_fire = '0' then used <= used+1;
                elsif read_fire = '1' and write_fire = '0' then used <= used-1;
                end if;
            end if;
        end if;
    end process;
end architecture;
