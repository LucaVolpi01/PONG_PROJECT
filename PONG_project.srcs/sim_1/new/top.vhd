library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;

entity top is
    Port (
        CLK_I  : in  STD_LOGIC;
        btn    : in  std_logic_vector(3 downto 0);

        uart_rx : in std_logic;

        VGA_HS_O : out STD_LOGIC;
        VGA_VS_O : out STD_LOGIC;
        VGA_R    : out STD_LOGIC_VECTOR (3 downto 0);
        VGA_B    : out STD_LOGIC_VECTOR (3 downto 0);
        VGA_G    : out STD_LOGIC_VECTOR (3 downto 0);

        led0_b : out std_logic;
        led1_b : out std_logic;
        led2_r : out std_logic;
        led3_r : out std_logic;
        led0_g : out std_logic;
        led1_g : out std_logic;
        led2_g : out std_logic;
        led3_g : out std_logic
    );
end top;

architecture Behavioral of top is

component clk_wiz_0
port (
    CLK_IN1  : in  std_logic;
    CLK_OUT1 : out std_logic);
end component;

------------------------------------------------------
--  VGA timing constants  (640x480 @ 60 Hz)
------------------------------------------------------
constant FRAME_WIDTH  : natural := 640;
constant FRAME_HEIGHT : natural := 480;

constant H_FP  : natural := 16;
constant H_PW  : natural := 96;
constant H_MAX : natural := 800;

constant V_FP  : natural := 10;
constant V_PW  : natural := 2;
constant V_MAX : natural := 525;

constant H_POL : std_logic := '0';
constant V_POL : std_logic := '0';

------------------------------------------------------
--  UART constants (25 MHz clock, 115200 baud)
--  Clocks per bit = 25_000_000 / 115_200 = 217
------------------------------------------------------
constant UART_CLK_DIV : natural := 217;

signal uart_rx_s0 : std_logic := '1';
signal uart_rx_s  : std_logic := '1';

type uart_state_t is (IDLE, START, DATA, STOP);
signal uart_state : uart_state_t := IDLE;
signal uart_baud  : unsigned(8 downto 0) := (others => '0');
signal uart_bits  : unsigned(3 downto 0) := (others => '0');
signal uart_shreg : std_logic_vector(7 downto 0) := (others => '0');
signal uart_data  : std_logic_vector(7 downto 0) := (others => '0');
signal uart_valid : std_logic := '0';

signal uart_btn     : std_logic_vector(3 downto 0) := (others => '0');
signal uart_rst     : std_logic := '0';

signal uart_timeout : unsigned(19 downto 0) := (others => '0');

signal btn_all : std_logic_vector(3 downto 0);

------------------------------------------------------
--  Ball constants
------------------------------------------------------
constant BOX_WIDTH   : natural := 16;
constant BOX_CLK_DIV : natural := 100000;

constant BOX_X_MIN : natural := 0;
constant BOX_Y_MIN : natural := 0;
constant BOX_X_MAX : natural := FRAME_WIDTH  - BOX_WIDTH;
constant BOX_Y_MAX : natural := FRAME_HEIGHT - BOX_WIDTH;

constant BOX_X_INIT : unsigned(11 downto 0) := to_unsigned((FRAME_WIDTH  - BOX_WIDTH)/2, 12);
constant BOX_Y_INIT : unsigned(11 downto 0) := to_unsigned((FRAME_HEIGHT - BOX_WIDTH)/2, 12);

------------------------------------------------------
--  Paddle constants
------------------------------------------------------
constant PADDLE_WIDTH   : natural := 8;
constant PADDLE_HEIGHT  : natural := 64;
constant PADDLE_L_X     : natural := 16;
constant PADDLE_R_X     : natural := FRAME_WIDTH - 16 - PADDLE_WIDTH;
constant PADDLE_CLK_DIV : natural := 50000;
constant PADDLE_Y_MIN   : natural := 0;
constant PADDLE_Y_MAX   : natural := FRAME_HEIGHT - PADDLE_HEIGHT;

------------------------------------------------------
--  Clock / sync signals
------------------------------------------------------
signal pxl_clk : std_logic;
signal active  : std_logic;

signal h_cntr_reg : unsigned(11 downto 0) := (others => '0');
signal v_cntr_reg : unsigned(11 downto 0) := (others => '0');

signal h_sync_reg     : std_logic := not(H_POL);
signal v_sync_reg     : std_logic := not(V_POL);
signal h_sync_dly_reg : std_logic := not(H_POL);
signal v_sync_dly_reg : std_logic := not(V_POL);

signal vga_red_reg   : std_logic_vector(3 downto 0) := (others => '0');
signal vga_green_reg : std_logic_vector(3 downto 0) := (others => '0');
signal vga_blue_reg  : std_logic_vector(3 downto 0) := (others => '0');
signal vga_red       : std_logic_vector(3 downto 0);
signal vga_green     : std_logic_vector(3 downto 0);
signal vga_blue      : std_logic_vector(3 downto 0);

------------------------------------------------------
--  Ball signals
------------------------------------------------------
signal box_x_reg    : unsigned(11 downto 0) := BOX_X_INIT;
signal box_y_reg    : unsigned(11 downto 0) := BOX_Y_INIT;
signal box_x_dir    : std_logic := '1';
signal box_y_dir    : std_logic := '1';
signal box_cntr_reg : unsigned(24 downto 0) := (others => '0');
signal update_box   : std_logic;
signal pixel_in_box : std_logic;

------------------------------------------------------
--  Paddle signals
------------------------------------------------------
signal paddle_l_y        : unsigned(11 downto 0) := x"0E0";
signal paddle_r_y        : unsigned(11 downto 0) := x"0E0";
signal paddle_cnt        : unsigned(15 downto 0) := (others => '0');
signal paddle_tick       : std_logic;
signal pixel_in_paddle_l : std_logic;
signal pixel_in_paddle_r : std_logic;

------------------------------------------------------
--  Score
------------------------------------------------------
signal score_l   : unsigned(2 downto 0) := (others => '0');
signal score_r   : unsigned(2 downto 0) := (others => '0');
signal game_over : std_logic := '0';

begin

------------------------------------------------------
--  Clock: 100 MHz -> 25 MHz
------------------------------------------------------
clk_div_inst : clk_wiz_0
    port map (
        CLK_IN1  => CLK_I,
        CLK_OUT1 => pxl_clk);

------------------------------------------------------
--  UART: two-FF synchroniser
------------------------------------------------------
process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        uart_rx_s0 <= uart_rx;
        uart_rx_s  <= uart_rx_s0;
    end if;
end process;

------------------------------------------------------
--  UART RX state machine (8N1, 115200 baud)
--
--  IDLE  : waits for start bit (line goes low)
--  START : waits half bit period to centre on bit 0
--  DATA  : samples 8 bits LSB first
--  STOP  : checks stop bit, fires uart_valid for 1 clock
------------------------------------------------------
process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        uart_valid <= '0'; 

        case uart_state is

            when IDLE =>
                if uart_rx_s = '0' then
                    uart_baud  <= to_unsigned(UART_CLK_DIV/2, 9);
                    uart_bits  <= (others => '0');
                    uart_shreg <= (others => '0');
                    uart_state <= START;
                end if;

            when START =>
                if uart_baud = 0 then
                    if uart_rx_s = '0' then
                        uart_baud  <= to_unsigned(UART_CLK_DIV - 1, 9);
                        uart_state <= DATA;
                    else
                        uart_state <= IDLE;  -- glitch, ignore
                    end if;
                else
                    uart_baud <= uart_baud - 1;
                end if;

            when DATA =>
                if uart_baud = 0 then
                    uart_shreg <= uart_rx_s & uart_shreg(7 downto 1);
                    uart_baud  <= to_unsigned(UART_CLK_DIV - 1, 9);
                    if uart_bits = 7 then
                        uart_state <= STOP;
                    else
                        uart_bits <= uart_bits + 1;
                    end if;
                else
                    uart_baud <= uart_baud - 1;
                end if;

            when STOP =>
                if uart_baud = 0 then
                    if uart_rx_s = '1' then
                        uart_data  <= uart_shreg;
                        uart_valid <= '1';
                    end if;
                    uart_state <= IDLE;
                else
                    uart_baud <= uart_baud - 1;
                end if;

        end case;
    end if;
end process;

------------------------------------------------------
--  UART command decoder with timeout latch
--
--  WHY THE LATCH IS NEEDED:
--    paddle_tick fires every 2ms (50000 clocks).
--    Without the latch, uart_btn would be set for only
--    1 clock (40ns) per byte -- paddle_tick would almost
--    never see it. With the latch, uart_btn stays set
--    until the timeout expires.
--
--  HOW THE TIMEOUT WORKS:
--    Python sends one byte every 10ms while key is held.
--    Each byte resets uart_timeout to 0.
--    If no byte arrives for 20ms (500000 clocks) the
--    timeout fires and clears uart_btn -> paddle stops.
--
--  Key held  : bytes every 10ms -> timeout never reaches
--              500000 -> uart_btn stays set -> paddle moves
--  Key release: bytes stop -> timeout counts to 500000
--              -> uart_btn cleared -> paddle stops
------------------------------------------------------
process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        uart_rst <= '0';

        if uart_valid = '1' then
            uart_timeout <= (others => '0');

            if uart_data = x"FF" then
                -- Reset command
                uart_btn <= "0000";
                uart_rst <= '1';
            else
                -- Bitmask: each bit is a button directly
                -- bit3=left up, bit2=left down, bit1=right up, bit0=right down
                uart_btn <= uart_data(3 downto 0);
            end if;

        else
            if uart_timeout = to_unsigned(500000, 20) then
                uart_btn <= "0000";
            else
                uart_timeout <= uart_timeout + 1;
            end if;
        end if;

    end if;
end process;
-- Merge physical buttons and UART virtual buttons
-- Both control methods work simultaneously
btn_all <= btn or uart_btn;

------------------------------------------------------
--  Pixel-in-paddle / pixel-in-box
------------------------------------------------------
pixel_in_paddle_l <= '1' when (
    (h_cntr_reg >= to_unsigned(PADDLE_L_X, 12)) and
    (h_cntr_reg <  to_unsigned(PADDLE_L_X + PADDLE_WIDTH, 12)) and
    (v_cntr_reg >= paddle_l_y) and
    (v_cntr_reg <  paddle_l_y + to_unsigned(PADDLE_HEIGHT, 12))
) else '0';

pixel_in_paddle_r <= '1' when (
    (h_cntr_reg >= to_unsigned(PADDLE_R_X, 12)) and
    (h_cntr_reg <  to_unsigned(PADDLE_R_X + PADDLE_WIDTH, 12)) and
    (v_cntr_reg >= paddle_r_y) and
    (v_cntr_reg <  paddle_r_y + to_unsigned(PADDLE_HEIGHT, 12))
) else '0';

pixel_in_box <= '1' when (
    (h_cntr_reg >= box_x_reg) and
    (h_cntr_reg <  box_x_reg + to_unsigned(BOX_WIDTH, 12)) and
    (v_cntr_reg >= box_y_reg) and
    (v_cntr_reg <  box_y_reg + to_unsigned(BOX_WIDTH, 12))
) else '0';

------------------------------------------------------
--  Colour output
--    Ball    RED   (R=1 G=0 B=0)
--    Paddles WHITE (R=1 G=1 B=1)
--    BG      BLACK (R=0 G=0 B=0)
------------------------------------------------------
vga_red <= (others => '1') when (active = '1' and pixel_in_box = '1') else
           (others => '1') when (active = '1' and (pixel_in_paddle_l = '1' or pixel_in_paddle_r = '1')) else
           (others => '0');

vga_green <= (others => '0') when (active = '1' and pixel_in_box = '1') else
             (others => '1') when (active = '1' and (pixel_in_paddle_l = '1' or pixel_in_paddle_r = '1')) else
             (others => '0');

vga_blue <= (others => '0') when (active = '1' and pixel_in_box = '1') else
            (others => '1') when (active = '1' and (pixel_in_paddle_l = '1' or pixel_in_paddle_r = '1')) else
            (others => '0');

------------------------------------------------------
--  Game logic (ball + scoring)
------------------------------------------------------
process(pxl_clk)
    variable nx : unsigned(11 downto 0);
    variable ny : unsigned(11 downto 0);
begin
    if rising_edge(pxl_clk) then

        if uart_rst = '1' then
            score_l   <= (others => '0');
            score_r   <= (others => '0');
            game_over <= '0';
            box_x_reg <= BOX_X_INIT;
            box_y_reg <= BOX_Y_INIT;
            box_x_dir <= '1';
            box_y_dir <= '1';

        elsif update_box = '1' then
            nx := box_x_reg;
            ny := box_y_reg;

            if box_x_dir = '1' then nx := nx + 1; else nx := nx - 1; end if;
            if box_y_dir = '1' then ny := ny + 1; else ny := ny - 1; end if;

            -- Paddle collisions
            if (box_x_reg <= to_unsigned(PADDLE_L_X + PADDLE_WIDTH, 12)) and
               (box_y_reg + to_unsigned(BOX_WIDTH, 12) >= paddle_l_y) and
               (box_y_reg <= paddle_l_y + to_unsigned(PADDLE_HEIGHT, 12)) then
                box_x_dir <= '1';
            elsif (box_x_reg + to_unsigned(BOX_WIDTH, 12) >= to_unsigned(PADDLE_R_X, 12)) and
                  (box_y_reg + to_unsigned(BOX_WIDTH, 12) >= paddle_r_y) and
                  (box_y_reg <= paddle_r_y + to_unsigned(PADDLE_HEIGHT, 12)) then
                box_x_dir <= '0';
            end if;

            -- Scoring
            if nx >= to_unsigned(BOX_X_MAX, 12) then
                if game_over = '0' then
                    if score_l = "011" then
                        score_l <= score_l + 1; game_over <= '1';
                    else
                        score_l <= score_l + 1;
                    end if;
                end if;
                nx := BOX_X_INIT; ny := BOX_Y_INIT;
                box_x_dir <= '1'; box_y_dir <= '1';

            elsif nx <= to_unsigned(BOX_X_MIN, 12) then
                if game_over = '0' then
                    if score_r = "011" then
                        score_r <= score_r + 1; game_over <= '1';
                    else
                        score_r <= score_r + 1;
                    end if;
                end if;
                nx := BOX_X_INIT; ny := BOX_Y_INIT;
                box_x_dir <= '0'; box_y_dir <= '1';

            elsif ny >= to_unsigned(BOX_Y_MAX, 12) then
                box_y_dir <= '0';
            elsif ny <= to_unsigned(BOX_Y_MIN, 12) then
                box_y_dir <= '1';
            end if;

            box_x_reg <= nx;
            box_y_reg <= ny;
        end if;
    end if;
end process;

-- Ball clock divider
process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        if box_cntr_reg = (BOX_CLK_DIV - 1) then
            box_cntr_reg <= (others => '0');
        else
            box_cntr_reg <= box_cntr_reg + 1;
        end if;
    end if;
end process;

update_box <= '1' when (box_cntr_reg = (BOX_CLK_DIV - 1)) and (game_over = '0') else '0';

------------------------------------------------------
--  Left paddle  
------------------------------------------------------
process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        if paddle_tick = '1' then
            if btn_all(3) = '1' and paddle_l_y > to_unsigned(PADDLE_Y_MIN, 12) then
                paddle_l_y <= paddle_l_y - 1;
            elsif btn_all(2) = '1' and paddle_l_y < to_unsigned(PADDLE_Y_MAX, 12) then
                paddle_l_y <= paddle_l_y + 1;
            end if;
        end if;
    end if;
end process;

------------------------------------------------------
--  Right paddle  
------------------------------------------------------
process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        if paddle_tick = '1' then
            if btn_all(1) = '1' and paddle_r_y > to_unsigned(PADDLE_Y_MIN, 12) then
                paddle_r_y <= paddle_r_y - 1;
            elsif btn_all(0) = '1' and paddle_r_y < to_unsigned(PADDLE_Y_MAX, 12) then
                paddle_r_y <= paddle_r_y + 1;
            end if;
        end if;
    end if;
end process;

-- Paddle clock divider
process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        if paddle_cnt = (PADDLE_CLK_DIV - 1) then
            paddle_cnt <= (others => '0');
        else
            paddle_cnt <= paddle_cnt + 1;
        end if;
    end if;
end process;

paddle_tick <= '1' when paddle_cnt = (PADDLE_CLK_DIV - 1) else '0';

------------------------------------------------------
--  LED assignments
------------------------------------------------------
led0_b <= score_r(0) when game_over = '0' else '0';
led1_b <= score_r(1) when game_over = '0' else '0';
led2_r <= score_l(0) when game_over = '0' else '0';
led3_r <= score_l(1) when game_over = '0' else '0';

led3_g <= '1' when (game_over = '1' and score_l > score_r) else '0';
led2_g <= '1' when (game_over = '1' and score_l > score_r) else '0';
led0_g <= '1' when (game_over = '1' and score_r > score_l) else '0';
led1_g <= '1' when (game_over = '1' and score_r > score_l) else '0';

------------------------------------------------------
--  Sync generation
------------------------------------------------------
process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        if h_cntr_reg = (H_MAX - 1) then
            h_cntr_reg <= (others => '0');
        else
            h_cntr_reg <= h_cntr_reg + 1;
        end if;
    end if;
end process;

process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        if (h_cntr_reg = (H_MAX - 1)) and (v_cntr_reg = (V_MAX - 1)) then
            v_cntr_reg <= (others => '0');
        elsif h_cntr_reg = (H_MAX - 1) then
            v_cntr_reg <= v_cntr_reg + 1;
        end if;
    end if;
end process;

process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        if (h_cntr_reg >= (H_FP + FRAME_WIDTH - 1)) and
           (h_cntr_reg <  (H_FP + FRAME_WIDTH + H_PW - 1)) then
            h_sync_reg <= H_POL;
        else
            h_sync_reg <= not(H_POL);
        end if;
    end if;
end process;

process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        if (v_cntr_reg >= (V_FP + FRAME_HEIGHT - 1)) and
           (v_cntr_reg <  (V_FP + FRAME_HEIGHT + V_PW - 1)) then
            v_sync_reg <= V_POL;
        else
            v_sync_reg <= not(V_POL);
        end if;
    end if;
end process;

active <= '1' when (h_cntr_reg < FRAME_WIDTH) and (v_cntr_reg < FRAME_HEIGHT) else '0';

-- Pipeline delay
process(pxl_clk)
begin
    if rising_edge(pxl_clk) then
        v_sync_dly_reg <= v_sync_reg;
        h_sync_dly_reg <= h_sync_reg;
        vga_red_reg    <= vga_red;
        vga_green_reg  <= vga_green;
        vga_blue_reg   <= vga_blue;
    end if;
end process;

VGA_HS_O <= h_sync_dly_reg;
VGA_VS_O <= v_sync_dly_reg;
VGA_R    <= vga_red_reg;
VGA_G    <= vga_green_reg;
VGA_B    <= vga_blue_reg;

end Behavioral;