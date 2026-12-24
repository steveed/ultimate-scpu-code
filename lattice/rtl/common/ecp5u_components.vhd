-- Declarations of the ECP5 primitives the upstream sources instantiate, for
-- tools that lack Diamond's ECP5U library. Compile into library ECP5U.
library ieee;
use ieee.std_logic_1164.all;

package components is
    component EHXPLLL
        generic (
            CLKI_DIV, CLKFB_DIV : integer := 1;
            CLKOP_DIV, CLKOS_DIV, CLKOS2_DIV, CLKOS3_DIV : integer := 8;
            CLKOP_CPHASE, CLKOS_CPHASE, CLKOS2_CPHASE, CLKOS3_CPHASE : integer := 0;
            CLKOP_FPHASE, CLKOS_FPHASE, CLKOS2_FPHASE, CLKOS3_FPHASE : integer := 0;
            CLKOP_ENABLE  : string := "ENABLED";
            CLKOS_ENABLE, CLKOS2_ENABLE, CLKOS3_ENABLE : string := "DISABLED";
            FEEDBK_PATH   : string := "CLKOP";
            PLLRST_ENA    : string := "DISABLED";
            DPHASE_SOURCE : string := "DISABLED" );
        port (
            CLKI, CLKFB, PHASESEL1, PHASESEL0, PHASEDIR, PHASESTEP, PHASELOADREG,
            STDBY, PLLWAKESYNC, RST, ENCLKOP, ENCLKOS, ENCLKOS2, ENCLKOS3 : in std_logic;
            CLKOP, CLKOS, CLKOS2, CLKOS3, LOCK, INTLOCK, REFCLK, CLKINTFB : out std_logic );
    end component;

    component ECLKSYNCB
        port ( ECLKI, STOP : in std_logic; ECLKO : out std_logic );
    end component;

    component CLKDIVF
        generic ( GSR : string := "DISABLED"; DIV : string := "2.0" );
        port ( CLKI, RST, ALIGNWD : in std_logic; CDIVX : out std_logic );
    end component;

    component DDRDLLA
        port ( CLK, RST, UDDCNTLN, FREEZE : in std_logic; DDRDEL, LOCK : out std_logic );
    end component;

    component DQSBUFM
        generic (
            DQS_LO_DEL_VAL : integer := 0; DQS_LO_DEL_ADJ : string := "FACTORYONLY";
            DQS_LI_DEL_VAL : integer := 0; DQS_LI_DEL_ADJ : string := "FACTORYONLY" );
        port (
            DQSI, READ1, READ0, READCLKSEL2, READCLKSEL1, READCLKSEL0, DDRDEL,
            ECLK, SCLK, RST, PAUSE,
            DYNDELAY7, DYNDELAY6, DYNDELAY5, DYNDELAY4,
            DYNDELAY3, DYNDELAY2, DYNDELAY1, DYNDELAY0,
            RDLOADN, RDMOVE, RDDIRECTION, WRLOADN, WRMOVE, WRDIRECTION : in std_logic;
            DQSR90, DQSW270, DQSW, RDPNTR2, RDPNTR1, RDPNTR0,
            WRPNTR2, WRPNTR1, WRPNTR0, DATAVALID, BURSTDET, RDCFLAG, WRCFLAG : out std_logic );
    end component;

    component ODDRX1F
        port ( D0, D1, SCLK, RST : in std_logic; Q : out std_logic );
    end component;

    component ODDRX2F
        port ( D0, D1, D2, D3, ECLK, SCLK, RST : in std_logic; Q : out std_logic );
    end component;

    component ODDRX2DQA
        port ( D0, D1, D2, D3, ECLK, SCLK, DQSW270, RST : in std_logic; Q : out std_logic );
    end component;

    component ODDRX2DQSB
        port ( D0, D1, D2, D3, ECLK, SCLK, DQSW, RST : in std_logic; Q : out std_logic );
    end component;

    component TSHX2DQA
        port ( T0, T1, SCLK, ECLK, DQSW270, RST : in std_logic; Q : out std_logic );
    end component;

    component TSHX2DQSA
        port ( T0, T1, SCLK, ECLK, DQSW, RST : in std_logic; Q : out std_logic );
    end component;

    component IDDRX2DQA
        port (
            D, DQSR90, RDPNTR2, RDPNTR1, RDPNTR0, WRPNTR2, WRPNTR1, WRPNTR0,
            ECLK, SCLK, RST : in std_logic;
            Q0, Q1, Q2, Q3, QWL : out std_logic );
    end component;

    component DELAYG
        generic ( DEL_MODE : string := "USER_DEFINED" );
        port ( A : in std_logic; Z : out std_logic );
    end component;

    component BB
        port ( I, T : in std_logic; O : out std_logic; B : inout std_logic );
    end component;

    component OFS1P3BX
        port ( D, SCLK, SP, PD : in std_logic; Q : out std_logic );
    end component;
end package;
