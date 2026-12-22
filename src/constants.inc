; ==============================================================================
; 常量与内存映射表 (constants.inc) - 44100Hz 16/8/7-Bit 硬件流控 + 46.44ms 歌词版
; ==============================================================================

UI_PTR_L         = $0C
UI_PTR_H         = $0D
TEMP_ADDR_H      = $0E
TEMP_ADDR_L      = $0F

CurrentTrack     = $10     
JoypadState      = $11     
JoypadLast       = $12     
DelayCounter     = $13     
PlayState        = $15     ; 0=停止, 1=16Bit播放, 2=8Bit播放, 3=暂停, 4=7Bit播放
Bitmode          = $17     ; 1=16-Bit 满血模式, 2=8-Bit 复古模式, 4=7-Bit 2A03推流模式
SystemRegion     = $18     ; 全局制式记录器 (0=PAL, 1=NTSC, 2=Dendy)
JoypadTemp       = $19     
DirLen           = $1A     
TotalLen         = $1B     

Track_Chunks_L   = $1C
Track_Chunks_H   = $1D
Track_Chunks_E   = $1E     
FileIsOpen       = $1F     

; --- 32位(4字节)文件指针与快进计算变量 ---
CurrentPtr_0     = $20     
CurrentPtr_1     = $21
CurrentPtr_2     = $22
CurrentPtr_3     = $23     

TargetPtr_0      = $24     
TargetPtr_1      = $25
TargetPtr_2      = $26
TargetPtr_3      = $27

FileSize_0       = $28     
FileSize_1       = $29
FileSize_2       = $2A
FileSize_3       = $2B

; --- 跨曲目欠款与死循环防范变量 ---
DebtPtr_0        = $2C     
DebtPtr_1        = $2D
DebtPtr_2        = $2E
DebtPtr_3        = $2F     
HopCount         = $30     
MaxTrack         = $31     

; --- 播放模式与洗牌核心变量 ---
PlayMode         = $32     ; 0=LP(顺序), 1=LR(循环), 2=SP(单曲), 3=SR(单循), 4=RD(随机)
Entropy          = $33     
RandomSeed       = $34     
PlayedCount      = $35     

; --- 时间计算与动态 UI 变量 ---
Div_Num_0        = $36    
Div_Num_1        = $37
Div_Num_2        = $38
Div_Num_3        = $39
Div_Rem_0        = $3A    
Div_Rem_1        = $3B    
Div_Rem_2        = $3C    
TrackMin         = $3D    
TrackSec         = $3E    

; --- 动态时间追踪变量 (Zero Page) ---
CurMin           = $3F     
CurSec           = $40     
SubSec_L         = $41     ; 亚秒采样累加器低位
SubSec_H         = $42     ; 亚秒采样累加器高位 (每满 $AC44 = 44100 采样进 1 秒)
DynMin_T_Top     = $43     
DynMin_U_Top     = $44     
DynSec_T_Top     = $45     
DynSec_U_Top     = $46     
DynMin_T_Bot     = $47     
DynMin_U_Bot     = $48     
DynSec_T_Bot     = $49     
DynSec_U_Bot     = $4A     

; --- 动态 UI 碎片化渲染变量 (Zero Page) ---
DynStat_0        = $65
DynStat_1        = $66
DynStat_2        = $67
DynStat_3        = $68
DynStat_4        = $69
DynStat_5        = $6A
DynStat_6        = $6B
DynStat_7        = $6C

; --- 长按切歌与系统信息变量 ---
ScrollTimer      = $70     
TempBtnMask      = $71     
ScrollDir        = $72     
TempTrackStart   = $73     
HoldB_Timer      = $74     
SysShowState     = $75     
HoldB_Lock       = $76     

; --- 46.44ms 17-Bit 硬件歌词引擎变量 (Zero Page) ---
LyricPtr_L       = $77     ; 当前轨道歌词索引指针低字节 ($8000-$BFFF)
LyricPtr_H       = $78     ; 当前轨道歌词索引指针高字节
LyricTick_L      = $79     ; 当前播放刻度 bit 7:0   (CurrentPtr >> 12)
LyricTick_H      = $7A     ; 当前播放刻度 bit 15:8
LyricTick_E      = $7B     ; 当前播放刻度 bit 16    (0 或 1)
NextTick_L       = $7C     ; 下一句触发刻度 bit 7:0
NextTick_H       = $7D     ; 下一句触发刻度 bit 15:8
NextTick_E       = $7E     ; 下一句触发刻度 bit 16  (从 NextBank_H bit 6 解出)
NextBank_L       = $7F     ; 下一句 CHR 1KB Bank 低字节 ($5131)
NextBank_H       = $80     ; 下一句 CHR 1KB Bank 高字节 ($5132, bit7=1, bit6=Tick16)
LyricCurBnk_L    = $81     ; 临时记录当前应显示的 Bank_L
LyricCurBnk_H    = $82     ; 临时记录当前应显示的 Bank_H

FileNameRAM      = $0700   
Played_Flags     = $0600   

COLOR_INIT       = $12     
COLOR_OPEN       = $16     
COLOR_READ       = $28     
COLOR_PLAY16     = $1A     
COLOR_PLAY8      = $2C     
COLOR_PLAY7      = $26     
COLOR_PAUSE      = $00     

MMC5_PRG_MODE    = $5100
MMC5_PCM_CTRL    = $5010
MMC5_PCM_DAC     = $5011   
MMC5_HW_PCM      = $5018   ; 硬件 16-Bit/8-Bit/7-Bit 流播放器控制与状态寄存器
MMC5_HW_7BIT     = $5019   ; 读: 获取 FPGA 7-bit 噪声整形采样并自动清除 IRQ
MMC5_PRG_0       = $5114   
MMC5_PRG_1       = $5115   ; $8000-$BFFF (16KB 歌词索引切换窗口: $80/$82/$84)
MMC5_PRG_2       = $5116   
MMC5_PRG_3       = $5117   ; $C000-$FFFF (16KB 固定系统与逻辑区: $86)
MMC5_LYRIC_LO    = $5131   ; 歌词 1KB Bank 低字节锁存
MMC5_LYRIC_HI    = $5132   ; 歌词 1KB Bank 高字节 + bit7 使能提交

APU_PCM_DAC      = $4011   

REG_FIFO_DATA    = $40F0   
REG_FIFO_STAT    = $40F1   

CMD_STATUS       = $10     
CMD_F_DIR_PATH   = $C7     
CMD_F_FCLOSE     = $C8     
CMD_F_FOPN       = $C9     
CMD_F_FRD        = $CA     
CMD_F_FPTR       = $CF     
CMD_F_AVB        = $D5     
FA_READ          = $01