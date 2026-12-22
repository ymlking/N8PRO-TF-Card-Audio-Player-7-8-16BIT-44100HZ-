; ==============================================================================
; N8 Pro 44.1kHz 16/8/7-Bit 硬件直通流媒体播放器 + 46.44ms 歌词/无歌词双版 (main.asm)
; ==============================================================================

.include "build_config.inc"  

; NES 2.0 头部: 64KB PRG (4x16KB) + 动态扩展至最大 7.5MB CHR-ROM (Mapper 5)
.db "NES", $1A
.db $04
.db ROM_CHR_8K_LO
.db $50
.db $08
.db $00
.db ROM_CHR_8K_HI_NIB
.db $00, $00, $00, $00, $00, $00

.include "constants.inc"

; ==============================================================================
; [PRG BANK 0..2] (48KB) - 17-Bit 歌词时间轴索引库 ($8000-$BFFF, 16KB 切换窗口)
; ==============================================================================
.base $8000
.incbin "lyric_banks.bin"

; ==============================================================================
; [PRG BANK 3] (16KB) - 全局系统、字典库与硬件流控中心 ($C000 - $FFFF)
; ==============================================================================
.base $C000
.include "ui_numbers.inc"
.include "track_meta.inc"   

UI_Nametable_Data:
    .incbin "ui_nametable.bin"

TrackTemplate:
    IF ROM_IS_255_MODE == 0
        .byte "TRACK00.PCM" 
    ELSE
        .byte "TRK000.PCM"
    ENDIF

.pad $E000

; ==============================================================================
; 核心逻辑执行区 ($E000 - $FFF9)
; ==============================================================================
.base $E000

Load_New_Track:
    LDA #COLOR_OPEN
    JSR Set_Debug_Color

    ; 确保硬件流处于关闭且 FIFO 干净状态，以便 6502 与 ARM 正常通信
    JSR HW_Stop_And_Flush

    JSR Update_File_Name
    JSR Open_Dynamic_PCM
    BCC Get_Track_Size
    
    JMP Go_Next_Track   

Get_Track_Size:
    LDA #$00
    STA CurrentPtr_0
    STA CurrentPtr_1
    STA CurrentPtr_2
    STA CurrentPtr_3
    
    JSR Recalc_Current_Time     

    LDX CurrentTrack          
    LDA Table_FileSize_0, X
    STA FileSize_0
    LDA Table_FileSize_1, X
    STA FileSize_1        
    STA Track_Chunks_L        
    LDA Table_FileSize_2, X
    STA FileSize_2        
    STA Track_Chunks_H    
    LDA Table_FileSize_3, X
    STA FileSize_3        
    STA Track_Chunks_E          

    JSR Calc_Total_Time

@WaitVBlank_TimeInit:
    BIT $2002
    BPL @WaitVBlank_TimeInit

    JSR Load_Track_Text         
    JSR Update_Status_UI        
    JSR Force_Render_Status_UI  
    JSR Update_Track_UI         

    LDA Track_Chunks_E
    BNE Stream_Router_Init
    LDA Track_Chunks_H
    BNE Stream_Router_Init
    LDA Track_Chunks_L
    CMP #$08
    BCS Stream_Router_Init
    JMP Go_Next_Track

; ==============================================================================
; 启动硬件流播放引擎
; ==============================================================================
Stream_Router_Init:
    ; 先清空残留 FIFO
    JSR HW_Stop_And_Flush

Stream_Router_Init_NoFlush:
    ; 判断当前是停止/暂停状态，还是播放状态
    LDA PlayState
    CMP #$01
    BEQ @Start_HW_16Bit
    CMP #$02
    BEQ @Start_HW_8Bit
    CMP #$04
    BEQ @Start_HW_7Bit
    JMP Paused_Loop     

@Start_HW_16Bit:
    SEI
    LDA #COLOR_PLAY16
    JSR Set_Debug_Color
    LDA #$03                ; bit0=1(启动流并开启自动吞ACK), bit1=1(16-Bit满血输出)
    STA MMC5_HW_PCM
    JMP Hardware_Play_Loop

@Start_HW_8Bit:
    SEI
    LDA #COLOR_PLAY8
    JSR Set_Debug_Color
    LDA #$01                ; bit0=1(启动流并开启自动吞ACK), bit1=0(8-Bit量化输出)
    STA MMC5_HW_PCM
    JMP Hardware_Play_Loop

@Start_HW_7Bit:
    LDA #COLOR_PLAY7
    JSR Set_Debug_Color
    LDA #$05                ; bit0=1(启动流), bit2=1(7-Bit 2A03 IRQ 推流模式)
    STA MMC5_HW_PCM
    CLI                     ; 允许 FPGA 以 44100Hz 触发 IRQ 推流至 $4011
    JMP Hardware_Play_Loop

; ==============================================================================
; 硬件全自动 44.1kHz 流播放主循环 (CPU 负责看门狗喂水、歌词推进、按键 UI 及 7-bit IRQ)
; ==============================================================================
Hardware_Play_Loop:
    INC Entropy

    ; 1. 检查 $5018 bit 5 (fifo_need_data: 余量 < 2048 字节 且 上一包已收齐时为 1)
    LDA MMC5_HW_PCM
    AND #$20
    BNE @Check_Remain_Chunks
    JMP @Check_VBlank_UI

@Check_Remain_Chunks:
    ; 2. 检查文件剩余区块是否还够 1024 字节 (4 个 256B 页)
    LDA Track_Chunks_E
    BNE @Do_Feed_1KB
    LDA Track_Chunks_H
    BNE @Do_Feed_1KB
    LDA Track_Chunks_L
    CMP #$04
    BCS @Do_Feed_1KB

    ; 剩余不足 1KB，等待 FIFO 内的尾音彻底播完 (!fifo_empty == 0) 后切下一首
@Wait_Tail_Drain:
    LDA MMC5_HW_PCM
    BMI @Wait_Tail_Drain
    JSR HW_Stop_And_Flush
    JMP Go_Next_Track

@Do_Feed_1KB:
    ; 3. 向 ARM 发送 CMD_F_FRD 请求 1024 字节 ($00000400)
    LDA #$2B
    STA REG_FIFO_DATA
    LDA #$D4
    STA REG_FIFO_DATA
    LDA #CMD_F_FRD
    STA REG_FIFO_DATA
    LDA #$35
    STA REG_FIFO_DATA
    LDA #$00
    STA REG_FIFO_DATA
    LDA #$04
    STA REG_FIFO_DATA
    LDA #$00
    STA REG_FIFO_DATA
    STA REG_FIFO_DATA

    ; 4. 推进文件指针 CurrentPtr += 1024 ($0400)，剩余块 Track_Chunks -= 4
    CLC
    LDA CurrentPtr_1
    ADC #$04
    STA CurrentPtr_1
    LDA CurrentPtr_2
    ADC #$00
    STA CurrentPtr_2
    LDA CurrentPtr_3
    ADC #$00
    STA CurrentPtr_3

    SEC
    LDA Track_Chunks_L
    SBC #$04
    STA Track_Chunks_L
    LDA Track_Chunks_H
    SBC #$00
    STA Track_Chunks_H
    LDA Track_Chunks_E
    SBC #$00
    STA Track_Chunks_E

    IF ROM_LYRIC_MODE == 1
        ; 5. 推进 46.44ms 硬件歌词状态机
        JSR Update_Lyric_Playback
    ENDIF

    ; 6. 精确累加亚秒采样数：1024 字节 = 512 个 16-bit 采样 ($0200)
    ;    每满 44100 个采样 ($AC44) 精确进 1 秒
    CLC
    LDA SubSec_H
    ADC #$02
    STA SubSec_H
    CMP #$AC
    BCC @Check_VBlank_UI
    BNE @Do_One_Second
    LDA SubSec_L
    CMP #$44
    BCC @Check_VBlank_UI

@Do_One_Second:
    SEC
    LDA SubSec_L
    SBC #$44
    STA SubSec_L
    LDA SubSec_H
    SBC #$AC
    STA SubSec_H

    INC CurSec
    LDA CurSec
    CMP #60
    BCC @Refresh_Time_Tiles
    LDA #$00
    STA CurSec
    INC CurMin

@Refresh_Time_Tiles:
    LDX CurMin
    LDA Table_Tens_Top, X
    STA ADDR_MIN_T_TOP
    LDA Table_Tens_Bot, X
    STA ADDR_MIN_T_BOT
    LDA Table_Ones_Top, X
    STA ADDR_MIN_U_TOP
    LDA Table_Ones_Bot, X
    STA ADDR_MIN_U_BOT

    LDX CurSec
    LDA Table_Tens_Top, X
    STA ADDR_SEC_T_TOP
    LDA Table_Tens_Bot, X
    STA ADDR_SEC_T_BOT
    LDA Table_Ones_Top, X
    STA ADDR_SEC_U_TOP
    LDA Table_Ones_Bot, X
    STA ADDR_SEC_U_BOT

; ------------------------------------------------------------------------------
; 播放期间的按键扫描与实时响应
; ------------------------------------------------------------------------------
@Check_VBlank_UI:
    BIT $2002
    BPL @Continue_Play_Loop

    JSR ReadJoypad_Full
    LDA JoypadState
    EOR JoypadLast
    AND JoypadState
    STA JoypadTemp

    LDA DelayCounter
    BEQ @Check_Play_Btns
    DEC DelayCounter
    JMP @Continue_Play_Loop

@Check_Play_Btns:
    LDA JoypadTemp
    BEQ @Continue_Play_Loop
    LDA #$08
    STA DelayCounter

    LDA JoypadTemp
    AND #$01
    BEQ @Chk_Left
    JSR HW_Stop_And_Flush
    JMP Ev_FFwd
@Chk_Left:
    LDA JoypadTemp
    AND #$02
    BEQ @Chk_Down
    JSR HW_Stop_And_Flush
    JMP Ev_Rewind
@Chk_Down:
    LDA JoypadTemp
    AND #$04
    BEQ @Chk_Up
    JSR HW_Stop_And_Flush
    JMP Ev_Next
@Chk_Up:
    LDA JoypadTemp
    AND #$08
    BEQ @Chk_Start
    JSR HW_Stop_And_Flush
    JMP Ev_Prev
@Chk_Start:
    LDA JoypadTemp
    AND #$10
    BEQ @Chk_Select
    JSR Ev_ToggleBit_Realtime
    JMP @Continue_Play_Loop
@Chk_Select:
    LDA JoypadTemp
    AND #$20
    BEQ @Chk_B
    JSR Ev_ToggleMode
    JMP @Continue_Play_Loop
@Chk_B:
    LDA JoypadTemp
    AND #$40
    BEQ @Chk_A
    JSR HW_Stop_And_Flush
    JMP Ev_Stop
@Chk_A:
    LDA JoypadTemp
    AND #$80
    BEQ @Continue_Play_Loop
    JMP Ev_PlayPause

@Continue_Play_Loop:
    JMP Hardware_Play_Loop

; ==============================================================================
; 暂停 / 待机主循环
; ==============================================================================
Paused_Loop:
    SEI
    LDA #$00
    STA MMC5_HW_PCM
    LDA #COLOR_PAUSE
    JSR Set_Debug_Color
@Loop:
    INC Entropy         
    JSR ReadJoypad_Full

    LDA JoypadState
    EOR JoypadLast
    AND JoypadState
    STA JoypadTemp
    LDA JoypadState
    STA JoypadLast

    BIT $2002
    BPL @Check_Cooldown

    ; 长按 B 键 2 秒 (120 帧) 显示/隐藏 SYS 制式信息
    LDA JoypadState
    AND #$40            
    BEQ @Release_B
@Hold_B:
    LDA HoldB_Lock
    BNE @End_Hold_Logic 
    INC HoldB_Timer
    LDA HoldB_Timer
    CMP #120            
    BNE @End_Hold_Logic
    
    LDA SysShowState
    EOR #$01
    STA SysShowState
    LDA #$01
    STA HoldB_Lock      
    JSR Render_Sys_UI
    JMP @End_Hold_Logic

@Release_B:
    LDA #$00
    STA HoldB_Timer     
    STA HoldB_Lock      

@End_Hold_Logic:
    LDA DelayCounter
    BEQ @Check_Cooldown
    DEC DelayCounter

@Check_Cooldown:
    LDA DelayCounter
    BEQ @Check_Btns
    JMP @Loop           

@Check_Btns:
    LDA JoypadTemp
    BEQ @Skip_Btns
    LDA #$0C
    STA DelayCounter
@Skip_Btns:

    LDA JoypadTemp
    AND #$08            
    BEQ @SkipPrev
    JMP Ev_Prev
@SkipPrev:

    LDA JoypadTemp
    AND #$04            
    BEQ @SkipNext
    JMP Ev_Next
@SkipNext:

    LDA JoypadTemp
    AND #$80            
    BEQ @SkipPlay
    JMP Ev_PlayPause
@SkipPlay:

    LDA JoypadTemp
    AND #$40            
    BEQ @SkipStop
    JMP Ev_Stop
@SkipStop:

    LDA JoypadTemp
    AND #$10            
    BEQ @SkipBit
    JMP Ev_ToggleBit
@SkipBit:

    LDA JoypadTemp
    AND #$20            
    BEQ @SkipMode
    JSR Ev_ToggleMode   
    JMP @Loop           
@SkipMode:

    JMP @Loop

Action_Resync:
    JSR HW_Stop_And_Flush
    LDA CurrentPtr_0
    STA TargetPtr_0
    LDA CurrentPtr_1
    STA TargetPtr_1
    LDA CurrentPtr_2
    STA TargetPtr_2
    LDA CurrentPtr_3
    STA TargetPtr_3
    JSR Set_File_Pointer
    JSR Update_Remaining_Chunks
    JMP Stream_Router_Init

Ev_Next:
    LDA PlayMode
    CMP #$04                
    BEQ @DoRandomNext       
    LDA #$04                
    STA TempBtnMask
    LDA #$01                
    STA ScrollDir
    JMP Track_Scroll_Entry
@DoRandomNext:
    JSR Shuffle_Pick_Next   
    JMP Load_New_Track

Ev_Prev:
    LDA PlayMode
    CMP #$04                
    BEQ @DoRandomPrev       
    LDA #$08                
    STA TempBtnMask
    LDA #$FF                
    STA ScrollDir
    JMP Track_Scroll_Entry
@DoRandomPrev:
    JSR Shuffle_Pick_Next   
    JMP Load_New_Track

; ==============================================================================
Track_Scroll_Entry:
    IF ROM_LYRIC_MODE == 1
        ; 长按切歌浏览期间清空上一首歌词，松手落地后自动显示新曲第一句
        LDA #$00
        STA MMC5_LYRIC_LO
        LDA #$84
        STA MMC5_LYRIC_HI
    ENDIF

    JSR Apply_Scroll_Step
    JSR Load_Track_Text     
    JSR Update_Track_UI     

    LDA #30
    STA ScrollTimer
@Wait05s:
    JSR Wait_VBlank_And_Read
    LDA JoypadState
    AND TempBtnMask
    BEQ @ExecuteLoad        
    DEC ScrollTimer
    BNE @Wait05s

@FastScrollLoop:
    LDA #6
    STA ScrollTimer
@WaitTick:
    JSR Wait_VBlank_And_Read
    LDA JoypadState
    AND TempBtnMask
    BEQ @ExecuteLoad        
    DEC ScrollTimer
    BNE @WaitTick

    JSR Apply_Scroll_Step
    JSR Load_Track_Text     
    JSR Update_Track_UI     
    JMP @FastScrollLoop     

@ExecuteLoad:
    JMP Load_New_Track      

Apply_Scroll_Step:
    LDA ScrollDir
    CMP #$01
    BEQ @GoNext
@GoPrev:
    DEC CurrentTrack
    BNE @Done
    LDA MaxTrack            
    STA CurrentTrack
    RTS
@GoNext:
    INC CurrentTrack
    LDA MaxTrack
    CMP CurrentTrack
    BCS @Done               
    LDA #$01
    STA CurrentTrack
@Done:
    RTS

Wait_VBlank_And_Read:
    INC Entropy             
@VBWait:
    BIT $2002               
    BPL @VBWait
    JSR ReadJoypad_Full     
    RTS
	
Ev_PlayPause:
    LDA PlayState
    CMP #$01
    BEQ @ToPause
    CMP #$02
    BEQ @ToPause
    CMP #$04
    BEQ @ToPause

@ToPlay:
    LDA Bitmode
    BNE @ApplyPlay
    LDA #$01
    STA Bitmode
@ApplyPlay:
    STA PlayState
    JSR Update_Status_UI        
@WaitVBlank_Play:
    LDA $2002
    BPL @WaitVBlank_Play
    JSR Force_Render_Status_UI
    BIT MMC5_HW_PCM
    BMI @DirectResume
    JMP Action_Resync
@DirectResume:
    JMP Stream_Router_Init_NoFlush

@ToPause:
    SEI
    STA Bitmode
    JSR Ramp_2A03_To_Center
    LDA #$00
    STA MMC5_HW_PCM
    LDY #$06
    LDX #$00
@WaitPauseInFlight:
    DEX
    BNE @WaitPauseInFlight
    DEY
    BNE @WaitPauseInFlight

    LDA #$03               
    STA PlayState
    JSR Update_Status_UI        
@WaitVBlank_Pause:
    LDA $2002
    BPL @WaitVBlank_Pause
    JSR Force_Render_Status_UI
    JMP Paused_Loop

Ev_Stop:
    JSR HW_Stop_And_Flush
    LDA #$00
    STA PlayState
    JSR Update_Status_UI        

    LDA #$00
    STA TargetPtr_0
    STA TargetPtr_1
    STA TargetPtr_2
    STA TargetPtr_3
    JSR Set_File_Pointer        
    JSR Update_Remaining_Chunks 
    JSR Recalc_Current_Time     

@WaitVBlank_Stop:
    LDA $2002
    BPL @WaitVBlank_Stop
    JSR Force_Render_Status_UI
    JMP Paused_Loop           

Ev_ToggleBit_Realtime:
    LDA Bitmode
    CMP #$01
    BEQ @SwitchTo8
    CMP #$02
    BEQ @SwitchTo7
@SwitchTo16:
    SEI
    JSR Ramp_2A03_To_Center
    LDA #$01
    STA Bitmode
    STA PlayState
    LDA #$03
    STA MMC5_HW_PCM
    JMP @UpdateUI
@SwitchTo8:
    SEI
    LDA #$02
    STA Bitmode
    STA PlayState
    LDA #$01
    STA MMC5_HW_PCM
    JMP @UpdateUI
@SwitchTo7:
    LDA #$04
    STA Bitmode
    STA PlayState
    LDA #$05
    STA MMC5_HW_PCM
    CLI
@UpdateUI:
    JSR Update_Bit_UI
    RTS

Ev_ToggleBit:
    LDA Bitmode
    CMP #$01
    BEQ @Set8
    CMP #$02
    BEQ @Set7
@Set16:
    LDA #$01
    JMP @SaveBit
@Set8:
    LDA #$02
    JMP @SaveBit
@Set7:
    LDA #$04
@SaveBit:
    STA Bitmode
    
@WaitVBlank_Bit:
    LDA $2002
    BPL @WaitVBlank_Bit
    JSR Update_Bit_UI           
    JMP Paused_Loop
	
Ev_ToggleMode:
    INC PlayMode
    LDA PlayMode
    CMP #$05
    BCC @SaveMode
    LDA #$00            
@SaveMode:
    STA PlayMode
    JSR Update_Mode_UI          

    LDA PlayMode
    CMP #$04                
    BNE @SkipEntropy        
    LDA RandomSeed          
    EOR Entropy             
    BNE @StoreSeed          
    LDA #$11                
@StoreSeed:
    STA RandomSeed          
    JSR Shuffle_Init        
@SkipEntropy:
    RTS

.include "sdc.asm"
.include "utils.asm"
.include "ui_utils.asm"

; ==============================================================================
; [引导区] 开机制式检测与初始化
; ==============================================================================
RESET:
    SEI
    CLD
    LDX #$40
    STX $4017
    LDX #$FF
    TXS
    INX
    STX $4010
    STX $2000
    STX $2001

    ; 预置 2A03 DAC 中心电平，消除首次进入 7-Bit 模式时的直流跳变爆音
    LDA #$40
    STA APU_PCM_DAC

    LDA #$08
    STA MMC5_HW_PCM
    LDA #$00
    STA MMC5_HW_PCM

@VblankWait1:
    BIT $2002
    BPL @VblankWait1
@VblankWait2:
    BIT $2002
    BPL @VblankWait2

    LDA #$00
    STA $0200
    LDA $2002           ; 清空残留 VBlank 标志
    LDA #$80
    STA $2000           ; 临时开启 NMI，用硬件边沿精准对齐第 3 帧起点
@WaitNmiStart:
    BIT $0200
    BPL @WaitNmiStart

    LDA #$00
    STA $0200
    LDY #$00
    LDX #$00
    .align 16, $EA      ; 显式用 NOP ($EA) 填充，绝不插 BRK 且绝不跨页
@MeasureSpeed:
    INX                 ; 2 周期
    BNE @SkipY          ; 3 周期 (跳转) / 2 周期 (不跳)
    INY                 ; 2 周期
@SkipY:
    BIT $0200           ; 4 周期 (绝对寻址，与原 BIT $2002 严格等周期)
    BPL @MeasureSpeed   ; 3 周期 (跳转)

    LDA #$00
    STA $2000           ; 测速完毕立即关闭 NMI
    
    CPY #$0B
    BCS @SetDendy
    CPY #$0A
    BCS @SetPAL
    
@SetNTSC:
    LDA #$01
    STA SystemRegion
    LDA #$14            
    JMP @ApplyColor
@SetPAL:
    LDA #$00
    STA SystemRegion
    LDA #$1A            
    JMP @ApplyColor
@SetDendy:
    LDA #$02
    STA SystemRegion
    LDA #$27         
    
@ApplyColor:
    PHA                 
    LDA #$3F
    STA $2006
    LDA #$00
    STA $2006
    PLA
    STA $2007
    LDA #$00
    STA $2006
    STA $2006
    
    LDX #10
@DelayColor:
@WaitV:
    BIT $2002
    BPL @WaitV
    DEX
    BNE @DelayColor

    LDA #$01
    STA MMC5_PRG_MODE   
    LDA #$80
    STA MMC5_PRG_1      ; $8000-$BFFF 默认指向歌词 Bank 0
    LDA #$86            
    STA MMC5_PRG_3      ; $C000-$FFFF 固定系统与主逻辑

    LDA #$00
    STA MMC5_PCM_CTRL

@VblankWait_A:
    BIT $2002
    BPL @VblankWait_A
@VblankWait_B:
    BIT $2002
    BPL @VblankWait_B

    JSR Init_UI
	
    LDA #$01
    STA CurrentTrack
    STA Bitmode         ; 默认开启 16-Bit 满血模式

    JSR Update_Bit_UI           
       
    LDA #$00            ; 开机默认“待机”
    STA PlayState
    JSR Update_Status_UI
    JSR Force_Render_Status_UI
	
    LDA #$00
    STA PlayMode 
    JSR Update_Mode_UI          
    
    LDA #COLOR_INIT
    JSR Set_Debug_Color

@Boot_Drain:
    LDA REG_FIFO_STAT
    BMI @Boot_Drain_Done
    LDA REG_FIFO_DATA
    JMP @Boot_Drain
@Boot_Drain_Done:

    JSR Wait_Status         
    JSR Get_Current_Dir
	
    LDA #ROM_TOTAL_TRACKS
    STA MaxTrack

    LDA #$00
    STA PlayMode 
    LDA #$11                
    STA RandomSeed          
    JSR Shuffle_Init        

    LDA #$01
    STA CurrentTrack        
 
    LDA #$00
    STA SysShowState
    STA HoldB_Timer
    STA HoldB_Lock

    JMP Load_New_Track

; ==============================================================================
; 44100Hz 7-Bit 2A03 硬件推流极速中断服务程序 (含硬件响应共 28 周期)
; ==============================================================================
IRQ_7Bit_Stream:
    PHA                     ; 3 周期
    LDA MMC5_HW_7BIT        ; 4 周期 (读 $5019 获取 7-bit 采样并自动清除 FPGA IRQ)
    STA APU_PCM_DAC         ; 4 周期 (直写 2A03 $4011 DAC)
    PLA                     ; 4 周期
    RTI                     ; 6 周期

NMI_Region:
    DEC $0200               ; $00 -> $FF (bit7=1)，不破坏 A/X/Y，RTI 自动恢复标志位
    RTI

; ==============================================================================
; 中断向量表
; ==============================================================================
    .pad $FFFA,$EA
    .word NMI_Region
    .word RESET     
    .word IRQ_7Bit_Stream

    .incbin "chrrom.chr"
