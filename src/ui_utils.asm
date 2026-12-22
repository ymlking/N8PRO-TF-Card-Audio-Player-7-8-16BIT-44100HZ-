; ==============================================================================
; MMC5 ExRAM 动态 UI 引擎与 46.44ms 17-Bit 硬件歌词引擎 (44100Hz 16/8/7-Bit 双版)
; ==============================================================================

Init_UI:
    LDA #$08             
    STA $2000
    LDA #$00
    STA $2001
    LDA #$02
    STA $5102
    LDA #$01
    STA $5103
    LDA #$FF
    LDX #$00
@ClearOAM:
    STA $0200, X
    INX
    BNE @ClearOAM
    LDA #$00
    STA $2003
    LDA #$02
    STA $4014
    
    LDA #$01             
    STA $5101
    LDA #$00
    STA $5130
    STA $5123            
    STA $5127            
    IF ROM_LYRIC_MODE == 1
        ; 初始化硬件歌词分区为 1MB 处的空白块 ($0400, bit7=1 使能)
        STA MMC5_LYRIC_LO
        LDA #$84
        STA MMC5_LYRIC_HI
    ELSE
        ; 纯净无歌词版：显式关闭 FPGA 歌词分区 (lyric_en = 0)
        STA MMC5_LYRIC_LO
        STA MMC5_LYRIC_HI
    ENDIF
    
    LDA #$02
    STA $5104            
    LDA #$AA
    STA $5105  
    LDA $2002
    LDA #$3F
    STA $2006
    LDA #$00
    STA $2006
    LDX #$00
@InitPal:
    LDA Default_Palette, X
    STA $2007
    INX
    CPX #$20
    BNE @InitPal
    
    LDA $2002
    LDA #$00
    STA $2006
    STA $2006
    
    LDA #<UI_Nametable_Data
    STA $00
    LDA #>UI_Nametable_Data
    STA $01
    LDA #$00
    STA $02
    LDA #$5C
    STA $03
    LDX #$03      
    LDY #$00
@LoadNametable:
    LDA ($00), Y
    STA ($02), Y
    INY
    BNE @LoadNametable
    INC $01
    INC $03
    DEX
    BNE @LoadNametable
@LoadNametable_Tail:
    LDA ($00), Y
    STA ($02), Y
    INY
    CPY #192
    BNE @LoadNametable_Tail
    
    LDA $2002
    LDA #$00
    STA $2005
    STA $2005

    LDA #$00             
    STA $5104            

    LDA #$0A
    STA $2001
    RTS

Load_Track_Text:
    LDA CurrentTrack
    SEC
    SBC #$01            
    STA $5123           
    RTS

; 歌词版 UI_ROW_OFF=$00 (Y=2..18); 无歌词版 UI_ROW_OFF=$20 (Y=3..19 居中对齐)
Update_Track_UI:
    IF ROM_IS_255_MODE == 0
        LDA #TILE_COLON_TOP
        STA $5D2B+UI_ROW_OFF
        LDA #TILE_COLON_BOT
        STA $5D4B+UI_ROW_OFF
        LDA DynMin_T_Top
        STA $5D29+UI_ROW_OFF
        LDA DynMin_T_Bot
        STA $5D49+UI_ROW_OFF
        LDA DynMin_U_Top
        STA $5D2A+UI_ROW_OFF
        LDA DynMin_U_Bot
        STA $5D4A+UI_ROW_OFF
        LDA DynSec_T_Top
        STA $5D2C+UI_ROW_OFF
        LDA DynSec_T_Bot
        STA $5D4C+UI_ROW_OFF
        LDA DynSec_U_Top
        STA $5D2D+UI_ROW_OFF
        LDA DynSec_U_Bot
        STA $5D4D+UI_ROW_OFF
        LDA #TILE_SLASH_TOP
        STA $5D2E+UI_ROW_OFF
        LDA #TILE_SLASH_BOT
        STA $5D4E+UI_ROW_OFF
        LDX TrackMin
        LDA Table_Tens_Top, X
        STA $5D2F+UI_ROW_OFF
        LDA Table_Tens_Bot, X
        STA $5D4F+UI_ROW_OFF
        LDA Table_Ones_Top, X
        STA $5D30+UI_ROW_OFF
        LDA Table_Ones_Bot, X
        STA $5D50+UI_ROW_OFF
        LDA #TILE_COLON_TOP
        STA $5D31+UI_ROW_OFF
        LDA #TILE_COLON_BOT
        STA $5D51+UI_ROW_OFF
        LDX TrackSec
        LDA Table_Tens_Top, X
        STA $5D32+UI_ROW_OFF
        LDA Table_Tens_Bot, X
        STA $5D52+UI_ROW_OFF
        LDA Table_Ones_Top, X
        STA $5D33+UI_ROW_OFF
        LDA Table_Ones_Bot, X
        STA $5D53+UI_ROW_OFF

        LDA #TILE_SLASH_TOP
        STA $5D6B+UI_ROW_OFF
        LDA #TILE_SLASH_BOT
        STA $5D8B+UI_ROW_OFF
        LDX CurrentTrack
        LDA Table_Tens_Top, X
        STA $5D69+UI_ROW_OFF
        LDA Table_Tens_Bot, X
        STA $5D89+UI_ROW_OFF
        LDA Table_Ones_Top, X
        STA $5D6A+UI_ROW_OFF
        LDA Table_Ones_Bot, X
        STA $5D8A+UI_ROW_OFF
        LDX MaxTrack
        LDA Table_Tens_Top, X
        STA $5D6C+UI_ROW_OFF
        LDA Table_Tens_Bot, X
        STA $5D8C+UI_ROW_OFF
        LDA Table_Ones_Top, X
        STA $5D6D+UI_ROW_OFF
        LDA Table_Ones_Bot, X
        STA $5D8D+UI_ROW_OFF
    ELSE
        LDA #TILE_COLON_TOP
        STA $5D2B+UI_ROW_OFF
        LDA #TILE_COLON_BOT
        STA $5D4B+UI_ROW_OFF
        LDA DynMin_T_Top
        STA $5D29+UI_ROW_OFF
        LDA DynMin_T_Bot
        STA $5D49+UI_ROW_OFF
        LDA DynMin_U_Top
        STA $5D2A+UI_ROW_OFF
        LDA DynMin_U_Bot
        STA $5D4A+UI_ROW_OFF
        LDA DynSec_T_Top
        STA $5D2C+UI_ROW_OFF
        LDA DynSec_T_Bot
        STA $5D4C+UI_ROW_OFF
        LDA DynSec_U_Top
        STA $5D2D+UI_ROW_OFF
        LDA DynSec_U_Bot
        STA $5D4D+UI_ROW_OFF
        
        LDA #TILE_SLASH_TOP
        STA $5D2E+UI_ROW_OFF
        LDA #TILE_SLASH_BOT
        STA $5D4E+UI_ROW_OFF
        LDX TrackMin
        LDA Table_Tens_Top, X
        STA $5D2F+UI_ROW_OFF
        LDA Table_Tens_Bot, X
        STA $5D4F+UI_ROW_OFF
        LDA Table_Ones_Top, X
        STA $5D30+UI_ROW_OFF
        LDA Table_Ones_Bot, X
        STA $5D50+UI_ROW_OFF
        LDA #TILE_COLON_TOP
        STA $5D31+UI_ROW_OFF
        LDA #TILE_COLON_BOT
        STA $5D51+UI_ROW_OFF
        LDX TrackSec
        LDA Table_Tens_Top, X
        STA $5D32+UI_ROW_OFF
        LDA Table_Tens_Bot, X
        STA $5D52+UI_ROW_OFF
        LDA Table_Ones_Top, X
        STA $5D33+UI_ROW_OFF
        LDA Table_Ones_Bot, X
        STA $5D53+UI_ROW_OFF

        LDA #TILE_SLASH_TOP
        STA $5D6C+UI_ROW_OFF
        LDA #TILE_SLASH_BOT
        STA $5D8C+UI_ROW_OFF
        LDX CurrentTrack
        LDA Table_Hunds_Top, X
        STA $5D69+UI_ROW_OFF
        LDA Table_Hunds_Bot, X
        STA $5D89+UI_ROW_OFF
        LDA Table_Tens_Top, X
        STA $5D6A+UI_ROW_OFF
        LDA Table_Tens_Bot, X
        STA $5D8A+UI_ROW_OFF
        LDA Table_Ones_Top, X
        STA $5D6B+UI_ROW_OFF
        LDA Table_Ones_Bot, X
        STA $5D8B+UI_ROW_OFF
        LDX MaxTrack
        LDA Table_Hunds_Top, X
        STA $5D6D+UI_ROW_OFF
        LDA Table_Hunds_Bot, X
        STA $5D8D+UI_ROW_OFF
        LDA Table_Tens_Top, X
        STA $5D6E+UI_ROW_OFF
        LDA Table_Tens_Bot, X
        STA $5D8E+UI_ROW_OFF
        LDA Table_Ones_Top, X
        STA $5D6F+UI_ROW_OFF
        LDA Table_Ones_Bot, X
        STA $5D8F+UI_ROW_OFF
    ENDIF
    RTS

; 渲染 "16 BIT"、"8 BIT" 或 "7 BIT"
Update_Bit_UI:
    LDA Bitmode
    CMP #$02
    BEQ @Is8Bit
    CMP #$04
    BNE @Is16Bit
    JMP @Is7Bit

@Is16Bit:
    LDA Table_Ones_Top+1
    STA $5DA9+UI_ROW_OFF
    LDA Table_Ones_Bot+1
    STA $5DC9+UI_ROW_OFF
    LDA Table_Ones_Top+6
    STA $5DAA+UI_ROW_OFF
    LDA Table_Ones_Bot+6
    STA $5DCA+UI_ROW_OFF
    LDA #TILE_SPACE_TOP
    STA $5DAB+UI_ROW_OFF
    LDA #TILE_SPACE_BOT
    STA $5DCB+UI_ROW_OFF
    LDA #TILE_B_TOP
    STA $5DAC+UI_ROW_OFF
    LDA #TILE_I_TOP
    STA $5DAD+UI_ROW_OFF
    LDA #TILE_T_TOP
    STA $5DAE+UI_ROW_OFF
    LDA #TILE_B_BOT
    STA $5DCC+UI_ROW_OFF
    LDA #TILE_I_BOT
    STA $5DCD+UI_ROW_OFF
    LDA #TILE_T_BOT
    STA $5DCE+UI_ROW_OFF
    RTS

@Is8Bit:
    LDA Table_Ones_Top+8
    STA $5DA9+UI_ROW_OFF
    LDA Table_Ones_Bot+8
    STA $5DC9+UI_ROW_OFF
    LDA #TILE_SPACE_TOP
    STA $5DAA+UI_ROW_OFF
    LDA #TILE_SPACE_BOT
    STA $5DCA+UI_ROW_OFF
    LDA #TILE_B_TOP
    STA $5DAB+UI_ROW_OFF
    LDA #TILE_I_TOP
    STA $5DAC+UI_ROW_OFF
    LDA #TILE_T_TOP
    STA $5DAD+UI_ROW_OFF
    LDA #TILE_B_BOT
    STA $5DCB+UI_ROW_OFF
    LDA #TILE_I_BOT
    STA $5DCC+UI_ROW_OFF
    LDA #TILE_T_BOT
    STA $5DCD+UI_ROW_OFF
    LDA #TILE_SPACE_TOP
    STA $5DAE+UI_ROW_OFF
    LDA #TILE_SPACE_BOT
    STA $5DCE+UI_ROW_OFF
    RTS

@Is7Bit:
    LDA #TILE_NUM_7_TOP
    STA $5DA9+UI_ROW_OFF
    LDA #TILE_NUM_7_BOT
    STA $5DC9+UI_ROW_OFF
    LDA #TILE_SPACE_TOP
    STA $5DAA+UI_ROW_OFF
    LDA #TILE_SPACE_BOT
    STA $5DCA+UI_ROW_OFF
    LDA #TILE_B_TOP
    STA $5DAB+UI_ROW_OFF
    LDA #TILE_I_TOP
    STA $5DAC+UI_ROW_OFF
    LDA #TILE_T_TOP
    STA $5DAD+UI_ROW_OFF
    LDA #TILE_B_BOT
    STA $5DCB+UI_ROW_OFF
    LDA #TILE_I_BOT
    STA $5DCC+UI_ROW_OFF
    LDA #TILE_T_BOT
    STA $5DCD+UI_ROW_OFF
    LDA #TILE_SPACE_TOP
    STA $5DAE+UI_ROW_OFF
    LDA #TILE_SPACE_BOT
    STA $5DCE+UI_ROW_OFF
    RTS

Update_Status_UI:
    LDA PlayState
    CMP #$00
    BEQ @ShowIdle
    CMP #$03             
    BEQ @ShowPause
@ShowPlay:
    LDA #STAT_播放_0
    STA DynStat_0
    LDA #STAT_播放_1
    STA DynStat_1
    LDA #STAT_播放_2
    STA DynStat_2
    LDA #STAT_播放_3
    STA DynStat_3
    LDA #STAT_播放_4
    STA DynStat_4
    LDA #STAT_播放_5
    STA DynStat_5
    LDA #STAT_播放_6
    STA DynStat_6
    LDA #STAT_播放_7
    STA DynStat_7
    RTS
@ShowPause:
    LDA #STAT_暂停_0
    STA DynStat_0
    LDA #STAT_暂停_1
    STA DynStat_1
    LDA #STAT_暂停_2
    STA DynStat_2
    LDA #STAT_暂停_3
    STA DynStat_3
    LDA #STAT_暂停_4
    STA DynStat_4
    LDA #STAT_暂停_5
    STA DynStat_5
    LDA #STAT_暂停_6
    STA DynStat_6
    LDA #STAT_暂停_7
    STA DynStat_7
    RTS
@ShowIdle:
    LDA #STAT_待机_0
    STA DynStat_0
    LDA #STAT_待机_1
    STA DynStat_1
    LDA #STAT_待机_2
    STA DynStat_2
    LDA #STAT_待机_3
    STA DynStat_3
    LDA #STAT_待机_4
    STA DynStat_4
    LDA #STAT_待机_5
    STA DynStat_5
    LDA #STAT_待机_6
    STA DynStat_6
    LDA #STAT_待机_7
    STA DynStat_7
    RTS

Force_Render_Status_UI:
    LDA DynStat_0
    STA $5DE9+UI_ROW_OFF
    LDA DynStat_1
    STA $5DEA+UI_ROW_OFF
    LDA DynStat_2
    STA $5DEB+UI_ROW_OFF
    LDA DynStat_3
    STA $5DEC+UI_ROW_OFF
    LDA DynStat_4
    STA $5E09+UI_ROW_OFF
    LDA DynStat_5
    STA $5E0A+UI_ROW_OFF
    LDA DynStat_6
    STA $5E0B+UI_ROW_OFF
    LDA DynStat_7
    STA $5E0C+UI_ROW_OFF
    RTS

Update_Mode_UI:
    LDA PlayMode
    CMP #$00
    BNE @Check_1
    JMP @ShowLP
@Check_1:
    CMP #$01
    BNE @Check_2
    JMP @ShowLR
@Check_2:
    CMP #$02
    BNE @Check_3
    JMP @ShowSP
@Check_3:
    CMP #$03
    BNE @ShowRD
    JMP @ShowSR

@ShowRD:                 
    LDA #STAT_随机播放_0
    STA $5E29+UI_ROW_OFF
    LDA #STAT_随机播放_1
    STA $5E2A+UI_ROW_OFF
    LDA #STAT_随机播放_2
    STA $5E2B+UI_ROW_OFF
    LDA #STAT_随机播放_3
    STA $5E2C+UI_ROW_OFF
    LDA #STAT_随机播放_4
    STA $5E2D+UI_ROW_OFF
    LDA #STAT_随机播放_5
    STA $5E2E+UI_ROW_OFF
    LDA #STAT_随机播放_6
    STA $5E2F+UI_ROW_OFF
    LDA #STAT_随机播放_7
    STA $5E30+UI_ROW_OFF
    LDA #STAT_随机播放_8
    STA $5E49+UI_ROW_OFF
    LDA #STAT_随机播放_9
    STA $5E4A+UI_ROW_OFF
    LDA #STAT_随机播放_10
    STA $5E4B+UI_ROW_OFF
    LDA #STAT_随机播放_11
    STA $5E4C+UI_ROW_OFF
    LDA #STAT_随机播放_12
    STA $5E4D+UI_ROW_OFF
    LDA #STAT_随机播放_13
    STA $5E4E+UI_ROW_OFF
    LDA #STAT_随机播放_14
    STA $5E4F+UI_ROW_OFF
    LDA #STAT_随机播放_15
    STA $5E50+UI_ROW_OFF
    JMP @EndMode

@ShowLP:                 
    LDA #STAT_顺序播放_0
    STA $5E29+UI_ROW_OFF
    LDA #STAT_顺序播放_1
    STA $5E2A+UI_ROW_OFF
    LDA #STAT_顺序播放_2
    STA $5E2B+UI_ROW_OFF
    LDA #STAT_顺序播放_3
    STA $5E2C+UI_ROW_OFF
    LDA #STAT_顺序播放_4
    STA $5E2D+UI_ROW_OFF
    LDA #STAT_顺序播放_5
    STA $5E2E+UI_ROW_OFF
    LDA #STAT_顺序播放_6
    STA $5E2F+UI_ROW_OFF
    LDA #STAT_顺序播放_7
    STA $5E30+UI_ROW_OFF
    LDA #STAT_顺序播放_8
    STA $5E49+UI_ROW_OFF
    LDA #STAT_顺序播放_9
    STA $5E4A+UI_ROW_OFF
    LDA #STAT_顺序播放_10
    STA $5E4B+UI_ROW_OFF
    LDA #STAT_顺序播放_11
    STA $5E4C+UI_ROW_OFF
    LDA #STAT_顺序播放_12
    STA $5E4D+UI_ROW_OFF
    LDA #STAT_顺序播放_13
    STA $5E4E+UI_ROW_OFF
    LDA #STAT_顺序播放_14
    STA $5E4F+UI_ROW_OFF
    LDA #STAT_顺序播放_15
    STA $5E50+UI_ROW_OFF
    JMP @EndMode

@ShowLR:                 
    LDA #STAT_循环播放_0
    STA $5E29+UI_ROW_OFF
    LDA #STAT_循环播放_1
    STA $5E2A+UI_ROW_OFF
    LDA #STAT_循环播放_2
    STA $5E2B+UI_ROW_OFF
    LDA #STAT_循环播放_3
    STA $5E2C+UI_ROW_OFF
    LDA #STAT_循环播放_4
    STA $5E2D+UI_ROW_OFF
    LDA #STAT_循环播放_5
    STA $5E2E+UI_ROW_OFF
    LDA #STAT_循环播放_6
    STA $5E2F+UI_ROW_OFF
    LDA #STAT_循环播放_7
    STA $5E30+UI_ROW_OFF
    LDA #STAT_循环播放_8
    STA $5E49+UI_ROW_OFF
    LDA #STAT_循环播放_9
    STA $5E4A+UI_ROW_OFF
    LDA #STAT_循环播放_10
    STA $5E4B+UI_ROW_OFF
    LDA #STAT_循环播放_11
    STA $5E4C+UI_ROW_OFF
    LDA #STAT_循环播放_12
    STA $5E4D+UI_ROW_OFF
    LDA #STAT_循环播放_13
    STA $5E4E+UI_ROW_OFF
    LDA #STAT_循环播放_14
    STA $5E4F+UI_ROW_OFF
    LDA #STAT_循环播放_15
    STA $5E50+UI_ROW_OFF
    JMP @EndMode

@ShowSP:                 
    LDA #STAT_单曲播放_0
    STA $5E29+UI_ROW_OFF
    LDA #STAT_单曲播放_1
    STA $5E2A+UI_ROW_OFF
    LDA #STAT_单曲播放_2
    STA $5E2B+UI_ROW_OFF
    LDA #STAT_单曲播放_3
    STA $5E2C+UI_ROW_OFF
    LDA #STAT_单曲播放_4
    STA $5E2D+UI_ROW_OFF
    LDA #STAT_单曲播放_5
    STA $5E2E+UI_ROW_OFF
    LDA #STAT_单曲播放_6
    STA $5E2F+UI_ROW_OFF
    LDA #STAT_单曲播放_7
    STA $5E30+UI_ROW_OFF
    LDA #STAT_单曲播放_8
    STA $5E49+UI_ROW_OFF
    LDA #STAT_单曲播放_9
    STA $5E4A+UI_ROW_OFF
    LDA #STAT_单曲播放_10
    STA $5E4B+UI_ROW_OFF
    LDA #STAT_单曲播放_11
    STA $5E4C+UI_ROW_OFF
    LDA #STAT_单曲播放_12
    STA $5E4D+UI_ROW_OFF
    LDA #STAT_单曲播放_13
    STA $5E4E+UI_ROW_OFF
    LDA #STAT_单曲播放_14
    STA $5E4F+UI_ROW_OFF
    LDA #STAT_单曲播放_15
    STA $5E50+UI_ROW_OFF
    JMP @EndMode

@ShowSR:                 
    LDA #STAT_单曲循环_0
    STA $5E29+UI_ROW_OFF
    LDA #STAT_单曲循环_1
    STA $5E2A+UI_ROW_OFF
    LDA #STAT_单曲循环_2
    STA $5E2B+UI_ROW_OFF
    LDA #STAT_单曲循环_3
    STA $5E2C+UI_ROW_OFF
    LDA #STAT_单曲循环_4
    STA $5E2D+UI_ROW_OFF
    LDA #STAT_单曲循环_5
    STA $5E2E+UI_ROW_OFF
    LDA #STAT_单曲循环_6
    STA $5E2F+UI_ROW_OFF
    LDA #STAT_单曲循环_7
    STA $5E30+UI_ROW_OFF
    LDA #STAT_单曲循环_8
    STA $5E49+UI_ROW_OFF
    LDA #STAT_单曲循环_9
    STA $5E4A+UI_ROW_OFF
    LDA #STAT_单曲循环_10
    STA $5E4B+UI_ROW_OFF
    LDA #STAT_单曲循环_11
    STA $5E4C+UI_ROW_OFF
    LDA #STAT_单曲循环_12
    STA $5E4D+UI_ROW_OFF
    LDA #STAT_单曲循环_13
    STA $5E4E+UI_ROW_OFF
    LDA #STAT_单曲循环_14
    STA $5E4F+UI_ROW_OFF
    LDA #STAT_单曲循环_15
    STA $5E50+UI_ROW_OFF
@EndMode:
    RTS

Default_Palette:
    .byte $11, $30, $30, $30
    .byte $11, $30, $30, $30
    .byte $11, $30, $30, $30
    .byte $11, $30, $30, $30
    .byte $11, $30, $30, $30
    .byte $11, $30, $30, $30
    .byte $11, $30, $30, $30
    .byte $11, $30, $30, $30

; ==============================================================================
; 46.44ms 17-Bit 歌词核心函数
; 1 Tick = 4096 字节 (CurrentPtr >> 12), 17-bit 上限 101.4 分钟 (哨兵 $1FFFF)
; ==============================================================================
Calc_Lyric_Tick:
    LDA CurrentPtr_1
    STA LyricTick_L
    LDA CurrentPtr_2
    STA LyricTick_H
    LDA CurrentPtr_3
    STA LyricTick_E
    LDX #$04
@ShiftLoop:
    LSR LyricTick_E
    ROR LyricTick_H
    ROR LyricTick_L
    DEX
    BNE @ShiftLoop
    LDA LyricTick_E
    AND #$01
    STA LyricTick_E
    RTS

; 根据 CurrentTrack 和 CurrentPtr 全量对齐当前歌词并预取下一句
Sync_Lyric_To_Ptr:
    IF ROM_LYRIC_MODE == 0
        RTS
    ENDIF
    JSR Calc_Lyric_Tick

    LDX CurrentTrack
    LDA Table_Lyric_Bank, X
    STA MMC5_PRG_1
    LDA Table_Lyric_PtrL, X
    STA LyricPtr_L
    LDA Table_Lyric_PtrH, X
    STA LyricPtr_H

    LDA #$00
    STA LyricCurBnk_L
    LDA #$84                    ; 默认空白块 ($0400, bit7=1)
    STA LyricCurBnk_H

@ScanLoop:
    LDY #$00
    LDA (LyricPtr_L), Y         ; Byte 0: EntryTick_L
    STA NextTick_L
    INY
    LDA (LyricPtr_L), Y         ; Byte 1: EntryTick_H
    STA NextTick_H
    INY
    LDA (LyricPtr_L), Y         ; Byte 2: EntryBank_L
    STA NextBank_L
    INY
    LDA (LyricPtr_L), Y         ; Byte 3: EntryBank_H (bit6 = EntryTick_16)
    STA NextBank_H
    ASL A
    ASL A                       ; bit6 -> Carry
    LDA #$00
    ROL A                       ; A = EntryTick_E (0 或 1)
    STA NextTick_E

    ; 17-bit 比较: 若 LyricTick < EntryTick 则找到下一句，退出扫描
    LDA LyricTick_E
    CMP NextTick_E
    BCC @FoundNext
    BNE @AcceptEntry
    LDA LyricTick_H
    CMP NextTick_H
    BCC @FoundNext
    BNE @AcceptEntry
    LDA LyricTick_L
    CMP NextTick_L
    BCC @FoundNext

@AcceptEntry:
    LDA NextBank_L
    STA LyricCurBnk_L
    LDA NextBank_H
    STA LyricCurBnk_H

    CLC
    LDA LyricPtr_L
    ADC #$04
    STA LyricPtr_L
    LDA LyricPtr_H
    ADC #$00
    STA LyricPtr_H
    JMP @ScanLoop

@FoundNext:
    ; 若仍在第一句之前 (LyricCurBnk == $0400) 且本曲有有效歌词 (NextTick != $1FFFF)
    ; 则直接在停止/待机/开头阶段提前显示第一句歌词
    LDA LyricCurBnk_H
    CMP #$84
    BNE @CommitCurLyric
    LDA LyricCurBnk_L
    BNE @CommitCurLyric

    LDA NextTick_E
    BEQ @ShowFirstLine
    LDA NextTick_H
    AND NextTick_L
    CMP #$FF
    BEQ @CommitCurLyric         ; 哨兵 $1FFFF (无歌词)，保持空白

@ShowFirstLine:
    LDA NextBank_L
    STA LyricCurBnk_L
    LDA NextBank_H
    STA LyricCurBnk_H

@CommitCurLyric:
    LDA LyricCurBnk_L
    STA MMC5_LYRIC_LO
    LDA LyricCurBnk_H
    STA MMC5_LYRIC_HI
    RTS

; 播放期间每喂 1KB (11.6ms) 调用一次，实时推进 46.44ms 歌词
Update_Lyric_Playback:
    JSR Calc_Lyric_Tick

@CheckAdvance:
    LDA LyricTick_E
    CMP NextTick_E
    BCC @Done
    BNE @DoCommit
    LDA LyricTick_H
    CMP NextTick_H
    BCC @Done
    BNE @DoCommit
    LDA LyricTick_L
    CMP NextTick_L
    BCC @Done

@DoCommit:
    ; 到达触发刻度: 写入硬件歌词寄存器 (FPGA 自动忽略 bit6 的 Tick_16)
    LDA NextBank_L
    STA MMC5_LYRIC_LO
    LDA NextBank_H
    STA MMC5_LYRIC_HI

    ; 指针前进 4 字节并加载下一句
    CLC
    LDA LyricPtr_L
    ADC #$04
    STA LyricPtr_L
    LDA LyricPtr_H
    ADC #$00
    STA LyricPtr_H

    LDY #$00
    LDA (LyricPtr_L), Y
    STA NextTick_L
    INY
    LDA (LyricPtr_L), Y
    STA NextTick_H
    INY
    LDA (LyricPtr_L), Y
    STA NextBank_L
    INY
    LDA (LyricPtr_L), Y
    STA NextBank_H
    ASL A
    ASL A
    LDA #$00
    ROL A
    STA NextTick_E
    JMP @CheckAdvance

@Done:
    RTS

; ==============================================================================
; 强制重算当前时间并立即刷新显存与歌词 (44100 Hz 16-Bit)
; ==============================================================================
Recalc_Current_Time:
    LDA CurrentPtr_3
    LSR A
    STA Div_Num_3
    LDA CurrentPtr_2
    ROR A
    STA Div_Num_2
    LDA CurrentPtr_1
    ROR A
    STA Div_Num_1
    LDA CurrentPtr_0
    ROR A
    STA Div_Num_0
    
    LDA #$00
    STA Div_Rem_0
    STA Div_Rem_1
    STA Div_Rem_2
    
    LDX #32
@DivLoop:
    ASL Div_Num_0
    ROL Div_Num_1
    ROL Div_Num_2
    ROL Div_Num_3
    ROL Div_Rem_0
    ROL Div_Rem_1
    ROL Div_Rem_2     
    SEC
    LDA Div_Rem_0
    SBC #$44                ; 44100 ($AC44) 低字节
    TAY               
    LDA Div_Rem_1
    SBC #$AC                ; 44100 ($AC44) 高字节
    PHA               
    LDA Div_Rem_2
    SBC #$00          
    BCC @RestoreStack 
    STA Div_Rem_2     
    PLA               
    STA Div_Rem_1     
    STY Div_Rem_0     
    INC Div_Num_0     
    JMP @NextBit
@RestoreStack:
    PLA               
@NextBit:
    DEX
    BNE @DivLoop
    
    LDA #$00
    STA CurMin
@SecLoop:
    SEC
    LDA Div_Num_0
    SBC #60           
    TAY
    LDA Div_Num_1
    SBC #0            
    BCC @SecDone      
    STY Div_Num_0
    STA Div_Num_1
    INC CurMin      
    JMP @SecLoop
@SecDone:
    LDA Div_Num_0
    STA CurSec      
    
    LDX CurMin
    LDA Table_Tens_Top, X
    STA DynMin_T_Top
    LDA Table_Tens_Bot, X
    STA DynMin_T_Bot
    LDA Table_Ones_Top, X
    STA DynMin_U_Top
    LDA Table_Ones_Bot, X
    STA DynMin_U_Bot
    
    LDX CurSec
    LDA Table_Tens_Top, X
    STA DynSec_T_Top
    LDA Table_Tens_Bot, X
    STA DynSec_T_Bot
    LDA Table_Ones_Top, X
    STA DynSec_U_Top
    LDA Table_Ones_Bot, X
    STA DynSec_U_Bot
    
    LDA DynMin_T_Top
    STA ADDR_MIN_T_TOP
    LDA DynMin_T_Bot
    STA ADDR_MIN_T_BOT
    LDA DynMin_U_Top
    STA ADDR_MIN_U_TOP
    LDA DynMin_U_Bot
    STA ADDR_MIN_U_BOT
    
    LDA DynSec_T_Top
    STA ADDR_SEC_T_TOP
    LDA DynSec_T_Bot
    STA ADDR_SEC_T_BOT
    LDA DynSec_U_Top
    STA ADDR_SEC_U_TOP
    LDA DynSec_U_Bot
    STA ADDR_SEC_U_BOT
    
    ; 将除法余数保存到亚秒累加器，使快进/快退松手后的跳秒完美连续
    LDA Div_Rem_0
    STA SubSec_L
    LDA Div_Rem_1
    STA SubSec_H

    ; 同步歌词到当前指针位置
    JSR Sync_Lyric_To_Ptr
    RTS
	
Render_Sys_UI:
@WaitV:
    BIT $2002
    BPL @WaitV              
    
    LDA SysShowState
    BNE @Show_Text
    
@Hide_Text:
    LDX #$00
    LDA #TILE_SPACE_TOP
@Hide_Top:
    STA $5F73, X
    INX
    CPX #10
    BNE @Hide_Top
    
    LDX #$00
    LDA #TILE_SPACE_BOT
@Hide_Bot:
    STA $5F93, X
    INX
    CPX #10
    BNE @Hide_Bot
    RTS

@Show_Text:
    LDA #TILE_S_TOP
    STA $5F73
    STA $5F75
    LDA #TILE_Y_TOP
    STA $5F74
    LDA #TILE_COLON_TOP
    STA $5F76
    LDA #TILE_SPACE_TOP
    STA $5F77
    
    LDA #TILE_S_BOT
    STA $5F93
    STA $5F95
    LDA #TILE_Y_BOT
    STA $5F94
    LDA #TILE_COLON_BOT
    STA $5F96
    LDA #TILE_SPACE_BOT
    STA $5F97

    LDA SystemRegion
    CMP #$00
    BEQ @Draw_PAL
    CMP #$01
    BEQ @Draw_NTSC
    JMP @Draw_DENDY

@Draw_PAL:
    LDA #TILE_P_TOP
    STA $5F78
    LDA #TILE_A_TOP
    STA $5F79
    LDA #TILE_L_TOP
    STA $5F7A
    LDA #TILE_SPACE_TOP  
    STA $5F7B
    STA $5F7C
    
    LDA #TILE_P_BOT
    STA $5F98
    LDA #TILE_A_BOT
    STA $5F99
    LDA #TILE_L_BOT
    STA $5F9A
    LDA #TILE_SPACE_BOT
    STA $5F9B
    STA $5F9C
    RTS

@Draw_NTSC:
    LDA #TILE_N_TOP
    STA $5F78
    LDA #TILE_T_TOP
    STA $5F79
    LDA #TILE_S_TOP
    STA $5F7A
    LDA #TILE_C_TOP
    STA $5F7B
    LDA #TILE_SPACE_TOP
    STA $5F7C
    
    LDA #TILE_N_BOT
    STA $5F98
    LDA #TILE_T_BOT
    STA $5F99
    LDA #TILE_S_BOT
    STA $5F9A
    LDA #TILE_C_BOT
    STA $5F9B
    LDA #TILE_SPACE_BOT
    STA $5F9C
    RTS

@Draw_DENDY:
    LDA #TILE_D_TOP
    STA $5F78
    STA $5F7B
    LDA #TILE_E_TOP
    STA $5F79
    LDA #TILE_N_TOP
    STA $5F7A
    LDA #TILE_Y_TOP
    STA $5F7C
    
    LDA #TILE_D_BOT
    STA $5F98
    STA $5F9B
    LDA #TILE_E_BOT
    STA $5F99
    LDA #TILE_N_BOT
    STA $5F9A
    LDA #TILE_Y_BOT
    STA $5F9C
    RTS
