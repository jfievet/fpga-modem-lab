-- Manually developed RTL; register bank is generated separately by Corsair.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.comm_pkg.all;
entity power_meter is
    port (
        clk, rst : in std_logic;
        signal_data, noise_data : in word_t;
        sample_valid : in std_logic;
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
architecture rtl of power_meter is
    signal c_control_start : std_logic;
    signal c_control_clear : std_logic;
    signal c_control_clear_status : std_logic;
    signal c_status_busy : std_logic;
    signal c_status_done : std_logic;
    signal c_status_config_error : std_logic;
    signal c_sample_length_value : std_logic_vector(31 downto 0);
    signal c_sample_count_value : std_logic_vector(31 downto 0);
    signal c_signal_sum_l_value : std_logic_vector(31 downto 0);
    signal c_signal_sum_h_value : std_logic_vector(31 downto 0);
    signal c_noise_sum_l_value : std_logic_vector(31 downto 0);
    signal c_noise_sum_h_value : std_logic_vector(31 downto 0);
    signal c_measurement_count_value : std_logic_vector(31 downto 0);

    signal busy, done, config_error, product_valid : std_logic;
    signal target, launched, sample_count, measurement_count : unsigned(31 downto 0);
    signal signal_i2, signal_q2, noise_i2, noise_q2 : unsigned(31 downto 0);
    signal signal_power, noise_power : unsigned(31 downto 0);
    signal signal_acc, noise_acc, signal_sum, noise_sum : unsigned(63 downto 0);

begin
    regs : entity work.power_meter_regs
        port map (
            clk => clk,
            rst => rst,
            csr_control_start_out => c_control_start,
            csr_control_clear_out => c_control_clear,
            csr_control_clear_status_out => c_control_clear_status,
            csr_status_busy_rvalid => '1',
            csr_status_busy_ren => open,
            csr_status_busy_in => c_status_busy,
            csr_status_done_rvalid => '1',
            csr_status_done_ren => open,
            csr_status_done_in => c_status_done,
            csr_status_config_error_rvalid => '1',
            csr_status_config_error_ren => open,
            csr_status_config_error_in => c_status_config_error,
            csr_sample_length_value_out => c_sample_length_value,
            csr_sample_count_value_rvalid => '1',
            csr_sample_count_value_ren => open,
            csr_sample_count_value_in => c_sample_count_value,
            csr_signal_sum_l_value_rvalid => '1',
            csr_signal_sum_l_value_ren => open,
            csr_signal_sum_l_value_in => c_signal_sum_l_value,
            csr_signal_sum_h_value_rvalid => '1',
            csr_signal_sum_h_value_ren => open,
            csr_signal_sum_h_value_in => c_signal_sum_h_value,
            csr_noise_sum_l_value_rvalid => '1',
            csr_noise_sum_l_value_ren => open,
            csr_noise_sum_l_value_in => c_noise_sum_l_value,
            csr_noise_sum_h_value_rvalid => '1',
            csr_noise_sum_h_value_ren => open,
            csr_noise_sum_h_value_in => c_noise_sum_h_value,
            csr_measurement_count_value_rvalid => '1',
            csr_measurement_count_value_ren => open,
            csr_measurement_count_value_in => c_measurement_count_value,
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
            axil_rready => s_axi_rready
        );
    c_status_busy <= busy;
    c_status_done <= done;
    c_status_config_error <= config_error;
    c_sample_count_value <= std_logic_vector(sample_count);
    c_signal_sum_l_value <= std_logic_vector(signal_sum(31 downto 0));
    c_signal_sum_h_value <= std_logic_vector(signal_sum(63 downto 32));
    c_noise_sum_l_value <= std_logic_vector(noise_sum(31 downto 0));
    c_noise_sum_h_value <= std_logic_vector(noise_sum(63 downto 32));
    c_measurement_count_value <= std_logic_vector(measurement_count);

    -- Each signed square is at most 2**30; the unsigned sum fits 32 bits.
    signal_power <= signal_i2 + signal_q2;
    noise_power <= noise_i2 + noise_q2;
    process(clk) begin
        if rising_edge(clk) then
            if rst = '1' then
                busy <= '0'; done <= '0'; config_error <= '0'; product_valid <= '0';
                target <= (others => '0'); launched <= (others => '0');
                sample_count <= (others => '0'); measurement_count <= (others => '0');
                signal_i2 <= (others => '0'); signal_q2 <= (others => '0');
                noise_i2 <= (others => '0'); noise_q2 <= (others => '0');
                signal_acc <= (others => '0'); noise_acc <= (others => '0');
                signal_sum <= (others => '0'); noise_sum <= (others => '0');
            else
                product_valid <= '0';
                if c_control_clear_status = '1' then done <= '0'; config_error <= '0'; end if;
                if busy = '1' then
                    if sample_valid = '1' and launched < target then
                        signal_i2 <= unsigned(signed(signal_data(15 downto 0)) * signed(signal_data(15 downto 0)));
                        signal_q2 <= unsigned(signed(signal_data(31 downto 16)) * signed(signal_data(31 downto 16)));
                        noise_i2 <= unsigned(signed(noise_data(15 downto 0)) * signed(noise_data(15 downto 0)));
                        noise_q2 <= unsigned(signed(noise_data(31 downto 16)) * signed(noise_data(31 downto 16)));
                        product_valid <= '1'; launched <= launched+1;
                    end if;
                    if product_valid = '1' then
                        sample_count <= sample_count+1;
                        signal_acc <= signal_acc+resize(signal_power,64);
                        noise_acc <= noise_acc+resize(noise_power,64);
                        if sample_count = target-1 then
                            signal_sum <= signal_acc+resize(signal_power,64);
                            noise_sum <= noise_acc+resize(noise_power,64);
                            busy <= '0'; done <= '1'; measurement_count <= measurement_count+1;
                        end if;
                    end if;
                elsif c_control_start = '1' then
                    config_error <= '0';
                    if unsigned(c_sample_length_value) = 0 then config_error <= '1';
                    else
                        done <= '0';
                        sample_count <= (others => '0'); launched <= (others => '0');
                        signal_acc <= (others => '0'); noise_acc <= (others => '0');
                        signal_sum <= (others => '0'); noise_sum <= (others => '0');
                        target <= unsigned(c_sample_length_value); busy <= '1';
                    end if;
                end if;
                if c_control_clear = '1' then
                    busy <= '0'; done <= '0'; config_error <= '0'; product_valid <= '0';
                    target <= (others => '0'); launched <= (others => '0');
                    sample_count <= (others => '0'); measurement_count <= (others => '0');
                    signal_acc <= (others => '0'); noise_acc <= (others => '0');
                    signal_sum <= (others => '0'); noise_sum <= (others => '0');
                end if;
            end if;
        end if;
    end process;

end architecture;
