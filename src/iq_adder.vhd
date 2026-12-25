library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.comm_pkg.all;

entity iq_adder is
    port (
        clk, rst : in std_logic;
        signal_tdata : in word_t;
        signal_tvalid : in std_logic;
        signal_tready : out std_logic;
        noise_tdata : in word_t;
        noise_tvalid : in std_logic;
        noise_tready : out std_logic;
        m_axis_tdata : out word_t;
        m_axis_tvalid : out std_logic;
        m_axis_tready : in std_logic;
        observed_signal, observed_noise : out word_t;
        observed_valid : out std_logic
    );
end entity;

architecture rtl of iq_adder is
    signal signal_data, noise_data, result_data : word_t;
    signal signal_full, noise_full, result_valid : std_logic;
    signal paired_signal, paired_noise : word_t;
begin
    -- Independent one-entry inputs; one-entry output carries its observation tags.
    signal_tready <= not signal_full and not rst;
    noise_tready <= not noise_full and not rst;
    m_axis_tdata <= result_data;
    m_axis_tvalid <= result_valid and not rst;
    observed_signal <= paired_signal;
    observed_noise <= paired_noise;
    observed_valid <= result_valid and m_axis_tready and not rst;
    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                signal_data <= (others => '0'); noise_data <= (others => '0');
                result_data <= (others => '0'); paired_signal <= (others => '0');
                paired_noise <= (others => '0'); signal_full <= '0';
                noise_full <= '0'; result_valid <= '0';
            else
                if signal_tvalid = '1' and signal_full = '0' then
                    signal_data <= signal_tdata; signal_full <= '1';
                end if;
                if noise_tvalid = '1' and noise_full = '0' then
                    noise_data <= noise_tdata; noise_full <= '1';
                end if;
                if result_valid = '1' and m_axis_tready = '1' then result_valid <= '0'; end if;
                if signal_full = '1' and noise_full = '1' and
                    (result_valid = '0' or m_axis_tready = '1') then
                    result_data(15 downto 0) <= sat16(resize(signed(signal_data(15 downto 0)),17) + resize(signed(noise_data(15 downto 0)),17));
                    result_data(31 downto 16) <= sat16(resize(signed(signal_data(31 downto 16)),17) + resize(signed(noise_data(31 downto 16)),17));
                    paired_signal <= signal_data; paired_noise <= noise_data;
                    signal_full <= '0'; noise_full <= '0'; result_valid <= '1';
                end if;
            end if;
        end if;
    end process;
end architecture;
