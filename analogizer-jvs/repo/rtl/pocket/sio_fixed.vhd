-- sio1-regs (SIO-22): SIO1 registers read back as on the PS1 (register logic from PSX_MiSTer rtl/sio.vhd, Robert Peip, GPL-2.0).
-- SPDX-License-Identifier: GPL-2.0-only
-- Fit-limited Pocket builds: PSX_MiSTer sio with its registers fixed at their
-- reset values (STAT 5, MODE 0, CTRL 0, BAUD 0xDC). Reads keep MiSTer's
-- timing and address decode; writes are ignored. MiSTer's SIO has no serial
-- link or IRQ, and FFVII never touches it (docs/ffvii-hardware-census.md),
-- so only a game that writes then reads back an SIO register sees a change.
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity sio is
   port
   (
      clk1x                : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;

      bus_addr             : in  unsigned(3 downto 0);
      bus_dataWrite        : in  std_logic_vector(31 downto 0);
      bus_read             : in  std_logic;
      bus_write            : in  std_logic;
      bus_writeMask        : in  std_logic_vector(3 downto 0);
      bus_dataRead         : out std_logic_vector(31 downto 0);

      loading_savestate    : in  std_logic;
      SS_reset             : in  std_logic;
      SS_DataWrite         : in  std_logic_vector(31 downto 0);
      SS_Adr               : in  unsigned(2 downto 0);
      SS_wren              : in  std_logic;
      SS_rden              : in  std_logic;
      SS_DataRead          : out std_logic_vector(31 downto 0)
   );
end entity;

architecture regs of sio is
   -- sio1-regs: PSX_MiSTer sio.vhd's register file (Robert Peip) without its save-state port (the Pocket's own save
   -- engine does not capture SIO1) and with STAT fixed at its only value (5: TX ready, TX done). MODE keeps bits 7-0;
   -- CTRL keeps bits 12-7, 5 and 3-0 (MiSTer's write mask); a CTRL write with bit 6 resets MODE/CTRL/BAUD.
   signal SIO_MODE : std_logic_vector( 7 downto 0) := x"00";
   signal SIO_CTRL : std_logic_vector(15 downto 0) := x"0000";
   signal SIO_BAUD : std_logic_vector(15 downto 0) := x"00DC";
begin

   SS_DataRead <= (others => '0');

   process (clk1x)
   begin
      if (rising_edge(clk1x)) then
         if (reset = '1' and loading_savestate = '0') then
            SIO_MODE <= x"00";
            SIO_CTRL <= x"0000";
            SIO_BAUD <= x"00DC";
         elsif (ce = '1') then
            bus_dataRead <= (others => '0');
            if (bus_read = '1') then
               case (bus_addr(3 downto 1) & '0') is
                  when x"4" => bus_dataRead <= x"00000005";
                  when x"8" => bus_dataRead <= SIO_CTRL & x"00" & SIO_MODE;
                  when x"A" => bus_dataRead <= x"0000" & SIO_CTRL;
                  when x"E" => bus_dataRead <= x"0000" & SIO_BAUD;
                  when others => bus_dataRead <= (others => '1');
               end case;
            end if;
            if (bus_write = '1') then
               case (bus_addr(3 downto 0)) is
                  when x"8" =>
                     if (bus_writeMask(1 downto 0) /= "00") then
                        SIO_MODE <= bus_dataWrite(7 downto 0);
                     elsif (bus_writeMask(3 downto 2) /= "00") then
                        SIO_CTRL <= "000" & bus_dataWrite(28 downto 23) & "0" & bus_dataWrite(21) & "0" & bus_dataWrite(19 downto 16);
                        if (bus_dataWrite(22) = '1') then -- reset
                           SIO_MODE <= x"00";
                           SIO_CTRL <= x"0000";
                           SIO_BAUD <= x"00DC";
                        end if;
                     end if;
                  when x"C" =>
                     if (bus_writeMask(3 downto 2) /= "00") then
                        SIO_BAUD <= bus_dataWrite(31 downto 16);
                     end if;
                  when others => null;
               end case;
            end if;
         end if;
      end if;
   end process;

end architecture;
