

module map_hub #(
	parameter [3:0]SIG_SLOW   = 4'd2,     //slow blinks at the head of the signature
	parameter [4:0]SIG_FAST   = 5'd9,     //fast blinks after them
	parameter [24:0]SIG_DELAY = 25'd25000000//0.5 s @50MHz of darkness before it starts
)(
	input  MapIn mai,
	output MapOut mao
);

	
	wire nom_sel = !(mai.cfg.map_idx == 5);

//************************************************************* LED signature
	// One-shot pattern, played when the mapper number is not one of ours:
	//
	//   SIG_DELAY dark -> SIG_SLOW slow blinks -> one dark half period ->
	//   SIG_FAST fast blinks -> dark forever
	//
	// The leading gap keeps this clear of the SD access blinking.  The extra
	// dark half period between the two groups is as long as the gap between
	// two slow blinks, so the last slow blink does not run straight into the
	// first fast one.
	//
	//   50 MHz: 2^24 cycles = 0.336 s (slow half period)
	//           2^22 cycles = 0.084 s (fast half period)
	//
	//   seg 0   lead-in,  1 x SIG_DELAY                 0.500 s
	//   seg 1   slow,     4 half periods = 2 blinks     1.344 s
	//   seg 2   gap,      1 half period of HALF_SLOW    0.336 s
	//   seg 3   fast,    18 half periods = 9 blinks    1.512 s
	//           -> sig_done, LED off for good
	//
	// Default is 2 slow + 9 fast, matching the 210 project, so every
	// bitstream built here carries the same recognisable signature.
	localparam [24:0]HALF_SLOW = 25'd16777216;
	localparam [24:0]HALF_FAST = 25'd4194304;
	// 0 would wrap the counter, so clamp the lead-in to one cycle
	localparam [24:0]LEAD_CYC  = (SIG_DELAY == 0) ? 25'd1 : SIG_DELAY;

	// half periods per blinking segment: two half periods make one full blink
	localparam [4:0]N_SLOW = {SIG_SLOW, 1'b0};
	localparam [4:0]N_FAST = {SIG_FAST, 1'b0};

	reg [24:0]sig_cnt;
	reg [2:0] sig_seg;
	reg [4:0] sig_step;
	reg       sig_done;

	// half period length of the segment that is playing
	wire [24:0]seg_lim =
		sig_seg == 3'd0 ? LEAD_CYC  :
		sig_seg == 3'd3 ? HALF_FAST : HALF_SLOW;

	// number of half periods in the segment that is playing
	wire [4:0]seg_len =
		sig_seg == 3'd0 ? 5'd1 :
		sig_seg == 3'd2 ? 5'd1 :
		sig_seg == 3'd3 ? N_FAST : N_SLOW;

	// seg 1 and seg 3 blink (lit on even half periods); seg 0 and seg 2 are
	// forced dark, which is what separates the two groups of blinks
	wire seg_lvl = (sig_seg == 3'd1 | sig_seg == 3'd3) & !sig_step[0];

	always @(posedge mai.clk)
	begin
		if(!nom_sel)
		begin
			sig_cnt  <= 0;
			sig_seg  <= 0;
			sig_step <= 0;
			sig_done <= 0;
		end else
		if(!sig_done)
		begin
			if(sig_cnt != (seg_lim - 25'd1))
			begin
				sig_cnt <= sig_cnt + 1;
			end else
			begin
				sig_cnt  <= 0;
				sig_step <= sig_step + 1;
				if(sig_step >= (seg_len - 5'd1))
				begin
					sig_step <= 0;
					if(sig_seg == 3'd3) sig_done <= 1'b1;
					else                sig_seg  <= sig_seg + 1;
				end
			end
		end
	end

	wire sig_led = !sig_done & seg_lvl;

//************************************************************* output mux
	// The LED is overridden only while the unsupported-mapper signature is
	// playing; a recognised cart leaves mao.led as the core drives it.
	MapOut map_out;

	always @(*)
	begin
		map_out = mai.cfg.map_idx == 5  	? map_out_005 :
		map_out_nom;
		if(nom_sel) map_out.led = sig_led;
	end

	assign mao = map_out;
	
	MapOut map_out_nom;
	map_nom mnom(mai, map_out_nom);

	
	MapOut map_out_005;
	map_005 m005(mai, map_out_005);
	
	
endmodule
