library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 
use STD.textio.all;

use work.pGTE.all;

entity gte is
   port 
   (
      clk1x                : in  std_logic;
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      
      WIDESCREEN           : in  std_logic_vector(1 downto 0);
      TURBO                : in  std_logic;
      
      gte_busy             : out std_logic;
      gte_readAddr         : in  unsigned(5 downto 0);
      gte_readData         : out unsigned(31 downto 0);
      gte_readEna          : in  std_logic;
      gte_writeAddr_in     : in  unsigned(5 downto 0);
      gte_writeData_in     : in  unsigned(31 downto 0);
      gte_writeEna_in      : in  std_logic; 
      gte_cmdData          : in  unsigned(31 downto 0);
      gte_cmdEna           : in  std_logic;
      
      loading_savestate    : in  std_logic;
      SS_reset             : in  std_logic;
      SS_DataWrite         : in  std_logic_vector(31 downto 0);
      SS_Adr               : in  unsigned(5 downto 0);
      SS_wren              : in  std_logic;
      SS_rden              : in  std_logic;
      SS_DataRead          : out std_logic_vector(31 downto 0);
      SS_idle              : out std_logic;
      
      debug_firstGTE       : out std_logic
   );
end entity;

architecture pocket_candidate of gte is
    component psx_laxer_mister_adapter is
        port (
            clk2x, clk2xIndex, ce, reset : in std_logic;
            gte_busy : out std_logic;
            gte_readAddr : in std_logic_vector(5 downto 0);
            gte_readData : out std_logic_vector(31 downto 0);
            gte_readEna : in std_logic;
            gte_writeAddr_in : in std_logic_vector(5 downto 0);
            gte_writeData_in : in std_logic_vector(31 downto 0);
            gte_writeEna_in : in std_logic;
            gte_cmdData : in std_logic_vector(31 downto 0);
            gte_cmdEna : in std_logic
        );
    end component;
    signal read_data : std_logic_vector(31 downto 0);
    signal busy, first_seen : std_logic;
begin
    engine : psx_laxer_mister_adapter port map (
        clk2x=>clk2x, clk2xIndex=>clk2xIndex, ce=>ce, reset=>reset,
        gte_busy=>busy, gte_readAddr=>std_logic_vector(gte_readAddr),
        gte_readData=>read_data, gte_readEna=>gte_readEna,
        gte_writeAddr_in=>std_logic_vector(gte_writeAddr_in),
        gte_writeData_in=>std_logic_vector(gte_writeData_in), gte_writeEna_in=>gte_writeEna_in,
        gte_cmdData=>std_logic_vector(gte_cmdData), gte_cmdEna=>gte_cmdEna
    );
    gte_readData <= unsigned(read_data);
    gte_busy <= busy;
    SS_DataRead <= (others=>'0');
    process(clk1x) begin
        if rising_edge(clk1x) then
            SS_idle <= '0';
            if busy='0' and gte_cmdEna='0' and gte_readEna='0' and gte_writeEna_in='0' then
                SS_idle <= '1';
            end if;
        end if;
    end process;
    process(clk2x) begin
        if rising_edge(clk2x) then
            if reset='1' then
                first_seen <= '0';
                debug_firstGTE <= '0';
            elsif ce='1' and clk2xIndex='1' and gte_cmdEna='1' and busy='0' then
                if first_seen='0' then debug_firstGTE <= '1'; end if;
                first_seen <= '1';
            end if;
        end if;
    end process;
    -- synthesis translate_off
    assert loading_savestate='0' and SS_wren='0' and SS_rden='0'
        report "Candidate GTE does not implement savestate transfers" severity failure;
    assert WIDESCREEN="00" and TURBO='0'
        report "Candidate GTE requires normal geometry and timing modes" severity failure;
    -- synthesis translate_on
end architecture;
