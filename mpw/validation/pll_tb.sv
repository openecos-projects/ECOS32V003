`timescale 1ps/1ps
module pll_tb;
    localparam [5:0] GOOD = 6'b101010;
    reg [5:0] supply_bits = 0;
    wire [5:0] rails = supply_bits;
    reg en = 0, bp = 0, sel = 0, refclk = 0, running = 1;
    reg [7:0] n = 32;
    reg [1:0] od = 3;
    integer ref_half = 20000;
    wire [2:0] clk;
    PLL_TOP dut(.EN(en), .BP(bp), .N(n), .SELECT(sel), .OD(od), .REFCLK(refclk),
        .AVDD(rails[5]), .AVSS(rails[4]), .DVDD(rails[3]), .DVSS(rails[2]),
        .DVDD_DRV(rails[1]), .DVSS_DRV(rails[0]),
        .CKOUT1(clk[0]), .CKOUT2(clk[1]), .CKTST(clk[2]));

    always #(ref_half) refclk = running && !refclk;
    initial #200000000 $fatal(1, "simulation timeout");
    reg [2:0] silent = 0;
    always @(clk) if ((clk & silent) !== 0) $fatal(1, "unexpected output %b at %t", clk, $time);

    task automatic quiet(input [2:0] mask);
        #250000; // Allow pending half cycles to finish.
        silent = mask;
        if ((clk & mask) !== 0) $fatal(1, "not low: %b at %t", clk, $time);
        #400000;
        silent = 0;
    endtask

    task automatic pulses(input integer idx, input integer half_ps);
        time last_edge;
        integer i;
        case (idx)
            0: @(posedge clk[0]);
            1: @(posedge clk[1]);
            2: @(posedge clk[2]);
        endcase
        last_edge = $time;
        for (i=0; i<16; i=i+1) begin
            case (idx)
                0: @(clk[0]);
                1: @(clk[1]);
                2: @(clk[2]);
            endcase
            if (clk[idx] !== i[0] || $time-last_edge != half_ps)
                $fatal(1, "clk[%0d] level=%b width=%0d expected=%0d ps", idx, clk[idx], $time-last_edge, half_ps);
            last_edge = $time;
        end
    endtask

    task automatic clocks(input real vco);
        integer main_half, test_half;
        main_half = $rtoi(500000.0 * (1 << od) / vco + 0.5);
        test_half = $rtoi(32000000.0 / vco + 0.5);
        fork
            pulses(0, main_half);
            pulses(1, main_half);
            pulses(2, test_half);
        join
        $display("PASS VCO=%0.3f MHz N=%0d SELECT=%b OD=%d main/test half=%0d/%0d ps", vco,n,sel,od,main_half,test_half);
    endtask

    task automatic setup(input integer half_ps, mult, k, divcode);
        en = 0;
        bp = 0;
        quiet(7);
        ref_half = half_ps;
        n = mult;
        sel = k;
        od = divcode;
        @(negedge refclk); #1;
        en = 1;
    endtask

    task automatic invalid(input integer half_ps, mult, k);
        setup(half_ps,mult,k,3);
        silent = 7;
        repeat (3) @(posedge refclk);
        quiet(7);
        $display("PASS rejected ref_half=%0d N=%0d SELECT=%b",half_ps,n,sel);
    endtask

    task automatic bypass;
        bp = 1;
        repeat (16) begin
            @(refclk); #1;
            if (clk[1:0] !== {2{refclk}}) $fatal(1, "bypass mismatch");
        end
    endtask

    integer i;
    time started;
    initial begin
        #1; en = 1;
        quiet(7);
        en = 0;
        supply_bits = GOOD;
        quiet(7);
        setup(20000,32,0,3);
        started = $time;
        @(posedge clk[0]);
        $display("OBS first CKOUT1 rise after EN: %0d ps", $time-started);
        clocks(800);
        for (i=5; i>=0; i=i-1) begin
            supply_bits[i] = ~GOOD[i];
            quiet(7);
            bp = 1;
            quiet(7);
            bp = 0;
            supply_bits = GOOD;
            clocks(800);
            $display("PASS rail[%0d] fault and recovery",i);
        end
        en = 0;
        quiet(7);
        fork
            bypass();
            quiet(4);
        join
        @(posedge refclk); #2000;
        bp = 0; #1;
        if (clk[1:0] !== 0 || refclk !== 1) $fatal(1, "unexpected BP switch behavior");
        $display("OBS EN=0 BP deassertion truncates REFCLK high after 2 ns");
        en = 1;
        fork
            bypass();
            pulses(2,40000);
        join
        bp = 0;
        #1; // Only measure complete PLL pulses after mux selection settles.
        clocks(800);
        $display("PASS bypass EN=0/1 and return");

        setup(100000,100,0,0); clocks(500);
        setup(12500,30,0,1); clocks(1200);
        setup(25000,17,1,2); clocks(680);
        od = 3; #250000; clocks(680);
        n = 25; #250000; clocks(1000);
        sel = 0; #250000; clocks(500);
        invalid(12500,16,0); // VCO valid, N too small
        invalid(125000,150,0); // 4 MHz
        invalid(10000,20,0); // 50 MHz
        invalid(20000,19,0); // 475 MHz
        invalid(20000,49,0); // 1225 MHz
        invalid(100000,255,0); // minimum possible VCO for N=255
        setup(100000,240,0,3); clocks(1200);
        setup(20000,32,0,3); clocks(800);
        n = 16;
        quiet(7);
        n = 32;
        quiet(7);
        $display("OBS invalid live config stays silent after N restored");
        setup(20000,32,0,3); clocks(800);
        @(negedge refclk); running = 0;
        #500000;
        clocks(800);
        $display("OBS PLL continues with REFCLK stopped");
        ref_half = 25000; running = 1;
        repeat (5) @(posedge refclk);
        clocks(800);
        $display("OBS PLL retains 25 MHz measurement at 20 MHz input");
        setup(25000,32,0,3); clocks(640);
        setup(20000,32,0,3); clocks(800);
        $display("PASS PLL_TOP regression");
        $finish;
    end
endmodule
