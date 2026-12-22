//=================================================================================
// EverDrive N8 Pro - MMC5 (mapper 5) Unified Core
// 1. Standard MMC5 games (Dendy M2 filter, 2C02 CHR-RAM pulse, 128KB WRAM, sync IRQ)
// 2. 8MB CHR addressing + Y=20..21 (scanlines 160..175) 1KB lyric partition ($5131/$5132)
// 3. 44100.00Hz 16-bit/8-bit/7-bit(2A03 IRQ) Hardware TF Audio Streamer ($5018/$5019/$501A)
//=================================================================================

`define MMC5_EXRAM_RD_OFF    0
`define MMC5_EXRAM_RD_STRICT 0
`define MMC5_EXRAM_WR_GATE   1

module map_005(
    input  MapIn  mai,
    output MapOut mao
);

//************************************************************* base header
    CpuBus cpu;
    PpuBus ppu;
    SysCfg cfg;
    SSTBus sst;
    assign cpu = mai.cpu;
    assign ppu = mai.ppu;
    assign cfg = mai.cfg;
    assign sst = mai.sst;
    
    MemCtrl prg;
    MemCtrl chr;
    MemCtrl srm;
    assign mao.prg = prg;
    assign mao.chr = chr;
    assign mao.srm = srm;
    
    assign prg.dati = cpu.data;
    assign chr.dati = chr_we_pulse ? chr_wr_data : ppu.data;
    assign srm.dati = cpu.data;
    
    wire int_cpu_oe;
    wire int_ppu_oe;
    wire [7:0]int_cpu_data;
    wire [7:0]int_ppu_data;
    
    assign mao.map_cpu_oe   = int_cpu_oe | (srm.ce & srm.oe) | (prg.ce & prg.oe);
    assign mao.map_cpu_do   = int_cpu_oe ? int_cpu_data : srm.ce ? mai.srm_do : mai.prg_do;
    
    assign mao.map_ppu_oe   = int_ppu_oe | (chr.ce & chr.oe);
    assign mao.map_ppu_do   = int_ppu_oe ? int_ppu_data : mai.chr_do;
    
//************************************************************* configuration
    // Keep 16KB ETROM WRAM mirroring for <=512KB PRG games (e.g. Splatterworld),
    // and unlock full 128KB linear PRG-RAM for >512KB CHR-RAM hacks (e.g. Danpei 2) without header edits.
    wire srm_wram_128k = (cfg.srm_size > 19'd16384) || (cfg.chr_ram && cfg.prg_msk[6]);
    assign mao.prg_mask_off = 0;
    assign mao.chr_mask_off = lyric_en; // Unlock full 8MB CHR only in lyric mode; keep standard mask for games
    assign mao.srm_mask_off = srm_wram_128k;
    assign mao.mir_4sc      = 0;
    assign mao.bus_cf       = 0;
    
//************************************************************* save state regs read
    wire xram_ce_sst = sst.addr[12:10] == 1;
    wire xram_we_sst = xram_ce_sst & sst.we_mem;
    
    assign mao.sst_di[7:0] = 
        xram_ce_sst          ? xram_dout[7:0] :
        sst.addr[7:3] == 0   ? chr_a[sst.addr[2:0]][7:0] :
        sst.addr[7:2] == 2   ? chr_b[sst.addr[1:0]][7:0] :
        sst.addr[7:2] == 3   ? prg_bank[sst.addr[1:0]] :
        sst.addr[7:0] == 16  ? {exram_mode[1:0], chr_mode[1:0], prg_mode[1:0], chr_hi[1:0]} :
        sst.addr[7:0] == 17  ? {nt_map[3][1:0], nt_map[2][1:0], nt_map[1][1:0], nt_map[0][1:0]} :
        sst.addr[7:0] == 18  ? fill_tile :
        sst.addr[7:0] == 19  ? fill_color :
        sst.addr[7:0] == 20  ? ram_bank :
        sst.addr[7:0] == 21  ? irq_val :
        sst.addr[7:0] == 22  ? ram_protect :
        sst.addr[7:0] == 23  ? mul_a :
        sst.addr[7:0] == 24  ? mul_b :
        sst.addr[7:0] == 25  ? mul_rez[15:8] :
        sst.addr[7:0] == 26  ? mul_rez[7:0] :
        sst.addr[7:0] == 27  ? split_mode :
        sst.addr[7:0] == 28  ? split_scrl :
        sst.addr[7:0] == 29  ? split_bank :
        sst.addr[7:0] == 30  ? {last_set, bgr_on, sprite_mode, irq_on} :
        sst.addr[7:0] == 127 ? cfg.map_idx : 8'hff;

//************************************************************* Dendy / clone M2 bus filter
    reg [9:0]m2_st_reg;
    reg [15:0]cpu_addr_lat;
    reg [7:0]cpu_data_lat;
    reg cpu_rw_lat;
    always @(posedge mai.clk)
    begin
        m2_st_reg[9:0] <= {m2_st_reg[8:0], cpu.m2};
        if(m2_st_reg[5:0] == 6'b011111)
            cpu_addr_lat[15:0] <= cpu.addr[15:0];
        if(m2_st_reg[8:0] == 9'b011111111)
        begin
            cpu_data_lat[7:0] <= cpu.data[7:0];
            cpu_rw_lat        <= cpu.rw;
        end
    end

    wire ce_ok_m5     = cpu.m2 & (&m2_st_reg[5:0]);
    wire xram_wr_tick = (m2_st_reg[9:0] == 10'b0111111111);

//************************************************************* In-window CHR-RAM write pulse
    // Sample address, bank & data at 80ns after ppu.we falls (4 clocks @ 50MHz), when
    // real 2C02 AD0-AD7 mux has fully settled, and hold the latched 60ns write pulse
    // (80-140ns) without premature truncation by real 2C02 /WR rise at ~115ns.
    reg [7:0]ppu_we_low_cnt;
    reg [1:0]ppu_we_sync;
    reg [13:0]chr_wr_addr;
    reg [22:10]chr_wr_bank;
    reg [7:0]chr_wr_data;
    reg chr_we_pulse;

    always @(posedge mai.clk)
    if(mai.map_rst)
    begin
        ppu_we_sync    <= 2'b11;
        ppu_we_low_cnt <= 8'd0;
        chr_wr_addr    <= 14'd0;
        chr_wr_bank    <= 13'd0;
        chr_wr_data    <= 8'd0;
        chr_we_pulse   <= 1'b0;
    end
        else
    begin
        ppu_we_sync <= {ppu_we_sync[0], ppu.we};
        if(ppu_we_sync[1] && !chr_we_pulse)
        begin
            ppu_we_low_cnt <= 8'd0;
        end
            else
        begin
            if(ppu_we_low_cnt != 8'hff)
                ppu_we_low_cnt <= ppu_we_low_cnt + 8'd1;

            // At 80ns into /WR low: latch settled address, bank & data
            if(ppu_we_low_cnt == 8'd4)
            begin
                chr_wr_addr  <= ppu.addr[13:0];
                chr_wr_bank  <= chr_addr_raw[22:10];
                chr_wr_data  <= ppu.data[7:0];
                chr_we_pulse <= cfg.chr_ram && (ppu.addr[13] == 1'b0) && mao.ciram_ce;
            end
            // End write pulse at 140ns (full 60ns pulse), before FPGA PPU next cycle (~186ns)
            else if(ppu_we_low_cnt == 8'd7)
            begin
                chr_we_pulse <= 1'b0;
            end
        end
    end

    wire [13:0]ppu_chr_addr = chr_we_pulse ? chr_wr_addr[13:0] : ppu.addr[13:0];

//************************************************************* mapper-controlled pins
    assign srm.ce = ram_bnk_flag | {cpu.addr[15:13], 13'd0} == 16'h6000;
    assign srm.oe = cpu.rw;
    assign srm.we = !cpu.rw & ram_we_on;
    assign srm.addr[16:0] = (!srm_wram_128k && cfg.srm_size == 16384) ? {prg.addr[15], prg.addr[12:0]} : prg.addr[16:0];
    
    assign prg.ce = cpu.addr[15] & !ram_bnk_flag;
    assign prg.oe = cpu.rw;
    assign prg.we = 0;
    assign prg.addr[12:0]  = cpu.addr[12:0];
    assign prg.addr[19:13] = prg_addr[19:13];
    
    assign chr.ce = ppu_chr_addr[13] == 0;
    assign chr.oe = !ppu.oe & !chr_we_pulse;
    assign chr.we = chr_we_pulse;
    assign chr.addr[9:0]   = ppu_chr_addr[9:0];
    assign chr.addr[22:10] = chr_we_pulse ? chr_wr_bank[22:10] : chr_addr_raw[22:10];
    
    assign mao.ciram_a10 = vram_ce_pg0 ? 0 : 1;
    assign mao.ciram_ce  = (vram_ce_pg0 | vram_ce_pg1) & !ext_atr_ce ? 0 : 1;
    assign mao.irq       = (irq_pend & irq_on) | pcm_irq_pend;
    
    assign int_ppu_oe   = map_ppu_oe;
    assign int_ppu_data = map_ppu_dout;
    assign int_cpu_oe   = map_cpu_oe;
    assign int_cpu_data = map_cpu_dout;

//********************************************************************************* chr mapping
    // Hardware lyric window: tile rows Y=20..21 (scanlines 160..175 -> y_pos[7:4] == 4'd10)
    wire lyric_act = lyric_en & lyric_row_lat;

    wire [22:10]chr_addr_raw = 
        lyric_act                    ? lyric_bank[12:0] :
        split_act                    ? {3'd0, split_bank[7:0], ppu_chr_addr[11:10]} :
        !in_frame & sprite_mode == 1 ? {3'd0, (last_set ? chr_bx[9:0] : chr_ax[9:0])} :
        !in_frame & sprite_mode == 0 ? {3'd0, chr_ax[9:0]} :
        ex_grafix_ce                 ? {3'd0, chr_hi[1:0], ext_atr[5:0], ppu_chr_addr[11:10]} :
        sprite_mode                  ? {3'd0, (spr_fetch ? chr_ax[9:0] : chr_bx[9:0])} :
        {3'd0, chr_ax[9:0]};
        
    wire ex_grafix_ce = exram_mode[1:0] == 1 & ppu_pat_ce & !spr_fetch & in_frame;
    
    wire [9:0]chr_ax = chr_md_a[chr_mode];
    wire [9:0]chr_bx = chr_md_b[chr_mode];
    
    wire [9:0]chr_md_a[4];
    assign chr_md_a[0] = {chr_a[7][6:0], ppu_chr_addr[12:10]};
    assign chr_md_a[1] = !ppu_chr_addr[12] ? {chr_a[3][7:0], ppu_chr_addr[11:10]} : {chr_a[7][7:0], ppu_chr_addr[11:10]};
    assign chr_md_a[2] = 
        ppu_chr_addr[12:11] == 0 ? {chr_a[1][8:0], ppu_chr_addr[10]} :
        ppu_chr_addr[12:11] == 1 ? {chr_a[3][8:0], ppu_chr_addr[10]} :
        ppu_chr_addr[12:11] == 2 ? {chr_a[5][8:0], ppu_chr_addr[10]} :
        {chr_a[7][8:0], ppu_chr_addr[10]};
    assign chr_md_a[3][9:0] = chr_a[ppu_chr_addr[12:10]][9:0];
    
    wire [9:0]chr_md_b[4];
    assign chr_md_b[0] = {chr_b[3][6:0], ppu_chr_addr[12:10]};
    assign chr_md_b[1] = {chr_b[3][7:0], ppu_chr_addr[11:10]};
    assign chr_md_b[2] = !ppu_chr_addr[11] ? {chr_b[1][8:0], ppu_chr_addr[10]} : {chr_b[3][8:0], ppu_chr_addr[10]};
    assign chr_md_b[3] = chr_b[ppu_chr_addr[11:10]];
    
    wire map_ppu_oe = ppu.oe ? 0 : vram_ce_exr | vram_ce_fda | vram_ce_fcl | ext_atr_ce;
    wire [7:0]map_ppu_dout = 
        vram_ce_exr & exram_mode[1] ? 8'h00 :
        ext_atr_ce                  ? {ext_atr[7:6], ext_atr[7:6], ext_atr[7:6], ext_atr[7:6]} :
        split_act & ppu_atr_ce      ? split_pal :
        vram_ce_exr                 ? xram_dout[7:0] :
        vram_ce_fda                 ? fill_tile[7:0] :
        vram_ce_fcl                 ? {fill_color[1:0], fill_color[1:0], fill_color[1:0], fill_color[1:0]} :
        8'h00;

//********************************************************************************* prg mapping
    wire [19:13]prg_addr = !cpu.addr[15] ? ram_bank[3:0] : prg_rom[prg_mode][6:0];
    
    wire [7:0]prg_rom[4];
    assign prg_rom[0][7:0] = {prg_bank[3][7:2], cpu.addr[14:13]};
    assign prg_rom[1][7:0] = !cpu.addr[14] ? {prg_bank[1][7:1], cpu.addr[13]} : {prg_bank[3][7:1], cpu.addr[13]};
    assign prg_rom[2][7:0] = !cpu.addr[14] ? {prg_bank[1][7:1], cpu.addr[13]} : !cpu.addr[13] ? prg_bank[2][7:0] : prg_bank[3][7:0];
    assign prg_rom[3][7:0] = cpu.addr[14:13] == 3 ? prg_bank[3][7:0] : prg_bank[cpu.addr[14:13]][7:0];
    
    wire pcm_stat_oe = cpu.rw & cpu_addr_lat[15:0] == 16'h5018;
    wire pcm_7bit_oe = cpu.rw & cpu_addr_lat[15:0] == 16'h5019;
    wire map_cpu_oe  = !ce_ok_m5 | !cpu.rw ? 0 : xram_oe_cpu | status_oe | mul_oe_lo | mul_oe_hi | pcm_stat_oe | pcm_7bit_oe;
    wire [7:0]map_cpu_dout = 
        status_oe   ? {irq_status_valid ? irq_status_snapshot : 2'b00, 6'd0} :
        mul_oe_lo   ? mul_rez[7:0] :
        mul_oe_hi   ? mul_rez[15:8] :
        pcm_stat_oe ? {(!mai.fifo_empty & pcm_stream_en), !mai.mcu_busy, mai.fifo_need_data, pcm_stream_en, 4'd0} :
        pcm_7bit_oe ? {1'b0, pcm_7bit_out[6:0]} :
        xram_oe_cpu ? xram_dout_cpu[7:0] :
        0;

//*********************************************************************************
    wire [1:0]cur_nt = nt_map[ppu.addr[11:10]][1:0];
    
    wire ppu_pat_ce = ppu.addr[13] == 0;
    wire ppu_ntb_ce = ppu.addr[13] == 1 & ppu.addr[9:6] != 4'b1111;
    wire ppu_atr_ce = ppu.addr[13] == 1 & ppu.addr[9:6] == 4'b1111;
    
    wire vram_ce_pg0 = ppu.addr[13] & (cur_nt[1:0] == 0 & !split_act);
    wire vram_ce_pg1 = ppu.addr[13] & (cur_nt[1:0] == 1 & !split_act);
    wire vram_ce_exr = ppu.addr[13] & (cur_nt[1:0] == 2 | split_act);
    wire vram_ce_fda = ppu.addr[13] & cur_nt[1:0] == 3 & ppu_ntb_ce;
    wire vram_ce_fcl = ppu.addr[13] & cur_nt[1:0] == 3 & ppu_atr_ce;
    wire ext_atr_ce  = exram_mode == 1 & ppu_atr_ce & in_frame;
    
    wire status_oe    = cpu.rw & cpu_addr_lat[15:0] == 16'h5204;
    wire ram_we_on    = ram_protect[3:0] == 4'b0110;
    wire ram_bnk_flag = prg_rom[prg_mode][7] == 0 & cpu.addr[15];
    wire mul_oe_lo    = cpu.rw & cpu_addr_lat[15:0] == 16'h5205;
    wire mul_oe_hi    = cpu.rw & cpu_addr_lat[15:0] == 16'h5206;
    
    reg [9:0]chr_a[8];
    reg [9:0]chr_b[4];
    reg [7:0]prg_bank[4];
    reg [1:0]chr_hi;
    reg [1:0]prg_mode;
    reg [1:0]chr_mode;
    reg [1:0]exram_mode;
    reg [1:0]nt_map[4];
    reg [7:0]fill_tile;
    reg [1:0]fill_color;
    reg [3:0]ram_bank;
    reg [7:0]irq_val;
    reg [3:0]ram_protect;
    reg [7:0]mul_a;
    reg [7:0]mul_b;
    reg [15:0]mul_rez;
    reg [7:0]split_mode;
    reg [7:0]split_scrl;
    reg [7:0]split_bank;
    reg irq_on;
    reg sprite_mode;
    reg bgr_on;
    reg last_set;

    // Lyric partition registers ($5131 low latch, $5132 bit7=enable & bit4:0=high commit)
    reg [7:0]  lyric_lo_lat;
    reg [12:0] lyric_bank;
    reg        lyric_en;
    reg [12:0] lyric_bank_pend;
    reg        lyric_en_pend;
    reg [1:0]  in_frame_sync;

    always @(posedge mai.clk) begin
        if (mai.map_rst) begin
            lyric_lo_lat    <= 8'd0;
            lyric_bank      <= 13'd0;
            lyric_en        <= 1'b0;
            lyric_bank_pend <= 13'd0;
            lyric_en_pend   <= 1'b0;
            in_frame_sync   <= 2'b00;
        end else begin
            in_frame_sync <= {in_frame_sync[0], in_frame};

            if (xram_wr_tick && !cpu_rw_lat) begin
                if (cpu_addr_lat == 16'h5131)
                    lyric_lo_lat <= cpu_data_lat;
                if (cpu_addr_lat == 16'h5132) begin
                    lyric_en_pend   <= cpu_data_lat[7];
                    lyric_bank_pend <= {cpu_data_lat[4:0], lyric_lo_lat};
                end
            end

            // VBlank 或关屏初始化期间原子提交，消除播歌切词撞扫描行撕裂
            if (!in_frame_sync[1]) begin
                lyric_en   <= lyric_en_pend;
                lyric_bank <= lyric_bank_pend;
            end
        end
    end

//********************************************************************************* registers
    always @(negedge cpu.m2)
    if(sst.act)
    begin
        if(sst.we_reg & sst.addr[7:3] == 0)chr_a[sst.addr[2:0]][7:0]  <= sst.dato;
        if(sst.we_reg & sst.addr[7:2] == 2)chr_b[sst.addr[1:0]][7:0]  <= sst.dato;
        if(sst.we_reg & sst.addr[7:2] == 3)prg_bank[sst.addr[1:0]]  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 16){exram_mode[1:0], chr_mode[1:0], prg_mode[1:0], chr_hi[1:0]}  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 17){nt_map[3][1:0], nt_map[2][1:0], nt_map[1][1:0], nt_map[0][1:0]}  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 18)fill_tile  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 19)fill_color  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 20)ram_bank  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 21)irq_val  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 22)ram_protect  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 23)mul_a  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 24)mul_b  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 25)mul_rez[15:8]  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 26)mul_rez[7:0]  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 27)split_mode  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 28)split_scrl  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 29)split_bank  <= sst.dato;
        if(sst.we_reg & sst.addr[7:0] == 30){last_set, bgr_on, sprite_mode, irq_on} <= sst.dato;
    end
        else
    if(mai.map_rst)
    begin
        prg_bank[0] <= 8'hff;
        prg_bank[1] <= 8'hff;
        prg_bank[2] <= 8'hff;
        prg_bank[3] <= 8'hff;
        
        chr_a[0] <= 10'h0ff;
        chr_a[1] <= 10'h0ff;
        chr_a[2] <= 10'h0ff;
        chr_a[3] <= 10'h0ff;
        chr_a[4] <= 10'h0ff;
        chr_a[5] <= 10'h0ff;
        chr_a[6] <= 10'h0ff;
        chr_a[7] <= 10'h0ff;
        
        chr_b[0] <= 10'h0ff;
        chr_b[1] <= 10'h0ff;
        chr_b[2] <= 10'h0ff;
        chr_b[3] <= 10'h0ff;
        
        chr_hi[1:0]     <= 0;
        prg_mode[1:0]   <= 2'h3;
        chr_mode[1:0]   <= 2'h3;
        exram_mode[1:0] <= 0;
        {nt_map[3][1:0], nt_map[2][1:0], nt_map[1][1:0], nt_map[0][1:0]} <= 8'hff;
        fill_tile       <= 8'hff;
        fill_color      <= 2'h3;
        ram_bank        <= 0;
        ram_protect     <= 4'hf;
        last_set        <= 0;
        irq_val         <= 0;
        irq_on          <= 0;
        split_mode      <= 0;
        split_scrl      <= 0;
        split_bank      <= 0;
        mul_a           <= 0;
        mul_b           <= 0;
        mul_rez         <= 0;
        sprite_mode     <= 0;
        bgr_on          <= 0;
    end
        else
    begin
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h2000)sprite_mode <= cpu.data[5];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h2001)bgr_on      <= cpu.data[3] | cpu.data[4];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5100)prg_mode[1:0]    <= cpu.data[1:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5101)chr_mode[1:0]    <= cpu.data[1:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5102)ram_protect[1:0] <= cpu.data[1:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5103)ram_protect[3:2] <= cpu.data[1:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5104)exram_mode[1:0]  <= cpu.data[1:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5105){nt_map[3][1:0], nt_map[2][1:0], nt_map[1][1:0], nt_map[0][1:0]} <= cpu.data[7:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5106)fill_tile[7:0]   <= cpu.data[7:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5107)fill_color[1:0]  <= cpu.data[1:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5113)ram_bank[3:0]    <= cpu.data[3:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5114)prg_bank[0][7:0] <= cpu.data[7:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5115)prg_bank[1][7:0] <= cpu.data[7:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5116)prg_bank[2][7:0] <= cpu.data[7:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5117)prg_bank[3][7:0] <= {1'b1, cpu.data[6:0]};
        if(!cpu.rw & {cpu_addr_lat[15:3], 3'd0} == 16'h5120){last_set, chr_a[cpu_addr_lat[2:0]][9:0]} <= {1'b0, chr_hi[1:0], cpu.data[7:0]};
        if(!cpu.rw & {cpu_addr_lat[15:2], 2'd0} == 16'h5128){last_set, chr_b[cpu_addr_lat[1:0]][9:0]} <= {1'b1, chr_hi[1:0], cpu.data[7:0]};
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5130)chr_hi[1:0] <= cpu.data[1:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5200)split_mode[7:0] <= cpu.data[7:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5201)split_scrl[7:0] <= cpu.data[7:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5202)split_bank[7:0] <= cpu.data[7:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5203)irq_val[7:0]    <= cpu.data[7:0];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5204)irq_on          <= cpu.data[7];
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5205)
        begin
            mul_a   <= cpu.data[7:0];
            mul_rez <= cpu.data * mul_b;
        end
        if(!cpu.rw & cpu_addr_lat[15:0] == 16'h5206)
        begin
            mul_b   <= cpu.data[7:0];
            mul_rez <= cpu.data * mul_a;
        end
    end

//********************************************************************************* exram
    wire [7:0]xram_dout;
    wire [7:0]xram_dout_cpu;
    wire [9:0]xram_addr_ppu    = !split_act ? ppu.addr[9:0] : split_addr[9:0];
    wire [9:0]xram_addr_cpu    = sst.act ? sst.addr[9:0] : cpu_addr_lat[9:0];
    wire [7:0]xram_din_cpu     = sst.act ? cpu.data[7:0] : cpu_data_lat[7:0];
    wire [9:0]xram_addr_ppu_rd = sst.act ? sst.addr[9:0] : xram_addr_ppu[9:0];
    wire xram_we_ppu     = !sst.act & vram_ce_exr & !ppu.we & !exram_mode[1];
    wire xram_ce_cpu     = {cpu_addr_lat[15:10], 10'd0} == 16'h5C00;
    wire xram_oe_cpu     = `MMC5_EXRAM_RD_OFF ? 1'b0 :
                           `MMC5_EXRAM_RD_STRICT ? (xram_ce_cpu & cpu.rw & exram_mode[1]) :
                           (xram_ce_cpu & cpu.rw);
    wire xram_we_cpu_raw = xram_ce_cpu & !cpu_rw_lat & exram_mode[1:0] != 2'b11;

    wire xram_we_cpu = sst.act ? xram_we_sst : 
         `MMC5_EXRAM_WR_GATE ? (xram_we_cpu_raw & xram_wr_tick) : xram_we_cpu_raw;
    
    xram xram_inst(
        .clk_a(mai.clk), 
        .din_a(xram_din_cpu[7:0]), 
        .addr_a(xram_addr_cpu[9:0]), 
        .we_a(xram_we_cpu), 
        .dout_a(xram_dout_cpu[7:0]),
        
        .clk_b(mai.clk),
        .din_b(ppu.data[7:0]), 
        .addr_b(xram_addr_ppu_rd[9:0]), 
        .we_b(xram_we_ppu), 
        .dout_b(xram_dout[7:0])
    );

//=================================================================================
// ExGrafix attribute latch
//=================================================================================
    // Capture ExRAM attribute 40ns (3'b011) after NT read starts so real 2C02 PPU
    // never misses the narrow /RD low window on boundary/cursor tiles.
    reg [7:0]ext_atr;
    reg [3:0]nt_rd_st;
    always @(posedge mai.clk)
    begin
        nt_rd_st[3:0] <= {nt_rd_st[2:0], (ppu_ntb_ce & !ppu.oe)};
        if(!in_frame)
            ext_atr[7:0] <= 8'd0;
        else if(nt_rd_st[2:0] == 3'b011)
            ext_atr[7:0] <= xram_dout[7:0];
    end

    // 独立加固的歌词行锁存：同步 ppu.oe -> 等待 60~80ns 地址完全建立 -> 连续两拍一致才锁存
    reg [1:0]  ppu_oe_sync;
    reg [3:0]  ppu_oe_low_cnt;
    reg [13:6] ppu_addr_d1;
    reg        lyric_row_lat;
    always @(posedge mai.clk) begin
        if (mai.map_rst) begin
            ppu_oe_sync    <= 2'b11;
            ppu_oe_low_cnt <= 4'd0;
            ppu_addr_d1    <= 8'd0;
            lyric_row_lat  <= 1'b0;
        end else begin
            ppu_oe_sync <= {ppu_oe_sync[0], ppu.oe};
            ppu_addr_d1 <= ppu.addr[13:6];

            if (ppu_oe_sync[1]) begin
                ppu_oe_low_cnt <= 4'd0;
            end else begin
                if (ppu_oe_low_cnt != 4'hF)
                    ppu_oe_low_cnt <= ppu_oe_low_cnt + 4'd1;

                if (ppu_oe_low_cnt == 4'd2 &&
                    ppu_addr_d1 == ppu.addr[13:6] &&
                    ppu_addr_d1[13] &&
                    ppu_addr_d1[9:6] != 4'b1111) begin
                    lyric_row_lat <= (ppu_addr_d1[9:6] == 4'd10);
                end
            end

            if (!in_frame_sync[1])
                lyric_row_lat <= 1'b0;
        end
    end

//********************************************************************************* split mode
    wire split_on   = split_mode[7];
    wire split_side = split_mode[6];
    wire [4:0]split_pos = split_mode[4:0];
    wire split_en   = split_on & !exram_mode[1] & in_frame;
    wire split_col  = split_pos > x_pos[6:2];
    wire split_act  = split_en & !spr_fetch & (split_side ? !split_col : split_col);
    
    wire [9:0]split_addr = ppu_atr_ce ? split_at : split_nt[9:6] == 4'b1111 ? split_nt[5:0] : split_nt;
    wire [9:0]split_nt   = {y_pos[7:3], x_pos[6:2]};
    wire [9:0]split_at   = {4'b1111, split_nt[9:7], split_nt[4:2]};
    
    wire [1:0]split_attr = 
        {y_pos[4], x_pos[3]} == 0 ? xram_dout[1:0] : 
        {y_pos[4], x_pos[3]} == 1 ? xram_dout[3:2] : 
        {y_pos[4], x_pos[3]} == 2 ? xram_dout[5:4] : xram_dout[7:6];
    
    wire [7:0]split_pal = {split_attr[1:0], split_attr[1:0], split_attr[1:0], split_attr[1:0]};

//********************************************************************************* scanline, split & irq (PPU bus edge)
    wire spr_fetch = line_ctr > 127 & line_ctr < 160;
    wire in_frame  = in_frame_ctr != 0 & bgr_on;
    wire addr_eq   = (ppu_addr_st == ppu.addr) & ppu_addr_st[13];

    reg [7:0]line_ctr;
    reg [13:0]ppu_addr_st;
    reg [3:0]in_frame_ctr;
    reg line_start;
    reg addr_eq_st;
    reg frame_started;

    always @(negedge cpu.m2, negedge ppu.oe)
    if(!ppu.oe)
        in_frame_ctr <= 4'd4;
    else if(in_frame_ctr != 4'd0)
        in_frame_ctr <= in_frame_ctr - 4'd1;

    always @(negedge ppu.oe, negedge in_frame)
    if(!in_frame)
    begin
        ppu_addr_st[13:0] <= 14'd0;
        addr_eq_st        <= 1'b0;
        line_start        <= 1'b0;
        line_ctr          <= 8'd0;
        frame_started     <= 1'b0;
    end
        else
    begin
        ppu_addr_st[13:0] <= ppu.addr[13:0];
        addr_eq_st        <= addr_eq;
        line_start        <= addr_eq & addr_eq_st;
        
        if(addr_eq & addr_eq_st)
        begin
            line_ctr      <= 8'd0;
            frame_started <= 1'b1;
        end
            else
        begin
            line_ctr      <= line_ctr + 8'd1;
        end
    end

    reg [7:0]y_pos;
    reg [6:0]x_pos;
    always @(posedge ppu.oe, negedge in_frame)
    if(!in_frame)
    begin
        y_pos <= 8'd0;
        x_pos <= 7'd0;
    end
        else
    if(!frame_started)
    begin
        y_pos <= split_scrl;
        x_pos <= 7'd0;
    end
        else
    begin
        if(line_ctr == 8'd128)
            y_pos <= (y_pos == 8'd239) ? 8'd0 : (y_pos + 8'd1);
        x_pos <= spr_fetch ? 7'd0 : line_start ? (x_pos - 7'd1) : (x_pos + 7'd1);
    end

    reg irq_pend;
    reg [7:0]irq_ctr;
    reg irq_hit_toggle;
    reg irq_ack_toggle;
    reg [1:0]irq_hit_sync;
    reg [1:0]irq_ack_sync;
    reg irq_hit_seen;
    reg irq_ack_seen;
    reg [1:0]irq_status_m2_sync;
    reg [1:0]irq_status_snapshot;
    reg irq_status_valid;

    always @(posedge mai.clk)
    if(mai.map_rst)
    begin
        irq_status_m2_sync  <= 2'd0;
        irq_status_snapshot <= 2'd0;
        irq_status_valid    <= 1'b0;
    end
        else
    begin
        irq_status_m2_sync <= {irq_status_m2_sync[0], cpu.m2};
        if(!irq_status_m2_sync[1])
            irq_status_valid <= 1'b0;
        else if(!irq_status_valid)
        begin
            irq_status_snapshot <= {irq_pend, in_frame};
            irq_status_valid    <= 1'b1;
        end
    end

    always @(negedge cpu.m2, posedge mai.map_rst)
    if(mai.map_rst)
        irq_ack_toggle <= 1'b0;
    else if(cpu.rw & cpu_addr_lat[15:0] == 16'h5204 & irq_status_valid & irq_status_snapshot[1])
        irq_ack_toggle <= !irq_ack_toggle;

    wire scanline_tick     = addr_eq & addr_eq_st & frame_started;
    wire [7:0]next_irq_ctr = irq_ctr + 8'd1;

    always @(negedge ppu.oe, negedge in_frame)
    if(!in_frame)
    begin
        irq_ctr <= 8'd0;
    end
        else if(scanline_tick)
    begin
        irq_ctr <= next_irq_ctr;
    end

    wire irq_event_reset = mai.map_rst | !in_frame;
    always @(negedge ppu.oe, posedge irq_event_reset)
    if(irq_event_reset)
        irq_hit_toggle <= 1'b0;
    else if(scanline_tick & (irq_val != 8'd0) & (next_irq_ctr == irq_val))
        irq_hit_toggle <= !irq_hit_toggle;

    always @(posedge mai.clk)
    if(mai.map_rst)
    begin
        irq_hit_sync <= 2'd0;
        irq_ack_sync <= 2'd0;
        irq_hit_seen <= 1'b0;
        irq_ack_seen <= 1'b0;
        irq_pend     <= 1'b0;
    end
        else
    begin
        irq_hit_sync <= {irq_hit_sync[0], irq_hit_toggle};
        irq_ack_sync <= {irq_ack_sync[0], irq_ack_toggle};
        irq_hit_seen <= irq_hit_sync[1];
        irq_ack_seen <= irq_ack_sync[1];

        if(!in_frame)
            irq_pend <= 1'b0;
        else if(irq_hit_sync[1] != irq_hit_seen)
            irq_pend <= 1'b1;
        else if(irq_ack_sync[1] != irq_ack_seen)
            irq_pend <= 1'b0;
    end

//*********************************************************************************
// 原生 MMC5 音源 (方波 + 8-bit $5011)
    wire [9:0]vol;
    snd_mmc5 snd_inst(
        .cpu(cpu),
        .map_rst(mai.map_rst),
        .vol(vol)
    );

//=================================================================================
// 硬件级 44100 Hz 16-bit / 8-bit / 7-bit(2A03 IRQ) TF 卡音频流引擎
//=================================================================================
    reg        pcm_mode_used; // 仅在写过 $5018 后置 1，确保标准 MMC5 游戏与 8-bit 播放器零直流偏置
    reg        pcm_stream_en;
    reg        pcm_is_16bit;
    reg        pcm_is_7bit;   // $5018 bit2: 1 = 7-bit 2A03 IRQ 推流模式
    reg        pcm_flush_en;
    reg [23:0] pcm_rate_step;

    // 7-bit 一阶误差扩散噪声整形 + 双向防爆音斜率追踪 + 读 $5019 自动清 IRQ
    reg [6:0]  pcm_7bit_out;
    reg [8:0]  pcm_7bit_err;
    reg        pcm_7bit_ramping;
    reg        pcm_16_ramping;
    reg        pcm_irq_pend;
    wire       pcm_7bit_ack = xram_wr_tick && cpu_rw_lat && (cpu_addr_lat == 16'h5019);

    assign mao.fifo_hw_rst    = pcm_flush_en;
    assign mao.fifo_stream_en = pcm_stream_en & !pcm_flush_en;

    always @(posedge mai.clk) begin
        if (mai.map_rst) begin
            pcm_mode_used <= 1'b0;
            pcm_stream_en <= 1'b0;
            pcm_is_16bit  <= 1'b1;
            pcm_is_7bit   <= 1'b0;
            pcm_flush_en  <= 1'b0;
            // 50,000,000 Hz 下 32 位相位累加器对应 44100.0002 Hz 的精确步进值: 24'd3789411 (0x39D263)
            pcm_rate_step <= 24'd3789411;
        end else if (xram_wr_tick && !cpu_rw_lat) begin
            if (cpu_addr_lat == 16'h5018) begin
                pcm_mode_used <= 1'b1;
                pcm_stream_en <= cpu_data_lat[0];
                pcm_is_16bit  <= cpu_data_lat[1];
                pcm_is_7bit   <= cpu_data_lat[2];
                pcm_flush_en  <= cpu_data_lat[3];
            end
            if (cpu_addr_lat == 16'h5019) pcm_rate_step[15:8]  <= cpu_data_lat;
            if (cpu_addr_lat == 16'h501A) pcm_rate_step[23:16] <= cpu_data_lat;
        end
    end

    // 1. 32位高精度相位累加器 (44099.998 Hz)
    reg [31:0]  phase_acc;
    wire [32:0] phase_next  = phase_acc + {8'd0, pcm_rate_step};
    wire        sample_tick = phase_next[32];

    always @(posedge mai.clk) begin
        if (!pcm_stream_en || pcm_flush_en) phase_acc <= 32'd0;
        else phase_acc <= phase_next[31:0];
    end

    // 暂停/停止时平滑归中消波的降采样分频器 (每 256 个 clk = 5.12us 步进一次)
    reg [7:0] ramp_div;
    always @(posedge mai.clk) ramp_div <= ramp_div + 1'b1;
    wire ramp_tick = (ramp_div == 8'hFF);

    // 2. 精确对齐 ram_dp 同步读取延迟的双字节抽取状态机 + 无符号相位同步线性插值
    reg [2:0]  f_state;
    reg        tick_pend;
    reg [7:0]  sample_lsb;
    reg [15:0] dac_prev;
    reg [15:0] dac_curr;
    reg [7:0]  interp_alpha;
    reg [15:0] pcm_dac_out;
    reg        hw_rd_reg;

    assign mao.fifo_hw_rd = hw_rd_reg;

    wire [15:0] raw_u16      = {~mai.fifo_do[7], mai.fifo_do[6:0], sample_lsb[7:0]};
    wire [16:0] dither_sum   = {1'b0, raw_u16} + {8'd0, pcm_7bit_err};
    wire [6:0]  next_7bit    = dither_sum[16] ? 7'h7F : dither_sum[15:9];
    wire [8:0]  next_7bit_er = dither_sum[16] ? 9'd0  : dither_sum[8:0];

    wire [15:0] next_dac_val = pcm_is_16bit ?
        raw_u16 :
        {~mai.fifo_do[7], mai.fifo_do[6:0], 8'd0};

    wire [8:0]  inv_alpha  = 9'd256 - {1'b0, interp_alpha};
    wire [23:0] interp_sum = (dac_prev * inv_alpha) + (dac_curr * {1'b0, interp_alpha});
    wire [15:0] target_dac = interp_sum[23:8];

    always @(posedge mai.clk) begin
        hw_rd_reg <= 1'b0;

        if (mai.map_rst) begin
            dac_prev         <= 16'h8000;
            dac_curr         <= 16'h8000;
            interp_alpha     <= 8'd0;
            pcm_dac_out      <= 16'h8000;
            f_state          <= 3'd0;
            tick_pend        <= 1'b0;
            pcm_7bit_out     <= 7'h40;
            pcm_7bit_err     <= 9'd0;
            pcm_7bit_ramping <= 1'b1;
            pcm_16_ramping   <= 1'b1;
            pcm_irq_pend     <= 1'b0;
        end else begin
            if (pcm_7bit_ack)
                pcm_irq_pend <= 1'b0;

            if (!pcm_stream_en || pcm_flush_en || !pcm_is_7bit) begin
                pcm_irq_pend     <= 1'b0;
                pcm_7bit_err     <= 9'd0;
                pcm_7bit_out     <= 7'h40;
                pcm_7bit_ramping <= 1'b1;
            end

            if (sample_tick && pcm_stream_en && !pcm_flush_en) begin
                tick_pend <= 1'b1;
            end

            if (pcm_flush_en || !pcm_stream_en) begin
                f_state        <= 3'd0;
                tick_pend      <= 1'b0;
                interp_alpha   <= 8'd0;
                pcm_16_ramping <= 1'b1;
                if (ramp_tick) begin
                    if (pcm_dac_out > 16'h8040)      pcm_dac_out <= pcm_dac_out - 16'd64;
                    else if (pcm_dac_out < 16'h7FC0) pcm_dac_out <= pcm_dac_out + 16'd64;
                    else                             pcm_dac_out <= 16'h8000;
                    dac_prev <= pcm_dac_out;
                    dac_curr <= pcm_dac_out;
                end
            end else begin
                if (pcm_is_7bit) begin
                    // 7-bit 模式下平滑静默 FPGA 扩展音 DAC，并标记切回 16/8-bit 时启用斜率追踪
                    pcm_16_ramping <= 1'b1;
                    if (ramp_tick) begin
                        if (pcm_dac_out > 16'h8040)      pcm_dac_out <= pcm_dac_out - 16'd64;
                        else if (pcm_dac_out < 16'h7FC0) pcm_dac_out <= pcm_dac_out + 16'd64;
                        else                             pcm_dac_out <= 16'h8000;
                    end
                end else if (pcm_16_ramping) begin
                    // 切回 16/8-bit 时平滑追向当前插值波形，消除切回瞬间的咔哒声
                    if (ramp_tick) begin
                        if (pcm_dac_out > target_dac && (pcm_dac_out - target_dac) > 16'd64)
                            pcm_dac_out <= pcm_dac_out - 16'd64;
                        else if (target_dac > pcm_dac_out && (target_dac - pcm_dac_out) > 16'd64)
                            pcm_dac_out <= pcm_dac_out + 16'd64;
                        else begin
                            pcm_dac_out    <= target_dac;
                            pcm_16_ramping <= 1'b0;
                        end
                    end
                end else begin
                    pcm_dac_out <= target_dac;
                end

                case (f_state)
                    3'd0: begin
                        if ((sample_tick || tick_pend) && !mai.fifo_empty) begin
                            tick_pend    <= 1'b0;
                            sample_lsb   <= mai.fifo_do;
                            hw_rd_reg    <= 1'b1;
                            interp_alpha <= 8'hFF;
                            f_state      <= 3'd1;
                        end else if (!tick_pend) begin
                            interp_alpha <= phase_acc[31:24];
                        end
                    end
                    3'd1: begin
                        f_state <= 3'd2;
                    end
                    3'd2: begin
                        f_state <= 3'd3;
                    end
                    3'd3: begin
                        dac_prev     <= dac_curr;
                        dac_curr     <= next_dac_val;
                        interp_alpha <= phase_acc[31:24];
                        if (pcm_is_7bit) begin
                            // 切入 7-bit 时从 $40 以 ±1/采样 (<=1.45ms) 平滑追向目标波形，彻底零爆音
                            if (pcm_7bit_ramping) begin
                                if (pcm_7bit_out < next_7bit && (next_7bit - pcm_7bit_out) > 7'd1)
                                    pcm_7bit_out <= pcm_7bit_out + 7'd1;
                                else if (pcm_7bit_out > next_7bit && (pcm_7bit_out - next_7bit) > 7'd1)
                                    pcm_7bit_out <= pcm_7bit_out - 7'd1;
                                else begin
                                    pcm_7bit_out     <= next_7bit;
                                    pcm_7bit_ramping <= 1'b0;
                                end
                            end else begin
                                pcm_7bit_out <= next_7bit;
                                pcm_7bit_err <= next_7bit_er;
                            end
                            pcm_irq_pend <= 1'b1;
                        end
                        hw_rd_reg    <= 1'b1;
                        f_state      <= 3'd4;
                    end
                    3'd4: begin
                        interp_alpha <= phase_acc[31:24];
                        f_state      <= 3'd5;
                    end
                    3'd5: begin
                        interp_alpha <= phase_acc[31:24];
                        f_state      <= 3'd0;
                    end
                    default: f_state <= 3'd0;
                endcase
            end
        end
    end

    // 3. 在 cpu.m2 上升沿同步更新输出寄存器，确保 var.sv 在 negedge m2 采样时数据已稳定
    reg [15:0] pcm_snd_sync;
    always @(posedge mai.clk) begin
        if (mai.map_rst) begin
            pcm_snd_sync <= 16'h8000;
        end else if (m2_st_reg[2:1] == 2'b01) begin
            pcm_snd_sync <= pcm_dac_out;
        end
    end

    // 4. 隔离式输出：未触发 $5018 时 100% 原样输出原生 MMC5 音源；触发后走 16-bit 饱和混音
    wire [16:0] snd_mix  = pcm_snd_sync[15:0] + {vol[9:0], 6'd0};
    wire [15:0] snd_16   = snd_mix[16] ? 16'hFFFF : snd_mix[15:0];
    assign mao.snd[15:0] = pcm_mode_used ? snd_16 : {vol[9:0], 6'd0};

endmodule

//*********************************************************************************
module xram(
    input  clk_a,
    input  [7:0]din_a,
    input  [9:0]addr_a,
    input  we_a,
    output reg [7:0]dout_a,
    
    input  clk_b,
    input  [7:0]din_b,
    input  [9:0]addr_b,
    input  we_b,
    output reg [7:0]dout_b
);
    reg [7:0]ram[1024];
    
    always @(posedge clk_a)
    begin
        dout_a <= we_a ? din_a : ram[addr_a];
        if(we_a)ram[addr_a] <= din_a;
    end
    
    always @(posedge clk_b)
    begin
        dout_b <= we_b ? din_b : ram[addr_b];
        if(we_b)ram[addr_b] <= din_b;
    end

endmodule