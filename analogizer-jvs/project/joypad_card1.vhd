library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 

use STD.textio.all;
use work.pJoypad.all;

entity joypad is
   port 
   (
      clk1x                : in  std_logic;
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;

      isPal                : in  std_logic; -- passed through for GunCon
      
      DSAltSwitchMode      : in  std_logic;
      joypad1              : in  joypad_t;
      joypad2              : in  joypad_t;
      joypad3              : in  joypad_t;
      joypad4              : in  joypad_t;
      multitap             : in  std_logic;
      multitapDigital      : in  std_logic;
      multitapAnalog       : in  std_logic;
      neGconRumble         : in  std_logic;
      joypad1_rumble       : out std_logic_vector(15 downto 0) := (others => '0');
      joypad2_rumble       : out std_logic_vector(15 downto 0) := (others => '0');
      joypad3_rumble       : out std_logic_vector(15 downto 0) := (others => '0');
      joypad4_rumble       : out std_logic_vector(15 downto 0) := (others => '0');
      padMode              : out std_logic_vector(1 downto 0);

      memcard1_available   : in  std_logic;
      memcard2_available   : in  std_logic;
      
      irqRequest           : out std_logic := '0';
      
      MouseEvent           : in  std_logic;
      MouseLeft            : in  std_logic;
      MouseRight           : in  std_logic;
      MouseX               : in  signed(8 downto 0);
      MouseY               : in  signed(8 downto 0);
      Gun1X                : in  unsigned(7 downto 0);
      Gun2X                : in  unsigned(7 downto 0);
      Gun1Y_scanlines      : in  unsigned(8 downto 0);
      Gun2Y_scanlines      : in  unsigned(8 downto 0);
      Gun1AimOffscreen     : in  std_logic;
      Gun2AimOffscreen     : in  std_logic;
      JustifierIrqEnable   : out std_logic_vector(1 downto 0);

      snacPort1_in         : in  std_logic;
      snacPort2_in         : in  std_logic;		
      actionNextSnac       : in  std_logic;
      receiveValidSnac     : in  std_logic;
      ackSnac              : in  std_logic;
      snacMC               : in  std_logic;
      receiveBufferSnac    : in  std_logic_vector(7 downto 0);
      transmitValueSnac    : out std_logic_vector(7 downto 0);		
      selectedPort1Snac    : out std_logic;
      selectedPort2Snac    : out std_logic;
      clk9Snac             : out std_logic;
      beginTransferSnac    : out std_logic;

      mem1_request         : out std_logic;
      mem1_BURSTCNT        : out std_logic_vector(7 downto 0) := (others => '0'); 
      mem1_ADDR            : out std_logic_vector(19 downto 0) := (others => '0');                       
      mem1_DIN             : out std_logic_vector(63 downto 0) := (others => '0');
      mem1_BE              : out std_logic_vector(7 downto 0) := (others => '0'); 
      mem1_WE              : out std_logic;
      mem1_RD              : out std_logic;
      mem1_ack             : in  std_logic;      
      
      mem2_request         : out std_logic;
      mem2_BURSTCNT        : out std_logic_vector(7 downto 0) := (others => '0'); 
      mem2_ADDR            : out std_logic_vector(19 downto 0) := (others => '0');                       
      mem2_DIN             : out std_logic_vector(63 downto 0) := (others => '0');
      mem2_BE              : out std_logic_vector(7 downto 0) := (others => '0'); 
      mem2_WE              : out std_logic;
      mem2_RD              : out std_logic;
      mem2_ack             : in  std_logic;
      
      mem_DOUT             : in  std_logic_vector(63 downto 0);
      mem_DOUT_READY       : in  std_logic;      
      
      bus_addr             : in  unsigned(3 downto 0); 
      bus_dataWrite        : in  std_logic_vector(31 downto 0);
      bus_read             : in  std_logic;
      bus_write            : in  std_logic;
      bus_writeMask        : in  std_logic_vector(3 downto 0);
      bus_dataRead         : out std_logic_vector(31 downto 0);
                           
      SS_reset             : in  std_logic;
      SS_DataWrite         : in  std_logic_vector(31 downto 0);
      SS_Adr               : in  unsigned(2 downto 0);
      SS_wren              : in  std_logic;
      SS_rden              : in  std_logic;
      SS_DataRead          : out std_logic_vector(31 downto 0);
      SS_idle              : out std_logic
   );
end entity;

architecture arch of joypad is

   signal receiveFilled       : std_logic;
      
   signal JOY_STAT            : std_logic_vector(31 downto 0);
   signal JOY_STAT_ACK        : std_logic;
   signal transmitFilled      : std_logic;
   signal transmitBuffer      : std_logic_vector(7 downto 0);
   signal transmitValue       : std_logic_vector(7 downto 0);
      
   signal transmitting        : std_logic;
   signal waitAck             : std_logic;
      
   signal baudCnt             : unsigned(20 downto 0) := (others => '0');
   signal zeroBaudFrame       : std_logic := '0';
   -- Keep at least four clocks on the existing ACK timer at slow baud rates.
   constant MAX_RX_TAIL       : natural := 496;
   signal rxTail              : natural range 0 to MAX_RX_TAIL := 0;
   signal byteIdx             : unsigned(1 downto 0) := "00";   -- sio-ack-bytes: bytes started since select
   signal zeroBaudLength      : std_logic_vector(1 downto 0) := "00";
   signal cancelZeroBaud      : std_logic;
   -- Allow completion before the first guest RX poll with BAUD=0. This
   -- is a short internal frame, with no byte delivered to pad or card.
   constant ZERO_BAUD_TICKS   : natural := 8;
      
   signal JOY_MODE            : std_logic_vector(15 downto 0);
   signal JOY_CTRL            : std_logic_vector(15 downto 0);
   signal JOY_BAUD            : std_logic_vector(15 downto 0);
   signal JOY_CTRL_13_1       : std_logic;
   signal baudTimer           : unsigned(20 downto 0) := (others => '0');   -- sio-baud-timer
   signal baudLoadCur         : unsigned(20 downto 0);
   signal baudReload          : std_logic := '0';
      
   signal beginTransfer       : std_logic := '0';
   signal beginTransferdelayed: std_logic := '0';	
   signal actionNext          : std_logic := '0';
   signal actionNextPad       : std_logic := '0';
      
   -- snac
   signal snacPort1           : std_logic := '0';
   signal snacPort2           : std_logic := '0';
   signal oldselectedPort1Snac: std_logic := '0';
   signal oldselectedPort2Snac: std_logic := '0';
   signal SelectedPort1SnacEN : std_logic := '0';
   signal SelectedPort2SnacEN : std_logic := '0';	
   signal bitPendingSnac      : std_logic := '0';	
   signal delayEnableSnac     : std_logic;
   signal beginTransferdelayedSnac : std_logic := '0';
   signal initialDelaySnac    : unsigned(7 downto 0) := (others => '0');
	
   signal baudCntSnac         : unsigned(20 downto 0) := (others => '0');
   signal bitCntSnac          : unsigned(4 downto 0)  := (others => '0');
   signal actionNextCombine   : std_logic := '0';
   signal snacMCEN            : std_logic := '0';
   signal snacMCl             : std_logic := '0';   -- az-snac-cardonly
   signal cardOnly1, cardOnly2, cardOnly : std_logic;
   signal firstByteSnac       : std_logic := '0';
   signal cardFirst           : std_logic;	
      
   -- devices  
   signal isActivePad         : std_logic;
   signal isActiveMem1        : std_logic;
   signal isActiveMem2        : std_logic;
      
   signal selectedPort1       : std_logic;
   signal selectedPort2       : std_logic;
   signal selectedPort        : std_logic;
      
   signal portNr              : integer range 0 to 1;
      
   signal ack                 : std_logic;
   signal ackPad              : std_logic;
   signal ackMem1             : std_logic;
   signal ackLongMem1         : std_logic;
   signal cardLongAckPending  : std_logic := '0';
   signal cardLongAckCancel   : std_logic;
   -- 31,980 clocks from JOY_DATA at baud 0x88 in the Sony reference.
   -- The byte and SIO handoff take 1,092 clocks in this implementation.
   constant CARD_READ_ACK_DELAY : natural := 30888;
   signal ackMem2             : std_logic;
   
   signal receiveBuffer       : std_logic_vector(7 downto 0);
   signal receiveBufferPad    : std_logic_vector(7 downto 0);
   signal receiveBufferMem1   : std_logic_vector(7 downto 0);
   signal receiveBufferMem2   : std_logic_vector(7 downto 0);
   
   signal receiveValid        : std_logic;
   signal receiveValidPad     : std_logic;
   signal receiveValidMem1    : std_logic;
   signal receiveValidMem2    : std_logic;

   signal GunX                : unsigned(7 downto 0);
   signal GunY_scanlines      : unsigned(8 downto 0);
   signal GunAimOffscreen     : std_logic;

   -- savestates
   type t_ssarray is array(0 to 7) of std_logic_vector(31 downto 0);
   signal ss_in  : t_ssarray := (others => (others => '0'));  
   signal ss_out : t_ssarray := (others => (others => '0'));  
  
begin 

   JOY_STAT( 0) <= not transmitFilled;
   JOY_STAT( 1) <= receiveFilled;
   JOY_STAT( 2) <= (not transmitFilled) and (not transmitting);
   JOY_STAT( 3) <= '0'; -- RX parity error
   JOY_STAT( 4) <= '0'; -- unknown
   JOY_STAT( 5) <= '0'; -- unknown
   JOY_STAT( 6) <= '0'; -- unknown
   JOY_STAT( 7) <= JOY_STAT_ACK;
   JOY_STAT( 8) <= '0'; -- unknown
   JOY_STAT( 9) <= irqRequest;
   JOY_STAT(10) <= '0'; -- unknown
   JOY_STAT(31 downto 11) <= std_logic_vector(baudTimer);   -- sio-baud-timer (SIO-06)

   ss_out(0)(20 downto 0)  <= std_logic_vector(baudCnt);  
   ss_out(1)(15 downto 0)  <= JOY_STAT(15 downto 0);    
   ss_out(1)(31 downto 16) <= JOY_MODE; 
   ss_out(2)(15 downto  0) <= JOY_CTRL;      
   ss_out(2)(31 downto 16) <= JOY_BAUD;   
   ss_out(3)( 7 downto  0) <= transmitBuffer;
   ss_out(3)(15 downto  8) <= transmitValue;
   ss_out(3)(23 downto 16) <= receiveBuffer;   
   ss_out(3)(25 downto 24) <= std_logic_vector(byteIdx);
   --ss_out(3)(31 downto 24) <= std_logic_vector(to_unsigned(activeDevice, 8));    
   --ss_out(4)(15 downto 8)  <= std_logic_vector(to_unsigned(tcontrollerState'POS(controllerState), 8));       
   ss_out(4)(19)           <= receiveFilled; 
   ss_out(4)(20)           <= zeroBaudFrame;
   ss_out(4)(22 downto 21) <= zeroBaudLength;
   ss_out(4)(31 downto 23) <= std_logic_vector(to_unsigned(rxTail, 9));
   ss_out(4)(16)           <= transmitFilled;
   ss_out(4)(17)           <= transmitting;  
   ss_out(4)(18)           <= waitAck;        

   process (clk1x)
      variable tailClocks : unsigned(8 downto 0);
      variable ackDelay : unsigned(14 downto 0);
      variable baud5 : unsigned(10 downto 0);
   begin
      if rising_edge(clk1x) then
      
         if (reset = '1') then
         
            baudCnt         <= unsigned(ss_in(0)(20 downto 0));
            irqRequest      <= ss_in(1)(9);
            receiveFilled   <= ss_in(4)(19);
            JOY_STAT_ACK    <= ss_in(1)(7);
            transmitFilled  <= ss_in(4)(16);
            transmitting    <= ss_in(4)(17);
            waitAck         <= ss_in(4)(18);
            zeroBaudFrame   <= ss_in(4)(20);
            zeroBaudLength  <= ss_in(4)(22 downto 21);
            rxTail          <= 0;
            if ss_in(4)(17) = '1' and unsigned(ss_in(4)(31 downto 23)) <= MAX_RX_TAIL then
               rxTail <= to_integer(unsigned(ss_in(4)(31 downto 23)));
            end if;
            cardLongAckPending <= '0';
            JOY_MODE        <= ss_in(1)(31 downto 16);
            JOY_CTRL        <= ss_in(2)(15 downto  0);
            JOY_BAUD        <= ss_in(2)(31 downto 16);
            
            transmitBuffer  <= ss_in(3)(7 downto 0);
            transmitValue   <= ss_in(3)(15 downto 8);
            receiveBuffer   <= ss_in(3)(23 downto 16);
            byteIdx         <= unsigned(ss_in(3)(25 downto 24));
            --activeDevice    <= to_integer(unsigned(ss_in(3)(31 downto 24)));
            --controllerState <= tcontrollerState'VAL(to_integer(unsigned(ss_in(4)(15 downto 8))));
            
            beginTransfer   <= '0';
            actionNext      <= '0';
            
         elsif (ce = '1') then
         
            bus_dataRead <= (others => '0');

            beginTransfer <= '0';
            beginTransferdelayed <= beginTransfer;--delayed 1 cycle for snac virtual MC R/Ws				

            -- bus read
            if (bus_read = '1') then
               case (bus_addr(3 downto 1) & '0') is
                  when x"0" =>
                     if (receiveFilled = '1') then
                        receiveFilled <= '0';
                        bus_dataRead  <= receiveBuffer & receiveBuffer & receiveBuffer & receiveBuffer;
                     else
                        bus_dataRead  <= (others => '1');
                     end if;
                     
                  when x"2" =>
                     bus_dataRead  <= x"0000" & receiveBuffer & receiveBuffer;
                     
                  when x"4" =>
                     bus_dataRead <= JOY_STAT;
                     -- hack for emulated pad/memcards -> usually should have about 100 cycles of ack time instead of resetting it here.
                     -- Currently there is no reason to emulate that, as it only costs ressources and emulated pads/memcards are working fine.
                     JOY_STAT_ACK <= '0';
                     
                  when x"8" =>
                     bus_dataRead <= JOY_CTRL & JOY_MODE;
                     
                  when x"A" =>
                     bus_dataRead <= x"0000" & JOY_CTRL;                  
                     
                  when x"E" =>
                     bus_dataRead <= x"0000" & JOY_BAUD;
                     
                  when others => 
                     bus_dataRead <= x"0000CBAD";
               end case;
            end if;

            -- bus write
            if (bus_write = '1') then
               case (bus_addr(3 downto 0)) is
                  when x"0" =>
                     transmitFilled <= '1';
                     transmitBuffer <= bus_dataWrite(7 downto 0);
                     if (transmitting = '0' and waitAck = '0' and JOY_CTRL(1 downto 0) = "11") then
                        beginTransfer <= '1';
                     end if;
                     
                  when x"8" =>
                     if (bus_writeMask(1 downto 0) /= "00") then
                        JOY_MODE <= "0000000" & bus_dataWrite(8) & "00" & bus_dataWrite(5 downto 0);
                     elsif (bus_writeMask(3 downto 2) /= "00") then
                        JOY_CTRL <= "00" & bus_dataWrite(29 downto 23) & "0" & bus_dataWrite(21) & "0" & bus_dataWrite(19 downto 16);
                        if (bus_dataWrite(22) = '1' or bus_dataWrite(29) /= JOY_CTRL(13) or bus_dataWrite(17 downto 16) /= "11") then
                           byteIdx <= "00";   -- sio-ack-bytes: a new selection starts at byte 0
                        end if;
                        
                        if (bus_dataWrite(22) = '1') then -- reset
                           transmitFilled  <= '0';
                           transmitting    <= '0';
                           receiveFilled   <= '0';
                           irqRequest      <= '0';
                           JOY_STAT_ACK    <= '0';
                           JOY_CTRL        <= (others => '0');
                           JOY_MODE        <= (others => '0');
                        else
                           if (bus_dataWrite(20) = '1') then -- ack
                              irqRequest <= '0';                           
                           end if;
                           
                           if (bus_dataWrite(17 downto 16) = "11") then -- select and tx en
                              if (transmitting = '0' and waitAck = '0' and transmitFilled = '1') then
                                 beginTransfer <= '1';
                              end if;
                           else
                              baudCnt         <= (others => '0');
                              transmitting    <= '0';
                              waitAck         <= '0';
                           end if;
                        end if; 
                     end if;
                     
                  when x"C" =>
                     if (bus_writeMask(3 downto 2) /= "00") then
                        JOY_BAUD <= bus_dataWrite(31 downto 16);
                     end if;
                  
                  when others => null;
               end case;
            end if;
            
            actionNext    <= '0';
            actionNextPad <= '0';
            if (baudCnt > 0) then
               baudCnt <= baudCnt - 1;
               if (baudCnt = 3 and zeroBaudFrame = '0') then
                  actionNextPad <= '1';
               end if;
               if (baudCnt = 2) then
                  actionNext <= '1';
               end if;
            end if;

            if cancelZeroBaud = '1' then
               baudCnt              <= (others => '0');
               zeroBaudFrame        <= '0';
               transmitting         <= '0';
               beginTransfer        <= '0';
               beginTransferdelayed <= '0';
               actionNext           <= '0';
            elsif beginTransferdelayed = '1' then
               JOY_CTRL(2)    <= '1';
               transmitValue  <= transmitBuffer;
               transmitFilled <= '0';
               transmitting   <= '1';
               zeroBaudFrame  <= '0';
               rxTail         <= 0;
               if byteIdx /= "11" then
                  byteIdx <= byteIdx + 1;
               end if;
               if JOY_BAUD = x"0000" and selectedPort1Snac = '0' and selectedPort2Snac = '0' then
                  zeroBaudFrame  <= '1';
                  zeroBaudLength <= JOY_MODE(3 downto 2);
                  baudCnt        <= to_unsigned(ZERO_BAUD_TICKS, baudCnt'length);
               else
                  tailClocks := (others => '0');
                  if JOY_MODE(3 downto 2) = "11" and selectedPort1Snac = '0' and selectedPort2Snac = '0' then
                     -- The emulated pad's eight data bits precede two more bit periods
                     -- before the guest sees RX ready. ACK is measured from TX start.
                     -- sio-ack-bytes: 2*BAUD + (5*BAUD)/16 (the reference PS1 RX about 42 later at 0x88), capped
                     if unsigned(JOY_BAUD) > 214 then
                        tailClocks := to_unsigned(MAX_RX_TAIL, tailClocks'length);
                     else
                        baud5 := resize(unsigned(JOY_BAUD(7 downto 0)) & "00", 11) + resize(unsigned(JOY_BAUD(7 downto 0)), 11);
                        tailClocks := resize(unsigned(JOY_BAUD(7 downto 0)) & '0', 9) + resize(baud5(10 downto 4), 9);
                     end if;
                  end if;
                  rxTail <= to_integer(tailClocks);
                  baudCnt <= resize(resize(unsigned(JOY_BAUD) & "000", 20) +
                                    resize(tailClocks, 20), baudCnt'length);
               end if;
            elsif (actionNextCombine = '1' and cardLongAckCancel = '0') then
               if (transmitting = '1') then
                  JOY_CTRL(2)    <= '1';
                  if zeroBaudFrame = '1' then
                     -- The idle data line reads high in each configured character bit.
                     receiveBuffer <= (zeroBaudLength(1) and zeroBaudLength(0)) &
                                      zeroBaudLength(1) &
                                      (zeroBaudLength(1) or zeroBaudLength(0)) & "11111";
                  elsif receiveValid = '1' then
                     receiveBuffer <= receiveBufferPad or receiveBufferMem1 or receiveBufferMem2 or receiveBufferSnac;
                  else
                     receiveBuffer  <= x"FF";
                  end if;
                  receiveFilled  <= '1';
                  transmitting   <= '0';
                  zeroBaudFrame <= '0';
                  if zeroBaudFrame = '1' then
                     if transmitFilled = '1' or (bus_write = '1' and bus_addr = x"0") then
                        beginTransfer <= '1';
                     end if;
                  elsif ack = '1' then
                     waitAck <= '1';                            
                     -- ack delay and initial low phase of ~100 clock cycles(hardware bug) not implemented
                     -- current logic assumes delayless long ack duration
                     cardLongAckPending <= ackMem1 and ackLongMem1;
                     if (ackMem1 = '1' and ackLongMem1 = '1') then
                        ackDelay := to_unsigned(CARD_READ_ACK_DELAY, ackDelay'length);
                     elsif (ackMem1 = '1') then
                        -- sio-ack-bytes: the reference PS1 card acks bytes 0 and 1 later (1732, 1794 vs 1684, 1672)
                        if byteIdx = "01" then
                           ackDelay := to_unsigned(548, ackDelay'length);
                        elsif byteIdx = "10" then
                           ackDelay := to_unsigned(622, ackDelay'length);
                        else
                           ackDelay := to_unsigned(500, ackDelay'length);
                        end if;
                     else
                        -- sio-ack-bytes: the reference PS1 pad acks byte 0 later (1801 vs 1691)
                        if byteIdx = "01" then
                           ackDelay := to_unsigned(660, ackDelay'length);
                        else
                           ackDelay := to_unsigned(550, ackDelay'length);
                        end if;
                     end if;
                     baudCnt <= resize(ackDelay - to_unsigned(rxTail, ackDelay'length), baudCnt'length);
                  end if;
               elsif (waitAck = '1') then
                  JOY_STAT_ACK <= '1';
                  if (JOY_CTRL(12) = '1') then -- irq ena
                     irqRequest <= '1';
                  end if;
                  waitAck <= '0';
                  cardLongAckPending <= '0';
                  if (transmitFilled = '1' and JOY_CTRL(1 downto 0) = "11") then
                     beginTransfer <= '1';
                  end if;
               end if;
            end if;
            if (cardLongAckCancel = '1') then
               baudCnt <= (others => '0');
               waitAck <= '0';
               cardLongAckPending <= '0';
               actionNext <= '0';
               actionNextPad <= '0';
            end if;
            JOY_CTRL_13_1 <= JOY_CTRL(13);
            
         end if;
      end if;
   end process;
   
   -- Reset, deselect, or switching to the other port abandons a long ACK.
   cardLongAckCancel <= '1' when (cardLongAckPending = '1' or ackLongMem1 = '1') and bus_write = '1' and bus_addr = x"8" and
      bus_writeMask(1 downto 0) = "00" and bus_writeMask(3 downto 2) /= "00" and
      (bus_dataWrite(22) = '1' or bus_dataWrite(17 downto 16) /= "11" or bus_dataWrite(29) = '1') else '0';
   cancelZeroBaud <= '1' when
      (zeroBaudFrame = '1' or (JOY_BAUD = x"0000" and (beginTransfer = '1' or beginTransferdelayed = '1') and
       selectedPort1Snac = '0' and selectedPort2Snac = '0')) and
      bus_write = '1' and bus_addr = x"8" and bus_writeMask(1 downto 0) = "00" and
      bus_writeMask(3 downto 2) /= "00" and
      (bus_dataWrite(22) = '1' or bus_dataWrite(17 downto 16) /= "11" or
       bus_dataWrite(29) /= JOY_CTRL(13)) else '0';
   -- sio-baud-timer (SIO-06): JOY_STAT[31:11] counts down by 1 per clock from BAUD x factor / 2 and reloads at 0 or on
   -- a JOY_BAUD write (the reference SCPH-5502, SIOTIMER). Byte transfers use baudCnt, not this counter.
   baudLoadCur <= unsigned(std_logic_vector'(JOY_BAUD & "00000")) when JOY_MODE(1 downto 0) = "11" else unsigned(std_logic_vector'("00" & JOY_BAUD & "000")) when JOY_MODE(1 downto 0) = "10" else unsigned(std_logic_vector'("000000" & JOY_BAUD(15 downto 1)));
   process (clk1x)
   begin
      if rising_edge(clk1x) then
         if (reset = '1') then
            baudTimer <= (others => '0');
            baudReload <= '0';
         elsif (ce = '1') then
            baudReload <= '0';
            if (bus_write = '1' and bus_addr = x"C" and bus_writeMask(3 downto 2) /= "00") then
               baudReload <= '1';   -- JOY_BAUD holds the new value on the next clock: load from it there
            elsif (baudReload = '1') then
               baudTimer <= baudLoadCur;
            elsif (baudTimer = 0) then
               baudTimer <= baudLoadCur;
            elsif (baudTimer /= 0) then
               baudTimer <= baudTimer - 1;
            end if;
         end if;
      end if;
   end process;
   ack                  <= ackPad or ackMem1 or ackMem2 or ackSnac;
   receiveValid         <= receiveValidPad or receiveValidMem1 or receiveValidMem2 or receiveValidSnac;
   actionNextCombine    <= actionNextSnac when (selectedPort1Snac or selectedPort2Snac) else actionNext;

   selectedPort1 <= '1' when (JOY_CTRL(13) = '0' and JOY_CTRL(1 downto 0) = "11" and selectedPort1Snac = '0') else '0';
   selectedPort2 <= '1' when (JOY_CTRL(13) = '1' and JOY_CTRL(1 downto 0) = "11" and selectedPort2Snac = '0') else '0';
   selectedPort  <= '0' when (JOY_CTRL(13) /= JOY_CTRL_13_1) else
                 '1' when (JOY_CTRL(13) = '0' and JOY_CTRL(1 downto 0) = "11" and selectedPort1Snac = '0') else 
                 '1' when (JOY_CTRL(13) = '1' and JOY_CTRL(1 downto 0) = "11" and selectedPort2Snac = '0') else 
                 '0';

   GunX            <= Gun2X when selectedPort2 else Gun1X;
   GunY_scanlines  <= Gun2Y_scanlines when selectedPort2 else Gun1Y_scanlines;
   GunAimOffscreen <= Gun2AimOffscreen when selectedPort2 else Gun1AimOffscreen;
   portNr          <= 0 when JOY_CTRL(13) = '0' else 1;

   ijoypad_pad : entity work.joypad_pad
   port map
   (
      clk1x                => clk1x,    
      ce                   => ce,       
      reset                => reset,    
       
      DSAltSwitchMode      => DSAltSwitchMode,
      joypad1              => joypad1,
      joypad2              => joypad2,
      joypad3              => joypad3,
      joypad4              => joypad4,
      joypad1_rumble       => joypad1_rumble,
      joypad2_rumble       => joypad2_rumble,
      joypad3_rumble       => joypad3_rumble,
      joypad4_rumble       => joypad4_rumble,
      padMode              => padMode,
      isMultitap           => multitap,
      multitapDigital      => multitapDigital,
      multitapAnalog       => multitapAnalog,
      portNr               => portNr,
      isPal                => isPal,
      neGconRumble         => neGconRumble,

      selected             => selectedPort,
      actionNext           => actionNextPad,
      transmitting         => transmitting,
      transmitValue        => transmitValue,
 
      isActive             => isActivePad,
      slotIdle             => not (isActiveMem1 or isActiveMem2),

      receiveValid         => receiveValidPad,
      receiveBuffer        => receiveBufferPad,
      ack                  => ackPad,


      MouseEvent           => MouseEvent,
      MouseLeft            => MouseLeft,
      MouseRight           => MouseRight,
      MouseX               => MouseX,
      MouseY               => MouseY,
      GunX                 => GunX,
      GunY_scanlines       => GunY_scanlines,
      GunAimOffscreen      => GunAimOffscreen,
      JustifierIrqEnable   => JustifierIrqEnable,
      
      ss_in                => ss_in(7),
      ss_out               => ss_out(7)
   );
   
   ijoypad_mem1 : entity work.joypad_mem
   port map
   (
      clk1x                => clk1x, 
      clk2x                => clk2x,
      clk2xIndex           => clk2xIndex,      
      ce                   => ce,       
      reset                => reset,    
       
      memcard_available    => memcard1_available,
      mem_request          => mem1_request,   
      mem_BURSTCNT         => mem1_BURSTCNT,  
      mem_ADDR             => mem1_ADDR,      
      mem_DIN              => mem1_DIN,       
      mem_BE               => mem1_BE,        
      mem_WE               => mem1_WE,        
      mem_RD               => mem1_RD,       
      mem_ack              => mem1_ack,       
      mem_DOUT             => mem_DOUT,      
      mem_DOUT_READY       => mem_DOUT_READY,
      
      selected             => selectedPort1,
      actionNext           => actionNextPad,
      transmitting         => transmitting,
      transmitValue        => transmitValue,
      
      isActive             => isActiveMem1,
      slotIdle             => not isActivePad,
      
      receiveValid         => receiveValidMem1,
      receiveBuffer        => receiveBufferMem1,
      ack                  => ackMem1,
      ackLong              => ackLongMem1
   );
   
   -- PSXEarly test build: memory card slot 2 empty
   mem2_request <= '0';
   mem2_BURSTCNT <= (others => '0');
   mem2_ADDR <= (others => '0');
   mem2_DIN <= (others => '0');
   mem2_BE <= (others => '0');
   mem2_WE <= '0';
   mem2_RD <= '0';
   isActiveMem2 <= '0';
   receiveValidMem2 <= '0';
   receiveBufferMem2 <= (others => '0');
   ackMem2 <= '0';

--############################### snac
   process (clk1x)
   begin
      if rising_edge(clk1x) then

         if (SS_idle = '1') then -- don't allow switching on/off snac when transfer is going on
            snacPort1 <= snacPort1_in;
            snacPort2 <= snacPort2_in;
            snacMCl   <= snacMC;
         end if;
         
         if (reset = '1') then		  
            baudCntSnac  <= to_unsigned(0, 21);
            bitCntSnac   <= to_unsigned(0, 5);	
            initialDelaySnac <= to_unsigned(0, 8);
            delayEnableSnac <= '0';
            oldselectedPort1Snac <= '0';
            oldselectedPort2Snac <= '0';
            beginTransferdelayedSnac <= '0';
            clk9Snac <= '0';
            bitPendingSnac <= '0';
            snacMCEN <= '0';				
            firstByteSnac <= '0';

         elsif (ce = '1') then
			
            -- needs to be a delay between select signal and first clk. Memory cards may not work without it, depending on card and software			
            if (beginTransfer = '1' and delayEnableSnac = '1') then
              initialDelaySnac <= to_unsigned(255, 8);
            elsif (beginTransfer = '1' and delayEnableSnac = '0') then
              initialDelaySnac <= to_unsigned(1, 8);
            end if;				

            if (initialDelaySnac > 0) then
              initialDelaySnac <= initialDelaySnac - 1;
            end if;
            if (initialDelaySnac = 1) then
              beginTransferdelayedSnac <= '1';
              delayEnableSnac <= '0';
            else
              beginTransferdelayedSnac <= '0';
            end if;

            -- reset things when selected			
            if ((selectedPort1SnacEN = '1' and oldselectedPort1Snac = '0') or (selectedPort2SnacEN = '1' and oldselectedPort2Snac = '0')) then		
               baudCntSnac  <= to_unsigned(0, 21);
               bitCntSnac   <= to_unsigned(0, 5);	
               delayEnableSnac <= '1'; --a signal to enable the delay. this should happen once when either are selected 
               snacMCEN <= not cardOnly;   -- az-snac-cardonly: a card-only port starts virtual
               firstByteSnac <= '1';
            end if;
				
            -- az-snac-cardonly: the selection's first byte decides; a card (0x81-0x84) goes to SNAC
            if (beginTransfer = '1') then
               firstByteSnac <= '0';
            end if;
            if (cardFirst = '1') then
               snacMCEN <= '1';
            end if;
            --check for MC R/W, used to disable snac MC and use virtual card instead
            -- snac-first81 (SIO-23): only the selection's first byte addresses the card, as on the PS1
            if (snacMC = '0' and transmitbuffer = x"81" and ((selectedPort1SnacEN = '0' and selectedPort2SnacEN = '0') or
                (firstByteSnac = '1' and beginTransfer = '1'))) then
               snacMCEN <= '0';
            end if;

            -- clock gen. only do when selected but let the bit finish if interupted
            if (SelectedPort1Snac or SelectedPort2Snac or bitPendingSnac) then
               if (baudCntSnac > 0) then
                  baudCntSnac <= baudCntSnac - 1;
               else
                  if (bitCntSnac > 0) then
                     bitCntSnac   <= bitCntSnac - 1;
                     clk9Snac     <= not clk9Snac;
                     baudCntSnac  <= to_unsigned((to_integer(unsigned(JOY_BAUD)) / 2) - 1, 21);
                  else
                     clk9Snac     <= '1';
                     bitPendingSnac   <= '0';							
                  end if;						
               end if;
				
               if (beginTransferdelayedSnac = '1') then
                  baudCntSnac    <= to_unsigned((to_integer(unsigned(JOY_BAUD)) / 2) - 1, 21);--should do joy_baud * Baudrate Reload value
                  clk9Snac       <= '0';
                  bitPendingSnac <= '1';
                  bitCntSnac     <= to_unsigned(17, 5);
                  if (unsigned(JOY_BAUD) = 0) then
                     baudCntSnac  <= to_unsigned(8, 21);			
                  end if;
               end if;	
            end if;	
            oldselectedPort1Snac <= selectedPort1SnacEN;
            oldselectedPort2Snac <= selectedPort2SnacEN;				
         end if;
      end if;		
   end process;
	
   cardOnly1 <= snacMCl and not snacPort1;   -- az-snac-cardonly: MemCards with the pad on the Pocket
   cardOnly2 <= snacMCl and not snacPort2;
   cardOnly <= cardOnly2 when JOY_CTRL(13) = '1' else cardOnly1;   -- the selected port
   SelectedPort1SnacEN <= '1' when (JOY_CTRL(13) = '0' and JOY_CTRL(1) = '1' and (snacPort1 = '1' or cardOnly1 = '1')) else '0';
   SelectedPort2SnacEN <= '1' when (JOY_CTRL(13) = '1' and JOY_CTRL(1) = '1' and (snacPort2 = '1' or cardOnly2 = '1')) else '0';
   -- az-snac-cardonly: the TX write that starts the selection's first transfer, with a card byte 0x81-0x84
   cardFirst <= '1' when (cardOnly = '1' and firstByteSnac = '1' and ce = '1' and bus_write = '1' and bus_addr = 0 and
                          transmitting = '0' and waitAck = '0' and JOY_CTRL(1 downto 0) = "11" and
                          bus_dataWrite(7 downto 2) = "100000" and bus_dataWrite(1 downto 0) /= "00") else '0';
   SelectedPort1Snac <= SelectedPort1SnacEN and (snacMCEN or cardFirst);
   SelectedPort2Snac <= SelectedPort2SnacEN and (snacMCEN or cardFirst);	
 	
   beginTransferSnac <= begintransfer;
   transmitValueSnac <= transmitValue;
   
--##############################################################
--############################### savestates
--##############################################################

   process (clk1x)
   begin
      if (rising_edge(clk1x)) then
      
         if (SS_reset = '1') then
         
            for i in 0 to 7 loop
               ss_in(i) <= (others => '0');
            end loop;
            
         elsif (SS_wren = '1') then
            ss_in(to_integer(SS_Adr)) <= SS_DataWrite;
         end if;
         
         SS_idle <= '0';
         if (transmitting = '0' and waitAck = '0' and beginTransfer = '0' and actionNextCombine = '0' and isActivePad = '0' and beginTransferdelayed = '0' and beginTransferdelayedSnac = '0') then
            SS_idle <= '1';
         end if;
         
         if (SS_rden = '1') then
            SS_DataRead <= ss_out(to_integer(SS_Adr));
         end if;
      
      end if;
   end process;
   
   -- synthesis translate_off

   goutput : if 1 = 1 generate
   signal outputCnt : unsigned(31 downto 0) := (others => '0'); 
   
   begin
      process
         constant WRITETIME            : std_logic := '0';
         
         file outfile                  : text;
         variable f_status             : FILE_OPEN_STATUS;
         variable line_out             : line;
            
         variable clkCounter           : unsigned(31 downto 0);
         variable newoutputCnt         : unsigned(31 downto 0);
            
         variable bus_adr              : unsigned(7 downto 0);
         variable bus_data             : unsigned(15 downto 0);
         variable transmit_1           : std_logic;
         variable irq_1                : std_logic;
         variable bus_read_1           : std_logic;
         variable bus_addr_1           : unsigned(3 downto 0); 
      begin
   
         file_open(f_status, outfile, "R:\\debug_pad_sim.txt", write_mode);
         file_close(outfile);
         file_open(f_status, outfile, "R:\\debug_pad_sim.txt", append_mode);
         
         while (true) loop
            
            wait until rising_edge(clk1x);
            
            if (reset = '1') then
               clkCounter := (others => '0');
            end if;
            
            newoutputCnt := outputCnt;
            
            if (bus_write = '1') then
               write(line_out, string'("WRITE: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter));
                  write(line_out, string'(" ")); 
               end if;
               bus_adr  := x"0" & bus_addr;
               bus_data := unsigned(bus_dataWrite(15 downto 0));
               if (bus_addr = x"8" and bus_writeMask(3 downto 2) /= "00") then
                  bus_adr := x"0A";
                  bus_data := unsigned(bus_dataWrite(31 downto 16));
               end if;
               if (bus_addr = x"C" and bus_writeMask(3 downto 2) /= "00") then
                  bus_adr := x"0E";
                  bus_data := unsigned(bus_dataWrite(31 downto 16));
               end if;
               write(line_out, to_hstring(bus_adr));
               write(line_out, string'(" ")); 
               write(line_out, to_hstring(bus_data));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
            end if; 
            
            if (bus_read_1 = '1') then
               write(line_out, string'("READ: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter));
                  write(line_out, string'(" ")); 
               end if;
               write(line_out, string'("0")); 
               write(line_out, to_hstring(bus_addr_1));
               write(line_out, string'(" ")); 
               write(line_out, to_hstring(bus_dataRead(15 downto 0)));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
            end if; 
            bus_read_1 := bus_read;
            bus_addr_1 := bus_addr;
            
            if (beginTransfer = '1') then
               write(line_out, string'("BEGINTRANSFER: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter - 1));
                  write(line_out, string'(" ")); 
               end if;
               write(line_out, string'("00 00")); 
               write(line_out, to_hstring(transmitBuffer));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
            end if;    

            if (transmit_1 = '1' and selectedPort1 = '1') then
               write(line_out, string'("TRANSFER: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter + 1));
                  write(line_out, string'(" ")); 
               end if;
               write(line_out, to_hstring(transmitBuffer));
               write(line_out, string'(" 00")); 
               write(line_out, to_hstring(receiveBuffer));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
            end if;     
            
            if (transmit_1 = '1') then
               write(line_out, string'("TRANSMIT: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter + 1));
                  write(line_out, string'(" ")); 
               end if;
               write(line_out, string'("00 00")); 
               write(line_out, to_hstring(receiveBuffer));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
            end if; 
            transmit_1 := (not beginTransfer) and actionNext and transmitting;
            
            if (irq_1 = '1') then
               write(line_out, string'("IRQ: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter));
                  write(line_out, string'(" ")); 
               end if;
               write(line_out, string'("00 ")); 
               write(line_out, to_hstring(JOY_STAT(15 downto 0)));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
            end if; 
            irq_1 := (not beginTransfer) and actionNext and (not transmitting) and JOY_CTRL(12);
            
            outputCnt <= newoutputCnt;
            clkCounter := clkCounter + 1;
           
         end loop;
         
      end process;
   
   end generate goutput;
   
   -- synthesis translate_on
end architecture;





