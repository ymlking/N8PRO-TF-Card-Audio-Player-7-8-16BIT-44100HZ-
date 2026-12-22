module base_io(
	input clk,
	input PiBus pi,
	input CpuBus cpu,
	input sys_rst,
	input mcu_busy,
	input ct_unlock,
	input fifo_hw_rd,
	input fifo_hw_rst,
	input fifo_stream_en,
	output [7:0]dout_pi,
	output [7:0]dout_cp,
	output bio_ce_cpu, 
	output fifo_rxf_pi,
	output [7:0]fifo_do_out,
	output fifo_empty_out,
	output fifo_need_data_out
);

//**************************************************************************64K for fifo
parameter REG_FIFO_DATA = 8'hf0;
parameter REG_FIFO_STAT = 8'hf1;
parameter REG_STATUS    = 8'hff;

assign dout_pi[7:0] = fifo_do_b[7:0];

assign dout_cp[7:0] = 
	fifo_data_ce ? fifo_do_a[7:0] : 
	fifo_stat_ce ? fifo_status[7:0] : 
	baio_stat_ce ? baio_status[7:0] : 8'hff;
	
assign bio_ce_cpu   = (fifo_stat_ce | fifo_data_ce | baio_stat_ce);

wire [7:0]reg_addr = cpu.addr[7:0];
wire io_ce_cp      = {cpu.addr[15:8], 8'h00} == 16'h4000 & !sys_rst;
wire fifo_data_ce  = io_ce_cp & reg_addr[7:0] == REG_FIFO_DATA;
wire fifo_stat_ce  = io_ce_cp & reg_addr[7:0] == REG_FIFO_STAT;
wire baio_stat_ce  = io_ce_cp & reg_addr[7:0] == REG_STATUS;

//****************************************************************************************************************** base io status
wire [7:0]baio_status;
wire stat_oe = baio_stat_ce & cpu.rw == 1;
wire stat_we = baio_stat_ce & cpu.rw == 0;

assign baio_status[7:0] = {4'hA, strobe, fpg_cfg_pend, mcu_cmd_pend, unlock_st};

wire ce = cpu.addr[15:0] == 16'h40ff;
wire oe = ce & cpu.rw == 1;
wire we = ce & cpu.rw == 0;
wire mcu_cmd_end = mcu_busy_st[1:0] == 2'b10;

reg [1:0]mcu_busy_st;
reg mcu_cmd_pend, fpg_cfg_pend, strobe;
reg unlock_st;
reg strobe_act;

always @(negedge cpu.m2)
begin
	if(stat_oe)
	begin
		strobe_act <= 1;
	end
		else
	if(strobe_act)
	begin
		strobe_act <= 0;
		strobe     <= !strobe;
	end
	
	if(stat_we)
	begin
		{fpg_cfg_pend, mcu_cmd_pend} <= cpu.data[2:1];
	end
		else
	if(mcu_cmd_end)
	begin
		mcu_cmd_pend <= 0;
	end
	
	mcu_busy_st[1:0] <= {mcu_busy_st[0], mcu_busy};
	unlock_st        <= ct_unlock;
end

//****************************************************************************************************************** fifo
reg [7:0]fifo_status;
always @(negedge cpu.m2)
begin
	fifo_status <= {fifo_rxf_cp, fifo_rxf_pi, 6'd1};
end

wire fifo_oe_pi = pi.map.ce_fifo & pi.oe & pi.act;
wire fifo_we_pi = pi.map.ce_fifo & pi.we & pi.act;

wire fifo_rxf_cp;
// 恢复原厂 cpu.m2 时序；仅在硬件流开启时屏蔽 CPU 对 $40F0 的误读脉冲
wire fifo_oe_cp = fifo_data_ce & cpu.rw == 1 & cpu.m2 & !fifo_stream_en;
wire fifo_we_cp = fifo_data_ce & cpu.rw == 0 & cpu.m2;

//arm to mos (4KB 环形队列，带 CMD_F_FRD 首字节 ACK 硬件自动滤除)
wire [7:0]fifo_do_a;
assign fifo_do_out    = fifo_do_a;
assign fifo_empty_out = fifo_rxf_cp;

fifo #(.ADDR_W(12)) fifo_a(
	.clk(clk),
	.rst(fifo_hw_rst),
	.hw_rd(fifo_hw_rd),
	.stream_en(fifo_stream_en),
	.cmd_wr(fifo_we_cp),
	.di(pi.dato),
	.oe(fifo_oe_cp),
	.we(fifo_we_pi),
	.dato(fifo_do_a),
	.fifo_empty(fifo_rxf_cp),
	.fifo_need_data(fifo_need_data_out)
);

//mos to arm (保持原厂 2KB 逻辑)
wire [7:0]fifo_do_b;
fifo #(.ADDR_W(11)) fifo_b(
	.clk(clk),
	.rst(1'b0),
	.hw_rd(1'b0),
	.stream_en(1'b0),
	.cmd_wr(1'b0),
	.di(cpu.data),
	.oe(fifo_oe_pi),
	.we(fifo_we_cp),
	.dato(fifo_do_b),
	.fifo_empty(fifo_rxf_pi),
	.fifo_need_data()
);

endmodule

//********************************************************************************* fifo
module fifo #(parameter ADDR_W = 11)(
	input clk, 
	input rst,
	input hw_rd,
	input stream_en,
	input cmd_wr,
	input [7:0]di,
	input oe, we,
	output [7:0]dato,
	output fifo_empty,
	output fifo_need_data
);

wire [ADDR_W-1:0] data_cnt = we_addr - oe_addr;

// 流模式下攒够至少 2 字节才允许抽水；非流模式下完全保持原厂逻辑
assign fifo_empty = stream_en ? (data_cnt < 12'd2) : (we_addr == oe_addr);

// 仅当流模式开启、FIFO 余量少于 2048 字节、且上一包 1025 字节已全部收齐 (!frd_pending) 时，才置 1
assign fifo_need_data = stream_en & (~data_cnt[ADDR_W-1]) & !frd_pending;

reg [ADDR_W-1:0]we_addr;
reg [ADDR_W-1:0]oe_addr;
reg [1:0]oe_st, we_st, cmd_wr_st;

reg        frd_pending;
reg [10:0] blk_byte_cnt;

wire oe_end     = oe_st[1:0] == 2'b10;
wire we_end     = we_st[1:0] == 2'b10;
wire cmd_wr_end = cmd_wr_st[1:0] == 2'b10;

// 恢复原厂直接用 we 控制 RAM 写入，在 bit_ctr==5 瞬间立即关断写入，避免延迟后与 bit_ctr==7 冲突
wire valid_rx_byte = !stream_en | (frd_pending & (blk_byte_cnt != 11'd0));
wire we_valid      = we & valid_rx_byte;

always @(posedge clk)
begin
	oe_st[1:0]     <= {oe_st[0], (oe & (we_addr != oe_addr))};
	we_st[1:0]     <= {we_st[0], we};
	cmd_wr_st[1:0] <= {cmd_wr_st[0], cmd_wr};

	if(rst)
	begin
		we_addr      <= 0;
		oe_addr      <= 0;
		oe_st        <= 2'b00;
		frd_pending  <= 1'b0;
		blk_byte_cnt <= 11'd0;
	end
	else
	begin
		if(!stream_en)
		begin
			frd_pending  <= 1'b0;
			blk_byte_cnt <= 11'd0;
		end
		else if(cmd_wr_end & !frd_pending)
		begin
			frd_pending  <= 1'b1;
			blk_byte_cnt <= 11'd0;
		end
		else if(we_end & frd_pending)
		begin
			if(blk_byte_cnt == 11'd1024)
			begin
				blk_byte_cnt <= 11'd0;
				frd_pending  <= 1'b0;
			end
			else
			begin
				blk_byte_cnt <= blk_byte_cnt + 1'b1;
			end
		end

		if(we_end & valid_rx_byte)
		begin
			we_addr <= we_addr + 1'b1;
		end

		if(oe_end | (hw_rd & (we_addr != oe_addr)))
		begin
			oe_addr <= oe_addr + 1'b1;
		end
	end
end

ram_dp fifo_ram(
	.clk_a(clk),
	.dati_a(di), 
	.addr_a({{(16-ADDR_W){1'b0}}, we_addr}), 
	.we_a(we_valid), 
	.clk_b(clk),
	.addr_b({{(16-ADDR_W){1'b0}}, oe_addr}), 
	.dato_b(dato)
);

endmodule

//********************************************************************************* ram dual port
module ram_dp(
	input clk_a,
	input [7:0]dati_a,
	input [15:0]addr_a,
	input we_a,
	output reg [7:0]dato_a,
	
	input clk_b,
	input [7:0]dati_b,
	input [15:0]addr_b,
	input we_b,
	output reg [7:0]dato_b
);

reg [7:0]ram[65536];

always @(posedge clk_a)
begin
	dato_a <= we_a ? dati_a : ram[addr_a];
	if(we_a)
	begin
		ram[addr_a] <= dati_a;
	end
end

always @(posedge clk_b)
begin
	dato_b <= we_b ? dati_b : ram[addr_b];
	if(we_b)
	begin
		ram[addr_b] <= dati_b;
	end
end

endmodule