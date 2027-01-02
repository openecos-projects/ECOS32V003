// Compare the reset change against the RV32IMA baseline. Both copies use the
// same operands and operation. Division can be interrupted by reset at any step.
module compare(input clk, reset, valid, input [31:0] a, b, input [1:0] op);
  wire old_ready, new_ready, one;
  wire [31:0] x, y, d0, d1, n0, n1, q0, q1, qm0, qm1;
  wire [1:0] s0, s1;
  wire [3:0] c0, c1;
  wire [32:0] p0, p1;
  old_div old(.clock(clk), .reset(reset), .valid(valid), .arg1(a), .arg2(b), .opt(op),
    .ready(old_ready), .res(x), .m_stat(s0), .m_cnt(c0), .m_q(q0), .m_qm(qm0),
    .m_p(p0), .m_n_rest(n0), .m_d_shft(d0), .m_d_one(one));
  darch_div revised(.clock(clk), .reset(reset), .valid(valid), .arg1(a), .arg2(b), .opt(op),
    .ready(new_ready), .res(y), .m_stat(s1), .m_cnt(c1), .m_q(q1), .m_qm(qm1),
    .m_p(p1), .m_n_rest(n1), .m_d_shft(d1), .m_d_one());

  always @(posedge clk) begin
    if ($initstate) assume(reset);
    else begin
      // The ALU holds a request until reset (finish, flush or system reset).
      if (!$past(reset) && $past(valid) && !reset) begin
        assume(valid);
        assume($stable({a,b,op}));
      end
      if (!reset) begin
        assert({old_ready,s0,c0,q0,qm0,p0} == {new_ready,s1,c1,q1,qm1,p1});
        assert((s0==2) == old_ready);
        assert(s0<3);
        if (s0!=0) assert(valid);
        // The +/-1 shortcut never uses the saved divisor or remaining dividend.
        if (s0==1) begin assert(n0==n1); assert(!one); end
        if (s0==1 || (s0==2 && !one)) assert(d0==d1);
        if (s0==2 && one) assert(!p0);
        if (valid && old_ready) assert(x==y);
      end
    end
  end
endmodule
