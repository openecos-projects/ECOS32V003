`timescale 1ps/1ps
module clock_tb;
    reg clkin = 0, por_n = 1, pll_mode = 1;
    wire pll_en, sys_clk, ready, fault, pll_clk;
    ClockSystem dut(.*);
    integer ref_half = 20000;
    always #(ref_half) clkin = ~clkin;

`ifdef CLOCK_OFFICIAL
    reg power_good = 0;
    wire vdd, vss;
    assign vdd = power_good;
    assign vss = 1'b0;
    initial #500 power_good = 1;
    PLL_TOP pll(.REFCLK(clkin), .EN(pll_en), .BP(1'b0), .N(8'd32),
        .SELECT(1'b0), .OD(2'b11), .CKOUT1(pll_clk), .CKOUT2(), .CKTST(),
        .AVDD(vdd), .AVSS(vss), .DVDD(vdd), .DVSS(vss),
        .DVDD_DRV(vdd), .DVSS_DRV(vss));
`else
    integer half_period = 5000;
    reg oscillator = 0, running = 0, stopped_at = 0;
    always #(half_period) oscillator = ~oscillator;
    assign pll_clk = running ? oscillator : stopped_at;
`endif

    time enabled_at;
    integer refs;
    always @(posedge clkin or negedge por_n)
        if (!por_n) refs = 0;
        else refs = refs + 1;
    always @(posedge pll_en) begin
        if (!por_n || !pll_mode || refs < 8) $fatal(1, "early EN");
        enabled_at = $time;
    end
    always @(posedge ready)
        if (pll_mode && (pll_en !== 1'b1 || $time-enabled_at < 21280000))
            $fatal(1, "early ready");
    always @(clkin or pll_clk or pll_mode) begin
        #1;
        if (sys_clk !== (pll_mode ? pll_clk : clkin)) $fatal(1, "mux");
    end
    initial #600000000 $fatal(1, "timeout");

    task reset_chip(input mode);
        begin
            #237 por_n = 0;
            #10;
            if ({ready,fault,pll_en} !== 3'b000) $fatal(1, "POR isolation");
            pll_mode = mode;
            ref_half = mode ? 20000 : 5000;
            repeat (4) @(negedge clkin);
            #333 por_n = 1;
        end
    endtask

    task await_run;
        time first_edge;
        begin
            wait (ready === 1'b1 || fault === 1'b1);
            if ({ready,fault,pll_en} !== {2'b10,pll_mode}) $fatal(1, "startup");
            @(posedge sys_clk);
            first_edge = $time;
            repeat (100) @(posedge sys_clk);
            if ($time-first_edge != 1000000) $fatal(1, "expected 100 MHz");
            repeat (600) begin
                @(negedge clkin);
                if ({ready,fault,pll_en} !== {2'b10,pll_mode}) $fatal(1, "unstable");
            end
        end
    endtask

`ifndef CLOCK_OFFICIAL
    task check_fault(input integer limit);
        begin
            repeat (limit) @(negedge clkin);
            if ({ready,fault,pll_en} !== 3'b010) $fatal(1, "fault missed at %t", $time);
            half_period = 5000;
            running = 1;
            repeat (40) begin
                @(negedge clkin);
                if ({ready,fault,pll_en} !== 3'b010) $fatal(1, "fault not sticky");
            end
        end
    endtask

    task stop_clock(input level);
        begin
            reset_chip(1);
            await_run;
            wait (oscillator === level);
            #100 stopped_at = level;
            running = 0;
            check_fault(6);
        end
    endtask
`endif

    initial begin
`ifdef CLOCK_OFFICIAL
        reset_chip(1);
        await_run;
        power_good = 0;
        repeat (6) @(negedge clkin);
        if ({ready,fault,pll_en} !== 3'b010) $fatal(1, "PLL power loss");
        power_good = 1;
        reset_chip(1);
        await_run;
        $display("PASS official PLL_TOP startup, power loss and POR recovery");
`else
        stopped_at = 1'bx;
        reset_chip(0);
        await_run;
        stopped_at = 0;
        reset_chip(1);
        @(posedge pll_en);
        #15000000;
        if ({ready,fault} !== 2'b00) $fatal(1, "startup isolation");
        running = 1;
        await_run;
        reset_chip(1);
        @(posedge pll_en);
        #7500000;
        running = 0;
        reset_chip(1);
        @(posedge pll_en);
        repeat (515) begin
            @(negedge clkin);
            if ({ready,fault} !== 2'b00) $fatal(1, "no activity");
        end
        check_fault(10);
        stop_clock(1);
        stop_clock(0);
        reset_chip(1);
        await_run;
        half_period = 5200;
        check_fault(70);
        reset_chip(1);
        await_run;
        half_period = 4800;
        check_fault(70);
        // Wrong frequency from startup must never qualify.
        half_period = 4000;
        reset_chip(1);
        repeat (570) begin
            @(negedge clkin);
            if (ready !== 0) $fatal(1, "qualified an invalid clock");
        end
        check_fault(1);
        reset_chip(1);
        await_run;
        $display("PASS bypass, delayed startup, reset, missing/stuck clocks, slow/fast and POR recovery");
`endif
        $finish;
    end
endmodule
