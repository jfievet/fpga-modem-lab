-- Prefill a raw Gaussian RAM FIFO, then consume scalars I,Q,I,Q,... .
-- Raw samples are signed Q5.18 (24 bits); gain is unsigned Q1.15.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity awgn_iq_buffer is
    generic (G_DEPTH : positive := 1024);
    port (
        clk, rst, noise_enable : in std_logic;
        noise_gain : in std_logic_vector(15 downto 0);
        s_axis_tdata : in std_logic_vector(23 downto 0);
        s_axis_tvalid : in std_logic;
        s_axis_tready : out std_logic;
        m_axis_tdata : out std_logic_vector(31 downto 0);
        m_axis_tvalid : out std_logic;
        m_axis_tready : in std_logic;
        fifo_full, fifo_empty, fifo_primed : out std_logic
    );
end entity;

architecture rtl of awgn_iq_buffer is
    signal full_i, primed, allow_read, raw_valid, raw_ready : std_logic;
    signal raw_data : std_logic_vector(23 downto 0);
    signal output_data : std_logic_vector(31 downto 0);
    signal output_valid, q_phase : std_logic;
    signal first_component : std_logic_vector(15 downto 0);
    signal pair_gain, selected_gain : std_logic_vector(15 downto 0);
    signal product, rounded, scaled : signed(40 downto 0);
    signal component_value : std_logic_vector(15 downto 0);
begin
    fifo_full <= full_i;
    fifo_primed <= primed;
    allow_read <= primed and noise_enable;
    fifo : entity work.awgn_scalar_fifo
        generic map (G_DEPTH => G_DEPTH)
        port map (
            clk => clk, rst => rst, allow_read => allow_read,
            s_axis_tdata => s_axis_tdata, s_axis_tvalid => s_axis_tvalid,
            s_axis_tready => s_axis_tready,
            m_axis_tdata => raw_data, m_axis_tvalid => raw_valid,
            m_axis_tready => raw_ready, full => full_i, empty => fifo_empty
        );
    raw_ready <= primed and noise_enable and not rst and (not output_valid or m_axis_tready);
    selected_gain <= noise_gain when q_phase = '0' else pair_gain;
    product <= signed(raw_data) * signed('0' & selected_gain);
    -- Q5.18 * gain_code / 2**18 gives sigma ~= gain_code ADC units.
    -- Sign-aware bias implements nearest, ties away from zero without division.
    rounded <= product+to_signed(131072,41) when product >= 0 else product+to_signed(131071,41);
    scaled <= shift_right(rounded,18);
    component_value <= x"7FFF" when scaled > to_signed(32767,41) else
        x"8000" when scaled < to_signed(-32768,41) else std_logic_vector(scaled(15 downto 0));
    m_axis_tdata <= output_data;
    -- Reset is synchronous. In particular a local RESTART must not hide the
    -- final advertised beat combinationally before its retirement edge.
    m_axis_tvalid <= output_valid;
    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                primed <= '0'; output_valid <= '0'; output_data <= (others => '0');
                q_phase <= '0'; first_component <= (others => '0'); pair_gain <= (others => '0');
            else
                if full_i = '1' then primed <= '1'; end if;
                if output_valid = '1' and m_axis_tready = '1' then output_valid <= '0'; end if;
                if noise_enable = '0' then
                    if output_valid = '0' or m_axis_tready = '1' then
                        output_data <= (others => '0'); output_valid <= '1';
                    end if;
                elsif raw_valid = '1' and raw_ready = '1' then
                    if q_phase = '0' then
                        first_component <= component_value; pair_gain <= noise_gain; q_phase <= '1';
                    else
                        output_data <= component_value & first_component;
                        output_valid <= '1'; q_phase <= '0';
                    end if;
                end if;
            end if;
        end if;
    end process;
end architecture;
