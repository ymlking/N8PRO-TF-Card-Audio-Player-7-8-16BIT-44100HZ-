; ==============================================================================
; 动态寻路与系统功能核心区 (ARM 通信层)
; ==============================================================================

; --- 向 ARM 请求当前的 ROM 所在路径，并缓存在内存中 ---
Get_Current_Dir:
    LDA #CMD_F_DIR_PATH
    JSR TX_Command

@WaitL:
    LDA REG_FIFO_STAT
    BMI @WaitL
    LDA REG_FIFO_DATA
    STA DirLen

@WaitH:
    LDA REG_FIFO_STAT
    BMI @WaitH
    LDA REG_FIFO_DATA       ; 丢弃高位，路径一般不会超过 255 字节

    LDX #$00
    LDY DirLen
    BEQ @CheckSlash         ; 根目录可能返回长度为 0
@ReadLoop:
    LDA REG_FIFO_STAT
    BMI @ReadLoop
    LDA REG_FIFO_DATA
    STA FileNameRAM, X
    INX
    DEY
    BNE @ReadLoop

@CheckSlash:
    CPX #$00
    BEQ @AddSlash           ; 如果完全为空，直接加斜杠
    DEX
    LDA FileNameRAM, X      
    INX
    CMP #$2F                ; 修复点 1: 将 '/' 替换为它的 ASCII 码 $2F
    BEQ @DoneSlash
@AddSlash:
    LDA #$2F                ; 修复点 2: 将 '/' 替换为它的 ASCII 码 $2F
    STA FileNameRAM, X
    INX
@DoneSlash:
    STX DirLen              ; 保存基础目录长度
    RTS


; --- 动态拼接绝对路径 ---
Update_File_Name:
    LDY #$00
    LDX DirLen
@CopyLoop:
    LDA TrackTemplate, Y
    STA FileNameRAM, X
    INX
    INY
    IF ROM_IS_255_MODE == 0
        CPY #$0B                ; "TRACK00.PCM" (11字节)
    ELSE
        CPY #$0A                ; "TRK000.PCM" (10字节)
    ENDIF
    BNE @CopyLoop
    STX TotalLen

    LDX CurrentTrack
    LDY DirLen
    IF ROM_IS_255_MODE == 0
        LDA Table_Ascii_Tens, X
        STA FileNameRAM+5, Y
        LDA Table_Ascii_Ones, X
        STA FileNameRAM+6, Y
    ELSE
        LDA Table_Ascii_Hunds, X
        STA FileNameRAM+3, Y
        LDA Table_Ascii_Tens, X
        STA FileNameRAM+4, Y
        LDA Table_Ascii_Ones, X
        STA FileNameRAM+5, Y
    ENDIF
    RTS


Open_Dynamic_PCM:
    LDA #CMD_F_FOPN
    JSR TX_Command
    LDA #FA_READ        
    STA REG_FIFO_DATA
    
    LDA TotalLen            ; 发送动态计算出的绝对路径总长度
    STA REG_FIFO_DATA
    LDA #$00
    STA REG_FIFO_DATA
    
    LDX #$00            
@Send_Str:
    LDA FileNameRAM, X
    STA REG_FIFO_DATA
    INX
    CPX TotalLen
    BNE @Send_Str

    JSR Wait_Status     
    CMP #$00
    BNE @Err
    CLC
    RTS
@Err:
    SEC
    RTS

TX_Command:
    PHA                 
    LDA #$2B            
    STA REG_FIFO_DATA
    LDA #$D4            
    STA REG_FIFO_DATA
    PLA                 
    PHA                 
    STA REG_FIFO_DATA   
    PLA
    EOR #$FF            
    STA REG_FIFO_DATA   
    RTS

Wait_Status:
    LDA #CMD_STATUS
    JSR TX_Command
@Wait_L:
    LDA REG_FIFO_STAT
    BMI @Wait_L         
    LDA REG_FIFO_DATA   
    PHA                 
@Wait_H:
    LDA REG_FIFO_STAT
    BMI @Wait_H         
    LDA REG_FIFO_DATA   
    PLA                 
    RTS
	
; ==============================================================================
; [新增] 物理层：向 ARM 发送 TargetPtr 并执行真实的文件指针跳转
; ==============================================================================
Set_File_Pointer:
    ; 1. 发送 Seek 命令
    LDA #CMD_F_FPTR
    JSR TX_Command
    
    ; 2. 依次发送算好的 4 字节目标地址 (小端序)
    LDA TargetPtr_0
    STA REG_FIFO_DATA
    LDA TargetPtr_1
    STA REG_FIFO_DATA
    LDA TargetPtr_2
    STA REG_FIFO_DATA
    LDA TargetPtr_3
    STA REG_FIFO_DATA
    
    ; 3. 必须发送 CMD_STATUS (0x10) 查询 ARM 是否处理完毕
    ; 这等价于 C 代码中的 ed_check_status()，防止下一次读数据时撞车
    LDA #CMD_STATUS
    JSR TX_Command
@WaitStat1:
    LDA REG_FIFO_STAT
    BMI @WaitStat1
    LDA REG_FIFO_DATA     ; 读出高位 (正常应为 $A5)
@WaitStat2:
    LDA REG_FIFO_STAT
    BMI @WaitStat2
    LDA REG_FIFO_DATA     ; 读出低位 (正常应为 $00)
    
    ; 4. 物理跳转成功后，同步我们的内存进度：CurrentPtr = TargetPtr
    LDA TargetPtr_0
    STA CurrentPtr_0
    LDA TargetPtr_1
    STA CurrentPtr_1
    LDA TargetPtr_2
    STA CurrentPtr_2
    LDA TargetPtr_3
    STA CurrentPtr_3
    RTS