library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package comm_pkg is
    subtype word_t is std_logic_vector(31 downto 0);
    subtype state_t is std_logic_vector(30 downto 0);
    type state_array_t is array (natural range <>) of state_t;
    function pn_size(selection : std_logic_vector(1 downto 0)) return positive;
    function pn_next(s : state_t; selection : std_logic_vector(1 downto 0)) return state_t;
    function pn_bit(s : state_t; selection : std_logic_vector(1 downto 0)) return std_logic;
    function pn_seed(seed : word_t; selection : std_logic_vector(1 downto 0)) return state_t;
    function seed_invalid(seed : word_t; selection : std_logic_vector(1 downto 0)) return std_logic;
    function sat16(value : signed(16 downto 0)) return std_logic_vector;
end package;

package body comm_pkg is
    -- Fibonacci, shift toward increasing indices; transmit the active MSB.
    function pn_size(selection : std_logic_vector(1 downto 0)) return positive is
    begin
        case selection is
        when "00" => return 8;
        when "01" => return 15;
        when "10" => return 23;
        when others => return 31;
        end case;
    end function;

    function pn_next(s : state_t; selection : std_logic_vector(1 downto 0)) return state_t is
    begin
        case selection is
        when "00" => return state_t(std_logic_vector'((30 downto 8 => '0') & s(6 downto 0) & (s(7) xor s(5) xor s(4) xor s(3))));
        when "01" => return state_t(std_logic_vector'((30 downto 15 => '0') & s(13 downto 0) & (s(14) xor s(13))));
        when "10" => return state_t(std_logic_vector'((30 downto 23 => '0') & s(21 downto 0) & (s(22) xor s(17))));
        when others => return state_t(std_logic_vector'(s(29 downto 0) & (s(30) xor s(27))));
        end case;
    end function;

    function pn_bit(s : state_t; selection : std_logic_vector(1 downto 0)) return std_logic is
    begin
        return s(pn_size(selection)-1);
    end function;

    function seed_invalid(seed : word_t; selection : std_logic_vector(1 downto 0)) return std_logic is
    begin
        case selection is
        when "00" =>
            if unsigned(seed(7 downto 0)) = 0 then return '1'; else return '0'; end if;
        when "01" =>
            if unsigned(seed(14 downto 0)) = 0 then return '1'; else return '0'; end if;
        when "10" =>
            if unsigned(seed(22 downto 0)) = 0 then return '1'; else return '0'; end if;
        when others =>
            if unsigned(seed(30 downto 0)) = 0 then return '1'; else return '0'; end if;
        end case;
    end function;

    function pn_seed(seed : word_t; selection : std_logic_vector(1 downto 0)) return state_t is
    begin
        case selection is
        when "00" =>
            if unsigned(seed(7 downto 0)) = 0 then return state_t(std_logic_vector'((30 downto 8 => '0') & x"FF"));
            else return state_t(std_logic_vector'((30 downto 8 => '0') & seed(7 downto 0))); end if;
        when "01" =>
            if unsigned(seed(14 downto 0)) = 0 then return state_t(std_logic_vector'((30 downto 15 => '0') & (14 downto 0 => '1')));
            else return state_t(std_logic_vector'((30 downto 15 => '0') & seed(14 downto 0))); end if;
        when "10" =>
            if unsigned(seed(22 downto 0)) = 0 then return state_t(std_logic_vector'((30 downto 23 => '0') & (22 downto 0 => '1')));
            else return state_t(std_logic_vector'((30 downto 23 => '0') & seed(22 downto 0))); end if;
        when others =>
            if unsigned(seed(30 downto 0)) = 0 then return (others => '1');
            else return seed(30 downto 0); end if;
        end case;
    end function;

    function sat16(value : signed(16 downto 0)) return std_logic_vector is
    begin
        if value > to_signed(32767,17) then return x"7FFF";
        elsif value < to_signed(-32768,17) then return x"8000";
        else return std_logic_vector(value(15 downto 0)); end if;
    end function;
end package body;
