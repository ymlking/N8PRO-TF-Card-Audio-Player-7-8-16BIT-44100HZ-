; ==============================================================================
; 基础工具与辅助逻辑 (44100Hz 16/8/7-Bit 数学库 & 静音极速快进/快退)
; ==============================================================================

; --- 停止硬件音频流并安全排空在途 SPI 数据包 ---
HW_Stop_And_Flush:
    SEI                     ; 立即屏蔽 7-Bit 2A03 推流 IRQ，防止切歌/寻址时打断通信
    JSR Ramp_2A03_To_Center ; 退出 7-Bit 时将 $4011 平滑归回 $40，彻底消爆音
    ; 先关闭流模式但暂不复位 FIFO，等待约 17ms 确保 STM32 跨簇读取的在途 1KB 包完全落地
    LDA #$00
    STA MMC5_HW_PCM
    LDY #$18
    LDX #$00
@WaitInFlight:
    DEX
    BNE @WaitInFlight
    DEY
    BNE @WaitInFlight

    LDA #$08
    STA MMC5_HW_PCM         ; 触发硬件 FIFO 指针归零并强制静音
    LDX #$40
@WaitFlush:
    DEX
    BNE @WaitFlush
    LDA #$00
    STA MMC5_HW_PCM         ; 释放 FIFO 复位，交还给 6502 正常文件通信
    JSR N8_Safe_Vacuum
    RTS

Go_Next_Track:
    LDA PlayMode
    CMP #$00
    BEQ Mode_LP             
    CMP #$01
    BEQ Mode_LR             
    CMP #$02
    BEQ Mode_SP             
    CMP #$03
    BEQ Mode_SR             
    CMP #$04
    BEQ Mode_RD             

Mode_LR:
    INC CurrentTrack
    LDA MaxTrack
    CMP CurrentTrack
    BCS @Do_Switch
    LDA #$01
    STA CurrentTrack
@Do_Switch:
    JMP Load_New_Track 

Mode_SR:
    JMP Load_New_Track      

Mode_LP:
    LDA MaxTrack
    CMP CurrentTrack
    BEQ @End_Of_List        
    INC CurrentTrack
    JMP Load_New_Track
@End_Of_List:
    LDA #$00                
    STA PlayState
    LDA #$01
    STA CurrentTrack
    JMP Load_New_Track      

Mode_SP:
    JMP Ev_Stop             

Mode_RD:
    LDA MaxTrack
    CMP #$02
    BCC Mode_SR             
    JSR Shuffle_Pick_Next   
    JMP Load_New_Track

; ==============================================================================
; 随机洗牌算法 (LFSR 引擎)
; ==============================================================================
Shuffle_Pick_Next:
    LDA MaxTrack
    CMP #$02
    BCC @Single_Track_Exit
    LDA PlayedCount
    CMP MaxTrack
    BCC @Do_Random_Find
    JSR Shuffle_Init
@Do_Random_Find:
    JSR LFSR_Generate
    LDA RandomSeed
@Mod_Loop:
    CMP MaxTrack
    BCC @Mod_Done
    SBC MaxTrack
    JMP @Mod_Loop
@Mod_Done:
    CLC
    ADC #$01
    TAX
    ; --- [修复] 刚重置牌堆时避开当前曲目，防止连播两遍 ---
    LDA PlayedCount
    BNE @Check_Pool
    CPX CurrentTrack
    BNE @Check_Pool
    INX
    CPX MaxTrack
    BCC @Check_Pool
    BEQ @Check_Pool
    LDX #$01
    ; ----------------------------------------------------
@Check_Pool:
    LDA Played_Flags, X
    BEQ @Found_Fresh_Track
    INX
    CPX MaxTrack
    BCC @No_Wrap
    BEQ @No_Wrap
    LDX #$01
@No_Wrap:
    JMP @Check_Pool
@Found_Fresh_Track:
    LDA #$01
    STA Played_Flags, X
    INC PlayedCount
    STX CurrentTrack
@Single_Track_Exit:
    RTS

LFSR_Generate:
    LDA RandomSeed
    EOR Entropy       
    BNE @Do_Shift     
    LDA #$11                       
@Do_Shift:
    LSR A                   
    BCC @Skip_XOR
    EOR #$B4                
@Skip_XOR:
    STA RandomSeed
    RTS

Shuffle_Init:
    LDA #$00
    STA PlayedCount
    LDX MaxTrack
@ClearLoop:
    STA Played_Flags, X     
    DEX
    BNE @ClearLoop
    RTS

; ==============================================================================
; 硬件通信基础辅助
; ==============================================================================
ReadJoypad_Full:
    LDA JoypadState
    STA JoypadLast
    LDA #$01
    STA $4016
    LDA #$00
    STA $4016
    LDX #$08
@JoyLoop:
    LDA $4016
    LSR A
    ROL JoypadState
    DEX
    BNE @JoyLoop
    RTS

N8_Safe_Vacuum:
    LDX #$10            
@Loop:
    LDA REG_FIFO_STAT
    BMI @Done           
    LDA REG_FIFO_DATA   
    DEX
    BNE @Loop
@Done:
    RTS

; ==============================================================================
; 32位核心数学引擎 (44100 Hz 16-Bit: 1秒 = 88200 字节, 10秒 = 882000 字节 = $0D7550)
; ==============================================================================
Add32_10Sec:
    CLC
    LDA CurrentPtr_0
    ADC #$50
    AND #$FE                ; 强制保持 2 字节偶数对齐，防止 16-bit 高低字节反转
    STA TargetPtr_0
    LDA CurrentPtr_1
    ADC #$75
    STA TargetPtr_1
    LDA CurrentPtr_2
    ADC #$0D
    STA TargetPtr_2
    LDA CurrentPtr_3
    ADC #$00
    STA TargetPtr_3
    RTS

Sub32_10Sec:
    SEC
    LDA CurrentPtr_0
    SBC #$50
    AND #$FE                ; 强制保持 2 字节偶数对齐
    STA TargetPtr_0
    LDA CurrentPtr_1
    SBC #$75
    STA TargetPtr_1
    LDA CurrentPtr_2
    SBC #$0D
    STA TargetPtr_2
    LDA CurrentPtr_3
    SBC #$00
    STA TargetPtr_3
    RTS

Cmp32_Target_FileSize:
    LDA TargetPtr_3
    CMP FileSize_3
    BNE @Done
    LDA TargetPtr_2
    CMP FileSize_2
    BNE @Done
    LDA TargetPtr_1
    CMP FileSize_1
    BNE @Done
    LDA TargetPtr_0
    CMP FileSize_0
@Done:
    RTS

Calc_Total_Time:
    ; 先将字节数右移 1 位除以 2 转换为 16-bit 采样数，再除以 44100 ($AC44)
    LDA FileSize_3
    LSR A
    STA Div_Num_3
    LDA FileSize_2
    ROR A
    STA Div_Num_2
    LDA FileSize_1
    ROR A
    STA Div_Num_1
    LDA FileSize_0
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
    STA TrackMin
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
    INC TrackMin      
    JMP @SecLoop
@SecDone:
    LDA Div_Num_0
    STA TrackSec      
    RTS
	
Update_Remaining_Chunks:
    SEC
    LDA FileSize_0
    SBC CurrentPtr_0

    LDA FileSize_1         
    SBC CurrentPtr_1
    STA Track_Chunks_L
    
    LDA FileSize_2
    SBC CurrentPtr_2
    STA Track_Chunks_H
    
    LDA FileSize_3
    SBC CurrentPtr_3
    STA Track_Chunks_E
    RTS

; ==============================================================================
; 欠款比对与扣除数学库
; ==============================================================================
Cmp32_Debt_FileSize:
    LDA DebtPtr_3
    CMP FileSize_3
    BNE @Done
    LDA DebtPtr_2
    CMP FileSize_2
    BNE @Done
    LDA DebtPtr_1
    CMP FileSize_1
    BNE @Done
    LDA DebtPtr_0
    CMP FileSize_0
@Done:
    RTS

Sub32_Debt_FileSize:
    SEC
    LDA DebtPtr_0
    SBC FileSize_0
    AND #$FE
    STA DebtPtr_0
    LDA DebtPtr_1
    SBC FileSize_1
    STA DebtPtr_1
    LDA DebtPtr_2
    SBC FileSize_2
    STA DebtPtr_2
    LDA DebtPtr_3
    SBC FileSize_3
    STA DebtPtr_3
    RTS
	
; ==============================================================================
; 终极静音极速快进/快退引擎 (纯 UI 假跑，松手真实结算)
; ==============================================================================
Ev_FFwd:
    LDA #$01                
    STA TempBtnMask
    LDA #$01                
    STA ScrollDir
    JMP Fast_Seek_Entry

Ev_Rewind:
    LDA #$02                
    STA TempBtnMask
    LDA #$FF                
    STA ScrollDir
    JMP Fast_Seek_Entry

Fast_Seek_Entry:
    JSR HW_Stop_And_Flush
    LDA CurrentTrack
    STA TempTrackStart

    JSR Apply_Seek_Step

    LDA #30
    STA ScrollTimer
@Wait05s:
    JSR Wait_VBlank_And_Read
    LDA JoypadState
    AND TempBtnMask
    BEQ @ExecuteLoad        
    DEC ScrollTimer
    BNE @Wait05s

@FastSeekLoop:
    LDA #4
    STA ScrollTimer
@WaitTick:
    JSR Wait_VBlank_And_Read
    LDA JoypadState
    AND TempBtnMask
    BEQ @ExecuteLoad        
    DEC ScrollTimer
    BNE @WaitTick

    JSR Apply_Seek_Step
    JMP @FastSeekLoop

@ExecuteLoad:
    LDA CurrentTrack
    CMP TempTrackStart
    BEQ @SameTrackLoad      

@CrossTrackLoad:
    JSR Update_File_Name
    JSR Open_Dynamic_PCM
    BCS @LoadError          
    
    LDA #CMD_F_AVB
    JSR TX_Command
    JSR N8_Safe_Vacuum      

@SameTrackLoad:
    ; 强制保证跳转目标为偶数字节对齐
    LDA TargetPtr_0
    AND #$FE
    STA TargetPtr_0
    JSR Set_File_Pointer
    JSR Update_Remaining_Chunks
    
    LDA PlayState
    CMP #$00
    BNE @Resync
    LDA Bitmode
    BNE @SetPlayMode
    LDA #$01
@SetPlayMode:
    STA PlayState           
    JSR Update_Status_UI
@Resync:
    JMP Action_Resync       

@LoadError:
    LDA #$01
    STA CurrentTrack
    JMP Load_New_Track

Apply_Seek_Step:
    LDA ScrollDir
    CMP #$01
    BEQ @Do_FFwd
    
@Do_Rewind:
    JSR Sub32_10Sec
    BCC @Rewind_Cross       
    JMP @Apply_UI
@Rewind_Cross:
    JSR Fake_Rewind_Cross
    JMP @Apply_UI

@Do_FFwd:
    JSR Add32_10Sec
    JSR Cmp32_Target_FileSize
    BCS @FFwd_Cross         
    JMP @Apply_UI
@FFwd_Cross:
    JSR Fake_FFwd_Cross

@Apply_UI:
    LDA TargetPtr_0
    AND #$FE
    STA TargetPtr_0
    STA CurrentPtr_0
    LDA TargetPtr_1
    STA CurrentPtr_1
    LDA TargetPtr_2
    STA CurrentPtr_2
    LDA TargetPtr_3
    STA CurrentPtr_3
    
    JSR Recalc_Current_Time 
    
@WaitVBlank_UI:
    BIT $2002
    BPL @WaitVBlank_UI
    JSR Force_Render_Status_UI
    RTS

Fake_FFwd_Cross:
    SEC
    LDA TargetPtr_0
    SBC FileSize_0
    AND #$FE
    STA DebtPtr_0
    LDA TargetPtr_1
    SBC FileSize_1
    STA DebtPtr_1
    LDA TargetPtr_2
    SBC FileSize_2
    STA DebtPtr_2
    LDA TargetPtr_3
    SBC FileSize_3
    STA DebtPtr_3

@CheckDebtLoop:
    LDA PlayMode
    CMP #$00            
    BEQ @Mode_LP
    CMP #$01            
    BEQ @Mode_LR
    CMP #$02            
    BEQ @Mode_SP
    CMP #$03            
    BEQ @Mode_SR
    CMP #$04            
    BEQ @Mode_RD

@Mode_SP:
    JMP @Brake_To_Stop  

@Mode_LP:
    LDA CurrentTrack
    CMP MaxTrack
    BCC @Mode_LR        
    LDA #$01
    STA CurrentTrack    
    JMP @Brake_To_Stop  

@Mode_LR:
    INC CurrentTrack
    LDA MaxTrack
    CMP CurrentTrack
    BCS @FetchSize
    LDA #$01
    STA CurrentTrack
    JMP @FetchSize

@Mode_SR:
    JMP @FetchSize      

@Mode_RD:
    JSR Shuffle_Pick_Next 
    JMP @FetchSize

@Brake_To_Stop:
    PLA
    PLA
    PLA
    PLA
    LDA #$00
    STA PlayState
    JMP Load_New_Track

@FetchSize:
    LDX CurrentTrack
    LDA Table_FileSize_0, X
    STA FileSize_0
    LDA Table_FileSize_1, X
    STA FileSize_1
    LDA Table_FileSize_2, X
    STA FileSize_2
    LDA Table_FileSize_3, X
    STA FileSize_3

    JSR Cmp32_Debt_FileSize
    BCC @DebtCleared        

    JSR Sub32_Debt_FileSize 
    JMP @CheckDebtLoop      

@DebtCleared:
    JSR Calc_Total_Time
    JSR Load_Track_Text
    JSR Update_Track_UI

    LDA DebtPtr_0
    AND #$FE
    STA TargetPtr_0
    LDA DebtPtr_1
    STA TargetPtr_1
    LDA DebtPtr_2
    STA TargetPtr_2
    LDA DebtPtr_3
    STA TargetPtr_3
    RTS

Fake_Rewind_Cross:
    ; 倒退跨歌初始欠款 = 10秒步长 ($0D7550) - 当前指针
    SEC
    LDA #$50
    SBC CurrentPtr_0
    AND #$FE
    STA DebtPtr_0
    LDA #$75
    SBC CurrentPtr_1
    STA DebtPtr_1
    LDA #$0D
    SBC CurrentPtr_2
    STA DebtPtr_2
    LDA #$00
    SBC CurrentPtr_3
    STA DebtPtr_3

@CheckDebtLoop_RW:
    LDA PlayMode
    CMP #$00            
    BEQ @Mode_LP
    CMP #$01            
    BEQ @Mode_LR
    CMP #$02            
    BEQ @Mode_SP
    CMP #$03            
    BEQ @Mode_SR
    CMP #$04            
    BEQ @Mode_RD

@Mode_SP:
    JMP @Hit_The_Wall   

@Mode_LP:
    LDA CurrentTrack
    CMP #$01
    BEQ @Hit_The_Wall   
    JMP @Mode_LR_Fallback

@Mode_LR:
@Mode_LR_Fallback:
    DEC CurrentTrack
    BNE @FetchSize
    LDA MaxTrack
    STA CurrentTrack
    JMP @FetchSize

@Mode_SR:
    JMP @FetchSize      

@Mode_RD:
    JSR Shuffle_Pick_Next 
    JMP @FetchSize

@Hit_The_Wall:
    LDA #$00
    STA TargetPtr_0
    STA TargetPtr_1
    STA TargetPtr_2
    STA TargetPtr_3
    RTS

@FetchSize:
    LDX CurrentTrack
    LDA Table_FileSize_0, X
    STA FileSize_0
    LDA Table_FileSize_1, X
    STA FileSize_1
    LDA Table_FileSize_2, X
    STA FileSize_2
    LDA Table_FileSize_3, X
    STA FileSize_3

    JSR Cmp32_Debt_FileSize
    BCC @DebtCleared_RW     

    JSR Sub32_Debt_FileSize 
    JMP @CheckDebtLoop_RW   

@DebtCleared_RW:
    SEC
    LDA FileSize_0
    SBC DebtPtr_0
    AND #$FE
    STA TargetPtr_0
    LDA FileSize_1
    SBC DebtPtr_1
    STA TargetPtr_1
    LDA FileSize_2
    SBC DebtPtr_2
    STA TargetPtr_2
    LDA FileSize_3
    SBC DebtPtr_3
    STA TargetPtr_3

    JSR Calc_Total_Time
    JSR Load_Track_Text
    JSR Update_Track_UI
    RTS
	
; --- 退出 7-Bit 模式时将 2A03 $4011 平滑归回中点 $40 (<=1.4ms，彻底消除咔哒声) ---
; 注意：必须在 SEI 后、关闭 $5018 之前调用；非 7-Bit 模式下读到 $40 会直接返回
Ramp_2A03_To_Center:
    LDA MMC5_HW_7BIT
@RampLoop:
    CMP #$40
    BEQ @RampDone
    BCC @RampUp
@RampDown:
    SEC
    SBC #$01
    JMP @WriteStep
@RampUp:
    CLC
    ADC #$01
@WriteStep:
    STA APU_PCM_DAC
    LDX #$08
@StepDelay:
    DEX
    BNE @StepDelay
    JMP @RampLoop
@RampDone:
    RTS

Set_Debug_Color:
    RTS