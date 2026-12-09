-- SPDX-License-Identifier: GPL-2.0-only
-- Fixed coefficient products sampled on the original Cr/Cb capture edges.
-- mdec-ps1-exact: the green fields follow kuba-j's MiSTer PSX commit 1e6494c (after psyz by Xeeynamo and the
-- emu-russia MDEC die analysis): Cr (-183 Cr) >> 5 and Cb (-88 Cb) >> 3, 22 bits wide.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library altera_mf;
use altera_mf.altera_mf_components.all;
entity psx_mdec_chroma_rom is
   port(clk,cr_enable,cb_enable: in std_logic;
        address: in std_logic_vector(7 downto 0);
        cr_q: out std_logic_vector(22 downto 0);
        cb_q: out std_logic_vector(21 downto 0));   -- mdec-ps1-exact
end entity;
architecture rtl of psx_mdec_chroma_rom is
   signal cr, cb : std_logic_vector(19 downto 0);
   signal cr_addr, cb_addr : std_logic_vector(8 downto 0);
   signal cr_sign, cb_sign : std_logic;
   signal cb_bit8 : std_logic := '0';
begin
   cr_addr <= '0' & address;
   cb_addr <= '1' & address;
   chroma: altsyncram generic map(
      operation_mode => "BIDIR_DUAL_PORT",
      width_a => 20, widthad_a => 9, numwords_a => 512,
      width_b => 20, widthad_b => 9, numwords_b => 512,
      address_reg_b => "CLOCK1",
      outdata_reg_a => "UNREGISTERED", outdata_reg_b => "UNREGISTERED",
      clock_enable_input_a => "NORMAL", clock_enable_input_b => "NORMAL",
      clock_enable_output_a => "BYPASS", clock_enable_output_b => "BYPASS",
      ram_block_type => "M10K", intended_device_family => "Cyclone V",
      init_file => "psx_mdec_chroma_cr.mif")
      port map(clock0 => clk, clock1 => clk, clocken0 => cr_enable, clocken1 => cb_enable,
               address_a => cr_addr, address_b => cb_addr,
               wren_a => '0', wren_b => '0', q_a => cr, q_b => cb);

   -- When the red/blue term is nonnegative, the negative green
   -- contribution always sets one of these upper bits. Zero sets neither.
   cr_sign <= '1' when cr(19) = '0' and (cr(9) or cr(8)) = '1' else '0';
   cb_sign <= '1' when cb(19) = '0' and (cb(10) or cb(9)) = '1' else '0';

   -- The blue product's bit 8 changes at these two addresses in each sign range.
   process(clk)
   begin
      if rising_edge(clk) and cb_enable = '1' then
         if (unsigned(address) >= 16#49# and address(7) = '0') or unsigned(address) >= 16#B8# then
            cb_bit8 <= '1';
         else
            cb_bit8 <= '0';
         end if;
      end if;
   end process;
   cr_q <= cr(19 downto 10) & cr_sign & cr_sign & cr_sign & cr(9 downto 0);
   cb_q <= cb(19) & cb_bit8 & cb(18 downto 11) & cb_sign & cb(10 downto 0);
end architecture;
